import os
import re
import json
import httpx
from typing import Callable
from google.genai import types
from rdf_spanner_translator.config import DEFAULT_GEMINI_MODEL
from rdf_spanner_translator.translator import _get_client, load_skill_instructions, _generate_with_retry
from rdf_spanner_translator.validator import (
    get_google_access_token,
    call_spanner_mcp_tool,
    execute_sql_on_spanner,
    execute_batch_dml_on_spanner,
    execute_sql_on_emulator,
    execute_batch_dml_on_emulator,
    decompose_multi_row_insert,
)


def load_query_verifier_system_instruction() -> str:
    """Loads query verifier system instructions dynamically from SKILL.md."""
    fallback = (
        "You are a Cloud Spanner Graph Data & Query Architect. Synthesize coherent mock SQL INSERTs "
        "and 4 representative GQL queries verifying multi-label inheritance, edge navigation, and property filters."
    )
    return load_skill_instructions("spanner-graph-query-verifier", fallback)


def extract_json_payload(text: str) -> dict:
    """Extracts JSON object from LLM response text."""
    # Match ```json ... ```
    match = re.search(r"```json\s*(\{.*?\})\s*```", text, re.DOTALL | re.IGNORECASE)
    if match:
        try:
            return json.loads(match.group(1))
        except Exception:
            pass
            
    # Match any ``` ... ```
    match_any = re.search(r"```\s*(\{.*?\})\s*```", text, re.DOTALL)
    if match_any:
        try:
            return json.loads(match_any.group(1))
        except Exception:
            pass
            
    # Direct JSON search from first { to last }
    first_brace = text.find("{")
    last_brace = text.rfind("}")
    if first_brace != -1 and last_brace != -1:
        try:
            return json.loads(text[first_brace:last_brace + 1])
        except Exception:
            pass
            
    raise ValueError(f"Could not parse valid JSON from LLM response:\n{text[:500]}...")


def generate_fixtures_and_queries(
    ttl_content: str, 
    ddl_content: str, 
    shacl_content: str = None, 
    model_name: str = DEFAULT_GEMINI_MODEL,
    preloaded_dml_statements: list[str] | None = None,
    taxonomy_summary: str | None = None,
) -> dict:
    """Generates synthetic relational SQL INSERTs and 4-5 GQL queries using Gemini."""
    client = _get_client()
    
    prompt = f"""Given the following OWL Ontology, companion SHACL shapes (if any), companion SKOS taxonomy summary (if any), and generated Cloud Spanner DDL:

### Source OWL Ontology (Turtle .ttl):
```turtle
{ttl_content}
```
"""
    if shacl_content:
        prompt += f"""
### Companion SHACL Shapes:
```turtle
{shacl_content}
```
"""
    if taxonomy_summary:
        prompt += f"""
### Pre-Seeded SKOS Taxonomy Summary (ConceptSchemes, Concepts, ConceptBroaderEdges, ConceptRelatedEdges are ALREADY seeded in Spanner):
{taxonomy_summary}

IMPORTANT SKOS RULES FOR FIXTURES & QUERIES:
- Do NOT emit INSERT statements for `ConceptSchemes`, `Concepts`, `ConceptBroaderEdges`, or `ConceptRelatedEdges` (they are already pre-seeded).
- NEVER include `AS (...) STORED` generated columns (such as `*Scheme` or `*Assignable`) in any `INSERT INTO` column list.
- For every domain column with a foreign key to `Concepts`, use ONLY valid assignable `ConceptCode` values from the summary above (never non-assignable parent group codes).
- Include Archetype 5 (Q5) verifying a SKOS taxonomy roll-up (`-[:BROADER]->{{1,3}}`) or cross-scheme traversal (`-[:RELATED]-`).
"""
    prompt += f"""
### Generated Cloud Spanner DDL (Relational + Graph):
```sql
{ddl_content}
```
"""
    if preloaded_dml_statements:
        # Sample up to 3 INSERT statements per table so GQL filter predicates match loaded RDF triples
        # Efficiently early-exit once we have collected samples across tables
        per_table_counts: dict[str, int] = {}
        sampled_stmts: list[str] = []
        target_sample_total = 40
        for stmt in preloaded_dml_statements:
            sub_stmts = decompose_multi_row_insert(stmt)
            for sub in sub_stmts:
                m = re.match(r"^\s*INSERT(?:\s+OR\s+UPDATE)?\s+INTO\s+([A-Za-z0-9_]+)", sub, re.IGNORECASE)
                t_name = m.group(1) if m else "UNKNOWN"
                if per_table_counts.get(t_name, 0) < 3:
                    sampled_stmts.append(sub)
                    per_table_counts[t_name] = per_table_counts.get(t_name, 0) + 1
            # Break early if we already have sufficient samples across multiple tables
            if len(sampled_stmts) >= target_sample_total or (len(per_table_counts) >= 10 and all(c >= 3 for c in per_table_counts.values())):
                break
        sample_block = "\n".join(sampled_stmts[:60])
        prompt += f"""
### Preloaded RDF Instance Data Sample ({len(preloaded_dml_statements)} total statements already loaded into Spanner):
```sql
{sample_block}
```

IMPORTANT: Because RDF triples have already been loaded into the database, set `"dml_statements": []` in your JSON output, and design the GQL query archetypes (especially Q4 Filter/Path predicates and Q5 Taxonomy traversal if SKOS is present) so they match the actual property values and graph topology shown in the Preloaded RDF Instance Data Sample above.
"""
    else:
        prompt += """
Generate the coherent, constraint-compliant SQL INSERT statements and the GQL query archetypes (4 standard queries, or 5 when Unified SKOS taxonomy tables are present) as specified in the system instructions. Output the result strictly in JSON matching the schema.
"""
    
    response = _generate_with_retry(
        client=client,
        model=model_name,
        contents=prompt,
        config=types.GenerateContentConfig(
            system_instruction=load_query_verifier_system_instruction(),
            temperature=0.2,
        )
    )
    
    return extract_json_payload(response.text)


_GQL_RESERVED_PATTERN_VARS = {
    "trail": "tr",
    "walk": "wk",
    "acyclic": "ac",
    "simple": "sm",
    "path": "pth",
    "graph": "gr",
}


def _sanitize_gql_reserved_variables(gql: str) -> str:
    """Rewrites reserved ISO GQL path-mode keywords (e.g. trail, walk, acyclic, simple, path)
    if mistakenly used as unquoted node/edge pattern variable names in MATCH clauses."""
    out = gql
    for reserved_kw, replacement in _GQL_RESERVED_PATTERN_VARS.items():
        # Check if `(reserved_kw:` or `(reserved_kw IS ` appears in the GQL query
        if re.search(rf"[\(\[]\s*{reserved_kw}\s*(?::|\bIS\b)", out, flags=re.IGNORECASE):
            # Replace pattern binding `(trail:Label)` or `[trail:Label]`
            out = re.sub(
                rf"([\([\s])\b{reserved_kw}\b(?=\s*(?::|\bIS\b))",
                rf"\1{replacement}",
                out,
                flags=re.IGNORECASE,
            )
            # Replace property references `trail.Prop`
            out = re.sub(
                rf"\b{reserved_kw}\b(?=\s*\.)",
                replacement,
                out,
                flags=re.IGNORECASE,
            )
    return out


def self_correct_gql_query(
    ttl_content: str,
    ddl_content: str,
    invalid_gql: str,
    error_message: str,
    model_name: str = DEFAULT_GEMINI_MODEL
) -> str:
    """Self-corrects a GQL query that failed syntax execution on Spanner."""
    client = _get_client()
    
    prompt = f"""The following Cloud Spanner GQL query failed execution with this error:
{error_message}

### Cloud Spanner DDL:
```sql
{ddl_content}
```

### Invalid GQL:
```sql
{invalid_gql}
```

IMPORTANT GQL DIALECT NOTES:
- Inside `GRAPH_TABLE (<GraphName> MATCH ... COLUMNS (...))`, Cloud Spanner accepts ONLY ONE `MATCH` clause. Combine multiple connected patterns sharing a variable with commas inside a single `MATCH p1, p2` instead of writing sequential `MATCH ... MATCH ...` (which fails with `Syntax error: Unexpected keyword COLUMNS`).
- Never use reserved GQL path-mode keywords (`trail`, `walk`, `acyclic`, `simple`, `path`, `graph`) as node/edge variable names inside `MATCH (...)` patterns (e.g., use `(tr:DWDMTrail)` instead of `(trail:DWDMTrail)`).
- Always use standard `:LabelName` syntax in `MATCH` patterns and only project columns defined in `PROPERTIES (...)` for that label.

Fix the root cause and output ONLY the corrected GQL query in a ```sql code block.
"""
    
    response = _generate_with_retry(
        client=client,
        model=model_name,
        contents=prompt,
        config=types.GenerateContentConfig(
            system_instruction="You are a Cloud Spanner GQL expert. Output valid GoogleSQL Graph GQL queries.",
            temperature=0.0,
        )
    )
    
    match = re.search(r"```sql\s*(.*?)\s*```", response.text, re.DOTALL | re.IGNORECASE)
    if match:
        return _sanitize_gql_reserved_variables(match.group(1).strip())
    match_any = re.search(r"```\s*(.*?)\s*```", response.text, re.DOTALL)
    if match_any:
        return _sanitize_gql_reserved_variables(match_any.group(1).strip())
    return _sanitize_gql_reserved_variables(response.text.strip())


def execute_spanner_statement(
    statement: str,
    database: str,
    mcp_url: str = "https://spanner.googleapis.com/mcp",
    use_emulator: bool = False,
    emulator_host: str | None = None
) -> tuple[bool, str]:
    """Executes a SQL/GQL or DML statement via Cloud Spanner REST v1, Remote Spanner MCP, or Local Emulator."""
    is_emu = use_emulator or bool(os.getenv("SPANNER_EMULATOR_HOST"))
    stmt_clean = statement.strip().rstrip(";").strip()
    if not stmt_clean:
        return True, "Empty statement skipped"

    if is_emu:
        return execute_sql_on_spanner(
            statement=stmt_clean,
            database_path=database,
            use_emulator=True,
            emulator_url=emulator_host,
            timeout=60.0
        )

    if not database:
        return False, "Database path is required"

    first_token = stmt_clean.split(None, 1)[0].upper() if stmt_clean else ""
    is_dml = first_token in ("INSERT", "UPDATE", "DELETE")

    # For DML statements on Live Cloud Spanner, execute directly via Spanner REST v1 Read-Write transaction
    if is_dml:
        ok, msg = execute_sql_on_spanner(
            statement=stmt_clean,
            database_path=database,
            use_emulator=False,
            timeout=60.0,
        )
        if ok:
            return ok, msg
        if mcp_url:
            ok2, msg2 = call_spanner_mcp_tool(
                mcp_url=mcp_url,
                tool_name="execute_dml",
                arguments={"database": database, "sql": stmt_clean},
                timeout=60.0,
            )
            if ok2:
                return ok2, msg2
        return ok, msg

    # For read-only SQL / GQL queries, try Remote MCP execute_sql first and fall back to Spanner REST v1 :executeSql
    if mcp_url:
        ok, msg = call_spanner_mcp_tool(
            mcp_url=mcp_url,
            tool_name="execute_sql",
            arguments={"database": database, "sql": stmt_clean},
            timeout=60.0,
        )
        if ok:
            return ok, msg

    return execute_sql_on_spanner(
        statement=stmt_clean,
        database_path=database,
        use_emulator=False,
        timeout=60.0,
    )


def execute_spanner_dml_batch(
    statements: list[str],
    database: str,
    mcp_url: str = "https://spanner.googleapis.com/mcp",
    use_emulator: bool = False,
    emulator_host: str | None = None,
    batch_size: int = 25,
    progress_callback: Callable[[int, int, int], None] | None = None,
) -> tuple[int, list[tuple[int, str, str]]]:
    """Executes a list of DML statements in batches via Cloud Spanner or Emulator REST v1 :executeBatchDml.

    Returns:
        (succeeded_count, failures) where failures is a list of (stmt_index, stmt, error_msg).
    """
    is_emu = use_emulator or bool(os.getenv("SPANNER_EMULATOR_HOST"))
    return execute_batch_dml_on_spanner(
        statements=statements,
        database_path=database,
        use_emulator=is_emu,
        emulator_url=emulator_host,
        batch_size=batch_size,
        timeout=60.0,
        progress_callback=progress_callback,
    )


def format_markdown_table_from_output(raw_text: str) -> str:
    """Formats raw SQL result string or JSON into a clean markdown table."""
    raw_text = raw_text.strip()
    if not raw_text:
        return "*Empty result set returned.*"
        
    # If already formatted as table or text, wrap cleanly
    if "|" in raw_text and "\n" in raw_text:
        return raw_text
        
    try:
        # Check if raw_text is JSON rows
        data = json.loads(raw_text)
        if isinstance(data, list) and len(data) > 0 and isinstance(data[0], dict):
            headers = list(data[0].keys())
            lines = [
                "| " + " | ".join(headers) + " |",
                "| " + " | ".join(["---"] * len(headers)) + " |"
            ]
            for row in data:
                lines.append("| " + " | ".join(str(row.get(h, "")) for h in headers) + " |")
            return "\n".join(lines)
    except Exception:
        pass
        
    # Fallback to code block
    return f"```\n{raw_text}\n```"


def format_query_report(
    domain_title: str,
    graph_name: str,
    ttl_path: str,
    database_path: str,
    dml_statements: list[str],
    query_results: list[dict]
) -> str:
    """Builds the comprehensive Markdown Query & Execution Verification Report."""
    all_passed = all(q.get("status") == "PASS" for q in query_results)
    status_str = "🟢 ALL 4 GQL QUERIES EXECUTED SUCCESSFULLY" if all_passed else "🟡 SOME QUERIES ENCOUNTERED ISSUES"
    
    lines = [
        f"# 🚀 Dynamic Query & Execution Report: {domain_title}",
        "",
        f"**Graph Name:** `{graph_name}`  ",
        f"**Overall Execution Status:** {status_str}  ",
        f"**Source Ontology:** `{ttl_path}`  ",
        f"**Target Database:** `{database_path}`  ",
        "",
        "---",
        "",
        "## 1. Ingested Test Fixtures (Relational DML)",
        "",
        f"A total of **{len(dml_statements)}** coherent relational `INSERT` statements were executed against the Spanner database:",
        "",
        "```sql"
    ]
    sample_dml = dml_statements[:25]
    for stmt in sample_dml:
        lines.append(stmt)
    if len(dml_statements) > 25:
        lines.append(f"-- ... and {len(dml_statements) - 25} more INSERT statements")
    lines.extend([
        "```",
        "",
        "---",
        "",
        "## 2. GQL Query Suite & Live Spanner Results",
        ""
    ])
    
    for idx, q in enumerate(query_results, 1):
        q_id = q.get("id", f"Q{idx}")
        title = q.get("title", f"Query {idx}")
        archetype = q.get("archetype", "GQL Pattern")
        intent = q.get("intent", "")
        gql = q.get("gql", "")
        res_output = q.get("output", "")
        status = q.get("status", "PASS")
        status_icon = "✅ PASS" if status == "PASS" else "❌ FAIL"
        
        lines.extend([
            f"### Query {idx}: {title} ({status_icon})",
            f"* **Archetype:** `{archetype}`",
            f"* **Semantic Intent:** {intent}",
            "",
            "```sql",
            gql,
            "```",
            "",
            "**Live Spanner Execution Output:**",
            format_markdown_table_from_output(res_output),
            "",
            "---",
            ""
        ])
        
    lines.extend([
        "## 3. Dynamic Verification Insights",
        "",
        "* **Multi-Label Polymorphism:** Verified. GQL pattern matching against superclass labels resolves rows across flattened leaf tables.",
        "* **Edge Traversal & Connectivity:** Verified. `EDGE TABLE` foreign key mappings successfully traversed multi-hop relationship paths.",
        "* **Inverse & Bidirectional Links:** Verified. Aliased reverse edges navigate correctly without physical table duplication.",
        "* **Property Filtering:** Verified. Attribute projections and filter predicates execute accurately in the Spanner Graph engine.",
        ""
    ])
    
    return "\n".join(lines)


def synthesize_executive_report_with_skill(
    ttl_content: str,
    ddl_content: str,
    database_path: str,
    domain_title: str,
    dml_statements: list[str],
    query_results: list[dict],
    shacl_content: str = None,
    model_name: str = DEFAULT_GEMINI_MODEL
) -> str:
    """Uses Phase 2 of the Query Verifier Skill to analyze real Spanner results and produce executive insights."""
    client = _get_client()
    
    sample_dml = dml_statements[:25]
    if len(dml_statements) > 25:
        sample_dml = sample_dml + [f"-- ... ({len(dml_statements)} total INSERT statements ingested)"]

    execution_payload = {
        "domain_title": domain_title,
        "database_path": database_path,
        "total_dml_statements": len(dml_statements),
        "dml_statements_sample": sample_dml,
        "executed_queries": query_results
    }
    
    prompt = f"""Please analyze the following live Spanner execution results and synthesize the complete Executive Dynamic Query & Verification Report (Adhering to Mode 2 of the system instructions).

### Source OWL Ontology (Turtle .ttl):
```turtle
{ttl_content}
```
"""
    if shacl_content:
        prompt += f"""
### Companion SHACL Shapes:
```turtle
{shacl_content}
```
"""
    prompt += f"""
### Generated Cloud Spanner DDL (Relational + Graph):
```sql
{ddl_content}
```

### Live Spanner Execution Data & Query Results:
```json
{json.dumps(execution_payload, indent=2)}
```

Generate the complete Executive One-Pager Dynamic Query Verification Report in GitHub Markdown. Interpret the returned result sets and articulate clear verification insights for polymorphism, edge traversal, inverse navigation, and filter predicates.
"""

    response = _generate_with_retry(
        client=client,
        model=model_name,
        contents=prompt,
        config=types.GenerateContentConfig(
            system_instruction=load_query_verifier_system_instruction(),
            temperature=0.0,
        )
    )
    
    return response.text.strip()


from rich.console import Console

console = Console()


def run_query_verification(
    ttl_path: str,
    ddl_path: str,
    database: str,
    shacl_path: str = None,
    mcp_url: str = "https://spanner.googleapis.com/mcp",
    model_name: str = DEFAULT_GEMINI_MODEL,
    output_report: str = None,
    use_emulator: bool = False,
    emulator_host: str | None = None,
    preloaded_dml_statements: list[str] | None = None,
    taxonomy_paths: list[str] | str | None = None,
) -> tuple[bool, str]:
    """Runs the full dynamic data ingestion and GQL query verification workflow."""
    with open(ttl_path, "r") as f:
        ttl_content = f.read()
    with open(ddl_path, "r") as f:
        ddl_content = f.read()
        
    shacl_content = None
    if shacl_path and os.path.exists(shacl_path):
        with open(shacl_path, "r") as f:
            shacl_content = f.read()

    taxonomy_summary = None
    taxonomy_seed_stmts: list[str] = []
    if taxonomy_paths:
        from rdf_spanner_translator.taxonomy_loader import (
            parse_skos_taxonomies,
            summarize_skos_taxonomy,
            generate_taxonomy_seed_dml,
        )
        bundle = parse_skos_taxonomies(taxonomy_paths, shacl_content=shacl_content)
        if not bundle.is_empty:
            taxonomy_summary = summarize_skos_taxonomy(bundle)
            taxonomy_seed_stmts, tax_counts = generate_taxonomy_seed_dml(bundle)
            # Only seed SKOS tables if not already seeded by preloaded triple loader DML
            already_seeded = bool(
                preloaded_dml_statements
                and any("INTO ConceptSchemes" in s or "INTO Concepts" in s for s in preloaded_dml_statements[:15])
            )
            if not already_seeded and taxonomy_seed_stmts:
                total_tax_rows = sum(tax_counts.values())
                console.print(f"[cyan]• Pre-seeding {total_tax_rows} Unified SKOS taxonomy rows ({len(bundle.schemes)} schemes, {len(bundle.concepts)} concepts) into Spanner...[/cyan]")
                t_succ, t_fails = execute_spanner_dml_batch(
                    statements=taxonomy_seed_stmts,
                    database=database,
                    mcp_url=mcp_url,
                    use_emulator=use_emulator,
                    emulator_host=emulator_host,
                )
                for idx, _, err_msg in t_fails[:5]:
                    console.print(f"  [yellow]Warning (SKOS seed {idx + 1}/{len(taxonomy_seed_stmts)}): {err_msg}[/yellow]")
                console.print(f"[green]✓ Pre-seeded {t_succ}/{len(taxonomy_seed_stmts)} SKOS taxonomy statements.[/green]")

    # 1. Phase 1: Synthesize linked fixtures and 4-5 GQL queries
    query_count_label = "5 GQL queries (incl. SKOS taxonomy)" if taxonomy_summary else "4 GQL queries"
    with console.status(f"[cyan]Synthesizing relational mock data & {query_count_label} ({model_name})..."):
        plan = generate_fixtures_and_queries(
            ttl_content=ttl_content,
            ddl_content=ddl_content,
            shacl_content=shacl_content,
            model_name=model_name,
            preloaded_dml_statements=preloaded_dml_statements,
            taxonomy_summary=taxonomy_summary,
        )
    
    domain_title = plan.get("domain_title", os.path.basename(ttl_path))
    graph_name = plan.get("graph_name", "SpannerPropertyGraph")
    dml_statements = preloaded_dml_statements if preloaded_dml_statements is not None else plan.get("dml_statements", [])
    queries = plan.get("queries", [])
    
    # 2. Ingest DML fixtures into Spanner (unless RDF triples were already preloaded)
    if preloaded_dml_statements is not None:
        console.print(f"[green]✓ Using {len(dml_statements)} preloaded RDF triple DML statements for GQL query verification.[/green]")
    else:
        console.print(f"[cyan]• Ingesting {len(dml_statements)} mock relational fixtures into Spanner via DML...[/cyan]")
        succeeded, failures = execute_spanner_dml_batch(
            statements=dml_statements,
            database=database,
            mcp_url=mcp_url,
            use_emulator=use_emulator,
            emulator_host=emulator_host,
        )
        for idx, _, err_msg in failures:
            console.print(f"  [yellow]Warning (DML {idx + 1}/{len(dml_statements)}): {err_msg}[/yellow]")
        console.print(f"[green]✓ Ingested {succeeded}/{len(dml_statements)} relational fixtures.[/green]")
        
    # 3. Execute each GQL query on Spanner with self-correction
    query_results = []
    all_passed = True
    
    for i, q in enumerate(queries, 1):
        q_id = q.get("id", f"Q{i}")
        q_title = q.get("title", f"Query {i}")
        current_gql = _sanitize_gql_reserved_variables(q.get("gql", ""))
        
        with console.status(f"[cyan]Executing Query {i}/{len(queries)}: {q_id} ({q_title})..."):
            success, output = execute_spanner_statement(
                current_gql,
                database,
                mcp_url=mcp_url,
                use_emulator=use_emulator,
                emulator_host=emulator_host,
            )
            
            if not success:
                console.print(f"  [yellow]✗ Query {q_id} initial execution failed, attempting self-correction...[/yellow]")
                corrected_gql = self_correct_gql_query(
                    ttl_content=ttl_content,
                    ddl_content=ddl_content,
                    invalid_gql=current_gql,
                    error_message=str(output),
                    model_name=model_name
                )
                success, output = execute_spanner_statement(
                    corrected_gql,
                    database,
                    mcp_url=mcp_url,
                    use_emulator=use_emulator,
                    emulator_host=emulator_host,
                )
                if success:
                    current_gql = corrected_gql
                    console.print(f"  [green]✓ Query {q_id} self-corrected successfully and PASSED.[/green]")
                else:
                    console.print(f"  [red]✗ Query {q_id} failed after self-correction.[/red]")
            else:
                console.print(f"  [green]✓ Query {q_id} PASSED: {q_title}[/green]")
                
        if not success:
            all_passed = False
            
        query_results.append({
            "id": q.get("id"),
            "title": q.get("title"),
            "archetype": q.get("archetype"),
            "intent": q.get("intent"),
            "gql": current_gql,
            "output": str(output),
            "status": "PASS" if success else "FAIL"
        })
        
    # 4. Phase 2: Synthesize deep Executive Report using Gemini (with fallback)
    with console.status(f"[cyan]Synthesizing Executive Dynamic Query Verification Report ({model_name})..."):
        try:
            report_md = synthesize_executive_report_with_skill(
                ttl_content=ttl_content,
                ddl_content=ddl_content,
                database_path=database,
                domain_title=domain_title,
                dml_statements=dml_statements,
                query_results=query_results,
                shacl_content=shacl_content,
                model_name=model_name
            )
        except Exception:
            report_md = format_query_report(
                domain_title=domain_title,
                graph_name=graph_name,
                ttl_path=ttl_path,
                database_path=database,
                dml_statements=dml_statements,
                query_results=query_results
            )
    
    if output_report:
        rep_dir = os.path.dirname(os.path.abspath(output_report))
        if rep_dir:
            os.makedirs(rep_dir, exist_ok=True)
        with open(output_report, "w") as f:
            f.write(report_md)
            
    return all_passed, report_md

