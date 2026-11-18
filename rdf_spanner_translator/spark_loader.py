"""Cloud-Scale Orchestrator for Dataproc Serverless Spark RDF N-Triples Ingestion.

Manages control-plane pre-flight, deterministic + LLM schema mapping manifest generation,
optional PK/FK column widening, Dataproc Serverless PySpark batch submission and monitoring,
and server-side GCS tree composition of globally sorted GoogleSQL DML shards.
"""

from __future__ import annotations

import json
import os
import re
import shutil
import subprocess
import tempfile
import time
import uuid
from typing import Any

from rich.console import Console

from rdf_spanner_translator.config import DEFAULT_GEMINI_MODEL
from rdf_spanner_translator.triple_loader import (
    ParsedSpannerDDL,
    _topological_sort_tables,
    generate_schema_mapping_spec,
    parse_spanner_ddl,
)
from rdf_spanner_translator.validator import (
    apply_ddl_on_spanner_rest,
    get_database_ddl_on_spanner_rest,
)

console = Console()

SPARK_SPANNER_CONNECTOR_JAR = "gs://spark-lib/spanner/spark-3.5-spanner-1.5.1.jar"
DATAPROC_RUNTIME_VERSION = "2.3"

_GCS_URI_RE = re.compile(r"^gs://([a-z0-9][a-z0-9._-]{1,220}[a-z0-9])(?:/([^\x00-\x1f]*))?$")
_SPANNER_DB_RE = re.compile(
    r"^projects/([a-z][a-z0-9-]{4,29})/instances/([a-z][a-z0-9-]{0,62})/databases/([a-z][a-z0-9_-]{0,62})$"
)
_GCP_REGION_RE = re.compile(r"^[a-z]+-[a-z]+[0-9]+$")
_BATCH_ID_RE = re.compile(r"^[a-z0-9][a-z0-9-]{2,61}[a-z0-9]$")


# =============================================================================
# 1. VALIDATION & ATTRIBUTION HELPERS
# =============================================================================

def is_gcs_uri(path_or_uri: str | None) -> bool:
    """Returns True if the given string is a gs:// Cloud Storage URI."""
    return bool(path_or_uri and path_or_uri.strip().startswith("gs://"))


def validate_gcs_uri(uri: str) -> tuple[str, str]:
    """Validates a gs://bucket[/object] URI and returns (bucket_name, object_path)."""
    cleaned = uri.strip()
    m = _GCS_URI_RE.match(cleaned)
    if not m:
        raise ValueError(f"Invalid Google Cloud Storage URI: {uri!r}")
    bucket = m.group(1)
    obj_path = (m.group(2) or "").strip("/")
    if ".." in obj_path.split("/"):
        raise ValueError(f"Path traversal sequence rejected in GCS URI: {uri!r}")
    return bucket, obj_path


def parse_spanner_database_uri(database: str) -> tuple[str, str, str]:
    """Parses projects/<project>/instances/<instance>/databases/<db> into a 3-tuple."""
    cleaned = database.strip().strip("/")
    m = _SPANNER_DB_RE.match(cleaned)
    if not m:
        raise ValueError(
            f"Invalid Cloud Spanner database resource path: {database!r}. "
            "Expected format: projects/<PROJECT>/instances/<INSTANCE>/databases/<DATABASE>"
        )
    return m.group(1), m.group(2), m.group(3)


def validate_gcp_region(region: str) -> str:
    """Validates a GCP region identifier (e.g. europe-west1, us-central1)."""
    cleaned = region.strip().lower()
    if not _GCP_REGION_RE.match(cleaned):
        raise ValueError(f"Invalid GCP region format: {region!r}")
    return cleaned


def _resolve_gcloud_binary() -> str:
    """Resolves the absolute path to the gcloud CLI binary."""
    gcloud_bin = shutil.which("gcloud")
    if not gcloud_bin:
        raise RuntimeError("Google Cloud SDK ('gcloud') was not found on PATH.")
    return gcloud_bin


def _build_gcloud_env(include_gcs_skill_tag: bool = False) -> dict[str, str]:
    """Builds subprocess environment with mandatory Data Cloud & GCS skill attribution."""
    env = os.environ.copy()
    existing = env.get("CLOUDSDK_METRICS_ENVIRONMENT", "").strip()
    tags = ["datacloud.antigravity"]
    if include_gcs_skill_tag:
        tags.append("gcs-skills gcs-skills/1.0 (skill:google-cloud-storage-basics)")
    combined = " ".join(([existing] if existing else []) + tags)
    env["CLOUDSDK_METRICS_ENVIRONMENT"] = combined
    return env


def _run_gcloud(
    args: list[str],
    include_gcs_skill_tag: bool = False,
    timeout: float = 120.0,
) -> subprocess.CompletedProcess[str]:
    """Executes gcloud safely without shell=True and with resource attribution."""
    gcloud_bin = _resolve_gcloud_binary()
    return subprocess.run(
        [gcloud_bin, *args],
        capture_output=True,
        text=True,
        env=_build_gcloud_env(include_gcs_skill_tag=include_gcs_skill_tag),
        timeout=timeout,
        check=False,
    )


def discover_gcp_project_and_region(
    explicit_project: str | None = None,
    explicit_region: str | None = None,
    database: str | None = None,
) -> tuple[str, str]:
    """Resolves active GCP project ID and region from explicit args, Spanner DB path, env, or gcloud config."""
    project_id = explicit_project or os.getenv("GOOGLE_CLOUD_PROJECT") or os.getenv("GCP_PROJECT_ID")
    if not project_id and database:
        try:
            project_id, _, _ = parse_spanner_database_uri(database)
        except ValueError:
            pass
    if not project_id:
        res = _run_gcloud(["config", "get-value", "project"], timeout=15.0)
        val = res.stdout.strip()
        if res.returncode == 0 and val and val != "(unset)":
            project_id = val

    if not project_id:
        raise RuntimeError(
            "Unable to determine GCP Project ID. Set --project / GOOGLE_CLOUD_PROJECT or pass --database."
        )

    region = (
        explicit_region
        or os.getenv("GOOGLE_CLOUD_REGION")
        or os.getenv("DATAPROC_REGION")
    )
    if not region:
        for prop in ("dataproc/region", "compute/region"):
            res = _run_gcloud(["config", "get-value", prop], timeout=15.0)
            val = res.stdout.strip()
            if res.returncode == 0 and val and val != "(unset)":
                region = val
                break

    if not region:
        region = "europe-west1"

    return project_id.strip(), validate_gcp_region(region)


# =============================================================================
# 2. DDL KEY-WIDTH ALIGNMENT & SERIALIZATION
# =============================================================================

def widen_ddl_key_columns(ddl_content: str, min_key_length: int = 512) -> str:
    """Widens narrow STRING(N) Primary Key and Foreign Key columns (where N < min_key_length)
    across all CREATE TABLE statements so long natural RDF/telecom IDs are stored verbatim.
    """
    if min_key_length <= 0:
        return ddl_content

    parsed = parse_spanner_ddl(ddl_content)
    key_columns: set[str] = set()
    for t_def in parsed.tables.values():
        key_columns.update(t_def.primary_keys)
        for fk in t_def.foreign_keys:
            key_columns.update(fk.columns)
    for ed in parsed.edge_defs:
        key_columns.update(ed.source_keys)
        key_columns.update(ed.dest_keys)

    def _replace_col_len(match: re.Match[str]) -> str:
        indent, col_raw, cur_len_str = match.group(1), match.group(2), match.group(3)
        col_clean = col_raw.strip("`")
        cur_len = int(cur_len_str)
        if col_clean in key_columns and cur_len < min_key_length:
            return f"{indent}{col_raw} STRING({min_key_length})"
        return match.group(0)

    col_pattern = re.compile(r"^(\s*)(`?\w+`?)\s+STRING\s*\(\s*(\d+)\s*\)", re.IGNORECASE | re.MULTILINE)
    return col_pattern.sub(_replace_col_len, ddl_content)


def serialize_parsed_ddl(parsed_ddl: ParsedSpannerDDL) -> dict[str, dict[str, Any]]:
    """Serializes ParsedSpannerDDL TableDefs into JSON-compatible dicts for the Spark job manifest."""
    out: dict[str, dict[str, Any]] = {}
    for t_name, t_def in parsed_ddl.tables.items():
        cols_dict: dict[str, dict[str, Any]] = {}
        col_order: list[str] = []
        for c_name, c_def in t_def.columns.items():
            col_order.append(c_name)
            cols_dict[c_name] = {
                "name": c_def.name,
                "sql_type": c_def.sql_type,
                "is_array": c_def.is_array,
                "max_length": c_def.max_length,
                "not_null": c_def.not_null,
                "is_generated": c_def.is_generated,
                "default_expr": c_def.default_expr,
                "allowed_values": list(c_def.allowed_values),
            }
        out[t_name] = {
            "name": t_def.name,
            "column_order": col_order,
            "columns": cols_dict,
            "primary_keys": list(t_def.primary_keys),
            "interleaved_parent": t_def.interleaved_parent,
            "foreign_keys": [
                {
                    "columns": list(fk.columns),
                    "ref_table": fk.ref_table,
                    "ref_columns": list(fk.ref_columns),
                }
                for fk in t_def.foreign_keys
            ],
            "no_self_loop_pairs": [list(pair) for pair in t_def.no_self_loop_pairs],
        }
    return out


# =============================================================================
# 3. GCS STAGING, EMBEDDED TBOX SAMPLING & SERVER-SIDE TREE COMPOSE
# =============================================================================

def _sample_embedded_tbox_from_gcs(triples_gcs_uri: str, project_id: str, max_bytes: int = 524288) -> str:
    """Reads the first max_bytes (default 512 KB) of a GCS .nt/.ttl file to extract embedded TBox headers."""
    validate_gcs_uri(triples_gcs_uri)
    res = _run_gcloud(
        [
            "storage",
            "cat",
            f"--range=0-{max_bytes - 1}",
            triples_gcs_uri,
            f"--project={project_id}",
        ],
        include_gcs_skill_tag=True,
        timeout=60.0,
    )
    if res.returncode != 0:
        raise RuntimeError(f"Failed to read header sample from {triples_gcs_uri}: {res.stderr.strip()}")
    # Drop potentially truncated final line
    lines = res.stdout.splitlines()
    if len(lines) > 1 and not lines[-1].rstrip().endswith("."):
        lines = lines[:-1]
    return "\n".join(lines)


def _upload_local_file_to_gcs(local_path: str, dest_gcs_uri: str, project_id: str) -> None:
    """Uploads a local file to GCS via gcloud storage cp."""
    validate_gcs_uri(dest_gcs_uri)
    res = _run_gcloud(
        ["storage", "cp", local_path, dest_gcs_uri, f"--project={project_id}"],
        include_gcs_skill_tag=True,
        timeout=600.0,
    )
    if res.returncode != 0:
        raise RuntimeError(f"Failed to upload {local_path} to {dest_gcs_uri}: {res.stderr.strip()}")


def _read_gcs_text_object(gcs_uri: str, project_id: str) -> str:
    """Reads a small text/JSON object from GCS via gcloud storage cat."""
    validate_gcs_uri(gcs_uri)
    res = _run_gcloud(
        ["storage", "cat", gcs_uri, f"--project={project_id}"],
        include_gcs_skill_tag=True,
        timeout=60.0,
    )
    if res.returncode != 0:
        raise RuntimeError(f"Failed to read {gcs_uri}: {res.stderr.strip()}")
    return res.stdout


def compose_ordered_dml_on_gcs(
    shard_directories: list[str],
    dest_dml_gcs_uri: str,
    project_id: str,
    source_triples_uri: str,
    temp_compose_prefix: str,
) -> int:
    """Server-side composes ordered Spark SQL shard objects into a single sorted .sql file in GCS.

    Uses 32-way hierarchical tree composition (`gcloud storage objects compose --delete-source-objects`)
    so multi-GB DML files merge inside Google Cloud Storage in seconds with zero client bandwidth.
    Returns the number of non-empty shard files composed.
    """
    validate_gcs_uri(dest_dml_gcs_uri)
    validate_gcs_uri(temp_compose_prefix)

    # List all generated part-* objects in exact topological + hierarchy_level order
    ordered_part_uris: list[str] = []
    for shard_dir in shard_directories:
        validate_gcs_uri(shard_dir)
        res = _run_gcloud(
            [
                "storage",
                "ls",
                "--json",
                f"{shard_dir.rstrip('/')}/part-*",
                f"--project={project_id}",
            ],
            include_gcs_skill_tag=True,
            timeout=120.0,
        )
        if res.returncode != 0:
            continue
        try:
            items = json.loads(res.stdout)
        except Exception:
            items = []

        part_items: list[tuple[str, int]] = []
        for item in items:
            if item.get("type") != "cloud_object":
                continue
            url = str(item.get("url", "")).split("#", 1)[0]
            meta = item.get("metadata") or {}
            size_b = int(meta.get("size", 0))
            if url and size_b > 0:
                part_items.append((url, size_b))

        part_items.sort(key=lambda x: x[0])
        ordered_part_uris.extend(u for u, _ in part_items)

    # Upload SQL header preamble shard
    header_text = (
        "-- Generated by rdf-spanner-translator (Dataproc Serverless Spark Engine)\n"
        f"-- Source Triples: {source_triples_uri}\n"
        "-- Globally sorted to satisfy Cloud Spanner INTERLEAVE IN PARENT & FOREIGN KEY constraints\n\n"
    )
    with tempfile.NamedTemporaryFile("w", suffix=".sql", encoding="utf-8", delete=False) as tf:
        tf.write(header_text)
        header_tmp = tf.name
    try:
        header_gcs_uri = f"{temp_compose_prefix.rstrip('/')}/0000_header.sql"
        _upload_local_file_to_gcs(header_tmp, header_gcs_uri, project_id)
    finally:
        if os.path.exists(header_tmp):
            os.remove(header_tmp)

    current_objects = [header_gcs_uri] + ordered_part_uris
    if len(current_objects) == 1:
        cp_res = _run_gcloud(
            ["storage", "cp", header_gcs_uri, dest_dml_gcs_uri, f"--project={project_id}"],
            include_gcs_skill_tag=True,
            timeout=60.0,
        )
        if cp_res.returncode != 0:
            raise RuntimeError(f"Failed to write empty DML header to {dest_dml_gcs_uri}: {cp_res.stderr.strip()}")
        return 0

    # Tree-compose up to 32 objects per GCS compose operation
    round_idx = 0
    while len(current_objects) > 32:
        round_idx += 1
        next_level: list[str] = []
        for chunk_idx in range(0, len(current_objects), 32):
            chunk = current_objects[chunk_idx : chunk_idx + 32]
            if len(chunk) == 1:
                next_level.append(chunk[0])
                continue
            inter_uri = f"{temp_compose_prefix.rstrip('/')}/compose_r{round_idx:02d}_c{chunk_idx // 32:04d}.sql"
            comp_res = _run_gcloud(
                [
                    "storage",
                    "objects",
                    "compose",
                    *chunk,
                    inter_uri,
                    "--delete-source-objects",
                    f"--project={project_id}",
                ],
                include_gcs_skill_tag=True,
                timeout=120.0,
            )
            if comp_res.returncode != 0:
                raise RuntimeError(f"GCS server-side compose failed: {comp_res.stderr.strip()}")
            next_level.append(inter_uri)
        current_objects = next_level

    final_res = _run_gcloud(
        [
            "storage",
            "objects",
            "compose",
            *current_objects,
            dest_dml_gcs_uri,
            "--delete-source-objects",
            f"--project={project_id}",
        ],
        include_gcs_skill_tag=True,
        timeout=120.0,
    )
    if final_res.returncode != 0:
        raise RuntimeError(f"Final GCS server-side compose failed: {final_res.stderr.strip()}")

    return len(ordered_part_uris)


# =============================================================================
# 4. DATAPROC SERVERLESS BATCH SUBMISSION & MONITORING
# =============================================================================

def submit_and_monitor_dataproc_batch(
    script_gcs_uri: str,
    manifest_gcs_uri: str,
    staging_bucket: str,
    project_id: str,
    region: str,
    batch_id: str,
    enable_spanner_jar: bool = True,
    poll_interval_sec: float = 10.0,
) -> dict[str, Any]:
    """Submits a PySpark batch to Dataproc Serverless and monitors it to completion."""
    if not _BATCH_ID_RE.match(batch_id):
        raise ValueError(f"Invalid Dataproc batch ID: {batch_id!r}")

    submit_args = [
        "dataproc",
        "batches",
        "submit",
        "pyspark",
        script_gcs_uri,
        f"--project={project_id}",
        f"--region={region}",
        f"--version={DATAPROC_RUNTIME_VERSION}",
        f"--deps-bucket=gs://{staging_bucket}",
        f"--files={manifest_gcs_uri}",
        f"--batch={batch_id}",
        "--properties=spark.driver.memory=8g,spark.executor.memory=8g",
        "--labels=datacloud=antigravity,component=rdf-spanner-translator",
        "--async",
    ]
    if enable_spanner_jar:
        submit_args.append(f"--jars={SPARK_SPANNER_CONNECTOR_JAR}")

    submit_args.extend(["--", "--manifest-gcs-uri", manifest_gcs_uri])

    res = _run_gcloud(submit_args, timeout=120.0)
    if res.returncode != 0:
        raise RuntimeError(
            f"Dataproc Serverless batch submission failed:\n{res.stderr.strip() or res.stdout.strip()}"
        )

    start_ts = time.time()
    terminal_states = {"SUCCEEDED", "FAILED", "CANCELLED"}
    last_info: dict[str, Any] = {}

    with console.status(
        f"[cyan]Dataproc Serverless batch '{batch_id}' submitted in {region} (initializing serverless executors — typically 2–3 mins)...[/cyan]"
    ) as status:
        while True:
            desc = _run_gcloud(
                [
                    "dataproc",
                    "batches",
                    "describe",
                    batch_id,
                    f"--project={project_id}",
                    f"--region={region}",
                    "--format=json",
                ],
                timeout=60.0,
            )
            if desc.returncode == 0 and desc.stdout.strip():
                try:
                    last_info = json.loads(desc.stdout)
                except Exception:
                    last_info = {}

            state = str(last_info.get("state", "PENDING")).upper()
            elapsed = int(time.time() - start_ts)
            mins, secs = divmod(elapsed, 60)
            status.update(
                f"[cyan]Dataproc Serverless batch '{batch_id}' [{state}] — elapsed {mins}m {secs:02d}s...[/cyan]"
            )

            if state in terminal_states:
                break
            time.sleep(poll_interval_sec)

    final_state = str(last_info.get("state", "UNKNOWN")).upper()
    if final_state != "SUCCEEDED":
        state_msg = last_info.get("stateMessage") or "No stateMessage returned."
        driver_out = last_info.get("runtimeInfo", {}).get("outputUri") or "N/A"
        driver_tail = ""
        if isinstance(driver_out, str) and driver_out.startswith("gs://"):
            try:
                tail_res = _run_gcloud(
                    ["storage", "cat", f"{driver_out}.*", f"--project={project_id}"],
                    include_gcs_skill_tag=True,
                    timeout=30.0,
                )
                if tail_res.returncode == 0 and tail_res.stdout:
                    driver_tail = "\n--- Driver Output Tail ---\n" + "\n".join(tail_res.stdout.splitlines()[-40:])
            except Exception:
                pass
        raise RuntimeError(
            f"Dataproc Serverless batch '{batch_id}' ended in state {final_state}: {state_msg}\n"
            f"Driver Logs URI: {driver_out}{driver_tail}"
        )

    return last_info


# =============================================================================
# 5. END-TO-END PUBLIC ENTRY POINT FOR CLI
# =============================================================================

def run_spark_triple_loader(
    triples_path: str,
    ddl_path: str,
    ontology_path: str | None = None,
    shacl_path: str | None = None,
    database: str | None = None,
    output_dml: str | None = None,
    region: str | None = None,
    staging_bucket: str | None = None,
    key_width: int | None = 512,
    use_llm_mapping: bool = True,
    model_name: str = DEFAULT_GEMINI_MODEL,
    multi_row: bool = True,
    multi_row_size: int = 100,
    cleanup_staging: bool = True,
) -> tuple[bool, list[str], dict[str, int], str]:
    """Executes cloud-scale RDF N-Triples DML generation and/or Cloud Spanner bulk loading
    on Dataproc Serverless Spark.

    Returns:
        (success, sample_dml_statements, table_row_counts, summary_message)
    """
    if not database and not output_dml:
        raise ValueError(
            "Spark loader requires at least one output target: --output-dml (to generate sorted SQL DML) "
            "and/or --database (to bulk load into Cloud Spanner)."
        )

    project_id, resolved_region = discover_gcp_project_and_region(
        explicit_region=region,
        database=database,
    )

    # Resolve staging GCS bucket
    resolved_bucket: str | None = None
    if staging_bucket:
        s_clean = staging_bucket.strip()
        if s_clean.startswith("gs://"):
            resolved_bucket, _ = validate_gcs_uri(s_clean)
        else:
            resolved_bucket, _ = validate_gcs_uri(f"gs://{s_clean.strip('/')}")
    elif is_gcs_uri(triples_path):
        resolved_bucket, _ = validate_gcs_uri(triples_path)
    elif output_dml and is_gcs_uri(output_dml):
        resolved_bucket, _ = validate_gcs_uri(output_dml)

    if not resolved_bucket:
        raise ValueError(
            "A GCS staging bucket is required for Dataproc Serverless when inputs/outputs are local paths. "
            "Pass --staging-bucket gs://<YOUR_BUCKET>."
        )

    batch_id = f"rdf2spanner-{uuid.uuid4().hex[:10]}"
    job_prefix = f"gs://{resolved_bucket}/rdf_spanner_spark/{batch_id}"

    # Read local DDL and optionally widen STRING(36) PK/FK columns
    with open(ddl_path, "r", encoding="utf-8") as f:
        raw_ddl_content = f.read()

    effective_ddl = widen_ddl_key_columns(raw_ddl_content, min_key_length=key_width) if key_width else raw_ddl_content

    # Pre-flight Spanner Database Check & Schema Alignment
    target_spanner_cfg: dict[str, str] | None = None
    if database:
        sp_proj, sp_inst, sp_db = parse_spanner_database_uri(database)
        target_spanner_cfg = {
            "project_id": sp_proj,
            "instance_id": sp_inst,
            "database_id": sp_db,
        }
        db_exists, existing_stmts, _ = get_database_ddl_on_spanner_rest(database)
        if not db_exists or not existing_stmts:
            action_desc = "does not exist yet — creating database and applying" if not db_exists else "has 0 tables — applying"
            console.print(
                f"[yellow]• Target database '{database}' {action_desc} DDL schema "
                f"({'with PK/FK widened to STRING(' + str(key_width) + ')' if key_width else 'as-is'})...[/yellow]"
            )
            ok_ddl, ddl_msg = apply_ddl_on_spanner_rest(effective_ddl, database)
            if not ok_ddl:
                return False, [], {}, f"Failed to apply DDL schema to Spanner: {ddl_msg}"
            console.print(f"[bold green]✓ DDL schema applied to Cloud Spanner ({database})![/bold green]")
            parsed_ddl = parse_spanner_ddl(effective_ddl)
        elif db_exists and existing_stmts:
            # Sync column max_length constraints with the live Spanner database schema so writes never overflow
            live_ddl_str = ";\n".join(existing_stmts) + ";"
            live_parsed = parse_spanner_ddl(live_ddl_str)
            local_parsed = parse_spanner_ddl(effective_ddl)
            narrowed_cols = 0
            for t_n, live_t in live_parsed.tables.items():
                if t_n in local_parsed.tables:
                    for c_n, live_c in live_t.columns.items():
                        if c_n in local_parsed.tables[t_n].columns:
                            loc_c = local_parsed.tables[t_n].columns[c_n]
                            if live_c.max_length is not None and (
                                loc_c.max_length is None or live_c.max_length < loc_c.max_length
                            ):
                                loc_c.max_length = live_c.max_length
                                narrowed_cols += 1
            if narrowed_cols > 0:
                console.print(
                    f"[yellow]• Detected existing Spanner schema on '{sp_db}' with narrower column widths "
                    f"({narrowed_cols} columns, e.g. STRING(36)). Aligning PK/FK normalization to live schema![/yellow]"
                )
            parsed_ddl = local_parsed
        else:
            parsed_ddl = parse_spanner_ddl(effective_ddl)
    else:
        parsed_ddl = parse_spanner_ddl(effective_ddl)

    # Resolve Ontology TBox content (from --ontology or sampled embedded header from GCS)
    if ontology_path and os.path.exists(ontology_path):
        with open(ontology_path, "r", encoding="utf-8") as f:
            ttl_content = f.read()
    elif is_gcs_uri(triples_path):
        console.print("[cyan]• Sampling embedded TBox header from GCS N-Triples file...[/cyan]")
        ttl_content = _sample_embedded_tbox_from_gcs(triples_path, project_id=project_id)
    else:
        # Local file without --ontology: read bounded prefix (up to 1 MB) for TBox discovery
        with open(triples_path, "r", encoding="utf-8") as f:
            ttl_content = f.read(1048576)

    shacl_content = None
    if shacl_path and os.path.exists(shacl_path):
        with open(shacl_path, "r", encoding="utf-8") as f:
            shacl_content = f.read()

    with console.status("[cyan]Synthesizing RDF-to-Spanner Schema Mapping Manifesto...[/cyan]"):
        mapping_spec = generate_schema_mapping_spec(
            ttl_content=ttl_content,
            ddl_content=effective_ddl,
            shacl_content=shacl_content,
            use_llm=use_llm_mapping,
            model_name=model_name,
        )

    # Stage local triples file to GCS if user invoked --engine spark on a local file
    if is_gcs_uri(triples_path):
        validate_gcs_uri(triples_path)
        triples_gcs_uri = triples_path.strip()
    else:
        base_nt = os.path.basename(triples_path)
        triples_gcs_uri = f"{job_prefix}/input/{base_nt}"
        console.print(f"[cyan]• Uploading local triples file to {triples_gcs_uri}...[/cyan]")
        _upload_local_file_to_gcs(triples_path, triples_gcs_uri, project_id=project_id)

    topological_tables = _topological_sort_tables(parsed_ddl)
    dml_shards_prefix = f"{job_prefix}/dml_shards" if output_dml else None
    summary_gcs_uri = f"{job_prefix}/job_summary.json"
    effective_mr_size = multi_row_size if multi_row else 1

    manifest = {
        "batch_id": batch_id,
        "triples_gcs_uri": triples_gcs_uri,
        "tables": serialize_parsed_ddl(parsed_ddl),
        "topological_tables": topological_tables,
        "mapping_spec": mapping_spec,
        "multi_row_size": effective_mr_size,
        "dml_shards_gcs_prefix": dml_shards_prefix,
        "target_spanner": target_spanner_cfg,
        "summary_gcs_uri": summary_gcs_uri,
    }

    job_script_local = os.path.join(
        os.path.dirname(os.path.abspath(__file__)),
        "spark_jobs",
        "ntriples_to_spanner_job.py",
    )
    script_gcs_uri = f"{job_prefix}/ntriples_to_spanner_job.py"
    manifest_gcs_uri = f"{job_prefix}/job_manifest.json"

    with tempfile.NamedTemporaryFile("w", suffix=".json", encoding="utf-8", delete=False) as mf:
        json.dump(manifest, mf, indent=2)
        manifest_local = mf.name

    try:
        console.print(f"[cyan]• Staging Spark driver & Schema Mapping Manifesto to {job_prefix}/...[/cyan]")
        _upload_local_file_to_gcs(job_script_local, script_gcs_uri, project_id=project_id)
        _upload_local_file_to_gcs(manifest_local, manifest_gcs_uri, project_id=project_id)
    finally:
        if os.path.exists(manifest_local):
            os.remove(manifest_local)

    # Submit & Monitor Dataproc Serverless PySpark Batch
    submit_and_monitor_dataproc_batch(
        script_gcs_uri=script_gcs_uri,
        manifest_gcs_uri=manifest_gcs_uri,
        staging_bucket=resolved_bucket,
        project_id=project_id,
        region=resolved_region,
        batch_id=batch_id,
        enable_spanner_jar=bool(target_spanner_cfg),
    )

    # Fetch job_summary.json written by Spark driver
    summary_raw = _read_gcs_text_object(summary_gcs_uri, project_id=project_id)
    summary_data: dict[str, Any] = json.loads(summary_raw)
    table_row_counts: dict[str, int] = {
        k: int(v) for k, v in (summary_data.get("table_row_counts") or {}).items()
    }
    total_rows = int(summary_data.get("total_rows", sum(table_row_counts.values())))
    total_stmts = int(summary_data.get("total_statements", 0))
    orphan_dropped = summary_data.get("orphan_rows_dropped") or {}
    shard_dirs: list[str] = summary_data.get("shard_directories") or []

    # Compose ordered SQL DML shards into a single globally sorted .sql file if --output-dml was requested
    sample_dml_stmts: list[str] = []
    if output_dml:
        if is_gcs_uri(output_dml):
            final_dml_gcs_uri = output_dml.strip()
        else:
            final_dml_gcs_uri = f"{job_prefix}/composed/{os.path.basename(output_dml)}"

        with console.status(
            f"[cyan]Composing {len(shard_dirs)} topological DML shard directories server-side into {final_dml_gcs_uri}...[/cyan]"
        ):
            composed_parts = compose_ordered_dml_on_gcs(
                shard_directories=shard_dirs,
                dest_dml_gcs_uri=final_dml_gcs_uri,
                project_id=project_id,
                source_triples_uri=triples_gcs_uri,
                temp_compose_prefix=f"{job_prefix}/compose_tmp",
            )

        if not is_gcs_uri(output_dml):
            abs_out = os.path.realpath(output_dml)
            out_dir = os.path.dirname(abs_out)
            if out_dir:
                os.makedirs(out_dir, exist_ok=True)
            console.print(f"[cyan]• Downloading composed sorted DML file to {abs_out}...[/cyan]")
            dl_res = _run_gcloud(
                ["storage", "cp", final_dml_gcs_uri, abs_out, f"--project={project_id}"],
                include_gcs_skill_tag=True,
                timeout=600.0,
            )
            if dl_res.returncode != 0:
                raise RuntimeError(f"Failed to download composed DML to {abs_out}: {dl_res.stderr.strip()}")
            console.print(
                f"[bold green]✓ Saved globally sorted SQL DML ({total_stmts:,} statements, {composed_parts} shards) to {output_dml}[/bold green]"
            )
        else:
            console.print(
                f"[bold green]✓ Composed globally sorted SQL DML ({total_stmts:,} statements, {composed_parts} shards) at {final_dml_gcs_uri}[/bold green]"
            )

        # Sample a few statements from the top of the composed DML file for downstream query_verifier if needed
        try:
            head_res = _run_gcloud(
                ["storage", "cat", "--range=0-32767", final_dml_gcs_uri, f"--project={project_id}"],
                include_gcs_skill_tag=True,
                timeout=30.0,
            )
            if head_res.returncode == 0:
                for ln in head_res.stdout.splitlines()[:-1]:
                    s_ln = ln.strip()
                    if s_ln.upper().startswith("INSERT INTO ") and s_ln.endswith(";"):
                        sample_dml_stmts.append(s_ln)
        except Exception:
            pass

    # Clean up temporary staging prefix (keeping final output_dml if it lives outside job_prefix)
    if cleanup_staging:
        _run_gcloud(
            ["storage", "rm", "--recursive", f"{job_prefix}/", f"--project={project_id}"],
            include_gcs_skill_tag=True,
            timeout=120.0,
        )

    parts_msg = [
        f"Dataproc Serverless Spark processed {total_rows:,} rows across {len(table_row_counts)} tables "
        f"in {summary_data.get('elapsed_seconds', 0)}s"
    ]
    if output_dml:
        parts_msg.append(f"emitted {total_stmts:,} sorted DML statements to {output_dml}")
    if target_spanner_cfg:
        parts_msg.append(f"loaded directly into Cloud Spanner ({database})")
    if orphan_dropped:
        parts_msg.append(f"filtered {sum(orphan_dropped.values()):,} orphan FK rows")

    return True, sample_dml_stmts, table_row_counts, "; ".join(parts_msg) + "."
