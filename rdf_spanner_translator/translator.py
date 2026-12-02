import os
import re
import html
import time
import random
from typing import Any
from google import genai
from google.genai import types

from .config import DEFAULT_GEMINI_MODEL, FALLBACK_GEMINI_MODEL, DEFAULT_THINKING_LEVEL

def load_skill_instructions(skill_name: str, fallback_prompt: str = "") -> str:
    """Dynamically loads and cleans any skill instruction from skills/<skill_name>/SKILL.md.
    
    Strips YAML frontmatter block (starts and ends with ---) to extract clean Markdown instructions.
    """
    project_root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    skill_path = os.path.join(project_root, "skills", skill_name, "SKILL.md")
    
    if os.path.exists(skill_path):
        try:
            with open(skill_path, "r") as f:
                content = f.read()
            # Strip YAML frontmatter block
            content_clean = re.sub(r"^---.*?---", "", content, flags=re.DOTALL)
            return content_clean.strip()
        except Exception:
            pass
            
    return fallback_prompt.strip()


def load_system_instruction() -> str:
    """Loads translation system instructions dynamically from SKILL.md."""
    fallback = (
        "You are a Cloud Spanner Graph DDL architect. Your task is to translate OWL Ontologies "
        "(in Turtle .ttl format) into a production-grade Google Cloud Spanner database schema consisting of "
        "Physical Relational DDL (CREATE TABLE statements) and Logical Labeled Property Graph DDL (CREATE PROPERTY GRAPH)."
    )
    return load_skill_instructions("owl-to-spanner-property-graph-translator", fallback)

LARGE_ONTOLOGY_CLASS_THRESHOLD = int(os.getenv("TWO_STAGE_CLASS_THRESHOLD", "45"))
DEFAULT_MAX_OUTPUT_TOKENS = int(os.getenv("GEMINI_MAX_OUTPUT_TOKENS", "65536"))


class _StreamedResponse:
    """Lightweight response wrapper exposing `.text` from streamed Gemini chunks."""

    def __init__(self, text: str):
        self.text = text


def _get_client() -> genai.Client:
    """Initializes the GenAI client with explicit HTTP timeout.
    
    Tries GEMINI_API_KEY first (AI Studio), then falls back to Vertex AI (ADC).
    """
    # Timeout is in milliseconds (default 600,000 ms = 600 seconds / 10 minutes)
    timeout_ms = int(os.getenv("GEMINI_HTTP_TIMEOUT_MS", "600000"))
    http_options = types.HttpOptions(timeout=timeout_ms)
    api_key = os.environ.get("GEMINI_API_KEY")
    if api_key:
        return genai.Client(api_key=api_key, http_options=http_options)
        
    project = (
        os.environ.get("GCP_PROJECT")
        or os.environ.get("GCP_PROJECT_ID")
        or os.environ.get("GOOGLE_CLOUD_PROJECT")
        or os.environ.get("GCLOUD_PROJECT")
    )
    if not project:
        for spanner_uri_var in ("SPANNER_INSTANCE", "SPANNER_DATABASE"):
            uri_val = os.environ.get(spanner_uri_var, "")
            parts = uri_val.strip().split("/")
            if len(parts) >= 2 and parts[0] == "projects" and parts[1]:
                project = parts[1]
                break

    location = (
        os.environ.get("GCP_LOCATION")
        or os.environ.get("GOOGLE_CLOUD_LOCATION")
        or "global"
    )
    
    try:
        return genai.Client(vertexai=True, project=project, location=location, http_options=http_options)
    except Exception as e:
        raise ValueError(
            "Gemini Client initialization failed. Please set the GEMINI_API_KEY "
            "environment variable for Google AI Studio, or configure Google Application "
            "Default Credentials (ADC) for Vertex AI."
        ) from e


def _generate_with_retry(client: genai.Client, model: str, contents, config: types.GenerateContentConfig, max_retries: int = 5):
    """Executes streamed Gemini generation with exponential backoff on transient/504 errors, falling back across configured models."""
    if getattr(config, "max_output_tokens", None) is None:
        config.max_output_tokens = DEFAULT_MAX_OUTPUT_TOKENS

    models_to_try: list[str] = []
    for candidate in (
        model,
        FALLBACK_GEMINI_MODEL,
        "gemini-3.6-flash",
        "gemini-3.5-flash",
        "gemini-3-flash-preview",
    ):
        if candidate and candidate not in models_to_try:
            models_to_try.append(candidate)

    last_exception = None
    for idx, current_model in enumerate(models_to_try):
        if idx > 0:
            print(f"[Gemini] Falling back to model '{current_model}'...", flush=True)

        model_config = config.model_copy(deep=True) if hasattr(config, "model_copy") else config
        if DEFAULT_THINKING_LEVEL and getattr(model_config, "thinking_config", None) is None:
            model_config.thinking_config = types.ThinkingConfig(thinking_level=DEFAULT_THINKING_LEVEL)

        delay = 2.0
        for attempt in range(1, max_retries + 1):
            try:
                parts_text: list[str] = []
                for chunk in client.models.generate_content_stream(
                    model=current_model,
                    contents=contents,
                    config=model_config,
                ):
                    chunk_text = getattr(chunk, "text", None)
                    if chunk_text:
                        parts_text.append(chunk_text)
                full_text = "".join(parts_text)
                if not full_text.strip():
                    raise RuntimeError(f"Empty streamed response from {current_model}")
                return _StreamedResponse(full_text)
            except Exception as e:
                err_str = str(e).lower()
                is_not_found = "404" in err_str or "not_found" in err_str
                if not (is_not_found and last_exception is not None):
                    last_exception = e
                is_transient = (
                    "503" in err_str
                    or "504" in err_str
                    or "500" in err_str
                    or "429" in err_str
                    or "unavailable" in err_str
                    or "deadline_exceeded" in err_str
                    or "deadline expired" in err_str
                    or "resource_exhausted" in err_str
                    or "internal" in err_str
                    or "timeout" in err_str
                    or "timed out" in err_str
                    or "readtimeout" in err_str
                    or "connecterror" in err_str
                    or "connection" in err_str
                    or "remoteprotocolerror" in err_str
                    or "incomplete" in err_str
                    or "empty streamed response" in err_str
                )
                if is_transient and attempt < max_retries:
                    sleep_time = min(20.0, delay) + random.uniform(0.5, 1.5)
                    print(
                        f"[Gemini] Transient error on '{current_model}' (attempt {attempt}/{max_retries}); retrying in {sleep_time:.1f}s...",
                        flush=True,
                    )
                    time.sleep(sleep_time)
                    delay *= 2
                    continue
                break

    if last_exception:
        raise last_exception


def _resolve_taxonomy_summary(
    taxonomy_summary: str | None = None,
    taxonomy_content: str | None = None,
    shacl_content: str | None = None,
) -> str | None:
    """Returns a compact SKOS taxonomy summary string from either a precomputed summary or raw TTL content."""
    if taxonomy_summary and taxonomy_summary.strip():
        return taxonomy_summary.strip()
    if taxonomy_content and taxonomy_content.strip():
        from .taxonomy_loader import parse_skos_taxonomies_from_text, summarize_skos_taxonomy
        bundle = parse_skos_taxonomies_from_text(taxonomy_content, shacl_content=shacl_content)
        if not bundle.is_empty:
            return summarize_skos_taxonomy(bundle)
    return None


def _count_owl_classes(ttl_content: str) -> int:
    """Fast deterministic count of distinct owl:Class declarations in Turtle content."""
    # Strip line comments before counting
    no_comments = re.sub(r"#[^\n]*", "", ttl_content)
    return len(set(re.findall(r"([^\s;,\[\]()]+)\s+(?:a|rdf:type)\s+owl:Class\b", no_comments)))


def _split_tables_and_graph(ddl_content: str) -> tuple[str, str]:
    """Splits a Spanner DDL script into (relational_tables_ddl, property_graph_ddl)."""
    m = re.search(r"CREATE(?:\s+OR\s+REPLACE)?\s+PROPERTY\s+GRAPH\b", ddl_content, re.IGNORECASE)
    if not m:
        return ddl_content.strip(), ""
    return ddl_content[:m.start()].strip(), ddl_content[m.start():].strip()


def validate_graph_edge_coverage(ddl_content: str) -> tuple[list[str], dict[str, int]]:
    """Deterministically verifies that every physical FOREIGN KEY and table in DDL is represented in CREATE PROPERTY GRAPH.

    Returns:
        (issues, stats) where `issues` is empty when 100% of physical FKs and tables are mapped.
    """
    from .triple_loader import parse_spanner_ddl

    parsed = parse_spanner_ddl(ddl_content)
    total_fks = sum(len(t.foreign_keys) for t in parsed.tables.values())
    stats = {
        "tables": len(parsed.tables),
        "node_tables": len(parsed.node_table_labels),
        "fks": total_fks,
        "edge_defs": len(parsed.edge_defs),
        "unmapped_fks": 0,
        "orphan_tables": 0,
    }
    issues: list[str] = []

    if not parsed.graph_name:
        issues.append("Missing `CREATE [OR REPLACE] PROPERTY GRAPH` statement.")
        return issues, stats

    # 1. Verify every physical FK is represented in EDGE TABLES (either via DESTINATION KEY or SOURCE KEY)
    for tname, tdef in parsed.tables.items():
        for fk in tdef.foreign_keys:
            # Strip synthetic 3rd IsAssignable helper column on 3-column SKOS Concepts FKs
            effective_cols = [
                c for c in fk.columns
                if not c.lower().endswith("assignable") and c.lower() != "isassignable"
            ]
            if not effective_cols:
                effective_cols = list(fk.columns)
            eff_set = {c.lower() for c in effective_cols}
            ref_low = fk.ref_table.lower()

            covered = False
            for edge in parsed.edge_defs:
                if edge.physical_table.lower() != tname.lower():
                    continue
                dest_set = {c.lower() for c in edge.dest_keys}
                src_set = {c.lower() for c in edge.source_keys}
                if (eff_set == dest_set and edge.dest_ref_table.lower() == ref_low) or (
                    eff_set == src_set and edge.source_ref_table.lower() == ref_low
                ):
                    covered = True
                    break
            if not covered:
                stats["unmapped_fks"] += 1
                issues.append(
                    f"Unmapped FOREIGN KEY: `{tname}` ({', '.join(effective_cols)}) -> `{fk.ref_table}` "
                    f"has no corresponding EDGE TABLE in `{parsed.graph_name}`."
                )

    # 2. Verify zero completely orphaned tables (table must appear in NODE TABLES or EDGE TABLES)
    edge_phys_tables = {e.physical_table.lower() for e in parsed.edge_defs}
    node_phys_tables = {t.lower() for t in parsed.node_table_labels.keys()}
    for tname in parsed.tables.keys():
        t_low = tname.lower()
        if t_low not in node_phys_tables and t_low not in edge_phys_tables:
            stats["orphan_tables"] += 1
            issues.append(
                f"Orphaned Table: `{tname}` is neither declared in NODE TABLES nor used in EDGE TABLES of `{parsed.graph_name}`."
            )

    # 3. Verify shared LABEL property-set parity across NODE TABLES
    m_nodes = re.search(r"\bNODE\s+TABLES\s*\((.*?)\)\s*(?:\bEDGE\s+TABLES\b|;)", ddl_content, re.IGNORECASE | re.DOTALL)
    if m_nodes:
        node_block = m_nodes.group(1)
        label_props: dict[str, set[str]] = {}
        for lm in re.finditer(
            r"\bLABEL\s+`?(\w+)`?\s+(NO\s+PROPERTIES|ALL\s+PROPERTIES|PROPERTIES\s*\(([^)]*)\))",
            node_block,
            re.IGNORECASE,
        ):
            lbl = lm.group(1)
            raw_spec = lm.group(2).strip().upper()
            if raw_spec.startswith("NO"):
                sig = "NO PROPERTIES"
            elif raw_spec.startswith("ALL"):
                sig = "ALL PROPERTIES"
            else:
                cols = sorted(c.strip(" `") for c in (lm.group(3) or "").split(",") if c.strip())
                sig = f"PROPERTIES({','.join(cols)})"
            label_props.setdefault(lbl, set()).add(sig)
        for lbl, sigs in sorted(label_props.items()):
            if len(sigs) > 1:
                issues.append(
                    f"Label Property Mismatch: `LABEL {lbl}` is declared with conflicting property sets "
                    f"across NODE TABLES ({'; '.join(sorted(sigs))}). Shared abstract labels MUST use identical "
                    f"`PROPERTIES (...)` or `NO PROPERTIES`."
                )

    return issues, stats


def _build_stage2_checklist(tables_ddl: str) -> str:
    """Extracts a deterministic checklist of all tables and physical FKs from Stage 1 CREATE TABLE DDL."""
    from .triple_loader import parse_spanner_ddl

    parsed = parse_spanner_ddl(tables_ddl)
    lines: list[str] = [
        f"### Deterministic Stage-1 Schema Checklist ({len(parsed.tables)} tables):",
        "**All Physical Tables (every entity table MUST be in NODE TABLES; pure M:N join tables MUST be in EDGE TABLES):**",
    ]
    fk_lines: list[str] = []
    for tname, tdef in parsed.tables.items():
        pk_str = ", ".join(tdef.primary_keys)
        lines.append(f"- `{tname}` PRIMARY KEY ({pk_str})")
        for fk in tdef.foreign_keys:
            eff_cols = [
                c for c in fk.columns
                if not c.lower().endswith("assignable") and c.lower() != "isassignable"
            ] or list(fk.columns)
            fk_lines.append(
                f"- `{tname}` ({', '.join(eff_cols)}) -> `{fk.ref_table}` ({', '.join(fk.ref_columns[:len(eff_cols)])})"
            )
    lines.append("")
    lines.append(
        f"**All {len(fk_lines)} Physical FOREIGN KEYs (EVERY SINGLE ONE MUST have an EDGE TABLE in CREATE PROPERTY GRAPH):**"
    )
    lines.extend(fk_lines)
    return "\n".join(lines)


def _generate_property_graph_stage(
    tables_ddl: str,
    ttl_content: str,
    shacl_content: str | None = None,
    resolved_tax_summary: str | None = None,
    model_name: str = DEFAULT_GEMINI_MODEL,
    missing_issues: list[str] | None = None,
    prior_graph_ddl: str | None = None,
) -> str:
    """Dedicated Stage-2 pass generating a complete CREATE OR REPLACE PROPERTY GRAPH DDL grounded on Stage-1 tables."""
    client = _get_client()
    checklist = _build_stage2_checklist(tables_ddl)

    prompt = f"""You are executing **Stage 2 (Logical Property Graph Synthesis)** of a two-stage Cloud Spanner Graph translation.

All physical relational `CREATE TABLE` statements have ALREADY been generated below. Your ONLY task is to output a single, 100% COMPLETE, syntactically valid `CREATE OR REPLACE PROPERTY GRAPH <GraphName> NODE TABLES (...) EDGE TABLES (...);` statement covering EVERY entity table and EVERY relationship.

### Physical Relational Tables (Stage 1 — DO NOT repeat CREATE TABLE statements; reference exact table & column names):
```sql
{tables_ddl}
```

{checklist}

### Source OWL Ontology (for class inheritance labels, inverse edges, non-FK polymorphic edges, and descriptions/synonyms):
```turtle
{ttl_content}
```
"""
    if resolved_tax_summary:
        prompt += f"""
### Companion SKOS Taxonomy Summary (Unified SKOS 4-Table Pattern):
{resolved_tax_summary}
"""
    if missing_issues:
        issues_str = "\n".join(f"- {iss}" for iss in missing_issues)
        prompt += f"""
### MANDATORY COMPLETENESS REPAIR — The prior Property Graph omitted these required elements (YOU MUST INCLUDE ALL OF THEM):
{issues_str}
"""
        if prior_graph_ddl:
            prompt += f"""
### Prior Incomplete Property Graph (expand and fix — do NOT drop any existing valid nodes or edges):
```sql
{prior_graph_ddl}
```
"""
    prompt += """
### Strict Stage-2 Requirements:
1. Output **ONLY** the `CREATE OR REPLACE PROPERTY GRAPH ...;` statement inside a single ```sql code block (do NOT repeat `CREATE TABLE` statements).
2. **100% Node Coverage:** Every non-join entity table MUST appear in `NODE TABLES` with all inherited superclass labels (omitting universal root `Thing`), excluding synthetic `*Scheme`/`*Assignable` helper columns from domain node `PROPERTIES`, and including `DEFAULT LABEL OPTIONS (description = "...", synonyms = [...])` with single-word synonyms.
3. **100% Edge Coverage (ZERO OMITTED FKs):** EVERY SINGLE physical `FOREIGN KEY` listed in the checklist above (plus all M:N join tables, SKOS `IN_SCHEME`/`BROADER`/`NARROWER`/`RELATED`, and any non-FK polymorphic object-property reference columns like `Organisations`) MUST have an explicit `EDGE TABLE` definition. Do NOT abbreviate, skip, or summarize edges!
4. For 3-column SKOS `IsAssignable` FKs like `(DelayCodeScheme, DelayCode, DelayCodeAssignable) -> Concepts(SchemeCode, ConceptCode, IsAssignable)`, bind `DESTINATION KEY (DelayCodeScheme, DelayCode) REFERENCES Concepts (SchemeCode, ConceptCode)` matching `Concepts`'s 2-column `KEY (SchemeCode, ConceptCode)`.
5. Include `DEFAULT LABEL OPTIONS (description = "...", synonyms = [...])` on every node and edge table.
"""

    response = _generate_with_retry(
        client=client,
        model=model_name,
        contents=prompt,
        config=types.GenerateContentConfig(
            system_instruction=load_system_instruction(),
            temperature=0.0,
        ),
    )
    cleaned = clean_ddl_response(response.text)
    # Guard: if the model accidentally emitted CREATE TABLEs too, extract just the Property Graph statement
    _, graph_only = _split_tables_and_graph(cleaned)
    return graph_only or cleaned


def _extract_deprecated_terms(ttl_content: str) -> tuple[list[str], list[str]]:
    """Extracts (deprecated_classes, deprecated_properties) marked with owl:deprecated true."""
    try:
        import rdflib
        from rdflib.namespace import OWL, RDF

        g = rdflib.Graph()
        g.parse(data=ttl_content, format="turtle")
        dep_cls = sorted({
            str(c).split("#")[-1].split("/")[-1]
            for c in g.subjects(RDF.type, OWL.Class)
            if isinstance(c, rdflib.URIRef) and (c, OWL.deprecated, rdflib.Literal(True)) in g
        })
        dep_props = sorted({
            str(p).split("#")[-1].split("/")[-1]
            for ptype in (OWL.DatatypeProperty, OWL.ObjectProperty)
            for p in g.subjects(RDF.type, ptype)
            if isinstance(p, rdflib.URIRef) and (p, OWL.deprecated, rdflib.Literal(True)) in g
        })
        return dep_cls, dep_props
    except Exception:
        return [], []


def _check_semantic_ddl_gaps(
    ttl_content: str,
    ddl_content: str,
    shacl_content: str = None,
    taxonomy_content: str = None,
) -> tuple[list[str], list[str]]:
    """Returns (leaked_deprecated, missing_leaf_classes) from deterministic rdflib audit."""
    try:
        audit = run_deterministic_semantic_audit(
            ttl_content=ttl_content,
            ddl_content=ddl_content,
            shacl_content=shacl_content,
            taxonomy_content=taxonomy_content,
        )
        leaked: list[str] = []
        missing_cls: list[str] = []
        for chk in audit.get("checks", []):
            name = chk.get("name", "")
            if "Deprecated Hygiene" in name:
                leaked = list(chk.get("details") or [])
            elif "OWL Leaf Classes" in name:
                missing_cls = list(chk.get("details") or [])
        return leaked, missing_cls
    except Exception:
        return [], []


def _strip_deprecated_columns_from_ddl(ddl_content: str, leaked_terms: list[str]) -> tuple[str, list[str]]:
    """Deterministically removes unreferenced owl:deprecated columns from CREATE TABLE blocks (zero LLM calls).

    Returns (updated_ddl, remaining_terms_needing_llm_repair).
    """
    updated = ddl_content
    remaining: list[str] = []
    for term in leaked_terms:
        # Match standalone column lines like `  ScheduledDepartureTimeLocal TIMESTAMP,`
        col_pat = re.compile(
            rf"(?im)^[ \t]*`?{re.escape(term)}`?[ \t]+(?:STRING|INT64|FLOAT64|BOOL|DATE|TIMESTAMP|NUMERIC|JSON|BYTES)(?:\([^)]*\))?(?:[ \t]+NOT[ \t]+NULL)?[ \t]*,?[ \t]*\n"
        )
        if not col_pat.search(updated):
            remaining.append(term)
            continue
        # Safety: skip deterministic removal if referenced in CONSTRAINT, FOREIGN KEY, PRIMARY KEY, or STORED expr
        stripped_candidate = col_pat.sub("", updated)
        if re.search(rf"(?i)\b{re.escape(term)}\b", stripped_candidate):
            remaining.append(term)
            continue
        # Fix any trailing comma before `) PRIMARY KEY` if the stripped column was the last item in a table
        stripped_candidate = re.sub(r",(\s*\)\s*PRIMARY\s+KEY)", r"\1", stripped_candidate)
        updated = stripped_candidate
    return updated, remaining


def _build_semantic_repair_error(leaked: list[str], missing_cls: list[str]) -> str:
    """Formats deterministic semantic gaps into a targeted repair instruction."""
    parts: list[str] = []
    if leaked:
        parts.append(
            "Semantic hygiene violation — remove these `owl:deprecated true` columns/tables from DDL and graph properties: "
            + ", ".join(leaked)
        )
    if missing_cls:
        parts.append(
            "Missing OWL leaf classes — add complete `CREATE TABLE` definitions (with PKs, FKs, NOT NULL, CHECKs from ontology/SHACL) for: "
            + ", ".join(missing_cls)
        )
    return "\n".join(parts)


def translate_ontology(
    ttl_content: str,
    shacl_content: str = None,
    model_name: str = DEFAULT_GEMINI_MODEL,
    taxonomy_content: str = None,
    taxonomy_summary: str = None,
) -> str:
    """Translates OWL ontology to Spanner Graph DDL using Gemini, optionally guided by SHACL shapes and SKOS taxonomies.

    Automatically uses a Two-Stage DDL Synthesis pipeline (Stage 1: CREATE TABLEs, Stage 2: complete
    CREATE OR REPLACE PROPERTY GRAPH grounded on an exact FK checklist) for large ontologies (>45 classes),
    plus deterministic deprecated-term/missing-class and FK-to-EDGE-TABLES completeness checks with auto-repair.
    """
    client = _get_client()
    resolved_tax_summary = _resolve_taxonomy_summary(taxonomy_summary, taxonomy_content, shacl_content)
    class_count = _count_owl_classes(ttl_content)
    use_two_stage = class_count > LARGE_ONTOLOGY_CLASS_THRESHOLD
    dep_cls, dep_props = _extract_deprecated_terms(ttl_content)
    dep_terms = dep_cls + dep_props
    dep_warning = (
        "\n**STRICT `owl:deprecated` EXCLUSION:** Do NOT emit tables or columns for these deprecated terms: "
        + ", ".join(dep_terms)
        + ".\n"
        if dep_terms
        else ""
    )

    if use_two_stage:
        # Stage 1: Physical Relational Tables ONLY (full 65k token budget for tables, CHECKs, STORED cols & FKs)
        stage1_prompt = f"""You are executing **Stage 1 (Physical Relational DDL Only)** of a two-stage Cloud Spanner translation for a large enterprise ontology ({class_count} classes).

Translate the following OWL Ontology in Turtle syntax into **ALL Physical Relational `CREATE TABLE` statements ONLY** (including Section 0 Unified SKOS tables if taxonomies are provided, all `NOT NULL`, `STORED` generated columns, `CHECK` constraints, and `FOREIGN KEY` constraints).

**IMPORTANT:** Do **NOT** output `CREATE PROPERTY GRAPH` in this stage — it will be generated in Stage 2 with its own full token budget so nothing is truncated.
{dep_warning}
```turtle
{ttl_content}
```
"""
        if shacl_content:
            stage1_prompt += f"""
Additionally, apply ALL constraints from the following SHACL Shapes (datatypes, `NOT NULL`, `CHECK` regex/enums/ranges/date-orderings, cardinalities, and omitting `owl:deprecated true` properties):

```turtle
{shacl_content}
```
"""
        if resolved_tax_summary:
            stage1_prompt += f"""
Additionally, companion SKOS Taxonomies are provided below. Apply the **Unified SKOS 4-Table Pattern** (`ConceptSchemes`, `Concepts`, `ConceptBroaderEdges`, `ConceptRelatedEdges` in Section 0), and emit scheme-pinned `STORED` generated columns and composite `FOREIGN KEY` constraints (`STRING(64)`) for EVERY `rdfs:range skos:Concept` property (including 3-column `IsAssignable` composite FKs wherever `AssignableOnly = YES`):

{resolved_tax_summary}
"""
        stage1_prompt += """
Output a single ```sql code block containing ONLY all `CREATE TABLE` statements (no `CREATE PROPERTY GRAPH`).
"""
        s1_resp = _generate_with_retry(
            client=client,
            model=model_name,
            contents=stage1_prompt,
            config=types.GenerateContentConfig(
                system_instruction=load_system_instruction(),
                temperature=0.0,
            ),
            max_retries=2,
        )
        tables_ddl, _ = _split_tables_and_graph(clean_ddl_response(s1_resp.text))

        # Deterministic Stage-1 semantic gate: strip leaked deprecated cols locally first, then LLM-repair remaining gaps
        leaked_dep, missing_cls = _check_semantic_ddl_gaps(
            ttl_content, tables_ddl, shacl_content=shacl_content, taxonomy_content=taxonomy_content
        )
        if leaked_dep:
            tables_ddl, leaked_dep = _strip_deprecated_columns_from_ddl(tables_ddl, leaked_dep)
        if leaked_dep or missing_cls:
            repaired_s1 = self_correct_ddl(
                ttl_content=ttl_content,
                invalid_ddl=tables_ddl,
                error_message=_build_semantic_repair_error(leaked_dep, missing_cls),
                shacl_content=shacl_content,
                model_name=model_name,
                taxonomy_content=taxonomy_content,
                taxonomy_summary=resolved_tax_summary,
            )
            repaired_tables, _ = _split_tables_and_graph(repaired_s1)
            if repaired_tables:
                tables_ddl = repaired_tables

        # Stage 2: Dedicated full-budget Property Graph synthesis grounded on exact Stage-1 table & FK checklist
        graph_ddl = _generate_property_graph_stage(
            tables_ddl=tables_ddl,
            ttl_content=ttl_content,
            shacl_content=shacl_content,
            resolved_tax_summary=resolved_tax_summary,
            model_name=model_name,
        )
        combined_ddl = clean_ddl_response(f"{tables_ddl}\n\n{graph_ddl}")
    else:
        prompt = f"""Please translate the following OWL Ontology in Turtle syntax to Google Cloud Spanner DDL:
{dep_warning}
```turtle
{ttl_content}
```
"""
        if shacl_content:
            prompt += f"""
Additionally, apply constraints from the following SHACL Shapes (in Turtle syntax) to define physical column types (e.g. datatypes, nullability, cardinalities) and property graph elements:

```turtle
{shacl_content}
```
"""
        if resolved_tax_summary:
            prompt += f"""
Additionally, companion SKOS Taxonomies are provided below. Apply the **Unified SKOS 4-Table Pattern** (`ConceptSchemes`, `Concepts`, `ConceptBroaderEdges`, `ConceptRelatedEdges` in Section 0), emit scheme-pinned `STORED` generated columns and composite `FOREIGN KEY` constraints (`STRING(64)`) for every `rdfs:range skos:Concept` property (including 3-column `IsAssignable` composite FKs wherever `AssignableOnly = YES`), expose `Concepts` as `LABEL SkosConcept` (never exposing synthetic `*Scheme`/`*Assignable` helper columns in domain node `PROPERTIES`), and wire `IN_SCHEME`, `BROADER`, `NARROWER`, `RELATED`, and all domain taxonomy edges in `CREATE PROPERTY GRAPH`:

{resolved_tax_summary}
"""
        prompt += """
Ensure you follow the Spanner Graph DDL rules and output a single unified SQL code block.
"""
        response = _generate_with_retry(
            client=client,
            model=model_name,
            contents=prompt,
            config=types.GenerateContentConfig(
                system_instruction=load_system_instruction(),
                temperature=0.0,
            ),
        )
        combined_ddl = clean_ddl_response(response.text)
        leaked_dep, missing_cls = _check_semantic_ddl_gaps(
            ttl_content, combined_ddl, shacl_content=shacl_content, taxonomy_content=taxonomy_content
        )
        if leaked_dep or missing_cls:
            combined_ddl = self_correct_ddl(
                ttl_content=ttl_content,
                invalid_ddl=combined_ddl,
                error_message=_build_semantic_repair_error(leaked_dep, missing_cls),
                shacl_content=shacl_content,
                model_name=model_name,
                taxonomy_content=taxonomy_content,
                taxonomy_summary=resolved_tax_summary,
            )

    # Deterministic FK -> EDGE TABLES completeness check with 1 targeted graph-only completion pass if needed
    edge_issues, _ = validate_graph_edge_coverage(combined_ddl)
    if edge_issues:
        tables_part, graph_part = _split_tables_and_graph(combined_ddl)
        if tables_part:
            repaired_graph = _generate_property_graph_stage(
                tables_ddl=tables_part,
                ttl_content=ttl_content,
                shacl_content=shacl_content,
                resolved_tax_summary=resolved_tax_summary,
                model_name=model_name,
                missing_issues=edge_issues,
                prior_graph_ddl=graph_part,
            )
            combined_ddl = clean_ddl_response(f"{tables_part}\n\n{repaired_graph}")

    return combined_ddl


def self_correct_ddl(
    ttl_content: str,
    invalid_ddl: str,
    error_message: str,
    shacl_content: str = None,
    model_name: str = DEFAULT_GEMINI_MODEL,
    taxonomy_content: str = None,
    taxonomy_summary: str = None,
) -> str:
    """Uses Gemini to correct DDL that failed validation, optionally guided by SHACL shapes and SKOS taxonomies.

    For large DDLs where the error is isolated to CREATE PROPERTY GRAPH, patches only the Property Graph
    block so CREATE TABLE definitions are never dropped or truncated during repair.
    """
    client = _get_client()
    resolved_tax_summary = _resolve_taxonomy_summary(taxonomy_summary, taxonomy_content, shacl_content)

    tables_part, graph_part = _split_tables_and_graph(invalid_ddl)
    err_low = error_message.lower()
    is_graph_only_error = (
        bool(tables_part and graph_part)
        and len(invalid_ddl) > 45000
        and any(
            kw in err_low
            for kw in (
                "property graph",
                "edge table",
                "node table",
                "source key",
                "destination key",
                "label ",
                "default label options",
                "unmapped foreign key",
                "orphaned table",
            )
        )
        and "create table" not in err_low
    )

    if is_graph_only_error:
        prompt = f"""The `CREATE OR REPLACE PROPERTY GRAPH` statement in a large Cloud Spanner DDL failed validation with the following error:
{error_message}

All `CREATE TABLE` statements are ALREADY valid and MUST NOT be repeated or modified. Reference their exact table and column names below:
```sql
{tables_part}
```

Here is the invalid `CREATE OR REPLACE PROPERTY GRAPH` statement to fix:
```sql
{graph_part}
```

Fix the exact error without dropping any existing valid node tables, edge tables, or `DEFAULT LABEL OPTIONS`. Output **ONLY** the corrected `CREATE OR REPLACE PROPERTY GRAPH ...;` statement inside a single ```sql code block.
"""
        response = _generate_with_retry(
            client=client,
            model=model_name,
            contents=prompt,
            config=types.GenerateContentConfig(
                system_instruction=load_system_instruction(),
                temperature=0.0,
            ),
        )
        _, fixed_graph = _split_tables_and_graph(clean_ddl_response(response.text))
        if fixed_graph:
            return clean_ddl_response(f"{tables_part}\n\n{fixed_graph}")

    prompt = f"""The generated Cloud Spanner DDL failed validation with the following error:
{error_message}

Here is the original OWL Ontology:
```turtle
{ttl_content}
```
"""
    if shacl_content:
        prompt += f"""
Here are the SHACL Shapes:
```turtle
{shacl_content}
```
"""
    if resolved_tax_summary:
        prompt += f"""
Here is the companion SKOS Taxonomy Summary (Unified SKOS 4-Table Pattern):
{resolved_tax_summary}
"""
    prompt += f"""
Here is the invalid DDL that was generated:
```sql
{invalid_ddl}
```

Analyze the error, fix the root cause, and output the corrected DDL containing BOTH the table definitions and the CREATE PROPERTY GRAPH statement.
"""
    
    response = _generate_with_retry(
        client=client,
        model=model_name,
        contents=prompt,
        config=types.GenerateContentConfig(
            system_instruction=load_system_instruction(),
            temperature=0.0,
        )
    )
    
    return clean_ddl_response(response.text)

def _sanitize_label_synonyms(ddl: str) -> str:
    """Ensures all entries in `synonyms = [...]` inside DEFAULT LABEL OPTIONS are single-word strings
    without ontology namespace prefixes (e.g. strips 'te:nodeHasEndpoint' and multi-word phrases)."""
    def _clean_match(m: re.Match) -> str:
        prefix = m.group(1)
        inner = m.group(2)
        suffix = m.group(3)
        raw_items = re.findall(r'"([^"]*)"|\'([^\']*)\'', inner)
        cleaned: list[str] = []
        seen: set[str] = set()
        for dbl, sgl in raw_items:
            val = (dbl or sgl).strip()
            if not val or ":" in val:
                continue
            # Keep single-word tokens only (if multi-word, take individual meaningful words)
            words = [w.strip(".,;()[]") for w in val.split() if w.strip(".,;()[]")]
            if len(words) == 1:
                w_low = words[0].lower()
                if w_low not in seen:
                    seen.add(w_low)
                    cleaned.append(words[0])
        if not cleaned:
            return m.group(0)
        formatted = ", ".join(f'"{w}"' for w in cleaned)
        return f"{prefix}{formatted}{suffix}"

    return re.sub(
        r"(synonyms\s*=\s*(?:ARRAY\s*)?\[)([^\]]*)(\])",
        _clean_match,
        ddl,
        flags=re.IGNORECASE,
    )


def clean_ddl_response(text: str) -> str:
    """Extracts SQL code blocks from the Gemini response and sanitizes label synonyms."""
    match = re.search(r"```sql\s*(.*?)\s*```", text, re.DOTALL | re.IGNORECASE)
    if match:
        return _sanitize_label_synonyms(match.group(1).strip())
    match_any = re.search(r"```\s*(.*?)\s*```", text, re.DOTALL)
    if match_any:
        return _sanitize_label_synonyms(match_any.group(1).strip())
    return _sanitize_label_synonyms(text.strip())


def clean_html_response(text: str) -> str:
    """Extracts HTML code blocks if wrapped in markdown fences, otherwise returns text."""
    match = re.search(r"```(?:html)?\s*(<!DOCTYPE\s+html.*?)```", text, re.DOTALL | re.IGNORECASE)
    if match:
        return match.group(1).strip()
    match_html_tag = re.search(r"(<!DOCTYPE\s+html.*)", text, re.DOTALL | re.IGNORECASE)
    if match_html_tag:
        return match_html_tag.group(1).strip()
    return text.strip()


def load_validation_system_instruction() -> str:
    """Loads semantic validation system instructions dynamically from SKILL.md."""
    fallback = (
        "You are a Cloud Spanner Graph Semantic Auditor. Evaluate the generated Spanner DDL "
        "against the source OWL ontology and SHACL shapes, producing an executive one-pager validation report in HTML."
    )
    return load_skill_instructions("spanner-graph-semantic-validator", fallback)


def _inject_raw_artifacts_section(
    html_report: str,
    ttl_content: str,
    ddl_content: str,
    shacl_content: str = None,
    taxonomy_content: str = None,
) -> str:
    """Programmatically injects or ensures the collapsible Section 5 Raw Artifacts Inspector is present with exact code content."""
    shacl_block = html.escape(shacl_content) if shacl_content else "No companion SHACL shapes defined (Unconstrained OWL translation)."
    escaped_ttl = html.escape(ttl_content)
    escaped_ddl = html.escape(ddl_content)
    taxonomy_section = ""
    if taxonomy_content and taxonomy_content.strip():
        escaped_tax = html.escape(taxonomy_content)
        taxonomy_section = f"""
    <details class="code-details">
      <summary>📄 View Companion SKOS Taxonomies (.ttl)</summary>
      <div class="code-container">
        <pre><code>{escaped_tax}</code></pre>
      </div>
    </details>
"""
    
    section_5_html = f"""
    <!-- 5. Raw Artifacts & DDL Inspector (Programmatically Injected for 100% Fidelity) -->
    <h2>5. Raw Artifacts &amp; DDL Inspector</h2>
    <p style="color:var(--muted); font-size:13px; margin-top:-4px;">Click any section below to expand and view the complete source RDF ontology, companion SHACL shapes, SKOS taxonomies, or generated Google Cloud Spanner DDL.</p>

    <details class="code-details">
      <summary>📄 View Raw Source OWL Ontology (.ttl)</summary>
      <div class="code-container">
        <pre><code>{escaped_ttl}</code></pre>
      </div>
    </details>

    <details class="code-details">
      <summary>📄 View Companion SHACL Shapes (.ttl)</summary>
      <div class="code-container">
        <pre><code>{shacl_block}</code></pre>
      </div>
    </details>
{taxonomy_section}
    <details class="code-details">
      <summary>📄 View Generated Spanner Relational &amp; Graph DDL (.sql)</summary>
      <div class="code-container">
        <pre><code>{escaped_ddl}</code></pre>
      </div>
    </details>
"""
    # Replace existing section 5 or inject before closing tags
    if "<h2>5. Raw Artifacts" in html_report:
        prefix = html_report.split("<h2>5. Raw Artifacts")[0]
        return prefix.rstrip() + "\n" + section_5_html + "\n  </div>\n</body>\n</html>"
    elif "</div>\n</body>" in html_report:
        return html_report.replace("</div>\n</body>", section_5_html + "\n  </div>\n</body>")
    elif "</body>" in html_report:
        return html_report.replace("</body>", section_5_html + "\n</body>")
    else:
        return html_report + section_5_html


def _sanitize_mermaid_diagram(html_report: str) -> str:
    """Sanitizes the Mermaid diagram block in the HTML report to guarantee valid syntax."""
    match = re.search(r'(<div class=["\']mermaid["\']>)(.*?)(</div>)', html_report, re.DOTALL)
    if not match:
        return html_report
        
    prefix = match.group(1)
    mermaid_code = match.group(2)
    suffix = match.group(3)
    
    lines = mermaid_code.strip().splitlines()
    cleaned_lines = []
    
    is_flowchart = any("flowchart" in l.lower() or "graph" in l.lower() for l in lines)
    
    for line in lines:
        l = line
        if is_flowchart:
            # Fix classDiagram arrows mistakenly used in flowchart
            l = re.sub(r'<\s*\|\s*--\s*', '-->|rdfs:subClassOf| ', l)
            l = re.sub(r'<\s*\|\s*\.\.\s*', '-.->|Table-Per-Concrete| ', l)
            l = re.sub(r'--\s*\|\s*>', '--> ', l)
            l = re.sub(r'\.\.\s*\|\s*>', '-.-> ', l)
        cleaned_lines.append(l)
        
    cleaned_mermaid = "\n".join(cleaned_lines)
    return html_report[:match.start()] + prefix + "\n" + cleaned_mermaid + "\n    " + suffix + html_report[match.end():]


def _extract_default_label_options(ddl_content: str) -> dict[str, dict]:
    """Extracts DEFAULT LABEL OPTIONS (description, synonyms) keyed by table/alias name."""
    options_map: dict[str, dict] = {}
    pg_m = re.search(
        r"CREATE\s+(?:OR\s+REPLACE\s+)?PROPERTY\s+GRAPH\s+`?\w+`?\s+"
        r"NODE\s+TABLES\s*\((.*?)\)"
        r"(?:\s*EDGE\s+TABLES\s*\((.*?)\))?\s*(?:;|$)",
        ddl_content,
        re.IGNORECASE | re.DOTALL,
    )
    if not pg_m:
        return options_map

    from .triple_loader import _split_top_level_commas

    for block in (pg_m.group(1) or "", pg_m.group(2) or ""):
        for entry in _split_top_level_commas(block):
            cleaned_entry = re.sub(r"--[^\n]*", "", entry).strip()
            hdr = re.match(r"^`?(\w+)`?(?:\s+AS\s+`?(\w+)`?)?", cleaned_entry, re.IGNORECASE)
            if not hdr:
                continue
            key_name = hdr.group(2) or hdr.group(1)
            desc = ""
            syns: list[str] = []
            opt_m = re.search(r"DEFAULT\s+LABEL\s+OPTIONS\s*\((.*?)\)", cleaned_entry, re.IGNORECASE | re.DOTALL)
            if opt_m:
                opt_body = opt_m.group(1)
                d_m = re.search(r'description\s*=\s*"((?:[^"\\]|\\.)*)"', opt_body, re.IGNORECASE | re.DOTALL)
                if d_m:
                    desc = d_m.group(1).replace('\\"', '"')
                s_m = re.search(r"synonyms\s*=\s*(?:ARRAY\s*)?\[([^\]]*)\]", opt_body, re.IGNORECASE | re.DOTALL)
                if s_m:
                    syns = [
                        (a or b).strip()
                        for a, b in re.findall(r'"([^"]*)"|\'([^\']*)\'', s_m.group(1))
                        if (a or b).strip()
                    ]
            options_map[key_name] = {"description": desc, "synonyms": syns}
    return options_map


def _extract_node_label_properties(ddl_content: str) -> dict[str, dict[str, list[str]]]:
    """Extracts {table_name: {label_name: [prop, ...]}} from NODE TABLES in CREATE PROPERTY GRAPH."""
    result: dict[str, dict[str, list[str]]] = {}
    pg_m = re.search(
        r"CREATE\s+(?:OR\s+REPLACE\s+)?PROPERTY\s+GRAPH\s+`?\w+`?\s+"
        r"NODE\s+TABLES\s*\((.*?)\)"
        r"(?:\s*EDGE\s+TABLES\s*\((.*?)\))?\s*(?:;|$)",
        ddl_content,
        re.IGNORECASE | re.DOTALL,
    )
    if not pg_m:
        return result

    from .triple_loader import _split_top_level_commas

    for entry in _split_top_level_commas(pg_m.group(1) or ""):
        cleaned_entry = re.sub(r"--[^\n]*", "", entry).strip()
        hdr = re.match(r"^`?(\w+)`?", cleaned_entry, re.IGNORECASE)
        if not hdr:
            continue
        t_name = hdr.group(1)
        lbl_map: dict[str, list[str]] = {}
        for lm in re.finditer(
            r"(?<!DEFAULT\s)\bLABEL\s+`?(\w+)`?\s+(?:(NO\s+PROPERTIES)|PROPERTIES\s*\(([^)]*)\))",
            cleaned_entry,
            re.IGNORECASE | re.DOTALL,
        ):
            lbl = lm.group(1)
            if lbl.upper() == "OPTIONS":
                continue
            if lm.group(2):
                lbl_map[lbl] = []
            else:
                props = [
                    re.split(r"\s+AS\s+", p.strip(), flags=re.IGNORECASE)[-1].strip(" `")
                    for p in (lm.group(3) or "").split(",")
                    if p.strip()
                ]
                lbl_map[lbl] = props
        result[t_name] = lbl_map
    return result


def _inject_interactive_graph(html_report: str, ddl_content: str) -> str:
    """Replaces the static Mermaid diagram with a deterministic, interactive vis-network graph."""
    import json
    from .triple_loader import parse_spanner_ddl

    try:
        parsed = parse_spanner_ddl(ddl_content)
        opts_map = _extract_default_label_options(ddl_content)
        lbl_props_map = _extract_node_label_properties(ddl_content)
    except Exception:
        return html_report

    node_names = list(parsed.node_table_labels.keys()) or list(parsed.tables.keys())
    if not node_names:
        return html_report

    nodes_data = []
    node_set = set(node_names)
    primary_label_to_table: dict[str, str] = {}
    label_usage: dict[str, list[str]] = {}

    for t_name in node_names:
        t_def = parsed.tables.get(t_name)
        labels = parsed.node_table_labels.get(t_name, [t_name])
        if labels:
            primary_label_to_table[labels[0]] = t_name
        for lbl in labels:
            label_usage.setdefault(lbl, []).append(t_name)
        meta_opts = opts_map.get(t_name, {"description": "", "synonyms": []})
        pks = t_def.primary_keys if t_def else []
        cols = list(t_def.columns.keys()) if t_def else []
        fks = [
            {"cols": fk.columns, "ref_table": fk.ref_table, "ref_cols": fk.ref_columns}
            for fk in (t_def.foreign_keys if t_def else [])
        ]
        is_skos_node = t_name in ("ConceptSchemes", "Concepts")
        is_poly = len(labels) > 1
        label_str = f"{t_name}\n" + " ".join(f":{lbl}" for lbl in labels[:3])
        if len(labels) > 3:
            label_str += f" +{len(labels) - 3}"
        nodes_data.append({
            "id": t_name,
            "label": label_str,
            "group": "taxonomy" if is_skos_node else ("polymorphic" if is_poly else "concrete"),
            "meta": {
                "table": t_name,
                "pks": pks,
                "fks": fks,
                "columns": cols,
                "labels": labels,
                "labelProps": lbl_props_map.get(t_name, {}),
                "description": meta_opts["description"],
                "synonyms": meta_opts["synonyms"],
            },
        })

    skos_tables_set = {"ConceptSchemes", "Concepts", "ConceptBroaderEdges", "ConceptRelatedEdges"}
    has_skos_taxonomy = any(n["group"] == "taxonomy" for n in nodes_data)

    edges_data = []
    for idx, e in enumerate(parsed.edge_defs):
        if e.source_ref_table not in node_set or e.dest_ref_table not in node_set:
            continue
        meta_opts = opts_map.get(e.alias, opts_map.get(e.physical_table, {"description": "", "synonyms": []}))
        is_embedded = e.physical_table == e.source_ref_table or e.physical_table == e.dest_ref_table
        is_skos_edge = (
            e.physical_table in skos_tables_set
            or e.source_ref_table in ("ConceptSchemes", "Concepts")
            or e.dest_ref_table in ("ConceptSchemes", "Concepts")
        )
        edge_lbl = e.labels[0] if e.labels else e.alias
        if is_skos_edge:
            edge_kind = "taxonomy"
            edge_color = "#0d9488"
            edge_desc_kind = "SKOS Taxonomy Edge"
        elif is_embedded:
            edge_kind = "embedded"
            edge_color = "#64748b"
            edge_desc_kind = "Embedded 1:N FK"
        else:
            edge_kind = "bridge"
            edge_color = "#2563eb"
            edge_desc_kind = "Bridge / Association Table"
        edges_data.append({
            "id": f"e_{idx}",
            "from": e.source_ref_table,
            "to": e.dest_ref_table,
            "label": edge_lbl,
            "arrows": "to",
            "dashes": is_embedded,
            "edgeKind": edge_kind,
            "color": {"color": edge_color, "highlight": "#be123c"},
            "meta": {
                "edge_table": e.physical_table,
                "alias": e.alias,
                "source": f"{e.source_ref_table} ({', '.join(e.source_keys)})",
                "target": f"{e.dest_ref_table} ({', '.join(e.dest_keys)})",
                "labels": e.labels,
                "kind": edge_desc_kind,
                "description": meta_opts["description"],
                "synonyms": meta_opts["synonyms"],
            },
        })

    # Add OWL property inheritance edges (subClassOf) for shared parent labels
    inh_idx = 0
    for lbl, tables_using in label_usage.items():
        if len(tables_using) < 2:
            continue
        parent_table = primary_label_to_table.get(lbl)
        if parent_table:
            parent_id = parent_table
            inherited_props = lbl_props_map.get(parent_table, {}).get(lbl, [])
        else:
            parent_id = f"__abs_{lbl}"
            sample_props = lbl_props_map.get(tables_using[0], {}).get(lbl, [])
            inherited_props = sample_props
            nodes_data.append({
                "id": parent_id,
                "label": f"{lbl}\n«Abstract Superclass»",
                "group": "abstract",
                "shapeProperties": {"borderDashes": [5, 5]},
                "meta": {
                    "table": f"{lbl} (Abstract)",
                    "pks": [],
                    "columns": sample_props,
                    "labels": [lbl],
                    "labelProps": {lbl: sample_props},
                    "description": f"Abstract OWL superclass label :{lbl} flattened into {len(tables_using)} concrete tables.",
                    "synonyms": [],
                },
            })
        for child_table in tables_using:
            if child_table == parent_id:
                continue
            shared_props = lbl_props_map.get(child_table, {}).get(lbl, inherited_props)
            edges_data.append({
                "id": f"inh_{inh_idx}",
                "from": child_table,
                "to": parent_id,
                "label": "subClassOf",
                "arrows": "to",
                "dashes": [4, 4],
                "edgeKind": "inheritance",
                "color": {"color": "#7c3aed", "highlight": "#be123c"},
                "meta": {
                    "edge_table": "OWL Inheritance",
                    "alias": "rdfs:subClassOf",
                    "source": child_table,
                    "target": f"{lbl} ({', '.join(shared_props) or 'NO PROPERTIES'})",
                    "labels": ["subClassOf", lbl],
                    "kind": "Property Inheritance (Flattened)",
                    "description": f"{child_table} inherits :{lbl} properties ({', '.join(shared_props) or 'NO PROPERTIES'}).",
                    "synonyms": [],
                },
            })
            inh_idx += 1

    nodes_json = json.dumps(nodes_data, ensure_ascii=False).replace("</", "<\\/")
    edges_json = json.dumps(edges_data, ensure_ascii=False).replace("</", "<\\/")

    taxonomy_pill_html = ""
    if has_skos_taxonomy:
        taxonomy_pill_html = """
        <button type="button" class="sg-filter-btn" data-kind="edge" data-value="taxonomy" style="display:inline-flex; align-items:center; gap:6px; padding:4px 10px; border:1px solid #99f6e4; border-radius:999px; background:#f0fdfa; color:#0f172a; font-size:12px; font-weight:600; cursor:pointer;">
          <span style="display:inline-block; width:11px; height:11px; background:#ccfbf1; border:2px solid #0d9488; border-radius:2px;"></span>SKOS Taxonomy
        </button>"""

    interactive_html = f"""
    <div id="spanner-graph-wrapper" style="border:1px solid var(--border); border-radius:10px; background:#ffffff; margin:16px 0; overflow:hidden; box-shadow:0 2px 6px rgba(0,0,0,0.04);">
      <div style="display:flex; flex-wrap:wrap; gap:8px; align-items:center; justify-content:space-between; padding:10px 14px; background:var(--code-bg); border-bottom:1px solid var(--border);">
        <div style="display:flex; gap:8px; align-items:center; flex-wrap:wrap;">
          <input id="sg-search" type="text" placeholder="Search node, label, or synonym..." style="padding:6px 10px; border:1px solid #cbd5e1; border-radius:6px; font-size:12px; width:230px; outline:none;" />
          <button id="sg-fit" type="button" style="padding:6px 10px; border:1px solid #cbd5e1; border-radius:6px; background:#fff; font-size:12px; font-weight:600; cursor:pointer;">Fit View</button>
          <button id="sg-physics" type="button" style="padding:6px 10px; border:1px solid #cbd5e1; border-radius:6px; background:#fff; font-size:12px; font-weight:600; cursor:pointer;">Freeze Layout</button>
          <button id="sg-layout" type="button" style="padding:6px 10px; border:1px solid #cbd5e1; border-radius:6px; background:#fff; font-size:12px; font-weight:600; cursor:pointer;">Hierarchical View</button>
        </div>
        <div style="font-size:11.5px; color:var(--muted);">
          Drag nodes to rearrange &bull; Scroll to zoom &bull; Click node/edge to inspect
        </div>
      </div>
      <div id="spanner-interactive-graph" style="width:100%; height:620px; background:#fafbfc;"></div>
      <div id="sg-legend" style="display:flex; flex-wrap:wrap; gap:10px; justify-content:center; align-items:center; padding:8px 14px; background:#ffffff; border-top:1px solid var(--border); font-size:12px;">
        <button type="button" class="sg-filter-btn" data-kind="node" data-value="concrete" style="display:inline-flex; align-items:center; gap:6px; padding:4px 10px; border:1px solid #bae6fd; border-radius:999px; background:#f0f9ff; color:#0f172a; font-size:12px; font-weight:600; cursor:pointer;">
          <span style="display:inline-block; width:11px; height:11px; background:#e0f2fe; border:2px solid #0284c7; border-radius:2px;"></span>Concrete Node Table
        </button>
        <button type="button" class="sg-filter-btn" data-kind="node" data-value="polymorphic" style="display:inline-flex; align-items:center; gap:6px; padding:4px 10px; border:1px solid #fbcfe8; border-radius:999px; background:#fdf2f8; color:#0f172a; font-size:12px; font-weight:600; cursor:pointer;">
          <span style="display:inline-block; width:11px; height:11px; background:#fdf2f8; border:2px solid #9d174d; border-radius:2px;"></span>Polymorphic Multi-Label Node Table
        </button>
        <button type="button" class="sg-filter-btn" data-kind="edge" data-value="embedded" style="display:inline-flex; align-items:center; gap:6px; padding:4px 10px; border:1px solid #cbd5e1; border-radius:999px; background:#f8fafc; color:#0f172a; font-size:12px; font-weight:600; cursor:pointer;">
          <span style="display:inline-block; width:16px; border-top:2px dashed #64748b;"></span>Embedded 1:N FK Edge
        </button>
        <button type="button" class="sg-filter-btn" data-kind="edge" data-value="bridge" style="display:inline-flex; align-items:center; gap:6px; padding:4px 10px; border:1px solid #bfdbfe; border-radius:999px; background:#eff6ff; color:#0f172a; font-size:12px; font-weight:600; cursor:pointer;">
          <span style="display:inline-block; width:16px; border-top:2px solid #2563eb;"></span>Bridge / Association Edge
        </button>
        <button type="button" class="sg-filter-btn" data-kind="edge" data-value="inheritance" style="display:inline-flex; align-items:center; gap:6px; padding:4px 10px; border:1px solid #ddd6fe; border-radius:999px; background:#f5f3ff; color:#0f172a; font-size:12px; font-weight:600; cursor:pointer;">
          <span style="display:inline-block; width:16px; border-top:2px dashed #7c3aed;"></span>Inheritance (subClassOf)
        </button>{taxonomy_pill_html}
      </div>
      <div id="sg-inspector" style="padding:12px 16px; background:#f8fafc; border-top:1px solid var(--border); font-size:12.5px; color:var(--text);">
        <strong>Graph Inspector:</strong> Click any node table or relationship edge above to view its primary keys, columns, GQL labels, <code>description</code>, and <code>synonyms</code>. Click legend pills to toggle visibility.
      </div>
    </div>
    <script src="https://cdn.jsdelivr.net/npm/vis-network@9.1.9/standalone/umd/vis-network.min.js"></script>
    <script>
      (function() {{
        const rawNodes = {nodes_json};
        const rawEdges = {edges_json};
        const container = document.getElementById("spanner-interactive-graph");
        const inspector = document.getElementById("sg-inspector");
        if (typeof vis === "undefined") {{
          container.innerHTML = "<div style='padding:24px;color:#b45309;'>Interactive graph library (vis-network) could not be loaded offline.</div>";
          return;
        }}
        const nodes = new vis.DataSet(rawNodes);
        const edges = new vis.DataSet(rawEdges);
        let physicsEnabled = true;
        let hierarchical = false;

        const baseOptions = {{
          nodes: {{
            shape: "box",
            margin: 10,
            borderWidth: 2,
            font: {{ face: "ui-monospace, SFMono-Regular, Menlo, monospace", size: 12, color: "#0f172a" }},
            shadow: {{ enabled: true, size: 4, x: 1, y: 2, color: "rgba(15,23,42,0.08)" }}
          }},
          groups: {{
            concrete: {{ color: {{ background: "#e0f2fe", border: "#0284c7", highlight: {{ background: "#bae6fd", border: "#0369a1" }} }} }},
            polymorphic: {{ color: {{ background: "#fdf2f8", border: "#9d174d", highlight: {{ background: "#fce7f3", border: "#831843" }} }} }},
            abstract: {{ color: {{ background: "#f5f3ff", border: "#7c3aed", highlight: {{ background: "#ede9fe", border: "#6d28d9" }} }} }},
            taxonomy: {{ color: {{ background: "#ccfbf1", border: "#0d9488", highlight: {{ background: "#99f6e4", border: "#0f766e" }} }} }}
          }},
          edges: {{
            font: {{ size: 10, align: "middle", background: "rgba(255,255,255,0.85)", strokeWidth: 0 }},
            smooth: {{ type: "dynamic" }},
            width: 1.6
          }},
          interaction: {{
            dragNodes: true,
            dragView: true,
            zoomView: true,
            hover: true,
            navigationButtons: false
          }},
          physics: {{
            enabled: true,
            solver: "forceAtlas2Based",
            forceAtlas2Based: {{ gravitationalConstant: -65, centralGravity: 0.008, springLength: 170, springConstant: 0.06, damping: 0.5 }},
            stabilization: {{ iterations: 180 }}
          }}
        }};

        const network = new vis.Network(container, {{ nodes, edges }}, baseOptions);
        network.once("stabilizationIterationsDone", function() {{
          network.fit({{ animation: {{ duration: 300 }} }});
        }});

        function esc(s) {{
          return String(s || "").replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
        }}

        network.on("click", function(params) {{
          if (params.nodes.length > 0) {{
            const n = nodes.get(params.nodes[0]);
            const m = n.meta;
            const syns = (m.synonyms || []).map(s => "<code>" + esc(s) + "</code>").join(" ") || "<em>none</em>";
            const lbls = (m.labels || []).map(l => "<span class='label-pill'>:" + esc(l) + "</span>").join(" ");
            const lp = m.labelProps || {{}};
            const lpEntries = Object.keys(lp);
            let inheritHtml = "";
            if (lpEntries.length > 1) {{
              inheritHtml = "<div style='margin-top:6px;'><strong>Label &amp; Property Inheritance:</strong> " +
                lpEntries.map((k, idx) =>
                  "<div style='margin-left:10px;margin-top:2px;'>" +
                  "<span class='label-pill'>:" + esc(k) + "</span> " +
                  (idx > 0 ? "<em>(Inherited Superclass)</em> " : "<em>(Primary)</em> ") +
                  "&rarr; <code>" + esc((lp[k] || []).join(", ") || "NO PROPERTIES") + "</code></div>"
                ).join("") + "</div>";
            }}
            const fkColSet = new Set();
            (m.fks || []).forEach(fk => (fk.cols || []).forEach(c => fkColSet.add(c)));
            const colsHtml = (m.columns || []).map(c =>
              fkColSet.has(c)
                ? "<code style='background:#fef3c7;color:#b45309;border:1px solid #fde68a;' title='Foreign Key'>" + esc(c) + "</code>"
                : "<code>" + esc(c) + "</code>"
            ).join(", ");
            const fksHtml = (m.fks || []).length > 0
              ? "<div style='margin-top:4px;'><strong>Foreign Keys (" + m.fks.length + "):</strong> " +
                m.fks.map(fk =>
                  "<code style='background:#fef3c7;color:#b45309;border:1px solid #fde68a;'>" + esc((fk.cols || []).join(", ")) + "</code> &rarr; <code>" + esc(fk.ref_table) + "(" + esc((fk.ref_cols || []).join(", ")) + ")</code>"
                ).join(" &nbsp;|&nbsp; ") + "</div>"
              : "";
            inspector.innerHTML =
              "<div><strong>Node Table:</strong> <code>" + esc(m.table) + "</code> &nbsp;|&nbsp; <strong>PK:</strong> <code>" + esc((m.pks || []).join(", ") || "N/A") + "</code> &nbsp;|&nbsp; <strong>Labels:</strong> " + lbls + "</div>" +
              (m.description ? "<div style='margin-top:4px;'><strong>Description:</strong> " + esc(m.description) + "</div>" : "") +
              "<div style='margin-top:4px;'><strong>Synonyms:</strong> " + syns + "</div>" +
              "<div style='margin-top:4px;'><strong>Columns (" + (m.columns || []).length + "):</strong> " + colsHtml + "</div>" +
              fksHtml +
              inheritHtml;
          }} else if (params.edges.length > 0) {{
            const e = edges.get(params.edges[0]);
            const m = e.meta;
            const syns = (m.synonyms || []).map(s => "<code>" + esc(s) + "</code>").join(" ") || "<em>none</em>";
            const lbls = (m.labels || []).map(l => "<span class='label-pill'>:" + esc(l) + "</span>").join(" ");
            inspector.innerHTML =
              "<div><strong>Edge:</strong> " + lbls + " &nbsp;|&nbsp; <strong>Physical Table:</strong> <code>" + esc(m.edge_table) + "</code> (" + esc(m.kind) + ")</div>" +
              "<div style='margin-top:4px;'><strong>Traversal:</strong> <code>" + esc(m.source) + "</code> &rarr; <code>" + esc(m.target) + "</code></div>" +
              (m.description ? "<div style='margin-top:4px;'><strong>Description:</strong> " + esc(m.description) + "</div>" : "") +
              "<div style='margin-top:4px;'><strong>Synonyms:</strong> " + syns + "</div>";
          }}
        }});

        document.getElementById("sg-fit").addEventListener("click", function() {{
          network.fit({{ animation: {{ duration: 300 }} }});
        }});

        const physBtn = document.getElementById("sg-physics");
        physBtn.addEventListener("click", function() {{
          physicsEnabled = !physicsEnabled;
          network.setOptions({{ physics: {{ enabled: physicsEnabled }} }});
          physBtn.textContent = physicsEnabled ? "Freeze Layout" : "Unfreeze Physics";
        }});

        const layoutBtn = document.getElementById("sg-layout");
        layoutBtn.addEventListener("click", function() {{
          hierarchical = !hierarchical;
          if (hierarchical) {{
            network.setOptions({{
              layout: {{ hierarchical: {{ enabled: true, direction: "UD", sortMethod: "directed", nodeSpacing: 190, levelSeparation: 160 }} }},
              physics: {{ enabled: false }}
            }});
            physicsEnabled = false;
            physBtn.textContent = "Unfreeze Physics";
            layoutBtn.textContent = "Force Layout";
          }} else {{
            network.setOptions({{
              layout: {{ hierarchical: {{ enabled: false }} }},
              physics: {{ enabled: true }}
            }});
            physicsEnabled = true;
            physBtn.textContent = "Freeze Layout";
            layoutBtn.textContent = "Hierarchical View";
          }}
          network.fit({{ animation: {{ duration: 300 }} }});
        }});

        document.getElementById("sg-search").addEventListener("input", function(ev) {{
          const q = ev.target.value.trim().toLowerCase();
          if (!q) {{
            nodes.update(rawNodes.map(n => ({{ id: n.id, opacity: 1 }})));
            return;
          }}
          const matches = [];
          const updates = rawNodes.map(n => {{
            const hay = [n.id, ...(n.meta.labels || []), ...(n.meta.synonyms || [])].join(" ").toLowerCase();
            const hit = hay.includes(q);
            if (hit) matches.push(n.id);
            return {{ id: n.id, opacity: hit ? 1 : 0.2 }};
          }});
          nodes.update(updates);
          if (matches.length === 1) {{
            network.focus(matches[0], {{ scale: 1.1, animation: {{ duration: 250 }} }});
          }}
        }});

        const activeFilters = {{ concrete: true, polymorphic: true, embedded: true, bridge: true, inheritance: true, taxonomy: true }};
        document.querySelectorAll(".sg-filter-btn").forEach(function(btn) {{
          btn.addEventListener("click", function() {{
            const kind = btn.getAttribute("data-kind");
            const val = btn.getAttribute("data-value");
            activeFilters[val] = !activeFilters[val];
            btn.style.opacity = activeFilters[val] ? "1" : "0.4";
            btn.style.textDecoration = activeFilters[val] ? "none" : "line-through";
            const nodeVisible = function(n) {{
              if (n.group === "abstract") return activeFilters.inheritance;
              if (n.group === "taxonomy") return activeFilters.taxonomy;
              return activeFilters[n.group];
            }};
            if (kind === "node") {{
              nodes.update(rawNodes.map(n => ({{ id: n.id, hidden: !nodeVisible(n) }})));
            }} else {{
              edges.update(rawEdges.map(e => ({{ id: e.id, hidden: !activeFilters[e.edgeKind] }})));
              if (val === "inheritance") {{
                nodes.update(rawNodes.filter(n => n.group === "abstract").map(n => ({{ id: n.id, hidden: !activeFilters.inheritance }})));
              }}
              if (val === "taxonomy") {{
                nodes.update(rawNodes.filter(n => n.group === "taxonomy").map(n => ({{ id: n.id, hidden: !activeFilters.taxonomy }})));
              }}
            }}
            const visNodes = rawNodes.filter(nodeVisible).length;
            const visEdges = rawEdges.filter(e => activeFilters[e.edgeKind]).length;
            inspector.innerHTML =
              "<strong>Filter Applied:</strong> Showing <code>" + visNodes + "/" + rawNodes.length + "</code> nodes and <code>" + visEdges + "/" + rawEdges.length + "</code> edges.";
          }});
        }});
      }})();
    </script>
    """

    mermaid_m = re.search(
        r'(<div\s+class=["\']mermaid["\']>.*?</div>)\s*(?:<div[^>]*margin-top\s*:\s*-6px[^>]*>(?:\s*<div\b[^>]*>.*?</div>)+\s*</div>)?',
        html_report,
        re.DOTALL | re.IGNORECASE,
    )
    if mermaid_m:
        static_backup = (
            '<details class="code-details" style="margin:12px 0 20px; border:1px solid var(--border); border-radius:8px; background:var(--code-bg); overflow:hidden;">'
            '<summary style="padding:10px 14px; cursor:pointer; font-size:12.5px; font-weight:600; color:var(--text);">View Static Mermaid Diagram Source</summary>'
            f'<div class="code-container" style="padding:14px; background:#0f172a; color:#f8fafc; overflow-x:auto;"><pre style="margin:0; font-size:12px;"><code>{html.escape(mermaid_m.group(1))}</code></pre></div>'
            '</details>'
        )
        return html_report[:mermaid_m.start()] + interactive_html + static_backup + html_report[mermaid_m.end():]
    return html_report


def run_deterministic_semantic_audit(
    ttl_content: str,
    ddl_content: str,
    shacl_content: str | None = None,
    taxonomy_content: str | None = None,
) -> dict[str, Any]:
    """Computes deterministic OWL/SHACL/SKOS -> Spanner DDL & Property Graph coverage and invariant checks."""
    import rdflib
    from rdflib.namespace import RDF, RDFS, OWL, SH
    from .triple_loader import parse_spanner_ddl

    def _lname(node: Any) -> str:
        s = str(node)
        return s.rsplit("#", 1)[-1] if "#" in s else s.rstrip("/").rsplit("/", 1)[-1]

    def _norm(s: str) -> str:
        return re.sub(r"[^a-z0-9]", "", s.lower())

    parsed = parse_spanner_ddl(ddl_content)
    ddl_tables_norm = {_norm(t): t for t in parsed.tables}
    ddl_cols_norm = {_norm(c) for t in parsed.tables.values() for c in t.columns}
    stored_bool_cols_norm = {
        _norm(c)
        for t in parsed.tables.values()
        for c, cd in t.columns.items()
        if cd.is_generated and cd.sql_type == "BOOL"
    }
    graph_labels_norm = {_norm(m.group(1)) for m in re.finditer(r"LABEL\s+`?([A-Za-z0-9_]+)`?", ddl_content)}

    g = rdflib.Graph()
    g.parse(data=ttl_content, format="turtle")

    active_classes: set[str] = set()
    deprecated_classes: set[str] = set()
    equiv_classes: set[str] = set()
    superclasses: set[str] = set()
    skos_concept_subclasses: set[str] = set()
    for c in g.subjects(RDF.type, OWL.Class):
        if isinstance(c, rdflib.URIRef):
            name = _lname(c)
            if (c, OWL.deprecated, rdflib.Literal(True)) in g:
                deprecated_classes.add(name)
            else:
                active_classes.add(name)
                if (c, OWL.equivalentClass, None) in g:
                    equiv_classes.add(name)
    for s, o in g.subject_objects(RDFS.subClassOf):
        if isinstance(o, rdflib.URIRef):
            oname = _lname(o)
            superclasses.add(oname)
            if isinstance(s, rdflib.URIRef) and oname == "Concept":
                skos_concept_subclasses.add(_lname(s))
    leaf_classes = sorted(active_classes - superclasses)

    dt_props = sorted({
        _lname(p) for p in g.subjects(RDF.type, OWL.DatatypeProperty)
        if isinstance(p, rdflib.URIRef) and (p, OWL.deprecated, rdflib.Literal(True)) not in g
    })
    deprecated_dt_props = sorted({
        _lname(p) for p in g.subjects(RDF.type, OWL.DatatypeProperty)
        if isinstance(p, rdflib.URIRef) and (p, OWL.deprecated, rdflib.Literal(True)) in g
    })
    obj_props = sorted({
        _lname(p) for p in g.subjects(RDF.type, OWL.ObjectProperty)
        if isinstance(p, rdflib.URIRef) and (p, OWL.deprecated, rdflib.Literal(True)) not in g
    })

    def _is_leaf_mapped(cls_name: str) -> bool:
        nc = _norm(cls_name)
        if (
            nc in ddl_tables_norm
            or _norm(cls_name + "s") in ddl_tables_norm
            or _norm(cls_name + "es") in ddl_tables_norm
            or nc in graph_labels_norm
        ):
            return True
        if cls_name in skos_concept_subclasses and "concepts" in ddl_tables_norm:
            return True
        if cls_name in equiv_classes:
            # Computed owl:equivalentClass threshold classes map to STORED BOOL columns (e.g. IsHighValueAccount, IsHighValue)
            for sc in stored_bool_cols_norm:
                sc_bare = sc[2:] if sc.startswith("is") else sc
                if nc in sc or sc.endswith(nc) or (len(sc_bare) >= 4 and sc_bare in nc):
                    return True
            return False
        return False

    matched_leaf = [c for c in leaf_classes if _is_leaf_mapped(c)]
    missing_leaf = [c for c in leaf_classes if c not in matched_leaf]

    def _is_dt_mapped(prop_name: str) -> bool:
        np = _norm(prop_name)
        if np in ddl_cols_norm or _norm(prop_name + "s") in ddl_cols_norm or _norm(prop_name + "es") in ddl_cols_norm:
            return True
        # Embedded sh:node / blank-node flattening (e.g. billingAddress -> BillingAddress_StreetLine)
        return any(cn.startswith(np) and len(cn) > len(np) for cn in ddl_cols_norm)

    matched_dt = [p for p in dt_props if _is_dt_mapped(p)]
    missing_dt = [p for p in dt_props if p not in matched_dt]

    leaked_deprecated = [
        x for x in sorted(deprecated_classes)
        if _norm(x) in ddl_tables_norm or _norm(x + "s") in ddl_tables_norm
    ] + [p for p in deprecated_dt_props if _norm(p) in ddl_cols_norm]

    edge_cov_issues, edge_cov_stats = validate_graph_edge_coverage(ddl_content)

    # Engine invariants: interleaved PK prefix alignment + duplicate table/label collision
    engine_issues: list[str] = []
    for tname, tdef in parsed.tables.items():
        if tdef.interleaved_parent and tdef.interleaved_parent in parsed.tables:
            ppks = parsed.tables[tdef.interleaved_parent].primary_keys
            if tdef.primary_keys[: len(ppks)] != ppks:
                engine_issues.append(
                    f"INTERLEAVE PK mismatch on `{tname}`: PK {tdef.primary_keys} does not start with parent `{tdef.interleaved_parent}` PK {ppks}"
                )

    # Optional SHACL check
    shacl_enabled = bool(shacl_content and shacl_content.strip())
    shacl_stats: dict[str, Any] = {"enabled": shacl_enabled, "min_count": 0, "min_count_ok": 0, "patterns": 0, "patterns_ok": 0, "sparql": 0, "missing": []}
    if shacl_enabled:
        sg = rdflib.Graph()
        sg.parse(data=shacl_content, format="turtle")
        all_checks_text = "\n".join(chk for t in parsed.tables.values() for chk in t.check_expressions)
        not_null_cols = {_norm(c) for t in parsed.tables.values() for c, cd in t.columns.items() if cd.not_null}
        for shape in sg.subjects(RDF.type, SH.NodeShape):
            for _sp in sg.objects(shape, SH.sparql):
                shacl_stats["sparql"] += 1
            for ps in sg.objects(shape, SH.property):
                path = sg.value(ps, SH.path)
                if not path:
                    continue
                pname = _lname(path)
                pnorm = _norm(pname)
                mc = sg.value(ps, SH.minCount)
                if mc is not None and int(mc) >= 1 and pnorm in ddl_cols_norm:
                    shacl_stats["min_count"] += 1
                    if pnorm in not_null_cols:
                        shacl_stats["min_count_ok"] += 1
                    else:
                        shacl_stats["missing"].append(f"sh:minCount>=1 on `{pname}` (nullable in DDL)")
                pat = sg.value(ps, SH.pattern)
                if pat is not None and pnorm in ddl_cols_norm:
                    shacl_stats["patterns"] += 1
                    if "REGEXP_CONTAINS" in all_checks_text.upper() or pname in all_checks_text:
                        shacl_stats["patterns_ok"] += 1
                    else:
                        shacl_stats["missing"].append(f"sh:pattern on `{pname}` missing CHECK")

    # Optional SKOS Taxonomy check
    tax_enabled = bool(taxonomy_content and taxonomy_content.strip())
    tax_issues: list[str] = []
    if tax_enabled:
        from .taxonomy_loader import parse_skos_taxonomies_from_text, validate_taxonomy_ddl_invariants
        tax_bundle = parse_skos_taxonomies_from_text(taxonomy_content, shacl_content=shacl_content)
        tax_issues = validate_taxonomy_ddl_invariants(ddl_content, tax_bundle)

    checks = [
        {
            "name": "OWL Leaf Classes → DDL & Graph",
            "scope": "Always On",
            "score": f"{len(matched_leaf)} / {len(leaf_classes)} ({(100.0 * len(matched_leaf) / len(leaf_classes)) if leaf_classes else 100.0:.1f}%)",
            "status": "PASS" if not missing_leaf else "WARN",
            "details": missing_leaf,
        },
        {
            "name": "OWL DatatypeProperties → Columns",
            "scope": "Always On",
            "score": f"{len(matched_dt)} / {len(dt_props)} ({(100.0 * len(matched_dt) / len(dt_props)) if dt_props else 100.0:.1f}%)",
            "status": "PASS" if not missing_dt else "WARN",
            "details": missing_dt,
        },
        {
            "name": "Deprecated Hygiene (owl:deprecated)",
            "scope": "Always On",
            "score": f"{len(deprecated_classes) + len(deprecated_dt_props)} excluded, {len(leaked_deprecated)} leaked",
            "status": "PASS" if not leaked_deprecated else "FAIL",
            "details": leaked_deprecated,
        },
        {
            "name": "Property Graph FK → Edge Coverage",
            "scope": "Always On",
            "score": f"{edge_cov_stats['fks'] - len(edge_cov_issues)} / {edge_cov_stats['fks']} FKs ({edge_cov_stats['edge_defs']} edges across {edge_cov_stats['node_tables']} node tables)",
            "status": "PASS" if not edge_cov_issues else "FAIL",
            "details": edge_cov_issues,
        },
        {
            "name": "Spanner Graph Engine Invariants",
            "scope": "Always On",
            "score": f"{len(engine_issues)} issue(s)",
            "status": "PASS" if not engine_issues else "FAIL",
            "details": engine_issues,
        },
        {
            "name": "SHACL → DDL Constraint Audit",
            "scope": "Optional (--shacl)",
            "score": (
                f"minCount {shacl_stats['min_count_ok']}/{shacl_stats['min_count']}, "
                f"pattern {shacl_stats['patterns_ok']}/{shacl_stats['patterns']}, "
                f"sparql {shacl_stats['sparql']} (for generate-data)"
                if shacl_enabled
                else "N/A — No SHACL provided"
            ),
            "status": ("PASS" if not shacl_stats["missing"] else "WARN") if shacl_enabled else "N/A",
            "details": shacl_stats["missing"],
        },
        {
            "name": "SKOS Taxonomy Invariants",
            "scope": "Optional (--taxonomy)",
            "score": (
                "4/4 SKOS tables & composite FKs verified" if (tax_enabled and not tax_issues)
                else (f"{len(tax_issues)} issue(s)" if tax_enabled else "N/A — No SKOS Taxonomy provided")
            ),
            "status": ("PASS" if not tax_issues else "FAIL") if tax_enabled else "N/A",
            "details": tax_issues,
        },
    ]

    return {
        "checks": checks,
        "leaf_classes_total": len(leaf_classes),
        "leaf_classes_matched": len(matched_leaf),
        "missing_leaf_classes": missing_leaf,
        "dt_props_total": len(dt_props),
        "dt_props_matched": len(matched_dt),
        "missing_dt_props": missing_dt,
        "obj_props_total": len(obj_props),
        "edge_cov_issues": edge_cov_issues,
        "edge_cov_stats": edge_cov_stats,
        "taxonomy_invariant_issues": tax_issues,
        "ddl_tables_count": len(parsed.tables),
        "ddl_cols_count": sum(len(t.columns) for t in parsed.tables.values()),
        "ddl_checks_count": sum(len(t.check_expressions) for t in parsed.tables.values()),
    }


def render_deterministic_audit_html_block(audit: dict[str, Any]) -> str:
    """Renders a deterministic coverage scorecard + collapsible missing-items diff HTML section."""
    rows_html = []
    for chk in audit.get("checks") or []:
        st = chk["status"]
        bg = "#dcfce7" if st == "PASS" else ("#fee2e2" if st == "FAIL" else ("#fef3c7" if st == "WARN" else "#f1f5f9"))
        fg = "#166534" if st == "PASS" else ("#991b1b" if st == "FAIL" else ("#92400e" if st == "WARN" else "#475569"))
        details = chk.get("details") or []
        detail_html = "—"
        if details:
            items_li = "".join(f"<li><code>{html.escape(str(d))}</code></li>" for d in details[:40])
            extra = f"<li>... +{len(details) - 40} more</li>" if len(details) > 40 else ""
            detail_html = (
                f"<details><summary style='cursor:pointer;font-weight:600;'>{len(details)} item(s)</summary>"
                f"<ul style='margin:6px 0 0 18px;padding:0;font-size:12px;'>{items_li}{extra}</ul></details>"
            )
        rows_html.append(
            f"<tr>"
            f"<td style='padding:8px 12px;border-bottom:1px solid #e2e8f0;font-weight:600;'>{html.escape(chk['name'])}</td>"
            f"<td style='padding:8px 12px;border-bottom:1px solid #e2e8f0;color:#475569;'>{html.escape(chk['scope'])}</td>"
            f"<td style='padding:8px 12px;border-bottom:1px solid #e2e8f0;'>{html.escape(chk['score'])}</td>"
            f"<td style='padding:8px 12px;border-bottom:1px solid #e2e8f0;'>{detail_html}</td>"
            f"<td style='padding:8px 12px;border-bottom:1px solid #e2e8f0;'><span style='display:inline-block;padding:2px 9px;border-radius:999px;font-size:11px;font-weight:700;background:{bg};color:{fg};'>{html.escape(st)}</span></td>"
            f"</tr>"
        )
    return (
        "<section id='deterministic-audit' style='margin:20px 0 26px;padding:18px;border:1px solid #cbd5e1;border-radius:10px;background:#ffffff;box-shadow:0 1px 3px rgba(15,23,42,0.06);'>"
        "<h2 style='margin:0 0 6px;font-size:18px;color:#0f172a;'>Deterministic OWL / SHACL / SKOS &rarr; Spanner DDL Audit</h2>"
        "<p style='margin:0 0 12px;font-size:13px;color:#475569;'>Computed deterministically via <code>rdflib</code> + Spanner DDL parser (exact coverage &amp; missing-item diff, independent of LLM summarization).</p>"
        "<table style='width:100%;border-collapse:collapse;font-size:13px;text-align:left;'>"
        "<thead><tr style='background:#f1f5f9;color:#334155;'>"
        "<th style='padding:8px 12px;'>Audit Check</th>"
        "<th style='padding:8px 12px;'>Scope</th>"
        "<th style='padding:8px 12px;'>Coverage / Result</th>"
        "<th style='padding:8px 12px;'>Missing / Flagged</th>"
        "<th style='padding:8px 12px;'>Status</th>"
        "</tr></thead>"
        f"<tbody>{''.join(rows_html)}</tbody>"
        "</table></section>"
    )


def _inject_deterministic_audit_section(html_report: str, audit: dict[str, Any]) -> str:
    """Injects the deterministic audit scorecard right above '2. Node & Class Mapping Guide' (with header/body fallback)."""
    block = render_deterministic_audit_html_block(audit)
    m_node = re.search(
        r"<h2[^>]*>[^<]*(?:2\.\s*)?Node\s*(?:&amp;|&)\s*Class\s*Mapping",
        html_report,
        re.IGNORECASE,
    )
    if m_node:
        pos = m_node.start()
        return html_report[:pos] + "\n" + block + "\n" + html_report[pos:]
    for pat in (r"</header>", r"<body[^>]*>"):
        m = re.search(pat, html_report, re.IGNORECASE)
        if m:
            pos = m.end()
            return html_report[:pos] + "\n" + block + "\n" + html_report[pos:]
    return block + "\n" + html_report


def render_deterministic_node_edge_sections_html(ttl_content: str, ddl_content: str) -> str:
    """Deterministically renders Section 2 (Node & Class Mapping Guide) and Section 3 (Edge & Relationship Mapping Guide) from OWL + Spanner DDL."""
    import rdflib
    from rdflib.namespace import RDF, RDFS, OWL
    from .triple_loader import parse_spanner_ddl

    def _lname(node: Any) -> str:
        s = str(node)
        return s.rsplit("#", 1)[-1] if "#" in s else s.rstrip("/").rsplit("/", 1)[-1]

    def _norm(s: str) -> str:
        return re.sub(r"[^a-z0-9]", "", s.lower())

    parsed = parse_spanner_ddl(ddl_content)
    g = rdflib.Graph()
    g.parse(data=ttl_content, format="turtle")

    # Map OWL class -> superclasses
    supers_map: dict[str, list[str]] = {}
    for c in g.subjects(RDF.type, OWL.Class):
        if isinstance(c, rdflib.URIRef):
            cn = _lname(c)
            supers_map[cn] = [
                _lname(o) for o in g.objects(c, RDFS.subClassOf)
                if isinstance(o, rdflib.URIRef) and _lname(o) != "Thing"
            ]

    # Parse NODE TABLES labels from CREATE PROPERTY GRAPH
    node_labels_by_tbl: dict[str, list[str]] = {}
    for m in re.finditer(
        r"\b([A-Za-z0-9_]+)\s+KEY\s*\([^)]*\)(.*?)(?=\n\s*[A-Za-z0-9_]+\s+KEY\s*\(|\)\s*(?:EDGE\s+TABLES|;))",
        ddl_content,
        re.DOTALL | re.IGNORECASE,
    ):
        tname = m.group(1)
        if tname in parsed.tables:
            body_clean = re.sub(r"\bDEFAULT\s+LABEL\s+OPTIONS\s*\([^)]*\)", "", m.group(2), flags=re.IGNORECASE | re.DOTALL)
            lbls = [l for l in re.findall(r"\bLABEL\s+`?([A-Za-z0-9_]+)`?", body_clean) if l.upper() != "OPTIONS"]
            if lbls:
                node_labels_by_tbl[tname] = lbls

    node_rows = []
    for tname, tdef in parsed.tables.items():
        if tdef.foreign_keys and len(tdef.foreign_keys) >= 2 and len(tdef.primary_keys) >= 2 and tname not in node_labels_by_tbl:
            continue  # pure join/edge table
        lbls = node_labels_by_tbl.get(tname, [tname])
        primary_lbl = lbls[0] if lbls else tname
        ancestors = supers_map.get(primary_lbl, [])
        cols_preview = ", ".join(
            f"<code>{html.escape(c)}</code> ({html.escape(cd.sql_type)}{' NOT NULL' if cd.not_null else ''})"
            for c, cd in list(tdef.columns.items())[:12]
        )
        if len(tdef.columns) > 12:
            cols_preview += f" <span class='muted'>+{len(tdef.columns) - 12} more</span>"
        node_rows.append(
            f"<tr>"
            f"<td><code>{html.escape(primary_lbl)}</code></td>"
            f"<td><code>{html.escape(tname)}</code></td>"
            f"<td>{', '.join(f'<code>{html.escape(a)}</code>' for a in ancestors) or '—'}</td>"
            f"<td>{', '.join(f'<code>{html.escape(l)}</code>' for l in lbls)}</td>"
            f"<td><code>({', '.join(html.escape(k) for k in tdef.primary_keys)})</code></td>"
            f"<td style='font-size:12px;'>{cols_preview}</td>"
            f"</tr>"
        )

    edge_rows = []
    for ed in parsed.edge_defs:
        edge_rows.append(
            f"<tr>"
            f"<td><code>{html.escape(ed.alias or ed.physical_table)}</code></td>"
            f"<td><code>{html.escape(ed.physical_table)}</code></td>"
            f"<td><code>{html.escape(ed.source_ref_table)}</code> (<code>{', '.join(html.escape(k) for k in ed.source_keys)}</code>)</td>"
            f"<td><code>{html.escape(ed.dest_ref_table)}</code> (<code>{', '.join(html.escape(k) for k in ed.dest_keys)}</code>)</td>"
            f"<td>{', '.join(f'<code>{html.escape(l)}</code>' for l in (ed.labels or [])) or '—'}</td>"
            f"</tr>"
        )

    return (
        "<h2>2. Node &amp; Class Mapping Guide</h2>\n"
        "<table><thead><tr><th>OWL Class</th><th>Spanner Table</th><th>Superclasses</th><th>Graph Labels</th><th>Primary Key</th><th>Physical Columns</th></tr></thead>"
        f"<tbody>{''.join(node_rows) or '<tr><td colspan=\"6\">No node tables found.</td></tr>'}</tbody></table>\n"
        "<h2>3. Edge &amp; Relationship Mapping Guide</h2>\n"
        "<table><thead><tr><th>Edge Alias</th><th>Physical Table</th><th>Source Key &rarr; Node</th><th>Destination Key &rarr; Node</th><th>Graph Labels</th></tr></thead>"
        f"<tbody>{''.join(edge_rows) or '<tr><td colspan=\"5\">No edge tables found.</td></tr>'}</tbody></table>\n"
    )


def audit_spanner_schema(
    ttl_content: str, 
    ddl_content: str, 
    shacl_content: str = None, 
    model_name: str = DEFAULT_GEMINI_MODEL,
    taxonomy_content: str = None,
    taxonomy_summary: str = None,
) -> str:
    """Evaluates generated Spanner DDL against source OWL/SHACL/SKOS using the validation skill + deterministic audit."""
    client = _get_client()
    resolved_tax_summary = _resolve_taxonomy_summary(taxonomy_summary, taxonomy_content, shacl_content)
    det_audit = run_deterministic_semantic_audit(
        ttl_content=ttl_content,
        ddl_content=ddl_content,
        shacl_content=shacl_content,
        taxonomy_content=taxonomy_content,
    )
    taxonomy_invariant_issues = det_audit["taxonomy_invariant_issues"]
    edge_cov_issues = det_audit["edge_cov_issues"]
    edge_cov_stats = det_audit["edge_cov_stats"]

    det_summary_lines = [
        f"- {c['name']} [{c['scope']}]: {c['status']} — {c['score']}"
        + (f" | Missing/Issues: {', '.join(str(x) for x in c['details'][:20])}" if c["details"] else "")
        for c in det_audit["checks"]
    ]
    det_summary_md = "\n".join(det_summary_lines)
    
    prompt = f"""Please perform a rigorous semantic validation of the following generated Cloud Spanner DDL against the source OWL Ontology, companion SHACL shapes (if any), and companion SKOS taxonomies (if any).

### Deterministic Pre-Flight Coverage & Invariant Audit (MUST be accurately reflected in your KPIs and findings):
{det_summary_md}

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
    if resolved_tax_summary:
        prompt += f"""
### Companion SKOS Taxonomy Summary (Unified SKOS 4-Table Pattern Expected):
{resolved_tax_summary}
"""
    dims_str = "all 8 dimensions (Dimensions 1–7 plus Dimension 8: SKOS Taxonomy Fidelity)" if resolved_tax_summary else "all 7 dimensions"
    prompt += f"""
### Generated Cloud Spanner DDL:
```sql
{ddl_content}
```

Evaluate the translation across {dims_str} specified in your instructions. Format your evaluation strictly as a compact standalone HTML report containing:
1. Header, KPIs & Status Badge (PASS/WARN/FAIL) reflecting the Deterministic Audit above.
2. Section 1: Visual Architecture Diagram (Mermaid `flowchart TD`).
3. Exact placeholder comment `<!-- DETERMINISTIC_SECTIONS_2_3 -->` (do NOT generate Section 2 Node Mapping or Section 3 Edge Mapping tables — Python injects them deterministically).
4. Section 4: Practical GQL Query Cheatsheet & Spanner Engine Invariants.
Section 5 (Raw Artifacts Inspector) is automatically injected by the system.
"""

    sec23_html = render_deterministic_node_edge_sections_html(ttl_content, ddl_content)

    response = _generate_with_retry(
        client=client,
        model=model_name,
        contents=prompt,
        config=types.GenerateContentConfig(
            system_instruction=load_validation_system_instruction(),
            temperature=0.0,
        )
    )
    
    cleaned_html = clean_html_response(response.text)
    sanitized_html = _sanitize_mermaid_diagram(cleaned_html)
    interactive_html = _inject_interactive_graph(sanitized_html, ddl_content)
    if "<!-- DETERMINISTIC_SECTIONS_2_3 -->" in interactive_html:
        with_sec23 = interactive_html.replace("<!-- DETERMINISTIC_SECTIONS_2_3 -->", sec23_html)
    else:
        with_sec23 = interactive_html + "\n" + sec23_html
    with_det_audit = _inject_deterministic_audit_section(with_sec23, det_audit)
    return _inject_raw_artifacts_section(
        with_det_audit,
        ttl_content,
        ddl_content,
        shacl_content,
        taxonomy_content=taxonomy_content or resolved_tax_summary,
    )


def extract_validation_score(report_text: str) -> tuple[str, str]:
    """Extracts the validation status and score from the generated report (HTML or Markdown).
    
    Returns:
        (status, score_str) e.g. ("PASS", "100%") or ("WARN", "92%") or ("FAIL", "75%")
    """
    status = "UNKNOWN"
    score = "N/A"

    # Restrict status scanning to the report header/body before Raw Artifacts injection
    # so domain identifiers like `CAN_FAIL` in DDL/OWL don't trigger false FAIL matches.
    header_text = report_text.split("Raw Artifacts &amp; DDL Inspector")[0]

    badge_match = re.search(
        r'<div[^>]*class=["\'][^"\']*status-badge([^"\']*)["\'][^>]*>(.*?)</div>',
        header_text,
        re.IGNORECASE | re.DOTALL,
    )
    if badge_match:
        badge_classes = badge_match.group(1).lower()
        badge_content = badge_match.group(2)
        if "fail" in badge_classes or "FAIL" in badge_content or "🔴" in badge_content:
            status = "FAIL"
        elif "warn" in badge_classes or "WARN" in badge_content or "🟡" in badge_content:
            status = "WARN"
        elif "PASS" in badge_content or "VALIDATED" in badge_content or "🟢" in badge_content:
            status = "PASS"
    else:
        # Fallback for Markdown or non-badge reports
        if "PASS" in header_text or "VALIDATED" in header_text or "🟢" in header_text:
            status = "PASS"
        if "WARN" in header_text or "🟡" in header_text:
            status = "WARN"
        if (
            "FAIL" in header_text
            and "CAN_FAIL" not in header_text
            and "0 Failed" not in header_text
            and "failed: 0" not in header_text.lower()
            and "0 schema warnings" not in header_text.lower()
        ):
            status = "FAIL"

    # Extract percentage score
    score_match = re.search(r"(\d+(?:\.\d+)?%)\s*(?:VALIDATED|Score|PASS|WARN|FAIL)", header_text, re.IGNORECASE)
    if not score_match:
        score_match = re.search(r"status-badge[^\n<]*?(\d+(?:\.\d+)?%)", header_text, re.IGNORECASE)
    if not score_match:
        score_match = re.search(r"\|\s*Total[^\n]+\|\s*(\d+(?:\.\d+)?%)\s*\|", header_text, re.IGNORECASE)
    if not score_match:
        score_match = re.search(r"(?:<td>|Score\s*:?\s*)(\d+(?:\.\d+)?%)", header_text, re.IGNORECASE)
    if not score_match:
        score_match = re.search(r"(\d+(?:\.\d+)?%)", header_text)

    if score_match:
        score = score_match.group(1)

    return status, score

