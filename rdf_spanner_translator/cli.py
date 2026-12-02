"""Command-Line Interface (CLI) for the RDF-to-Spanner Graph DDL Translator.

This module uses the Click framework to expose command-line utilities for:
1. Translating OWL Ontologies (in Turtle format) into Spanner SQL schemas (Relational + Graph DDL).
2. Validating Spanner Graph DDL syntax against a database or emulator via a Remote MCP server.
3. Running the end-to-end self-correcting translation pipeline.
"""

import os
import re
import sys
import glob
import json
import uuid
import shutil
import subprocess
from datetime import datetime, timezone
import click
from rich.console import Console
from rich.markup import escape as rich_escape
from rich.panel import Panel
from rich.table import Table
from rich.syntax import Syntax

from rdf_spanner_translator.config import (
    DEFAULT_GEMINI_MODEL, 
    DEFAULT_MCP_URL,
    DEFAULT_EMULATOR_HOST,
    DEFAULT_EMULATOR_PROJECT,
    DEFAULT_EMULATOR_INSTANCE
)
from rdf_spanner_translator.parser import validate_rdf_file
from rdf_spanner_translator.translator import (
    translate_ontology, 
    self_correct_ddl, 
    audit_spanner_schema, 
    extract_validation_score,
    validate_graph_edge_coverage,
)
from rdf_spanner_translator.validator import (
    validate_ddl, 
    check_database_existence, 
    drop_spanner_database, 
    list_spanner_databases
)
from rdf_spanner_translator.query_verifier import run_query_verification
from rdf_spanner_translator.triple_loader import run_triple_loader, run_sql_stream_loader
from rdf_spanner_translator.data_generator import run_data_generator
from rdf_spanner_translator.taxonomy_loader import (
    parse_skos_taxonomies,
    summarize_skos_taxonomy,
    write_taxonomy_seed_sql,
    validate_taxonomy_ddl_invariants,
)

# Initialize Rich console for stylized and formatted terminal outputs
console = Console()


def _load_taxonomy_context(taxonomy_paths: list[str] | tuple[str, ...] | None, shacl_content: str | None = None):
    """Parses optional SKOS taxonomy file(s) and returns (bundle, raw_content, summary)."""
    paths = [p for p in (taxonomy_paths or []) if p]
    if not paths:
        return None, None, None

    raw_parts = []
    for p in paths:
        with open(p, "r", encoding="utf-8") as f:
            content = f.read()
        if len(paths) > 1:
            raw_parts.append(f"# --- {os.path.basename(p)} ---\n{content}")
        else:
            raw_parts.append(content)
    raw_content = "\n\n".join(raw_parts)

    bundle = parse_skos_taxonomies(paths, shacl_content=shacl_content)
    summary = summarize_skos_taxonomy(bundle) if not bundle.is_empty else None
    return bundle, raw_content, summary


def _derive_taxonomy_seed_path(schema_output_path: str, explicit_path: str | None = None) -> str:
    """Derives the deterministic Unified SKOS seed SQL filename from the schema output path."""
    if explicit_path:
        return explicit_path
    if schema_output_path.endswith("_schema.sql"):
        return schema_output_path[:-11] + "_taxonomy_seed.sql"
    if schema_output_path.endswith(".sql"):
        return schema_output_path[:-4] + "_taxonomy_seed.sql"
    return schema_output_path + "_taxonomy_seed.sql"


def _print_taxonomy_invariant_check(ddl_content: str, bundle) -> list[str]:
    """Runs deterministic Unified SKOS DDL invariant checks and prints a concise Rich status."""
    if not bundle or bundle.is_empty:
        return []
    issues = validate_taxonomy_ddl_invariants(ddl_content, bundle)
    if not issues:
        console.print(
            "[green]✓ Unified SKOS DDL invariants passed[/green] "
            "(4 SKOS tables, FK type/length parity, graph labels & edges)."
        )
    else:
        console.print(f"[yellow]⚠ Unified SKOS DDL invariant warnings ({len(issues)}):[/yellow]")
        for iss in issues:
            console.print(f"  [yellow]• {iss}[/yellow]")
    return issues


def _print_edge_coverage_check(ddl_content: str) -> list[str]:
    """Runs deterministic Property Graph FK-to-EDGE-TABLES coverage check and prints a concise Rich status."""
    issues, stats = validate_graph_edge_coverage(ddl_content)
    if not issues:
        console.print(
            f"[green]✓ Property Graph edge coverage passed[/green] "
            f"({stats['fks']}/{stats['fks']} physical FKs mapped, {stats['edge_defs']} edges across {stats['node_tables']} node tables, 0 orphan tables)."
        )
    else:
        console.print(
            f"[yellow]⚠ Property Graph edge coverage warnings ({len(issues)}):[/yellow] "
            f"({stats['unmapped_fks']} unmapped FKs, {stats['orphan_tables']} orphan tables)"
        )
        for iss in issues[:10]:
            console.print(f"  [yellow]• {iss}[/yellow]")
        if len(issues) > 10:
            console.print(f"  [yellow]• ... and {len(issues) - 10} more[/yellow]")
    return issues


def save_telemetry(input_path: str, telemetry: dict):
    """Saves a JSON trace of a failed validation and its self-correction history in a single runlogs.json file."""
    try:
        os.makedirs("failures", exist_ok=True)
        runlogs_path = os.path.join("failures", "runlogs.json")
        
        runlogs = []
        if os.path.exists(runlogs_path):
            try:
                with open(runlogs_path, "r") as f:
                    runlogs = json.load(f)
            except Exception as e:
                console.print(f"[yellow]Warning: Could not parse existing runlogs.json ({e}). Starting fresh.[/yellow]")
        else:
            # Migrate legacy individual repair files
            for entry in os.listdir("failures"):
                if entry.endswith("_repair.json") and entry != "runlogs.json":
                    old_path = os.path.join("failures", entry)
                    try:
                        with open(old_path, "r") as f:
                            old_telemetry = json.load(f)
                            old_telemetry["captured_in_skill"] = False
                            runlogs.append(old_telemetry)
                        os.remove(old_path)
                    except Exception as e:
                        console.print(f"[yellow]Warning: Could not migrate {entry} ({e})[/yellow]")

        new_run = telemetry.copy()
        new_run["timestamp"] = datetime.now(timezone.utc).isoformat()
        if "captured_in_skill" not in new_run:
            new_run["captured_in_skill"] = False


        # Match entry by ontology_file and initial_ddl
        updated = False
        for idx, existing_run in enumerate(runlogs):
            if (existing_run.get("ontology_file") == new_run.get("ontology_file") and
                existing_run.get("initial_ddl") == new_run.get("initial_ddl")):
                # Update run details but preserve captured_in_skill flag if it was True
                new_run["captured_in_skill"] = existing_run.get("captured_in_skill", False)
                runlogs[idx] = new_run
                updated = True
                break
        
        if not updated:
            runlogs.append(new_run)
            
        with open(runlogs_path, "w") as f:
            json.dump(runlogs, f, indent=2)
    except Exception as e:
        console.print(f"[yellow]Warning: Could not save repair telemetry to failures folder ({e})[/yellow]")


@click.group()
def main():
    """Antigravity CLI Plugin and Standalone CLI: RDF/SHACL to Cloud Spanner Graph DDL."""
    pass


@main.command()
@click.option("--input", "-i", type=click.Path(exists=True), required=True, help="Path to input OWL/Turtle file.")
@click.option("--shacl", "-s", type=click.Path(exists=True), default=None, help="Path to optional SHACL shapes Turtle file.")
@click.option("--taxonomy", "-x", type=click.Path(exists=True), multiple=True, help="Path(s) to optional SKOS taxonomy Turtle file(s) (activates Unified SKOS 4-table pattern).")
@click.option("--output", "-o", type=click.Path(), default="schema.sql", help="Path to output SQL file.")
@click.option("--output-taxonomy-dml", type=click.Path(), default=None, help="Optional path to save deterministic Unified SKOS seed SQL DML (default: <output_stem>_taxonomy_seed.sql when --taxonomy is given).")
@click.option("--model", "-m", default=DEFAULT_GEMINI_MODEL, envvar="GEMINI_MODEL", help=f"Gemini model to use (default: {DEFAULT_GEMINI_MODEL}).")
def translate(input, shacl, taxonomy, output, output_taxonomy_dml, model):
    """Translate OWL ontology (Turtle) to Spanner Graph DDL offline."""
    tax_display = ", ".join(taxonomy) if taxonomy else "None"
    console.print(Panel.fit(
        f"[bold blue]Translating Ontology (Offline)[/bold blue]\n"
        f"Input: {input}\n"
        f"SHACL: {shacl}\n"
        f"SKOS Taxonomies: {tax_display}\n"
        f"Output: {output}",
        title="Gemini Translator"
    ))
    
    try:
        # Step 1: Pre-validate Turtle file locally using rdflib
        with console.status("[green]Parsing & pre-validating Turtle file locally..."):
            stats = validate_rdf_file(input)
            
        console.print(f"[green]✓ Local validation successful![/green] (Found {stats['triples']} triples, {stats['classes_count']} classes, {stats['properties_count']} properties)")
        
        shacl_content = None
        if shacl:
            with console.status("[green]Parsing & pre-validating SHACL file locally..."):
                shacl_stats = validate_rdf_file(shacl)
            console.print(f"[green]✓ SHACL validation successful![/green] (Found {shacl_stats['triples']} triples)")
            
            with open(shacl, "r") as f:
                shacl_content = f.read()

        tax_bundle = None
        tax_summary = None
        if taxonomy:
            with console.status("[green]Parsing & summarizing SKOS taxonomy file(s) locally..."):
                tax_bundle, _, tax_summary = _load_taxonomy_context(taxonomy, shacl_content=shacl_content)
            if tax_bundle and not tax_bundle.is_empty:
                console.print(
                    f"[green]✓ SKOS taxonomy validation successful![/green] "
                    f"(Found {len(tax_bundle.schemes)} schemes, {len(tax_bundle.concepts)} concepts, "
                    f"{len(tax_bundle.broader_edges)} broader edges, {len(tax_bundle.related_edges)} related links)"
                )
            else:
                console.print("[yellow]Warning: No skos:ConceptScheme / skos:Concept triples found in --taxonomy file(s). Proceeding without Unified SKOS tables.[/yellow]")
        
        with open(input, "r") as f:
            ttl_content = f.read()
            
        # Step 2: Request translation from the Gemini model
        with console.status(f"[yellow]Calling Gemini API ({model}) for translation..."):
            ddl = translate_ontology(
                ttl_content,
                shacl_content=shacl_content,
                model_name=model,
                taxonomy_summary=tax_summary,
            )
            
        # Step 3: Write the generated DDL output to the SQL target file
        output_dir = os.path.dirname(os.path.abspath(output))
        if output_dir:
            os.makedirs(output_dir, exist_ok=True)
        with open(output, "w") as f:
            f.write(ddl)
            
        console.print(f"[bold green]✓ DDL successfully generated and saved to {output}[/bold green]")

        # Step 4: Deterministic Unified SKOS invariant check & seed DML generation
        if tax_bundle and not tax_bundle.is_empty:
            _print_taxonomy_invariant_check(ddl, tax_bundle)
            tax_dml_path = _derive_taxonomy_seed_path(output, output_taxonomy_dml)
            _, tax_counts = write_taxonomy_seed_sql(tax_bundle, tax_dml_path)
            total_tax_rows = sum(tax_counts.values())
            console.print(
                f"[bold green]✓ Deterministic SKOS seed DML ({total_tax_rows} rows) saved to {tax_dml_path}[/bold green]"
            )
        
    except Exception as e:
        console.print(f"[bold red]Error:[/bold red] {e}")
        raise click.Abort()


class _LocalOrGCSPath(click.ParamType):
    """Click parameter type accepting either an existing local file path or a gs:// Cloud Storage URI."""

    name = "path_or_gcs_uri"

    def __init__(self, exists: bool = True):
        self._local_path = click.Path(exists=exists)

    def convert(self, value, param, ctx):
        if value is None:
            return None
        s_val = str(value).strip()
        if s_val.startswith("gs://"):
            from rdf_spanner_translator.spark_loader import validate_gcs_uri
            try:
                validate_gcs_uri(s_val)
            except ValueError as exc:
                self.fail(str(exc), param, ctx)
            return s_val
        return self._local_path.convert(value, param, ctx)


def _resolve_triples_engine(
    triples_path: str,
    engine: str,
    is_emu: bool,
    staging_bucket: str | None = None,
    output_dml: str | None = None,
    spark_threshold_mb: int = 100,
) -> str:
    """Determines whether to run the local in-memory rdflib loader or Dataproc Serverless Spark."""
    eng = (engine or "auto").lower()
    is_gcs = triples_path.strip().startswith("gs://")

    if eng == "local":
        if is_gcs:
            raise click.UsageError("gs:// triples URIs require '--engine spark' or '--engine auto'.")
        return "local"

    if eng == "spark":
        if is_emu:
            raise click.UsageError("Dataproc Serverless Spark ('--engine spark') cannot target a local Spanner Emulator.")
        return "spark"

    # auto mode: preserve 100% of existing local behavior unless gs:// URI or large .nt with cloud staging
    if is_emu:
        return "local"
    if is_gcs:
        return "spark"
    if (
        triples_path.lower().endswith(".nt")
        and os.path.exists(triples_path)
        and os.path.getsize(triples_path) >= spark_threshold_mb * 1024 * 1024
        and (staging_bucket or (output_dml and str(output_dml).startswith("gs://")))
    ):
        return "spark"
    return "local"


@main.command("load-triples")
@click.option("--triples", "-t", type=_LocalOrGCSPath(exists=True), required=True, help="Path or gs:// URI to RDF instance triples file (.ttl, .nt, .rdf, .jsonld).")
@click.option("--ddl", "-d", type=click.Path(exists=True), required=True, help="Path to target Cloud Spanner SQL DDL file.")
@click.option("--ontology", "-i", type=click.Path(exists=True), default=None, help="Optional path to source OWL/Turtle ontology file.")
@click.option("--shacl", "-s", type=click.Path(exists=True), default=None, help="Optional path to SHACL shapes Turtle file.")
@click.option("--taxonomy", "-x", type=click.Path(exists=True), multiple=True, help="Path(s) to optional SKOS taxonomy Turtle file(s) (deterministically seeded ahead of ABox triples).")
@click.option("--output-dml", "-o", type=_LocalOrGCSPath(exists=False), default=None, help="Optional local path or gs:// URI to save sorted SQL INSERT statements (.sql).")
@click.option("--database", "--db", envvar="SPANNER_DATABASE", default=None, help="Full Cloud Spanner database resource path to load triples into.")
@click.option("--engine", type=click.Choice(["auto", "local", "spark"], case_sensitive=False), default="auto", help="Execution engine: 'auto' (default: local for local files, spark for gs://), 'local', or 'spark' (Dataproc Serverless).")
@click.option("--region", envvar="GOOGLE_CLOUD_REGION", default=None, help="GCP region for Dataproc Serverless Spark batches (e.g. europe-west1).")
@click.option("--staging-bucket", envvar="SPANNER_SPARK_STAGING_BUCKET", default=None, help="GCS staging bucket (gs://...) for Dataproc Serverless Spark artifacts.")
@click.option("--key-width", type=int, default=512, help="Minimum STRING(N) width for PK/FK columns in Spark mode when applying DDL to an empty DB (0 to keep original DDL widths; default: 512).")
@click.option("--emulator/--no-emulator", default=False, envvar="USE_SPANNER_EMULATOR", help="Load triples into local Cloud Spanner Emulator instead of Remote MCP.")
@click.option("--emulator-host", default=DEFAULT_EMULATOR_HOST, envvar="SPANNER_EMULATOR_HOST", help=f"Host/URL of local Cloud Spanner Emulator (default: {DEFAULT_EMULATOR_HOST}).")
@click.option("--mcp-url", "-u", default=DEFAULT_MCP_URL, envvar="SPANNER_REMOTE_MCP_URL", help="URL of Remote Spanner MCP Server.")
@click.option("--llm-mapping/--deterministic-only", default=True, help="Use Gemini LLM to enrich the schema mapping specification (default: enabled; falls back to deterministic mapping offline).")
@click.option("--model", "-m", default=DEFAULT_GEMINI_MODEL, envvar="GEMINI_MODEL", help=f"Gemini model to use (default: {DEFAULT_GEMINI_MODEL}).")
@click.option("--multi-row/--single-row", default=True, help="Group rows into multi-row INSERT statements (default: enabled).")
@click.option("--multi-row-size", default=50, help="Number of rows per multi-row INSERT statement (default: 50).")
@click.option("--batch-size", default=25, help="Number of statements executed per batch transaction (default: 25).")
def load_triples(triples, ddl, ontology, shacl, taxonomy, output_dml, database, engine, region, staging_bucket, key_width, emulator, emulator_host, mcp_url, llm_mapping, model, multi_row, multi_row_size, batch_size):
    """Translate RDF instance triples (.ttl, .nt, .rdf, .jsonld) into Spanner DML and optionally load into Spanner/Emulator."""
    is_emu = emulator or os.getenv("SPANNER_EMULATOR_HOST") is not None
    active_engine = _resolve_triples_engine(
        triples_path=triples,
        engine=engine,
        is_emu=is_emu,
        staging_bucket=staging_bucket,
        output_dml=output_dml,
    )

    if active_engine == "spark":
        target_env = f"Dataproc Serverless Spark ({region or 'auto-region'})" + (" -> Cloud Spanner" if database else " -> Sorted GCS/Local DML")
    else:
        target_env = f"Emulator ({emulator_host})" if is_emu else ("Remote MCP / Cloud Spanner" if database else "Offline DML Generation Only")

    tax_display = ", ".join(taxonomy) if taxonomy else "None"
    console.print(Panel.fit(
        f"[bold green]RDF Triples to Spanner Graph Loader[/bold green]\n"
        f"Triples Source: {triples}\n"
        f"Target DDL: {ddl}\n"
        f"Source Ontology: {ontology or 'Auto/Embedded'}\n"
        f"SHACL Shapes: {shacl or 'None'}\n"
        f"SKOS Taxonomies: {tax_display}\n"
        f"Output DML: {output_dml or 'N/A'}\n"
        f"Execution Engine: [bold yellow]{active_engine.upper()}[/bold yellow] ([bold cyan]{target_env}[/bold cyan])\n"
        f"Database: {database or ('emulator default' if is_emu else 'N/A')}\n"
        f"Batch Mode: {'Multi-Row (' + str(multi_row_size) + ' rows/stmt)' if multi_row else 'Single-Row'}"
        + (f", {batch_size} stmts/tx" if active_engine == "local" else ""),
        title="RDF Triples Loader"
    ))

    try:
        if active_engine == "spark":
            if taxonomy:
                console.print(
                    "[yellow]Note: In Spark mode, seed Unified SKOS taxonomy tables first via "
                    "'rdf-spanner-translator load-sql --sql <stem>_taxonomy_seed.sql --database <DB>' "
                    "before running Spark ABox ingestion.[/yellow]"
                )
            from rdf_spanner_translator.spark_loader import run_spark_triple_loader
            ok, dml_stmts, table_counts, summary_msg = run_spark_triple_loader(
                triples_path=triples,
                ddl_path=ddl,
                ontology_path=ontology,
                shacl_path=shacl,
                database=database,
                output_dml=output_dml,
                region=region,
                staging_bucket=staging_bucket,
                key_width=key_width if key_width and key_width > 0 else None,
                use_llm_mapping=llm_mapping,
                model_name=model,
                multi_row=multi_row,
                multi_row_size=multi_row_size,
            )
        else:
            ok, dml_stmts, table_counts, summary_msg = run_triple_loader(
                triples_path=triples,
                ddl_path=ddl,
                ontology_path=ontology,
                shacl_path=shacl,
                taxonomy_paths=list(taxonomy) or None,
                database=database,
                output_dml=output_dml,
                mcp_url=mcp_url,
                use_emulator=is_emu,
                emulator_host=emulator_host,
                use_llm_mapping=llm_mapping,
                model_name=model,
                multi_row=multi_row,
                multi_row_size=multi_row_size,
                batch_size=batch_size,
            )

        # Print per-table summary
        tbl = Table(title="Spanner Table Row Distribution")
        tbl.add_column("Physical Table", style="cyan")
        tbl.add_column("Generated INSERT Rows", justify="right", style="green")
        for t_name, cnt in table_counts.items():
            tbl.add_row(t_name, f"{cnt:,}")
        tbl.add_section()
        tbl.add_row("[bold]TOTAL ROWS[/bold]", f"[bold]{sum(table_counts.values()):,}[/bold]")
        if active_engine == "local":
            tbl.add_row("[bold]TOTAL STATEMENTS[/bold]", f"[bold]{len(dml_stmts):,}[/bold]")
        console.print(tbl)

        if ok:
            console.print(f"[bold green]✓ {summary_msg}[/bold green]")
        else:
            console.print(f"[bold red]✗ {summary_msg}[/bold red]")
            raise click.Abort()
    except click.Abort:
        raise
    except Exception as e:
        console.print(f"[bold red]Error loading triples:[/bold red] {e}")
        raise click.Abort()


@main.command("load-sql")
@click.option("--sql", "-s", type=click.Path(exists=True), required=True, help="Path to SQL DML statements file (.sql).")
@click.option("--ddl", "-d", type=click.Path(exists=True), default=None, help="Optional path to target Cloud Spanner SQL DDL file to auto-apply if database is empty.")
@click.option("--output-dml", "-o", type=click.Path(), default=None, help="Optional path to save compacted multi-row SQL INSERT statements (.sql).")
@click.option("--database", "--db", envvar="SPANNER_DATABASE", default=None, help="Full Cloud Spanner database resource path to load data into.")
@click.option("--emulator/--no-emulator", default=False, envvar="USE_SPANNER_EMULATOR", help="Load data into local Cloud Spanner Emulator instead of Cloud Spanner.")
@click.option("--emulator-host", default=DEFAULT_EMULATOR_HOST, envvar="SPANNER_EMULATOR_HOST", help=f"Host/URL of local Cloud Spanner Emulator (default: {DEFAULT_EMULATOR_HOST}).")
@click.option("--mcp-url", "-u", default=DEFAULT_MCP_URL, envvar="SPANNER_REMOTE_MCP_URL", help="URL of Remote Spanner MCP Server.")
@click.option("--multi-row-size", default=50, help="Number of rows per compacted multi-row INSERT statement (default: 50).")
@click.option("--batch-size", default=25, help="Number of statements executed per batch transaction (default: 25).")
def load_sql(sql, ddl, output_dml, database, emulator, emulator_host, mcp_url, multi_row_size, batch_size):
    """Stream and ingest a large SQL file into Cloud Spanner or Emulator in O(1) memory with multi-row compaction."""
    is_emu = emulator or os.getenv("SPANNER_EMULATOR_HOST") is not None
    target_env = f"Emulator ({emulator_host})" if is_emu else ("Remote MCP / Cloud Spanner" if database else "Offline Compaction Only")
    console.print(Panel.fit(
        f"[bold green]High-Throughput Streaming SQL Loader[/bold green]\n"
        f"SQL File: {sql}\n"
        f"Target DDL: {ddl or 'N/A'}\n"
        f"Output Compacted DML: {output_dml or 'N/A'}\n"
        f"Target Engine: [bold cyan]{target_env}[/bold cyan]\n"
        f"Database: {database or ('emulator default' if is_emu else 'N/A')}\n"
        f"Compaction: Multi-Row ({multi_row_size} rows/stmt), {batch_size} stmts/tx",
        title="Streaming SQL Loader"
    ))

    try:
        ok, total_rows, table_counts, summary_msg = run_sql_stream_loader(
            sql_path=sql,
            ddl_path=ddl,
            database=database,
            output_dml=output_dml,
            mcp_url=mcp_url,
            use_emulator=is_emu,
            emulator_host=emulator_host,
            multi_row_size=multi_row_size,
            batch_size=batch_size,
        )

        # Print per-table summary
        tbl = Table(title="Spanner Table Row Distribution")
        tbl.add_column("Physical Table", style="cyan")
        tbl.add_column("Ingested Rows", justify="right", style="green")
        for t_name, cnt in sorted(table_counts.items(), key=lambda x: x[1], reverse=True):
            tbl.add_row(t_name, f"{cnt:,}")
        tbl.add_section()
        tbl.add_row("[bold]TOTAL ROWS[/bold]", f"[bold]{total_rows:,}[/bold]")
        console.print(tbl)

        if ok:
            console.print(f"[bold green]✓ {summary_msg}[/bold green]")
        else:
            console.print(f"[bold red]✗ {summary_msg}[/bold red]")
            raise click.Abort()
    except click.Abort:
        raise
    except Exception as e:
        console.print(f"[bold red]Error streaming SQL file:[/bold red] {e}")
        raise click.Abort()


@main.command()
@click.option("--input", "-i", type=click.Path(exists=True), default=None, help="Path to input OWL/Turtle file (required for semantic and query validation).")
@click.option("--ddl", "-d", type=click.Path(exists=True), required=True, help="Path to generated Spanner SQL DDL file.")
@click.option("--shacl", "-s", type=click.Path(exists=True), default=None, help="Path to optional SHACL shapes Turtle file.")
@click.option("--taxonomy", "-x", type=click.Path(exists=True), multiple=True, help="Path(s) to optional SKOS taxonomy Turtle file(s) for invariant linting, Dimension 8 audit, and SKOS query verification.")
@click.option("--triples", type=_LocalOrGCSPath(exists=True), default=None, help="Optional path or gs:// URI to RDF instance triples file (.ttl, .nt, .rdf, .jsonld) to load and use for query verification.")
@click.option("--output-dml", type=_LocalOrGCSPath(exists=False), default=None, help="Optional local path or gs:// URI to save generated SQL INSERT statements from --triples.")
@click.option("--database", "--db", envvar="SPANNER_DATABASE", default=None, help="Full Cloud Spanner database resource path.")
@click.option("--engine", type=click.Choice(["auto", "local", "spark"], case_sensitive=False), default="auto", help="Triples loader engine: 'auto' (default), 'local', or 'spark' (Dataproc Serverless).")
@click.option("--region", envvar="GOOGLE_CLOUD_REGION", default=None, help="GCP region for Dataproc Serverless Spark batches (e.g. europe-west1).")
@click.option("--staging-bucket", envvar="SPANNER_SPARK_STAGING_BUCKET", default=None, help="GCS staging bucket (gs://...) for Dataproc Serverless Spark artifacts.")
@click.option("--key-width", type=int, default=512, help="Minimum STRING(N) width for PK/FK columns in Spark mode when applying DDL to an empty DB (0 to keep original DDL widths; default: 512).")
@click.option("--output", "-o", type=click.Path(), default=None, help="Path to output markdown report file.")
@click.option("--mode", type=click.Choice(["all", "syntax", "semantic", "queries"], case_sensitive=False), default="all", help="Validation mode to run.")
@click.option("--syntax-only", is_flag=True, help="Shortcut for --mode syntax.")
@click.option("--semantic-only", is_flag=True, help="Shortcut for --mode semantic.")
@click.option("--queries-only", is_flag=True, help="Shortcut for --mode queries.")
@click.option("--emulator/--no-emulator", default=False, envvar="USE_SPANNER_EMULATOR", help="Use local Cloud Spanner Emulator instead of Remote MCP.")
@click.option("--emulator-host", default=DEFAULT_EMULATOR_HOST, envvar="SPANNER_EMULATOR_HOST", help=f"Host/URL of local Cloud Spanner Emulator (default: {DEFAULT_EMULATOR_HOST}).")
@click.option("--mcp-url", "-u", default=DEFAULT_MCP_URL, envvar="SPANNER_REMOTE_MCP_URL", help="URL of Remote Spanner MCP Server.")
@click.option("--mcp-tool", "-t", envvar="SPANNER_MCP_TOOL_NAME", help="Name of tool on MCP server.")
@click.option("--model", "-m", default=DEFAULT_GEMINI_MODEL, envvar="GEMINI_MODEL", help=f"Gemini model to use for audits (default: {DEFAULT_GEMINI_MODEL}).")
@click.option("--multi-row/--single-row", default=True, help="Group rows into multi-row INSERT statements (default: enabled).")
@click.option("--multi-row-size", default=50, help="Number of rows per multi-row INSERT statement (default: 50).")
@click.option("--batch-size", default=25, help="Number of statements executed per batch transaction (default: 25).")
def validate(input, ddl, shacl, taxonomy, triples, output_dml, database, engine, region, staging_bucket, key_width, output, mode, syntax_only, semantic_only, queries_only, emulator, emulator_host, mcp_url, mcp_tool, model, multi_row, multi_row_size, batch_size):
    """Validate Spanner Graph DDL across Syntax, Semantic Scorecard, and Dynamic Queries."""
    # Resolve active validation mode
    if syntax_only:
        active_mode = "syntax"
    elif semantic_only:
        active_mode = "semantic"
    elif queries_only:
        active_mode = "queries"
    else:
        active_mode = mode.lower()

    is_emu = emulator or os.getenv("SPANNER_EMULATOR_HOST") is not None
    effective_db = database
    if is_emu and not effective_db:
        effective_db = f"projects/{DEFAULT_EMULATOR_PROJECT}/instances/{DEFAULT_EMULATOR_INSTANCE}/databases/test-db"
        
    target_env = f"Emulator ({emulator_host})" if is_emu else "Remote MCP / Cloud Spanner"
    tax_paths = list(taxonomy)
    tax_display = ", ".join(tax_paths) if tax_paths else "None"
    console.print(Panel.fit(
        f"[bold purple]Spanner Graph Schema Validator[/bold purple]\n"
        f"Mode: [bold]{active_mode.upper()}[/bold]\n"
        f"Target Engine: [bold cyan]{target_env}[/bold cyan]\n"
        f"DDL File: {ddl}\n"
        f"Source Ontology: {input or 'N/A'}\n"
        f"SKOS Taxonomies: {tax_display}\n"
        f"RDF Triples: {triples or 'None'}\n"
        f"Database: {effective_db or 'N/A'}",
        title="Spanner Validator"
    ))

    shacl_content = None
    if shacl:
        with open(shacl, "r") as f:
            shacl_content = f.read()

    tax_bundle = None
    tax_raw_content = None
    tax_summary = None
    if tax_paths:
        with console.status("[green]Parsing SKOS taxonomy file(s) locally..."):
            tax_bundle, tax_raw_content, tax_summary = _load_taxonomy_context(tax_paths, shacl_content=shacl_content)
        if tax_bundle and not tax_bundle.is_empty:
            console.print(
                f"[green]✓ SKOS taxonomy loaded[/green] "
                f"({len(tax_bundle.schemes)} schemes, {len(tax_bundle.concepts)} concepts, "
                f"{len(tax_bundle.broader_edges)} broader edges, {len(tax_bundle.related_edges)} related links)"
            )
    
    # ----------------------------------------------------
    # Syntactic DDL Validation on Spanner MCP / Emulator
    # ----------------------------------------------------
    if active_mode in ("all", "syntax"):
        console.print("\n[bold cyan]─── Dialect & Syntactic Validation ───[/bold cyan]")
        if not effective_db and not is_emu:
            if active_mode == "syntax":
                console.print("[bold red]Error:[/bold red] --database is required for syntax validation (unless --emulator is used).")
                raise click.Abort()
            else:
                console.print("[yellow]Skipping: No --database provided.[/yellow]")
        else:
            with open(ddl, "r") as f:
                ddl_content = f.read()
            if tax_bundle and not tax_bundle.is_empty:
                _print_taxonomy_invariant_check(ddl_content, tax_bundle)
            with console.status(f"[cyan]Validating DDL syntax on {target_env}..."):
                success, msg = validate_ddl(
                    ddl_content, 
                    mcp_url=mcp_url, 
                    mcp_tool=mcp_tool, 
                    database=effective_db,
                    use_emulator=is_emu,
                    emulator_host=emulator_host
                )
            if success:
                console.print(f"[bold green]✓ Passed:[/bold green] DDL syntax compiles cleanly on Spanner.\n[dim]{msg}[/dim]")
            else:
                console.print(f"[bold red]✗ Failed:[/bold red]\n[red]{msg}[/red]")
                if active_mode == "syntax":
                    raise click.Abort()

    # ----------------------------------------------------
    # Static Semantic Validation Scorecard
    # ----------------------------------------------------
    if active_mode in ("all", "semantic"):
        console.print("\n[bold cyan]─── Semantic Validation & Scorecard ───[/bold cyan]")
        if not input:
            console.print("[bold red]Error:[/bold red] --input (source ontology .ttl) is required for semantic validation.")
            raise click.Abort()
            
        with open(input, "r") as f:
            ttl_content = f.read()
        with open(ddl, "r") as f:
            ddl_content = f.read()
            
        dim_label = "8 semantic validation dimensions (incl. SKOS)" if tax_summary else "7 semantic validation dimensions"
        with console.status(f"[yellow]Auditing schema against {dim_label}..."):
            report = audit_spanner_schema(
                ttl_content=ttl_content,
                ddl_content=ddl_content,
                shacl_content=shacl_content,
                model_name=model,
                taxonomy_content=tax_raw_content,
                taxonomy_summary=tax_summary,
            )
            
        report_file = output or f"output/{os.path.basename(input)[:-4] if input.endswith('.ttl') else 'schema'}_validation_report.html"
        rep_dir = os.path.dirname(os.path.abspath(report_file))
        if rep_dir:
            os.makedirs(rep_dir, exist_ok=True)
        with open(report_file, "w") as f:
            f.write(report)
            
        status, score = extract_validation_score(report)
        status_color = "green" if status == "PASS" else ("yellow" if status == "WARN" else "red")
        console.print(f"[{status_color}]✓ Passed: Semantic Audit {status} ({score})[/{status_color}]")
        console.print(f"Executive scorecard saved to [bold cyan]{report_file}[/bold cyan]")

    # ----------------------------------------------------
    # Optional RDF Triples Ingestion (when --triples is provided)
    # ----------------------------------------------------
    loaded_dml_stmts = None
    if triples:
        console.print("\n[bold cyan]─── RDF Triples Ingestion ───[/bold cyan]")
        active_triples_engine = _resolve_triples_engine(
            triples_path=triples,
            engine=engine,
            is_emu=is_emu,
            staging_bucket=staging_bucket,
            output_dml=output_dml,
        )
        if active_triples_engine == "spark":
            from rdf_spanner_translator.spark_loader import run_spark_triple_loader
            ok, loaded_dml_stmts, _, trip_msg = run_spark_triple_loader(
                triples_path=triples,
                ddl_path=ddl,
                ontology_path=input,
                shacl_path=shacl,
                database=effective_db,
                output_dml=output_dml,
                region=region,
                staging_bucket=staging_bucket,
                key_width=key_width if key_width and key_width > 0 else None,
                model_name=model,
                multi_row=multi_row,
                multi_row_size=multi_row_size,
            )
        else:
            ok, loaded_dml_stmts, _, trip_msg = run_triple_loader(
                triples_path=triples,
                ddl_path=ddl,
                ontology_path=input,
                shacl_path=shacl,
                taxonomy_paths=tax_paths or None,
                database=effective_db,
                output_dml=output_dml,
                mcp_url=mcp_url,
                use_emulator=is_emu,
                emulator_host=emulator_host,
                model_name=model,
                multi_row=multi_row,
                multi_row_size=multi_row_size,
                batch_size=batch_size,
            )
        if ok:
            console.print(f"[bold green]✓ {trip_msg}[/bold green]")
        else:
            console.print(f"[yellow]Warning during RDF triples loading: {trip_msg}[/yellow]")

    # ----------------------------------------------------
    # Dynamic Mock Data & Live GQL Query Execution
    # ----------------------------------------------------
    if active_mode in ("all", "queries"):
        console.print("\n[bold cyan]─── Dynamic Data & GQL Query Verification ───[/bold cyan]")
        if not input or not effective_db:
            if active_mode == "queries":
                console.print("[bold red]Error:[/bold red] Both --input and --database (or --emulator) are required for query verification.")
                raise click.Abort()
            else:
                console.print("[yellow]Skipping: --input or --database not provided.[/yellow]")
        else:
            stem = os.path.basename(input)[:-4] if (input and input.endswith('.ttl')) else 'schema'
            out_dir = os.path.dirname(ddl) if ddl else "output"
            if not out_dir:
                out_dir = "output"
            query_report_file = output if active_mode == "queries" else os.path.join(out_dir, f"{stem}_query_report.md")
            all_passed, report_md = run_query_verification(
                ttl_path=input,
                ddl_path=ddl,
                database=effective_db,
                shacl_path=shacl,
                taxonomy_paths=tax_paths or None,
                mcp_url=mcp_url,
                model_name=model,
                output_report=query_report_file,
                use_emulator=is_emu,
                emulator_host=emulator_host,
                preloaded_dml_statements=loaded_dml_stmts,
            )
            expected_q = "5/5" if tax_paths else "4/4"
            status_str = f"SUCCESS ({expected_q} Queries Passed)" if all_passed else "WARNING (Some queries encountered issues)"
            status_color = "green" if all_passed else "yellow"
            console.print(f"[{status_color}]✓ Verification Complete: {status_str}[/{status_color}]")
            console.print(f"Executive query report saved to [bold cyan]{query_report_file}[/bold cyan]")


def _is_companion_taxonomy_filename(base_name: str) -> bool:
    """Returns True if a Turtle filename represents a companion SKOS taxonomy file rather than a standalone OWL ontology."""
    low = base_name.lower()
    return (
        low in ("taxonomy.ttl", "taxonomies.ttl")
        or low.endswith("_taxonomy.ttl")
        or low.endswith("_taxonomies.ttl")
        or "_taxonomy" in low
        or "_taxonomies" in low
        or "-taxonomy" in low
        or "-taxonomies" in low
    )


def discover_ontologies(dir_path: str) -> list[dict]:
    """Discovers all Turtle ontologies, companion SHACL shapes, companion SKOS taxonomies, and companion RDF triples in a directory or directory tree."""
    items = []
    
    # Check if direct flat directory (like evals/ontologies/)
    flat_ttls = sorted(glob.glob(os.path.join(dir_path, "*.ttl")))
    if flat_ttls:
        for uttl in flat_ttls:
            base_name = os.path.basename(uttl)
            if (
                base_name.endswith("_shacl.ttl")
                or base_name == "shacl.ttl"
                or base_name.endswith("_triples.ttl")
                or base_name == "triples.ttl"
                or _is_companion_taxonomy_filename(base_name)
            ):
                continue
            stem = base_name[:-4]
            companion_shacl = os.path.join(dir_path, f"{stem}_shacl.ttl")
            if not os.path.exists(companion_shacl):
                companion_shacl = None
            companion_triples = None
            for cand_t in (f"{stem}_triples.ttl", f"{stem}_triples.nt"):
                cand_p = os.path.join(dir_path, cand_t)
                if os.path.exists(cand_p):
                    companion_triples = cand_p
                    break
            companion_taxonomies: list[str] = []
            tax_candidates = [f"{stem}_taxonomy.ttl", f"{stem}_taxonomies.ttl"]
            if "ontology" in stem.lower():
                tax_candidates.append(re.sub(r"ontology", "taxonomies", stem, flags=re.IGNORECASE) + ".ttl")
                tax_candidates.append(re.sub(r"ontology", "taxonomy", stem, flags=re.IGNORECASE) + ".ttl")
            for cand_x in tax_candidates:
                cand_p = os.path.join(dir_path, cand_x)
                if os.path.exists(cand_p) and cand_p not in companion_taxonomies:
                    companion_taxonomies.append(cand_p)
            items.append({
                "name": stem,
                "stem": stem,
                "ttl": uttl,
                "shacl": companion_shacl,
                "taxonomies": companion_taxonomies,
                "triples": companion_triples,
                "is_unit": "eval" in dir_path.lower() or "test" in dir_path.lower()
            })
        return items

    # Check for domain subdirectories (like industry_ontologies/<domain>/)
    for entry in sorted(os.listdir(dir_path)):
        sub_dir = os.path.join(dir_path, entry)
        if os.path.isdir(sub_dir):
            ont_file = os.path.join(sub_dir, f"{entry}.ttl")
            if os.path.exists(ont_file):
                shacl_file = os.path.join(sub_dir, "shacl.ttl")
                triples_file = None
                for cand_t in ("triples.ttl", "triples.nt", f"{entry}_triples.ttl", f"{entry}_triples.nt"):
                    cand_p = os.path.join(sub_dir, cand_t)
                    if os.path.exists(cand_p):
                        triples_file = cand_p
                        break
                companion_taxonomies = []
                for cand_x in ("taxonomy.ttl", "taxonomies.ttl", f"{entry}_taxonomy.ttl", f"{entry}_taxonomies.ttl"):
                    cand_p = os.path.join(sub_dir, cand_x)
                    if os.path.exists(cand_p) and cand_p not in companion_taxonomies:
                        companion_taxonomies.append(cand_p)
                items.append({
                    "name": f"Example: {entry}",
                    "stem": entry,
                    "ttl": ont_file,
                    "shacl": shacl_file if os.path.exists(shacl_file) else None,
                    "taxonomies": companion_taxonomies,
                    "triples": triples_file,
                    "is_unit": False
                })
    return items


def cleanup_spanner_databases(
    databases: list[str], 
    instance_path: str | None = None, 
    auto_delete: bool = True,
    use_emulator: bool = False,
    emulator_host: str | None = None
):
    """Deletes temporary Spanner databases created during testing, or prints cleanup commands."""
    if not databases:
        return
        
    if use_emulator or os.getenv("SPANNER_EMULATOR_HOST"):
        project_id = DEFAULT_EMULATOR_PROJECT
        instance_id = DEFAULT_EMULATOR_INSTANCE
    elif instance_path:
        parts = instance_path.split("/")
        if len(parts) >= 4 and parts[0] == "projects" and parts[2] == "instances":
            project_id = parts[1]
            instance_id = parts[3]
        else:
            return
    else:
        return
        
    if auto_delete:
        console.print("\n[bold yellow]Cleaning up created test databases...[/bold yellow]")
        for db in databases:
            console.print(f"Deleting database [cyan]{db}[/cyan]...")
            success, msg = drop_spanner_database(
                project_id, 
                instance_id, 
                db,
                use_emulator=use_emulator,
                emulator_host=emulator_host
            )
            if success:
                console.print(f"  [green]✓ {db} deleted successfully.[/green]")
            else:
                console.print(f"  [red]✗ Failed to delete {db}: {rich_escape(str(msg))}[/red]")
        console.print("[bold green]✓ Database cleanup routine finished![/bold green]")
    else:
        console.print("\n[bold yellow]CLEANUP INSTRUCTIONS (Database Deletion Skipped):[/bold yellow]")
        console.print("Execute the following to delete created test databases:")
        console.print("```bash")
        for db in databases:
            console.print(f"gcloud spanner databases delete {db} --instance={instance_id} --project={project_id} --quiet")
        console.print("```")


@main.command("cleanup-databases")
@click.option("--instance", envvar="SPANNER_INSTANCE", help="Cloud Spanner instance path (projects/<project>/instances/<instance>).")
@click.option("--emulator/--no-emulator", default=False, envvar="USE_SPANNER_EMULATOR", help="Clean up databases on local Cloud Spanner Emulator.")
@click.option("--emulator-host", default=DEFAULT_EMULATOR_HOST, envvar="SPANNER_EMULATOR_HOST", help=f"Host/URL of local Cloud Spanner Emulator (default: {DEFAULT_EMULATOR_HOST}).")
@click.option("--prefix", default="rdf2lpg_", help="Prefix filter for temporary test databases (default: 'rdf2lpg_').")
@click.option("--all-temp/--no-all-temp", default=True, help="Automatically list and delete all temporary databases matching prefix.")
def cleanup_databases_cli(instance, emulator, emulator_host, prefix, all_temp):
    """Clean up all accumulated temporary test databases (e.g. rdf2lpg_* and t_*) from a Spanner instance or emulator."""
    is_emu = emulator or os.getenv("SPANNER_EMULATOR_HOST") is not None
    if is_emu:
        project_id = DEFAULT_EMULATOR_PROJECT
        instance_id = DEFAULT_EMULATOR_INSTANCE
        target_disp = f"Emulator ({emulator_host})"
    elif instance:
        parts = instance.split("/")
        if len(parts) >= 4 and parts[0] == "projects" and parts[2] == "instances":
            project_id = parts[1]
            instance_id = parts[3]
            target_disp = instance
        else:
            console.print(f"[bold red]Error:[/bold red] Invalid instance path: {instance}. Expected projects/<project>/instances/<instance>")
            raise click.Abort()
    else:
        console.print("[bold red]Error:[/bold red] Please provide --instance or use --emulator.")
        raise click.Abort()
        
    console.print(Panel.fit(
        f"[bold yellow]Spanner Temporary Database Pruner[/bold yellow]\n"
        f"Target Engine: [bold cyan]{target_disp}[/bold cyan]\n"
        f"Prefix Filter: {prefix}",
        title="Spanner Database Cleanup"
    ))
    
    with console.status(f"[cyan]Listing databases in {target_disp}..."):
        db_list, err = list_spanner_databases(
            project_id, 
            instance_id, 
            use_emulator=is_emu, 
            emulator_host=emulator_host
        )
        
    if err:
        console.print(f"[bold red]Error listing databases:[/bold red] {err}")
        raise click.Abort()
        
    matching_dbs = [d for d in db_list if d.startswith(prefix) or (prefix == "rdf2lpg_" and d.startswith("t_"))]
    if not matching_dbs:
        console.print(f"[green]No temporary databases matching prefix '{prefix}' (or legacy 't_') found. Total databases: {len(db_list)}/100.[/green]")
        return
        
    console.print(f"[yellow]Found [bold]{len(matching_dbs)}[/bold] temporary databases matching '{prefix}' or 't_' (Total on instance: {len(db_list)}/100).[/yellow]")
    
    if all_temp:
        with console.status(f"[cyan]Deleting {len(matching_dbs)} temporary databases..."):
            for i, db in enumerate(matching_dbs, 1):
                console.print(f"[{i}/{len(matching_dbs)}] Deleting [cyan]{db}[/cyan]...")
                success, msg = drop_spanner_database(project_id, instance_id, db)
                if success:
                    console.print(f"  [green]✓ {db} deleted.[/green]")
                else:
                    console.print(f"  [red]✗ Failed {db}: {msg}[/red]")
        console.print(f"[bold green]✓ Cleanup complete! Deleted {len(matching_dbs)} temporary databases.[/bold green]")
    else:
        console.print("Run with `--all-temp` to execute deletions.")


@main.command()
@click.option("--input", "-i", type=click.Path(exists=True), required=True, help="Path to input OWL/Turtle file or directory of ontologies.")
@click.option("--shacl", "-s", type=click.Path(exists=True), default=None, help="Path to optional SHACL shapes Turtle file.")
@click.option("--taxonomy", "-x", type=click.Path(exists=True), multiple=True, help="Path(s) to optional SKOS taxonomy Turtle file(s) (activates Unified SKOS 4-table pattern).")
@click.option("--output-taxonomy-dml", type=click.Path(), default=None, help="Optional path to save deterministic Unified SKOS seed SQL DML (default: <output_stem>_taxonomy_seed.sql when --taxonomy is given).")
@click.option("--triples", type=click.Path(exists=True), default=None, help="Optional path to RDF instance triples file (.ttl, .nt, .rdf, .jsonld) to load into Spanner after DDL creation.")
@click.option("--output-dml", type=click.Path(), default=None, help="Optional path to save generated SQL INSERT statements (.sql) from RDF triples.")
@click.option("--load-companion-triples/--no-load-companion-triples", default=False, help="In directory batch mode, automatically load companion triples files (*_triples.ttl or triples.ttl) if present.")
@click.option("--output", "-o", type=click.Path(), default=None, help="Path to output SQL file (or output directory in batch mode).")
@click.option("--report", "-r", type=click.Path(), default=None, help="Optional path to output executive semantic validation report.")
@click.option("--verify-queries/--no-verify-queries", default=False, help="Enable live data ingestion and GQL query verification.")
@click.option("--query-report", type=click.Path(), default=None, help="Optional path to output dynamic query execution report.")
@click.option("--instance", envvar="SPANNER_INSTANCE", help="Cloud Spanner instance path (projects/<project>/instances/<instance>).")
@click.option("--database", "--db", envvar="SPANNER_DATABASE", help="Full Cloud Spanner database resource path.")
@click.option("--cleanup/--no-cleanup", default=True, help="Automatically delete temporary test databases created during batch execution.")
@click.option("--bundle-examples/--no-bundle-examples", default=False, help="Bundle verified schemas & reports into domain folders.")
@click.option("--emulator/--no-emulator", default=False, envvar="USE_SPANNER_EMULATOR", help="Use local Cloud Spanner Emulator instead of Remote MCP.")
@click.option("--emulator-host", default=DEFAULT_EMULATOR_HOST, envvar="SPANNER_EMULATOR_HOST", help=f"Host/URL of local Cloud Spanner Emulator (default: {DEFAULT_EMULATOR_HOST}).")
@click.option("--mcp-url", "-u", default=DEFAULT_MCP_URL, envvar="SPANNER_REMOTE_MCP_URL", help="URL of Remote Spanner MCP Server.")
@click.option("--mcp-tool", "-t", envvar="SPANNER_MCP_TOOL_NAME", default="create_database", help="Name of tool on MCP server.")
@click.option("--self-correct/--no-self-correct", default=True, help="Enable self-correction loop.")
@click.option("--model", "-m", default=DEFAULT_GEMINI_MODEL, envvar="GEMINI_MODEL", help=f"Gemini model to use (default: {DEFAULT_GEMINI_MODEL}).")
def pipeline(input, shacl, taxonomy, output_taxonomy_dml, triples, output_dml, load_companion_triples, output, report, verify_queries, query_report, instance, database, cleanup, bundle_examples, emulator, emulator_host, mcp_url, mcp_tool, self_correct, model):
    """End-to-End: Translate OWL ontology, validate syntax via MCP/Emulator, self-correct if needed, load RDF triples, and generate reports."""
    is_emu = emulator or os.getenv("SPANNER_EMULATOR_HOST") is not None
    target_engine_disp = f"Emulator ({emulator_host})" if is_emu else "Remote MCP / Cloud Spanner"

    # ---------------------------------------------------------
    # Batch Execution Mode (When --input is a directory)
    # ---------------------------------------------------------
    if os.path.isdir(input):
        discovered = discover_ontologies(input)
        if not discovered:
            console.print(f"[yellow]No Turtle (.ttl) ontologies found in directory: {input}[/yellow]")
            return
            
        target_instance = instance
        if is_emu and not target_instance:
            target_instance = f"projects/{DEFAULT_EMULATOR_PROJECT}/instances/{DEFAULT_EMULATOR_INSTANCE}"
        elif not target_instance and database:
            parts = database.split("/")
            if len(parts) >= 4:
                target_instance = "/".join(parts[:4])
                
        console.print(Panel.fit(
            f"[bold green]Validation Run for Directory[/bold green]\n"
            f"Directory: {input}\n"
            f"Ontologies Discovered: {len(discovered)}\n"
            f"Target Engine: [bold cyan]{target_engine_disp}[/bold cyan]\n"
            f"Spanner Instance: {target_instance or 'N/A'}\n"
            f"Load Companion Triples: {load_companion_triples}\n"
            f"Verify Queries: {verify_queries}\n"
            f"Cleanup Databases: {cleanup}",
            title="Validation Run for Directory"
        ))
        
        results = []
        created_databases = []
        
        for item in discovered:
            stem = item["stem"]
            ttl_path = item["ttl"]
            shacl_path = item["shacl"]
            item_taxonomies = list(taxonomy) if taxonomy else item.get("taxonomies", [])
            item_triples = item.get("triples")
            is_unit = item["is_unit"]
            name = item["name"]
            
            category_dir = "evals" if is_unit else "industry_ontologies"
            os.makedirs(f"output/{category_dir}", exist_ok=True)
            
            out_schema = f"output/{category_dir}/{stem}_schema.sql"
            out_tax_dml = f"output/{category_dir}/{stem}_taxonomy_seed.sql"
            out_dml = f"output/{category_dir}/{stem}_dml.sql"
            out_report = f"output/{category_dir}/{stem}_validation_report.html"
            out_query_report = f"output/{category_dir}/{stem}_query_report.md"
            
            db_id = f"rdf2lpg_{uuid.uuid4().hex[:8]}"
            db_path = f"{target_instance}/databases/{db_id}" if target_instance else database
            if target_instance:
                created_databases.append(db_id)
                
            console.print(f"[blue]Processing [bold]{name}[/bold] -> DB: {db_id}...[/blue]")
            
            # Read TTL, SHACL, & optional SKOS Taxonomies
            with open(ttl_path, "r") as f:
                ttl_content = f.read()
            shacl_content = None
            if shacl_path and os.path.exists(shacl_path):
                with open(shacl_path, "r") as f:
                    shacl_content = f.read()
            tax_bundle, tax_raw_content, tax_summary = _load_taxonomy_context(item_taxonomies, shacl_content=shacl_content)
                    
            # 1. Translate
            with console.status(f"[yellow]Translating {stem}..."):
                current_ddl = translate_ontology(
                    ttl_content,
                    shacl_content=shacl_content,
                    model_name=model,
                    taxonomy_summary=tax_summary,
                )
                
            # 2. Validate & Self-Correct
            success = False
            attempts = 0
            err_msg = ""
            
            if db_path or is_emu:
                success, msg = validate_ddl(
                    current_ddl, 
                    mcp_url=mcp_url, 
                    mcp_tool="create_database", 
                    database=db_path,
                    use_emulator=is_emu,
                    emulator_host=emulator_host
                )
                if not success and self_correct:
                    max_attempts = 3
                    attempt = 1
                    current_error = msg
                    while attempt <= max_attempts and not success:
                        attempts = attempt
                        with console.status(f"[yellow]Self-correction attempt {attempt}/{max_attempts} for {stem}..."):
                            current_ddl = self_correct_ddl(
                                ttl_content,
                                current_ddl,
                                current_error,
                                shacl_content=shacl_content,
                                model_name=model,
                                taxonomy_summary=tax_summary,
                            )
                            exists, _ = check_database_existence(
                                mcp_url=mcp_url, 
                                mcp_tool="create_database", 
                                database=db_path,
                                use_emulator=is_emu,
                                emulator_host=emulator_host
                            )
                            active_tool = "update_database_schema" if exists else "create_database"
                            success, msg = validate_ddl(
                                current_ddl, 
                                mcp_url=mcp_url, 
                                mcp_tool=active_tool, 
                                database=db_path,
                                use_emulator=is_emu,
                                emulator_host=emulator_host
                            )
                        if not success:
                            current_error = msg
                            attempt += 1
                if not success:
                    err_msg = msg
            else:
                success = True
                
            # Save DDL & optional deterministic SKOS seed DML
            with open(out_schema, "w") as f:
                f.write(current_ddl)
            if tax_bundle and not tax_bundle.is_empty:
                _print_taxonomy_invariant_check(current_ddl, tax_bundle)
                write_taxonomy_seed_sql(tax_bundle, out_tax_dml)
                
            # 3. Semantic Audit
            sem_score = "N/A"
            if success:
                try:
                    with console.status(f"[yellow]Auditing semantics for {stem}..."):
                        rep = audit_spanner_schema(
                            ttl_content,
                            current_ddl,
                            shacl_content,
                            model_name=model,
                            taxonomy_content=tax_raw_content,
                            taxonomy_summary=tax_summary,
                        )
                    with open(out_report, "w") as f:
                        f.write(rep)
                    status, score = extract_validation_score(rep)
                    sem_score = f"{status} ({score})" if score != "N/A" else status
                except Exception:
                    sem_score = "Reviewed"

            # 3.5 Optional Companion RDF Triples Loading
            loaded_dml_stmts = None
            triples_status = "N/A"
            if success and load_companion_triples and item_triples:
                try:
                    t_ok, loaded_dml_stmts, t_row_counts, _ = run_triple_loader(
                        triples_path=item_triples,
                        ddl_path=out_schema,
                        ontology_path=ttl_path,
                        shacl_path=shacl_path,
                        taxonomy_paths=item_taxonomies or None,
                        database=db_path,
                        output_dml=out_dml,
                        mcp_url=mcp_url,
                        use_emulator=is_emu,
                        emulator_host=emulator_host,
                        model_name=model,
                    )
                    total_rows = sum(t_row_counts.values())
                    triples_status = f"PASS ({total_rows} rows)" if t_ok else f"WARN ({total_rows} rows)"
                except Exception as exc:
                    triples_status = f"ERROR ({exc})"
                    
            # 4. Dynamic Query Verification
            query_status = "N/A"
            if success and verify_queries and db_path:
                try:
                    with console.status(f"[cyan]Executing dynamic GQL queries for {stem}..."):
                        q_pass, _ = run_query_verification(
                            ttl_path=ttl_path,
                            ddl_path=out_schema,
                            database=db_path,
                            shacl_path=shacl_path,
                            taxonomy_paths=item_taxonomies or None,
                            mcp_url=mcp_url,
                            model_name=model,
                            output_report=out_query_report,
                            use_emulator=is_emu,
                            emulator_host=emulator_host,
                            preloaded_dml_statements=loaded_dml_stmts,
                        )
                    expected_q = "5/5" if item_taxonomies else "4/4"
                    query_status = f"PASS ({expected_q})" if q_pass else "WARN"
                except Exception:
                    query_status = "ERROR"
                    
            # Bundle into industry_ontologies/<domain>/ if requested
            if success and bundle_examples and not is_unit:
                domain_dir = os.path.dirname(ttl_path)
                shutil.copyfile(out_schema, os.path.join(domain_dir, f"{stem}_schema.sql"))
                if os.path.exists(out_tax_dml):
                    shutil.copyfile(out_tax_dml, os.path.join(domain_dir, f"{stem}_taxonomy_seed.sql"))
                if os.path.exists(out_report):
                    shutil.copyfile(out_report, os.path.join(domain_dir, f"{stem}_validation_report.html"))
                if verify_queries and os.path.exists(out_query_report):
                    shutil.copyfile(out_query_report, os.path.join(domain_dir, f"{stem}_query_report.md"))
                    
            status_str = "PASS" if success else "FAIL"
            results.append({
                "name": name,
                "status": status_str,
                "semantic_score": sem_score,
                "triples_status": triples_status,
                "query_status": query_status,
                "attempts": attempts,
                "report": out_report if success else err_msg
            })
            
            if success:
                extra_triples = f", Triples: {triples_status}" if load_companion_triples else ""
                console.print(f"[green]✓ {name} passed (Syntax: PASS, Semantics: {sem_score}{extra_triples})[/green]\n")
            else:
                console.print(f"[red]✗ {name} failed: {err_msg}[/red]\n")
                
        # Print Summary Table
        table = Table(title="Batch Spanner Graph Pipeline Summary")
        table.add_column("Ontology Target", style="cyan")
        table.add_column("DDL Syntax", style="bold")
        table.add_column("Semantic Score", justify="center", style="green")
        if load_companion_triples:
            table.add_column("RDF Triples", justify="center", style="cyan")
        if verify_queries:
            table.add_column("GQL Queries", justify="center", style="magenta")
        table.add_column("Correction Attempts", justify="right", style="magenta")
        table.add_column("Report / Details", style="dim")
        
        for r in results:
            status_style = "green" if r["status"] == "PASS" else "red"
            score_style = "bold green" if "%" in r["semantic_score"] and not r["semantic_score"].startswith("0") else "yellow"
            row = [
                r["name"],
                f"[{status_style}]{r['status']}[/{status_style}]",
                f"[{score_style}]{r['semantic_score']}[/{score_style}]",
            ]
            if load_companion_triples:
                row.append(r["triples_status"])
            if verify_queries:
                row.append(r["query_status"])
            row.extend([
                str(r["attempts"]),
                r["report"]
            ])
            table.add_row(*row)
            
        console.print(table)
        
        # Cleanup databases
        if (target_instance or is_emu) and created_databases:
            cleanup_spanner_databases(
                created_databases, 
                target_instance, 
                auto_delete=cleanup,
                use_emulator=is_emu,
                emulator_host=emulator_host
            )
        return

    # ---------------------------------------------------------
    # Single File Pipeline Execution Mode
    # ---------------------------------------------------------
    stem = os.path.splitext(os.path.basename(input))[0] if input.endswith('.ttl') else 'schema'
    if "eval" in input.lower() or "test" in input.lower():
        default_dir = "output/evals"
    elif "industry" in input.lower() or "example" in input.lower():
        default_dir = "output/industry_ontologies"
    else:
        default_dir = "output"
        
    tax_paths = list(taxonomy)
    target_output = output or os.path.join(default_dir, f"{stem}_schema.sql")
    target_taxonomy_dml = _derive_taxonomy_seed_path(target_output, output_taxonomy_dml) if tax_paths else None
    target_dml_output = output_dml or (os.path.join(default_dir, f"{stem}_dml.sql") if triples else None)
    target_report = report or os.path.join(default_dir, f"{stem}_validation_report.html")
    target_query_report = query_report or os.path.join(default_dir, f"{stem}_query_report.md")

    ctx = click.get_current_context()
    db_source = ctx.get_parameter_source('database') if ctx else None

    temp_db_created = False
    temp_db_id = None
    target_database = database
    if is_emu and (not target_database or db_source != click.core.ParameterSource.COMMANDLINE):
        temp_db_id = f"rdf2lpg_{uuid.uuid4().hex[:8]}"
        target_database = f"projects/{DEFAULT_EMULATOR_PROJECT}/instances/{DEFAULT_EMULATOR_INSTANCE}/databases/{temp_db_id}"
        temp_db_created = True
    elif instance and (not target_database or db_source != click.core.ParameterSource.COMMANDLINE):
        temp_db_id = f"rdf2lpg_{uuid.uuid4().hex[:8]}"
        target_database = f"{instance.rstrip('/')}/databases/{temp_db_id}"
        temp_db_created = True

    tax_display = ", ".join(tax_paths) if tax_paths else "None"
    console.print(Panel.fit(
        f"[bold green]Running End-to-End Spanner Graph Pipeline[/bold green]\n"
        f"Input: {input}\n"
        f"SHACL: {shacl or 'None'}\n"
        f"SKOS Taxonomies: {tax_display}\n"
        f"RDF Triples: {triples or 'None'}\n"
        f"Target Engine: [bold cyan]{target_engine_disp}[/bold cyan]\n"
        f"Output: {target_output}\n"
        f"Taxonomy Seed DML: {target_taxonomy_dml or 'N/A'}\n"
        f"Output DML: {target_dml_output or 'N/A'}\n"
        f"Report: {target_report}\n"
        f"Database: {target_database or 'N/A'}\n"
        f"Self-Correct: {self_correct}\n"
        f"Verify Queries: {verify_queries}",
        title="Spanner Graph Pipeline"
    ))
    
    # Ensure output parent directory exists
    output_dir = os.path.dirname(os.path.abspath(target_output))
    if output_dir:
        os.makedirs(output_dir, exist_ok=True)

    # 1. Parsing and local RDF Turtle pre-validation
    try:
        with console.status("[green]Parsing & pre-validating Turtle file locally..."):
            stats = validate_rdf_file(input)
        console.print(f"[green]✓ Local validation successful![/green] (Found {stats['triples']} triples, {stats['classes_count']} classes, {stats['properties_count']} properties)")
    except Exception as e:
        console.print(f"[bold red]Error during parsing:[/bold red] {e}")
        raise click.Abort()
        
    shacl_content = None
    if shacl:
        try:
            with console.status("[green]Parsing & pre-validating SHACL file locally..."):
                shacl_stats = validate_rdf_file(shacl)
            console.print(f"[green]✓ SHACL validation successful![/green] (Found {shacl_stats['triples']} triples)")
            
            with open(shacl, "r") as f:
                shacl_content = f.read()
        except Exception as e:
            console.print(f"[bold red]Error during SHACL parsing:[/bold red] {e}")
            raise click.Abort()

    tax_bundle = None
    tax_raw_content = None
    tax_summary = None
    if tax_paths:
        try:
            with console.status("[green]Parsing & summarizing SKOS taxonomy file(s) locally..."):
                tax_bundle, tax_raw_content, tax_summary = _load_taxonomy_context(tax_paths, shacl_content=shacl_content)
            if tax_bundle and not tax_bundle.is_empty:
                console.print(
                    f"[green]✓ SKOS taxonomy validation successful![/green] "
                    f"(Found {len(tax_bundle.schemes)} schemes, {len(tax_bundle.concepts)} concepts, "
                    f"{len(tax_bundle.broader_edges)} broader edges, {len(tax_bundle.related_edges)} related links)"
                )
            else:
                console.print("[yellow]Warning: No skos:ConceptScheme / skos:Concept triples found in --taxonomy file(s). Proceeding without Unified SKOS tables.[/yellow]")
        except Exception as e:
            console.print(f"[bold red]Error during SKOS taxonomy parsing:[/bold red] {e}")
            raise click.Abort()

    with open(input, "r") as f:
        ttl_content = f.read()

    def _emit_taxonomy_seed_if_needed(final_ddl: str):
        _print_edge_coverage_check(final_ddl)
        if tax_bundle and not tax_bundle.is_empty and target_taxonomy_dml:
            _print_taxonomy_invariant_check(final_ddl, tax_bundle)
            _, tax_counts = write_taxonomy_seed_sql(tax_bundle, target_taxonomy_dml)
            total_tax_rows = sum(tax_counts.values())
            console.print(
                f"[bold green]✓ Deterministic SKOS seed DML ({total_tax_rows} rows) saved to {target_taxonomy_dml}[/bold green]"
            )
        
    # Pre-validation: Verify database state before translating
    if target_database and not temp_db_created and (mcp_url or is_emu):
        with console.status(f"[cyan]Verifying target database state on {target_engine_disp}..."):
            exists, err = check_database_existence(
                mcp_url=mcp_url, 
                mcp_tool=mcp_tool, 
                database=target_database,
                use_emulator=is_emu,
                emulator_host=emulator_host
            )
            if err:
                console.print(f"[yellow]Pre-validation warning: Could not verify database state ({err}). Proceeding...[/yellow]")
            elif exists is not None:
                if mcp_tool == "create_database" and exists:
                    console.print(f"[bold red]Error:[/bold red] Database already exists: {target_database}.\nChoose a new database ID or use the 'update_database_schema' tool.")
                    raise click.Abort()
                elif mcp_tool == "update_database_schema" and not exists:
                    console.print(f"[bold red]Error:[/bold red] Database does not exist: {target_database}.\nCreate the database first or use the 'create_database' tool.")
                    raise click.Abort()
        
    # 2. Translate Turtle Ontology into Cloud Spanner DDL using Gemini
    try:
        with console.status(f"[yellow]Calling Gemini API ({model}) for translation..."):
            ddl = translate_ontology(
                ttl_content,
                shacl_content=shacl_content,
                model_name=model,
                taxonomy_summary=tax_summary,
            )
    except Exception as e:
        console.print(f"[bold red]Error during translation:[/bold red] {e}")
        raise click.Abort()
        
    # 3. Validation execution via MCP Server or Emulator
    if not mcp_url and not is_emu:
        with open(target_output, "w") as f:
            f.write(ddl)
        console.print(f"[yellow]! Validation skipped (no MCP or Emulator configuration provided). Saved DDL to {target_output}[/yellow]")
        _emit_taxonomy_seed_if_needed(ddl)
        if triples:
            run_triple_loader(
                triples_path=triples,
                ddl_path=target_output,
                ontology_path=input,
                shacl_path=shacl,
                taxonomy_paths=tax_paths or None,
                database=None,
                output_dml=target_dml_output,
                model_name=model,
            )
        return
        
    def _generate_reports(target_ddl):
        if target_report:
            try:
                with console.status("[yellow]Auditing schema & generating semantic validation report..."):
                    rep = audit_spanner_schema(
                        ttl_content,
                        target_ddl,
                        shacl_content,
                        model_name=model,
                        taxonomy_content=tax_raw_content,
                        taxonomy_summary=tax_summary,
                    )
                rep_dir = os.path.dirname(os.path.abspath(target_report))
                if rep_dir:
                    os.makedirs(rep_dir, exist_ok=True)
                with open(target_report, "w") as f:
                    f.write(rep)
                status, score = extract_validation_score(rep)
                status_color = "green" if status == "PASS" else ("yellow" if status == "WARN" else "red")
                console.print(f"[{status_color}]✓ Semantic Validation Report generated: {status} ({score}) -> {target_report}[/{status_color}]")
            except Exception as ex:
                console.print(f"[yellow]Warning: Could not generate semantic report: {ex}[/yellow]")

        loaded_dml_stmts = None
        if triples:
            try:
                console.print("\n[bold cyan]─── RDF Triples Ingestion ───[/bold cyan]")
                t_ok, loaded_dml_stmts, _, trip_msg = run_triple_loader(
                    triples_path=triples,
                    ddl_path=target_output,
                    ontology_path=input,
                    shacl_path=shacl,
                    taxonomy_paths=tax_paths or None,
                    database=target_database,
                    output_dml=target_dml_output,
                    mcp_url=mcp_url,
                    use_emulator=is_emu,
                    emulator_host=emulator_host,
                    model_name=model,
                )
                if t_ok:
                    console.print(f"[bold green]✓ {trip_msg}[/bold green]")
                else:
                    console.print(f"[yellow]Warning during RDF triples loading: {trip_msg}[/yellow]")
            except Exception as ex:
                console.print(f"[yellow]Warning: Could not load RDF triples: {ex}[/yellow]")
                
        if verify_queries and target_database:
            try:
                rep_dir = os.path.dirname(os.path.abspath(target_query_report))
                if rep_dir:
                    os.makedirs(rep_dir, exist_ok=True)
                all_passed, _ = run_query_verification(
                    ttl_path=input,
                    ddl_path=target_output,
                    database=target_database,
                    shacl_path=shacl,
                    taxonomy_paths=tax_paths or None,
                    mcp_url=mcp_url,
                    model_name=model,
                    output_report=target_query_report,
                    use_emulator=is_emu,
                    emulator_host=emulator_host,
                    preloaded_dml_statements=loaded_dml_stmts,
                )
                status_str = "SUCCESS" if all_passed else "WARNING (Some queries failed)"
                status_color = "green" if all_passed else "yellow"
                console.print(f"[{status_color}]✓ Dynamic GQL Query Verification Complete: {status_str} -> {target_query_report}[/{status_color}]")
            except Exception as ex:
                console.print(f"[yellow]Warning: Could not execute query verification: {ex}[/yellow]")

    try:
        # Run first validation pass
        with console.status(f"[cyan]Connecting to {target_engine_disp} and executing DDL..."):
            success, msg = validate_ddl(
                ddl, 
                mcp_url=mcp_url, 
                mcp_tool=mcp_tool, 
                database=target_database,
                use_emulator=is_emu,
                emulator_host=emulator_host
            )
            
        if success:
            with open(target_output, "w") as f:
                f.write(ddl)
            console.print(f"[bold green]✓ DDL validation successful![/bold green] Saved verified DDL to {target_output}")
            _emit_taxonomy_seed_if_needed(ddl)
            _generate_reports(ddl)
            if temp_db_created and (instance or is_emu):
                cleanup_spanner_databases(
                    [temp_db_id], 
                    instance, 
                    auto_delete=cleanup,
                    use_emulator=is_emu,
                    emulator_host=emulator_host
                )
            return
            
        # If validation fails, proceed to error logging and self-correction
        console.print(f"[bold red]✗ Initial DDL validation failed![/bold red]")
        console.print(f"[red]Error Message:[/red]\n{msg}")
        
        telemetry = {
            "ontology_file": input,
            "ontology_content": ttl_content,
            "initial_ddl": ddl,
            "initial_error": msg,
            "correction_attempts": [],
            "final_status": "FAILURE",
            "final_ddl": ddl
        }
        if shacl:
            telemetry["shacl_file"] = shacl
            telemetry["shacl_content"] = shacl_content
        if tax_paths:
            telemetry["taxonomy_files"] = tax_paths
        
        if not self_correct:
            with open(target_output, "w") as f:
                f.write(ddl)
            console.print(f"[yellow]Self-correction disabled. Saved invalid DDL to {target_output}[/yellow]")
            if temp_db_created and (instance or is_emu):
                cleanup_spanner_databases(
                    [temp_db_id], 
                    instance, 
                    auto_delete=cleanup,
                    use_emulator=is_emu,
                    emulator_host=emulator_host
                )
            raise click.Abort()
            
        # 4. Self-correction loop
        max_attempts = 3
        attempt = 1
        current_ddl = ddl
        current_error = msg
        
        while attempt <= max_attempts:
            console.print(f"\n[bold yellow]Starting Self-Correction Attempt {attempt}/{max_attempts}...[/bold yellow]")
            
            with console.status(f"[yellow]Requesting correction from Gemini..."):
                current_ddl = self_correct_ddl(
                    ttl_content,
                    current_ddl,
                    current_error,
                    shacl_content=shacl_content,
                    model_name=model,
                    taxonomy_summary=tax_summary,
                )
                
            console.print(f"[yellow]Executing corrected DDL...[/yellow]")
            with console.status(f"[cyan]Re-validating corrected DDL on {target_engine_disp}..."):
                if mcp_tool == "create_database" and target_database:
                    exists, _ = check_database_existence(
                        mcp_url=mcp_url, 
                        mcp_tool=mcp_tool, 
                        database=target_database,
                        use_emulator=is_emu,
                        emulator_host=emulator_host
                    )
                    active_tool = "update_database_schema" if exists else "create_database"
                else:
                    active_tool = mcp_tool
                success, msg = validate_ddl(
                    current_ddl, 
                    mcp_url=mcp_url, 
                    mcp_tool=active_tool, 
                    database=target_database,
                    use_emulator=is_emu,
                    emulator_host=emulator_host
                )
                
            attempt_info = {
                "attempt": attempt,
                "corrected_ddl": current_ddl,
                "error": msg if not success else None
            }
            telemetry["correction_attempts"].append(attempt_info)
                
            if success:
                with open(target_output, "w") as f:
                    f.write(current_ddl)
                console.print(f"[bold green]✓ Self-correction successful! DDL is now valid.[/bold green] Saved verified DDL to {target_output}")
                
                telemetry["final_status"] = "SUCCESS"
                telemetry["final_ddl"] = current_ddl
                save_telemetry(input, telemetry)
                _emit_taxonomy_seed_if_needed(current_ddl)
                _generate_reports(current_ddl)
                if temp_db_created and (instance or is_emu):
                    cleanup_spanner_databases(
                        [temp_db_id], 
                        instance, 
                        auto_delete=cleanup,
                        use_emulator=is_emu,
                        emulator_host=emulator_host
                    )
                return
                
            console.print(f"[bold red]✗ Corrected DDL validation failed![/bold red]")
            console.print(f"[red]Error Message:[/red]\n{msg}")
            current_error = msg
            attempt += 1
            
        with open(target_output, "w") as f:
            f.write(current_ddl)
        console.print(f"[bold red]✗ Failed to generate a valid schema after {max_attempts} correction attempts.[/bold red] Saved last attempt to {target_output}")
        
        telemetry["final_status"] = "FAILURE"
        telemetry["final_ddl"] = current_ddl
        save_telemetry(input, telemetry)
        if temp_db_created and (instance or is_emu):
            cleanup_spanner_databases(
                [temp_db_id], 
                instance, 
                auto_delete=cleanup,
                use_emulator=is_emu,
                emulator_host=emulator_host
            )
        raise click.Abort()
        
    except Exception as e:
        console.print(f"[bold red]Error during pipeline execution:[/bold red] {e}")
        if temp_db_created and (instance or is_emu):
            cleanup_spanner_databases(
                [temp_db_id], 
                instance, 
                auto_delete=cleanup,
                use_emulator=is_emu,
                emulator_host=emulator_host
            )
        raise click.Abort()


@main.command("generate-data")
@click.option("--ddl", "-d", type=click.Path(exists=True), required=True, help="Path to Cloud Spanner DDL file (.sql).")
@click.option("--shacl", "-s", type=click.Path(exists=True), default=None, help="Optional SHACL shapes file (.ttl) for cross-table invariant synthesis.")
@click.option("--seed-sql", "--taxonomy-seed", "seed_sql", type=click.Path(exists=True), default=None, help="Optional external seed SQL file for pre-seeded lookup/taxonomy tables (auto-discovered if sibling *_seed.sql exists).")
@click.option("--force-reseed", "--force-reseed-taxonomy", "force_reseed", is_flag=True, default=False, help="Re-apply external seed SQL even if pre-seeded tables already contain rows.")
@click.option("--preseeded-tables", default=None, help="Optional comma-separated list of externally pre-seeded table names already populated in Spanner.")
@click.option("--blueprint", "-b", type=click.Path(exists=True), default=None, help="Path to cached Domain Generation Blueprint JSON (skips LLM call).")
@click.option("--save-blueprint", type=click.Path(), default=None, help="Save the verified Domain Generation Blueprint JSON for zero-LLM reuse.")
@click.option("--no-llm", is_flag=True, default=False, help="Use deterministic pure-DDL heuristic Blueprint with zero LLM calls.")
@click.option("--model", "-m", default=DEFAULT_GEMINI_MODEL, envvar="GEMINI_MODEL", help=f"Gemini model for 1-shot Blueprint synthesis (default: {DEFAULT_GEMINI_MODEL}).")
@click.option("--database", "--db", envvar="SPANNER_DATABASE", default=None, help="Full Cloud Spanner database path: projects/<P>/instances/<I>/databases/<D>.")
@click.option("--instance", envvar="SPANNER_INSTANCE", default=None, help="Cloud Spanner instance path (projects/<P>/instances/<I>) to create an ephemeral test DB.")
@click.option("--create-db", is_flag=True, default=False, help="Create the target database with --ddl if it does not already exist.")
@click.option("--apply-ddl", is_flag=True, default=False, help="Apply --ddl to an existing empty database before loading.")
@click.option("--emulator/--no-emulator", default=False, envvar="USE_SPANNER_EMULATOR", help="Target local Cloud Spanner Emulator.")
@click.option("--emulator-host", default=DEFAULT_EMULATOR_HOST, envvar="SPANNER_EMULATOR_HOST", help=f"Host/URL of local Cloud Spanner Emulator (default: {DEFAULT_EMULATOR_HOST}).")
@click.option("--waves", type=int, default=10, help="Number of connected subgraph waves to generate (default: 10).")
@click.option("--target-rows", type=int, default=None, help="Generate waves until approximately this many total rows are written.")
@click.option("--continuous", is_flag=True, default=False, help="Stream continuously until Ctrl-C (finishes active ACID commit cleanly -> 0 orphans).")
@click.option("--waves-per-tx", type=int, default=None, help="Waves packed per atomic ACID commit (default: auto-tuned from Wave #1 up to 12,000 cells/tx).")
@click.option("--workers", type=int, default=1, help="Parallel worker threads for high-throughput ACID loading (default: 1).")
@click.option("--interval", type=float, default=0.0, help="Seconds to pause between commits (default: 0.0).")
@click.option("--seed", type=int, default=None, help="Deterministic PRNG seed for reproducible generation.")
@click.option("--output-sql", "-o", type=click.Path(), default=None, help="Export offline compacted GoogleSQL INSERT OR UPDATE file instead of committing to Spanner.")
@click.option("--export-script", type=click.Path(), default=None, help="Export a self-contained zero-Gemini standalone Python loader (+ requirements.txt).")
@click.option("--dry-run", is_flag=True, default=False, help="Generate in-memory and report counts without touching Spanner.")
@click.option("--verify", is_flag=True, default=False, help="Run zero-orphan SQL checks, table COUNT(*), and live GQL queries after ingestion.")
@click.option("--cleanup/--no-cleanup", default=True, help="Auto-delete ephemeral test DB created via --instance (default: enabled).")
@click.option("--max-heal", type=int, default=5, help="Max 1-table self-healing retries on Wave #1 constraint errors (default: 5).")
def generate_data(
    ddl,
    shacl,
    seed_sql,
    force_reseed,
    preseeded_tables,
    blueprint,
    save_blueprint,
    no_llm,
    model,
    database,
    instance,
    create_db,
    apply_ddl,
    emulator,
    emulator_host,
    waves,
    target_rows,
    continuous,
    waves_per_tx,
    workers,
    interval,
    seed,
    output_sql,
    export_script,
    dry_run,
    verify,
    cleanup,
    max_heal,
):
    """Generate and load scalable, zero-orphan synthetic graph data from any Cloud Spanner DDL."""
    is_emu = emulator or os.getenv("SPANNER_EMULATOR_HOST") is not None
    temp_db_id = None
    temp_db_created = False
    target_db = database
    effective_create_db = create_db
    explicit_preseeded = (
        [t.strip() for t in preseeded_tables.split(",") if t.strip()]
        if preseeded_tables
        else None
    )

    # Resolve ephemeral test DB when --instance is passed without --database (and not offline-only)
    offline_only = dry_run or bool(output_sql)
    if not offline_only and not target_db:
        if instance:
            inst_clean = instance.strip("/")
            temp_db_id = f"rdf2lpg_dg_{uuid.uuid4().hex[:8]}"
            target_db = f"{inst_clean}/databases/{temp_db_id}"
            effective_create_db = True
            temp_db_created = True
        elif is_emu:
            temp_db_id = f"rdf2lpg_dg_{uuid.uuid4().hex[:8]}"
            target_db = f"projects/{DEFAULT_EMULATOR_PROJECT}/instances/{DEFAULT_EMULATOR_INSTANCE}/databases/{temp_db_id}"
            effective_create_db = True
            temp_db_created = True

    mode_desc = (
        f"Offline SQL ({output_sql})"
        if output_sql
        else ("Dry-Run (In-Memory)" if (dry_run or not target_db) else (f"Emulator ({emulator_host})" if is_emu else "Cloud Spanner REST v1 (Atomic ACID)"))
    )
    bp_desc = (
        f"Cached JSON ({blueprint})"
        if blueprint
        else ("Deterministic Heuristic (--no-llm)" if no_llm else f"1-Shot Gemini ({model})")
    )
    scale_desc = (
        "Continuous streaming (Ctrl-C safe)"
        if continuous
        else (f"Target ~{target_rows:,} rows" if target_rows else f"{waves:,} waves")
    )

    console.print(
        Panel.fit(
            f"[bold cyan]Scalable Zero-Orphan Spanner Graph Data Generator[/bold cyan]\n"
            f"DDL File: {ddl}\n"
            f"Blueprint Mode: [bold]{bp_desc}[/bold]\n"
            f"Target Mode: [bold green]{mode_desc}[/bold green]\n"
            f"Database: {target_db or 'N/A'}\n"
            f"Scale: {scale_desc} | waves/tx={waves_per_tx or 'auto'} | workers={workers}",
            title="Spanner Data Generator",
        )
    )

    try:
        res = run_data_generator(
            ddl_path=ddl,
            database=target_db,
            seed_sql=seed_sql,
            force_reseed=force_reseed,
            preseeded_tables=explicit_preseeded,
            shacl_path=shacl,
            blueprint_path=blueprint,
            save_blueprint=save_blueprint,
            no_llm=no_llm,
            model_name=model,
            create_db=effective_create_db,
            apply_ddl=apply_ddl,
            use_emulator=is_emu,
            emulator_host=emulator_host,
            waves=waves,
            target_rows=target_rows,
            continuous=continuous,
            waves_per_tx=waves_per_tx,
            workers=workers,
            interval=interval,
            seed=seed,
            output_sql=output_sql,
            export_script=export_script,
            dry_run=dry_run,
            verify=verify,
            max_heal_attempts=max_heal,
        )
        if not res.get("ok"):
            raise click.Abort()
    except click.Abort:
        raise
    except Exception as exc:
        console.print(f"[bold red]Error during data generation:[/bold red] {rich_escape(str(exc))}")
        raise click.Abort()
    finally:
        if temp_db_created and temp_db_id and (instance or is_emu):
            cleanup_spanner_databases(
                [temp_db_id],
                instance,
                auto_delete=cleanup,
                use_emulator=is_emu,
                emulator_host=emulator_host,
            )


if __name__ == "__main__":
    main()
