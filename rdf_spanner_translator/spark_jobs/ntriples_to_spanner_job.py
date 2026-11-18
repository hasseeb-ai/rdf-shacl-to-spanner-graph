#!/usr/bin/env python3
"""Distributed Dataproc Serverless PySpark Job: RDF N-Triples -> Cloud Spanner DML & Bulk Load.

This driver/worker script is completely self-contained (requiring zero external Python
packages beyond PySpark pre-installed on Dataproc Serverless) while also exposing
pure-Python parsing and SQL DML formatting functions for local unit testing without PySpark.

Capabilities:
1. Distributed JVM-native Catalyst regex parsing of multi-GB/TB `.nt` files from GCS.
2. Broadcast-accelerated entity classification (`rdfs:subClassOf*` specificity ranking),
   natural Primary Key extraction, 2-hop blank-node flattening, and `rdf:Statement` reification.
3. Global Referential Integrity validation (`INTERLEAVE IN PARENT` + `FOREIGN KEY` + `CHECK`).
4. Iterative BFS `hierarchy_level` ordering for self-referential parent-child tables.
5. Hash-shuffled (`xxhash64`) multi-row GoogleSQL `INSERT INTO` shard generation in strict
   topological + hierarchy level order, ready for server-side GCS `compose` into a single `.sql` file.
6. Optional parallel Cloud Spanner bulk ingestion via Google's `cloud-spanner` Spark connector.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import math
import re
import time
import uuid
from typing import Any, Iterable, Iterator

# =============================================================================
# 1. CONSTANTS & SECURITY ALLOW-LISTS
# =============================================================================

RDF_TYPE_URI = "http://www.w3.org/1999/02/22-rdf-syntax-ns#type"
RDF_STATEMENT_URI = "http://www.w3.org/1999/02/22-rdf-syntax-ns#Statement"
RDF_SUBJECT_URI = "http://www.w3.org/1999/02/22-rdf-syntax-ns#subject"
RDF_PREDICATE_URI = "http://www.w3.org/1999/02/22-rdf-syntax-ns#predicate"
RDF_OBJECT_URI = "http://www.w3.org/1999/02/22-rdf-syntax-ns#object"
OWL_NAMED_INDIVIDUAL_URI = "http://www.w3.org/2002/07/owl#NamedIndividual"

TBOX_SYSTEM_URIS = frozenset({
    "http://www.w3.org/2002/07/owl#Ontology",
    "http://www.w3.org/2002/07/owl#Class",
    "http://www.w3.org/2000/01/rdf-schema#Class",
    "http://www.w3.org/2002/07/owl#ObjectProperty",
    "http://www.w3.org/2002/07/owl#DatatypeProperty",
    "http://www.w3.org/2002/07/owl#AnnotationProperty",
    "http://www.w3.org/2002/07/owl#TransitiveProperty",
    "http://www.w3.org/2002/07/owl#SymmetricProperty",
    "http://www.w3.org/2002/07/owl#FunctionalProperty",
    "http://www.w3.org/2002/07/owl#InverseFunctionalProperty",
    "http://www.w3.org/2002/07/owl#Restriction",
    "http://www.w3.org/2002/07/owl#AllDisjointClasses",
    "http://www.w3.org/ns/shacl#NodeShape",
    "http://www.w3.org/ns/shacl#PropertyShape",
})

_SQL_IDENT_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*$")
_NTRIPLE_LINE_RE = re.compile(r"^\s*(<[^>]+>|_:[A-Za-z0-9_.:-]+)\s+<([^>]+)>\s+(.*?)\s*\.\s*$")
_LITERAL_OBJECT_RE = re.compile(r'^"(.*)"(?:\^\^<([^>]+)>|@([A-Za-z0-9-]+))?$', re.DOTALL)
_UNICODE_ESCAPE_RE = re.compile(r"\\u([0-9A-Fa-f]{4})|\\U([0-9A-Fa-f]{8})")


# =============================================================================
# 2. PURE-PYTHON PARSING, NORMALIZATION & GOOGLESQL DML HELPERS
# =============================================================================

def validate_sql_identifier(ident: str) -> str:
    """Validates a SQL table or column identifier against strict alphanumeric rules."""
    cleaned = ident.strip().strip("`")
    if not _SQL_IDENT_RE.match(cleaned):
        raise ValueError(f"Invalid SQL identifier rejected: {ident!r}")
    return cleaned


def norm_token(name: str) -> str:
    """Normalizes an RDF or SQL identifier to lowercase alphanumeric characters."""
    return re.sub(r"[^a-z0-9]", "", str(name).lower())


def extract_local_name(uri: str) -> str:
    """Extracts the local fragment or final path segment from an IRI."""
    s = str(uri).strip()
    if "#" in s:
        return s.rsplit("#", 1)[-1]
    if "/" in s:
        return s.rstrip("/").rsplit("/", 1)[-1]
    if ":" in s and not s.startswith("_:"):
        return s.rsplit(":", 1)[-1]
    return s


def unescape_nt_literal(raw: str) -> str:
    """Unescapes W3C N-Triples string literal escape sequences."""
    if "\\" not in raw:
        return raw

    def _replace_unicode(m: re.Match[str]) -> str:
        hex_code = m.group(1) or m.group(2)
        try:
            return chr(int(hex_code, 16))
        except ValueError:
            return m.group(0)

    sentinel = "\x00BSLASH\x00"
    out = raw.replace("\\\\", sentinel)
    out = _UNICODE_ESCAPE_RE.sub(_replace_unicode, out)
    out = (
        out.replace('\\"', '"')
        .replace("\\n", "\n")
        .replace("\\r", "\r")
        .replace("\\t", "\t")
        .replace("\\b", "\b")
        .replace("\\f", "\f")
    )
    return out.replace(sentinel, "\\")


def parse_ntriple_line(line: str) -> tuple[str, bool, str, str, str, str] | None:
    """Parses a single N-Triples line into (subject, s_is_bnode, pred_uri, pred_norm, obj_val, obj_kind).

    Returns None for blank lines, comments, malformed lines, or non-type references to TBox system URIs.
    """
    stripped = line.strip()
    if not stripped or stripped.startswith("#"):
        return None

    m = _NTRIPLE_LINE_RE.match(stripped)
    if not m:
        return None

    s_raw, p_uri, o_raw = m.group(1), m.group(2), m.group(3).strip()
    s_is_bnode = s_raw.startswith("_:")
    subj = s_raw if s_is_bnode else s_raw[1:-1]
    pred_norm = norm_token(extract_local_name(p_uri))

    if o_raw.startswith("<") and o_raw.endswith(">"):
        obj_uri = o_raw[1:-1]
        if p_uri == RDF_TYPE_URI:
            return (subj, s_is_bnode, p_uri, pred_norm, obj_uri, "TYPE")
        if obj_uri in TBOX_SYSTEM_URIS:
            return None
        return (subj, s_is_bnode, p_uri, pred_norm, obj_uri, "URI")

    if o_raw.startswith("_:"):
        return (subj, s_is_bnode, p_uri, pred_norm, o_raw, "BNODE")

    if o_raw.startswith('"'):
        lm = _LITERAL_OBJECT_RE.match(o_raw)
        if not lm:
            return None
        lit_val = unescape_nt_literal(lm.group(1))
        return (subj, s_is_bnode, p_uri, pred_norm, lit_val, "LIT")

    return None


def normalize_pk_value(raw_id: str, max_len: int | None = 36) -> str:
    """Deterministically fits a primary key value within max_len using UUID-formatted MD5/UUIDv5 fallback."""
    if max_len is None or len(raw_id) <= max_len:
        return raw_id
    # Use deterministic MD5 UUID format matching Spark's built-in md5() so JVM & Python agree 100%
    digest = hashlib.md5(raw_id.encode("utf-8")).hexdigest()
    formatted = f"{digest[:8]}-{digest[8:12]}-{digest[12:16]}-{digest[16:20]}-{digest[20:32]}"
    return formatted[:max_len]


def default_for_not_null(col_spec: dict[str, Any], row_pk: str) -> Any:
    """Returns a constraint-compliant fallback value when a NOT NULL column is absent in RDF."""
    if col_spec.get("default_expr") is not None:
        return col_spec["default_expr"]
    allowed = col_spec.get("allowed_values") or []
    if allowed:
        return allowed[0]
    if col_spec.get("is_array"):
        return []
    sql_t = str(col_spec.get("sql_type", "STRING")).upper()
    if sql_t in ("INT64", "INT", "INTEGER"):
        return 1
    if sql_t in ("FLOAT64", "FLOAT", "DOUBLE"):
        return 1.0
    if sql_t in ("NUMERIC", "BIGNUMERIC", "DECIMAL"):
        return "1.00"
    if sql_t in ("BOOL", "BOOLEAN"):
        return False
    if sql_t == "DATE":
        return "2025-01-01"
    if sql_t == "TIMESTAMP":
        return "2025-01-01T00:00:00Z"
    fallback = f"{col_spec['name']}_{row_pk}"
    max_len = col_spec.get("max_length")
    if max_len:
        fallback = fallback[: int(max_len)]
    return fallback


def format_googlesql_literal(value: Any, col_spec: dict[str, Any]) -> str:
    """Formats a value into a safe, properly escaped GoogleSQL literal for Cloud Spanner."""
    if value is None:
        return "NULL"

    if col_spec.get("is_array"):
        items = value if isinstance(value, (list, tuple, set)) else [value]
        elem_spec = dict(col_spec)
        elem_spec["is_array"] = False
        formatted = [format_googlesql_literal(v, elem_spec) for v in items if v is not None]
        return "[" + ", ".join(formatted) + "]"

    sql_t = str(col_spec.get("sql_type", "STRING")).upper()
    s_val = str(value).strip()

    if sql_t in ("INT64", "INT", "INTEGER"):
        try:
            return str(int(float(s_val)))
        except Exception:
            digest = int(hashlib.md5(s_val.encode("utf-8")).hexdigest()[:8], 16)
            return str(digest % 1000000)

    if sql_t in ("FLOAT64", "FLOAT", "DOUBLE"):
        try:
            val_f = float(s_val)
            if math.isnan(val_f) or math.isinf(val_f):
                return "0.0"
            return str(val_f)
        except Exception:
            return "0.0"

    if sql_t in ("NUMERIC", "BIGNUMERIC", "DECIMAL"):
        try:
            val_f = float(s_val)
            if math.isnan(val_f) or math.isinf(val_f):
                return "NUMERIC '0.0'"
            # Preserve up to 9 decimal places (Spanner NUMERIC scale limit)
            formatted_num = f"{val_f:.9f}".rstrip("0").rstrip(".")
            if not formatted_num or formatted_num == "-":
                formatted_num = "0"
            return f"NUMERIC '{formatted_num}'"
        except Exception:
            return "NUMERIC '0.0'"

    if sql_t in ("BOOL", "BOOLEAN"):
        if isinstance(value, bool):
            return "TRUE" if value else "FALSE"
        return "TRUE" if s_val.lower() in ("true", "1", "yes") else "FALSE"

    if sql_t == "DATE":
        date_part = s_val[:10] if len(s_val) >= 10 and re.match(r"^\d{4}-\d{2}-\d{2}", s_val) else "2025-01-01"
        return f"DATE '{date_part}'"

    if sql_t == "TIMESTAMP":
        ts = s_val
        if len(ts) == 10 and re.match(r"^\d{4}-\d{2}-\d{2}$", ts):
            ts = f"{ts}T00:00:00Z"
        elif not re.match(r"^\d{4}-\d{2}-\d{2}[T ]", ts):
            ts = "2025-01-01T00:00:00Z"
        elif not ts.endswith("Z") and "+" not in ts[10:] and "-" not in ts[10:]:
            ts = f"{ts}Z"
        escaped_ts = ts.replace("\\", "").replace("'", "")
        return f"TIMESTAMP '{escaped_ts}'"

    # Default: STRING
    allowed = col_spec.get("allowed_values") or []
    if allowed and s_val not in allowed:
        s_val = allowed[0]
    max_len = col_spec.get("max_length")
    if max_len and len(s_val) > int(max_len):
        s_val = s_val[: int(max_len)]

    escaped = (
        s_val.replace("\\", "\\\\")
        .replace("'", "\\'")
        .replace("\n", "\\n")
        .replace("\r", "\\r")
    )
    return f"'{escaped}'"


def format_multirow_insert_statements(
    table_name: str,
    insertable_cols: list[dict[str, Any]],
    rows: Iterable[dict[str, Any]],
    multi_row_size: int = 50,
) -> Iterator[str]:
    """Formats an iterable of row dicts into single-line multi-row GoogleSQL INSERT statements."""
    safe_table = validate_sql_identifier(table_name)
    safe_cols = [(validate_sql_identifier(c["name"]), c) for c in insertable_cols]
    batch_size = max(1, int(multi_row_size))

    chunk: list[dict[str, Any]] = []
    for row in rows:
        chunk.append(row)
        if len(chunk) >= batch_size:
            stmt = _render_insert_chunk(safe_table, safe_cols, chunk)
            if stmt:
                yield stmt
            chunk = []

    if chunk:
        stmt = _render_insert_chunk(safe_table, safe_cols, chunk)
        if stmt:
            yield stmt


def _render_insert_chunk(
    safe_table: str,
    safe_cols: list[tuple[str, dict[str, Any]]],
    chunk: list[dict[str, Any]],
) -> str | None:
    active_cols = [
        (c_name, c_spec)
        for c_name, c_spec in safe_cols
        if any(r.get(c_name) is not None for r in chunk)
    ]
    if not active_cols:
        return None

    col_header = ", ".join(c_name for c_name, _ in active_cols)
    tuples_sql: list[str] = []
    for row in chunk:
        vals = [format_googlesql_literal(row.get(c_name), c_spec) for c_name, c_spec in active_cols]
        tuples_sql.append(f"({', '.join(vals)})")

    return f"INSERT INTO {safe_table} ({col_header}) VALUES {', '.join(tuples_sql)};"


# =============================================================================
# 3. DISTRIBUTED PYSPARK ENGINE (DATAPROC SERVERLESS)
# =============================================================================

def _write_text_to_gcs_via_hadoop(spark: Any, gcs_uri: str, content: str) -> None:
    """Writes a small UTF-8 string (such as job_summary.json) directly to a GCS URI via Hadoop FileSystem."""
    try:
        jvm = spark._jvm
        hadoop_conf = spark._jsc.hadoopConfiguration()
        uri_obj = jvm.java.net.URI(gcs_uri)
        fs = jvm.org.apache.hadoop.fs.FileSystem.get(uri_obj, hadoop_conf)
        path_obj = jvm.org.apache.hadoop.fs.Path(gcs_uri)
        out_stream = fs.create(path_obj, True)
        try:
            data_bytes = content.encode("utf-8")
            out_stream.write(bytearray(data_bytes))
        finally:
            out_stream.close()
    except Exception:
        # Fallback for Spark Connect environments where _jvm is not exposed
        fallback_dir = gcs_uri.rstrip("/") + "_dir"
        spark.createDataFrame([(content,)], ["value"]).coalesce(1).write.mode("overwrite").text(fallback_dir)


def _cast_expr_for_spanner(col_expr: Any, col_spec: dict[str, Any], F: Any, T: Any) -> Any:
    """Casts a string/array DataFrame column expression into the exact Spark DataType expected by cloud-spanner."""
    if col_spec.get("is_array"):
        inner_spec = dict(col_spec)
        inner_spec["is_array"] = False
        sql_t = str(inner_spec.get("sql_type", "STRING")).upper()
        if sql_t in ("INT64", "INT", "INTEGER"):
            return col_expr.cast(T.ArrayType(T.LongType()))
        if sql_t in ("FLOAT64", "FLOAT", "DOUBLE"):
            return col_expr.cast(T.ArrayType(T.DoubleType()))
        if sql_t in ("NUMERIC", "BIGNUMERIC", "DECIMAL"):
            return col_expr.cast(T.ArrayType(T.DecimalType(38, 9)))
        if sql_t in ("BOOL", "BOOLEAN"):
            return col_expr.cast(T.ArrayType(T.BooleanType()))
        return col_expr.cast(T.ArrayType(T.StringType()))

    sql_t = str(col_spec.get("sql_type", "STRING")).upper()
    is_nn = bool(col_spec.get("not_null"))
    if sql_t in ("INT64", "INT", "INTEGER"):
        casted = col_expr.cast(T.DoubleType()).cast(T.LongType())
        return F.coalesce(casted, F.lit(0).cast(T.LongType())) if is_nn else casted
    if sql_t in ("FLOAT64", "FLOAT", "DOUBLE"):
        casted = col_expr.cast(T.DoubleType())
        return F.coalesce(casted, F.lit(0.0).cast(T.DoubleType())) if is_nn else casted
    if sql_t in ("NUMERIC", "BIGNUMERIC", "DECIMAL"):
        casted = col_expr.cast(T.DecimalType(38, 9))
        return F.coalesce(casted, F.lit(0).cast(T.DecimalType(38, 9))) if is_nn else casted
    if sql_t in ("BOOL", "BOOLEAN"):
        return (
            F.when(col_expr.isNull(), F.lit(False) if is_nn else F.lit(None).cast(T.BooleanType()))
            .when(F.lower(F.trim(col_expr.cast(T.StringType()))).isin("true", "1", "yes", "y", "t"), F.lit(True))
            .otherwise(F.lit(False))
        )
    if sql_t == "DATE":
        casted = F.to_date(F.substring(col_expr.cast(T.StringType()), 1, 10), "yyyy-MM-dd")
        return F.coalesce(casted, F.to_date(F.lit("2025-01-01"), "yyyy-MM-dd")) if is_nn else casted
    if sql_t == "TIMESTAMP":
        casted = F.to_timestamp(col_expr.cast(T.StringType()))
        return F.coalesce(casted, F.to_timestamp(F.lit("2025-01-01T00:00:00Z"))) if is_nn else casted

    max_len = col_spec.get("max_length")
    str_expr = col_expr.cast(T.StringType())
    if max_len:
        str_expr = F.substring(str_expr, 1, int(max_len))
    return str_expr


def _load_manifest_json(spark: Any, manifest_gcs_uri: str) -> dict[str, Any]:
    """Loads job_manifest.json from localized working directory (--files) or GCS."""
    import os as _os

    local_candidate = _os.path.basename(manifest_gcs_uri.rstrip("/"))
    if local_candidate and _os.path.exists(local_candidate):
        with open(local_candidate, "r", encoding="utf-8") as f:
            return json.load(f)
    if _os.path.exists(manifest_gcs_uri):
        with open(manifest_gcs_uri, "r", encoding="utf-8") as f:
            return json.load(f)

    manifest_rows = spark.read.text(manifest_gcs_uri, wholetext=True).collect()
    if not manifest_rows:
        raise RuntimeError(f"Empty or missing job manifest at {manifest_gcs_uri}")
    raw_json = "\n".join(str(r[0]) for r in manifest_rows)
    return json.loads(raw_json)


def run_spark_ntriples_job(manifest_gcs_uri: str) -> dict[str, Any]:
    """Executes the distributed N-Triples -> Sorted SQL DML & Cloud Spanner ingestion pipeline."""
    from pyspark import StorageLevel
    from pyspark.sql import SparkSession, Window
    from pyspark.sql import functions as F
    from pyspark.sql import types as T

    t0 = time.time()
    spark = (
        SparkSession.builder.appName("rdf-spanner-translator-ntriples-loader")
        .config("spark.sql.adaptive.enabled", "true")
        .config("spark.sql.adaptive.coalescePartitions.enabled", "true")
        .config("spark.sql.ansi.enabled", "false")
        .config("spark.sql.mapKeyDedupPolicy", "LAST_WIN")
        .getOrCreate()
    )

    # 1. Load Job Manifest from localized file or GCS
    manifest: dict[str, Any] = _load_manifest_json(spark, manifest_gcs_uri)

    triples_gcs_uri: str = manifest["triples_gcs_uri"]
    tables_meta: dict[str, dict[str, Any]] = manifest["tables"]
    topological_tables: list[str] = manifest["topological_tables"]
    mapping_spec: dict[str, Any] = manifest["mapping_spec"]
    multi_row_size: int = int(manifest.get("multi_row_size", 50))
    dml_shards_prefix: str | None = manifest.get("dml_shards_gcs_prefix")
    target_spanner: dict[str, str] | None = manifest.get("target_spanner")
    summary_gcs_uri: str | None = manifest.get("summary_gcs_uri")

    # 2. Parse Raw N-Triples in Pure JVM Catalyst
    raw_lines = spark.read.text(triples_gcs_uri)
    non_empty = raw_lines.select(F.trim(F.col("value")).alias("line")).filter(
        (F.length(F.col("line")) > 0) & (~F.col("line").startswith("#"))
    )

    nt_regex = r"^(\<[^\>]+\>|_:[A-Za-z0-9_.:-]+)\s+\<([^\>]+)\>\s+(.*?)\s*\.$"
    extracted = (
        non_empty.select(
            F.regexp_extract(F.col("line"), nt_regex, 1).alias("s_raw"),
            F.regexp_extract(F.col("line"), nt_regex, 2).alias("p_uri"),
            F.regexp_extract(F.col("line"), nt_regex, 3).alias("o_raw"),
        )
        .filter(F.length(F.col("s_raw")) > 0)
    )

    s_is_bnode_col = F.col("s_raw").startswith("_:")
    s_col = F.when(s_is_bnode_col, F.col("s_raw")).otherwise(
        F.regexp_extract(F.col("s_raw"), r"^\<([^\>]+)\>$", 1)
    )
    p_local_col = F.regexp_extract(F.col("p_uri"), r"([^/#>:]+)[/#>]*$", 1)
    p_norm_col = F.lower(F.regexp_replace(p_local_col, r"[^A-Za-z0-9]", ""))

    is_rdf_type = F.col("p_uri") == F.lit(RDF_TYPE_URI)
    is_o_uri = F.col("o_raw").startswith("<") & F.col("o_raw").endswith(">")
    is_o_bnode = F.col("o_raw").startswith("_:")
    is_o_lit = F.col("o_raw").startswith('"')

    o_kind_col = (
        F.when(is_rdf_type & is_o_uri, F.lit("TYPE"))
        .when(is_o_uri, F.lit("URI"))
        .when(is_o_bnode, F.lit("BNODE"))
        .when(is_o_lit, F.lit("LIT"))
        .otherwise(F.lit("OTHER"))
    )

    raw_lit_body = F.regexp_extract(
        F.col("o_raw"), r'^"(.*)"(?:\^\^\<[^\>]+\>|@[A-Za-z0-9-]+)?$', 1
    )
    bslash_sentinel = "__NT_BSLASH_SENTINEL__"
    unescaped_lit = (
        F.regexp_replace(
            F.regexp_replace(
                F.regexp_replace(
                    F.regexp_replace(
                        F.regexp_replace(raw_lit_body, r"\\\\", bslash_sentinel),
                        '\\\\"',
                        '"',
                    ),
                    "\\\\n",
                    "\n",
                ),
                "\\\\r",
                "\r",
            ),
            "\\\\t",
            "\t",
        )
    )
    unescaped_lit = F.regexp_replace(unescaped_lit, bslash_sentinel, r"\\")

    o_val_col = (
        F.when(is_o_uri, F.regexp_extract(F.col("o_raw"), r"^\<([^\>]+)\>$", 1))
        .when(is_o_bnode, F.col("o_raw"))
        .when(is_o_lit, unescaped_lit)
        .otherwise(F.lit(""))
    )

    parsed_df = (
        extracted.select(
            s_col.alias("s"),
            s_is_bnode_col.alias("s_is_bnode"),
            F.col("p_uri"),
            p_norm_col.alias("p_norm"),
            o_val_col.alias("o_val"),
            o_kind_col.alias("o_kind"),
        )
        .filter(F.col("o_kind") != F.lit("OTHER"))
        .persist(StorageLevel.MEMORY_AND_DISK)
    )

    # 3. Separate TBox & Reification Statements from ABox Instances
    tbox_uris_list = list(TBOX_SYSTEM_URIS)
    tbox_subjects = (
        parsed_df.filter((F.col("o_kind") == "TYPE") & F.col("o_val").isin(tbox_uris_list))
        .select("s")
        .distinct()
    )
    stmt_subjects = (
        parsed_df.filter((F.col("o_kind") == "TYPE") & (F.col("o_val") == RDF_STATEMENT_URI))
        .select("s")
        .distinct()
        .persist(StorageLevel.MEMORY_AND_DISK)
    )
    has_reifications = stmt_subjects.limit(1).count() > 0

    reified_df = None
    if has_reifications:
        stmt_triples = parsed_df.join(stmt_subjects, on="s", how="inner")
        r_subj = stmt_triples.filter(F.col("p_uri") == RDF_SUBJECT_URI).select(
            F.col("s").alias("stmt_id"), F.col("o_val").alias("r_s")
        )
        r_pred = stmt_triples.filter(F.col("p_uri") == RDF_PREDICATE_URI).select(
            F.col("s").alias("stmt_id"),
            F.lower(
                F.regexp_replace(
                    F.regexp_extract(F.col("o_val"), r"([^/#>:]+)[/#>]*$", 1),
                    r"[^A-Za-z0-9]",
                    "",
                )
            ).alias("r_p_norm"),
        )
        r_obj = stmt_triples.filter(F.col("p_uri") == RDF_OBJECT_URI).select(
            F.col("s").alias("stmt_id"), F.col("o_val").alias("r_o")
        )
        r_props = stmt_triples.filter(
            (F.col("o_kind") == "LIT")
            & (~F.col("p_uri").isin([RDF_TYPE_URI, RDF_SUBJECT_URI, RDF_PREDICATE_URI, RDF_OBJECT_URI]))
        ).select(
            F.col("s").alias("stmt_id"),
            F.col("p_norm").alias("edge_prop_norm"),
            F.col("o_val").alias("edge_prop_val"),
        )
        reified_df = (
            r_subj.join(r_pred, "stmt_id")
            .join(r_obj, "stmt_id")
            .join(r_props, "stmt_id")
            .groupBy("r_s", "r_p_norm", "r_o")
            .agg(F.map_from_entries(F.collect_list(F.struct("edge_prop_norm", "edge_prop_val"))).alias("reified_map"))
            .persist(StorageLevel.MEMORY_AND_DISK)
        )

    abox_df = (
        parsed_df.join(tbox_subjects, on="s", how="left_anti")
        .join(stmt_subjects, on="s", how="left_anti")
        .filter(~((F.col("o_kind") == "URI") & F.col("o_val").isin(tbox_uris_list)))
    )

    # 4. Build Broadcast Mapping Tables
    class_rows = [
        (
            norm_token(c["local_name"]),
            c["table_name"],
            int(c.get("specificity_rank", 100)),
            c["local_name"],
            bool(c.get("is_flattened_subclass", False)),
        )
        for c in mapping_spec.get("classes", [])
        if c.get("is_concrete") and c.get("table_name") in tables_meta
    ]
    class_schema = T.StructType([
        T.StructField("class_norm", T.StringType(), False),
        T.StructField("table_name", T.StringType(), False),
        T.StructField("specificity_rank", T.IntegerType(), False),
        T.StructField("class_local", T.StringType(), False),
        T.StructField("is_flattened_subclass", T.BooleanType(), False),
    ])
    class_map_df = spark.createDataFrame(class_rows, schema=class_schema)

    dt_rows = []
    pk_prop_by_table: dict[str, str] = {}
    for d in mapping_spec.get("datatype_properties", []):
        t_name = d["table_name"]
        if t_name not in tables_meta:
            continue
        p_n = norm_token(d["local_name"])
        nested_n = norm_token(d.get("nested_path_local_name") or "")
        col_n = d["column_name"]
        is_pk = bool(d.get("is_primary_key")) and not nested_n
        if is_pk:
            pk_prop_by_table[t_name] = p_n
        dt_rows.append((t_name, p_n, nested_n, col_n, bool(d.get("is_array", False)), is_pk))

    dt_schema = T.StructType([
        T.StructField("table_name", T.StringType(), False),
        T.StructField("p_norm", T.StringType(), False),
        T.StructField("n_norm", T.StringType(), False),
        T.StructField("column_name", T.StringType(), False),
        T.StructField("is_array", T.BooleanType(), False),
        T.StructField("is_pk", T.BooleanType(), False),
    ])
    dt_map_df = spark.createDataFrame(dt_rows, schema=dt_schema) if dt_rows else spark.createDataFrame([], schema=dt_schema)

    obj_rows = []
    subj_tables_by_prop: dict[str, set[str]] = {}
    obj_tables_by_prop: dict[str, set[str]] = {}
    for idx_o, o in enumerate(mapping_spec.get("object_properties", [])):
        p_n = norm_token(o["local_name"])
        st = o["subject_table"]
        ot = o["object_table"]
        if st not in tables_meta or ot not in tables_meta:
            continue
        subj_tables_by_prop.setdefault(p_n, set()).add(st)
        obj_tables_by_prop.setdefault(p_n, set()).add(ot)
        obj_rows.append((
            idx_o,
            p_n,
            st,
            ot,
            o["mapping_type"],
            o.get("fk_table") or "",
            o.get("fk_column") or "",
            bool(o.get("fk_on_subject", True)),
            bool(o.get("is_array", False)),
            o.get("edge_table") or "",
            o.get("subject_fk_column") or "",
            o.get("object_fk_column") or "",
            o.get("synthetic_edge_pk_column") or "",
            json.dumps(o.get("extra_columns") or {}),
            json.dumps({norm_token(k): v for k, v in (o.get("reified_edge_properties") or {}).items()}),
        ))

    obj_schema = T.StructType([
        T.StructField("spec_id", T.IntegerType(), False),
        T.StructField("p_norm", T.StringType(), False),
        T.StructField("subject_table", T.StringType(), False),
        T.StructField("object_table", T.StringType(), False),
        T.StructField("mapping_type", T.StringType(), False),
        T.StructField("fk_table", T.StringType(), False),
        T.StructField("fk_column", T.StringType(), False),
        T.StructField("fk_on_subject", T.BooleanType(), False),
        T.StructField("is_array", T.BooleanType(), False),
        T.StructField("edge_table", T.StringType(), False),
        T.StructField("subject_fk_column", T.StringType(), False),
        T.StructField("object_fk_column", T.StringType(), False),
        T.StructField("synthetic_edge_pk_column", T.StringType(), False),
        T.StructField("extra_columns_json", T.StringType(), False),
        T.StructField("reified_props_json", T.StringType(), False),
    ])
    obj_map_df = spark.createDataFrame(obj_rows, schema=obj_schema) if obj_rows else spark.createDataFrame([], schema=obj_schema)

    # 5. Resolve Concrete Table per Subject URI (Typed + Untyped Fallback)
    type_triples = (
        abox_df.filter(
            (F.col("o_kind") == "TYPE")
            & (F.col("o_val") != F.lit(OWL_NAMED_INDIVIDUAL_URI))
        )
        .withColumn(
            "o_local_norm",
            F.lower(
                F.regexp_replace(
                    F.regexp_extract(F.col("o_val"), r"([^/#>:]+)[/#>]*$", 1),
                    r"[^A-Za-z0-9]",
                    "",
                )
            ),
        )
    )

    typed_matches = type_triples.join(
        F.broadcast(class_map_df),
        type_triples["o_local_norm"] == class_map_df["class_norm"],
        how="inner",
    )
    rank_win = Window.partitionBy("s").orderBy(F.col("specificity_rank").desc(), F.col("class_local").asc())
    typed_entities = (
        typed_matches.withColumn("rn", F.row_number().over(rank_win))
        .filter(F.col("rn") == 1)
        .select(
            F.col("s"),
            F.col("table_name"),
            F.col("class_local").alias("leaf_class"),
            F.col("is_flattened_subclass"),
        )
    )

    typed_bnode_ids = typed_entities.filter(F.col("s").startswith("_:")).select(F.col("s").alias("bnode_id"))

    # Extract 1-hop literals (including typed blank-node entities) and 2-hop untyped blank-node struct literals
    direct_lits = abox_df.filter(F.col("o_kind") == "LIT").select(
        F.col("s"),
        F.col("p_norm"),
        F.lit("").alias("n_norm"),
        F.col("o_val").alias("lit_val"),
    )
    bnode_parents = abox_df.filter((~F.col("s_is_bnode")) & (F.col("o_kind") == "BNODE")).select(
        F.col("s"),
        F.col("p_norm"),
        F.col("o_val").alias("bnode_id"),
    )
    bnode_children = (
        abox_df.filter(F.col("s_is_bnode") & (F.col("o_kind") == "LIT"))
        .select(
            F.col("s").alias("bnode_id"),
            F.col("p_norm").alias("n_norm"),
            F.col("o_val").alias("lit_val"),
        )
        .join(typed_bnode_ids, on="bnode_id", how="left_anti")
    )
    nested_lits = bnode_parents.join(bnode_children, on="bnode_id", how="inner").select(
        "s", "p_norm", "n_norm", "lit_val"
    )
    all_lits_df = direct_lits.unionByName(nested_lits)

    obj_triples_df = abox_df.filter(F.col("o_kind").isin("URI", "BNODE")).select(
        F.col("s"), F.col("p_norm"), F.col("o_val").alias("o")
    )

    # Fallback inference for untyped URIs (<ClassName>_<ID> prefix or unambiguous property domain/range)
    candidate_uris = (
        all_lits_df.select(F.col("s").alias("u"))
        .union(obj_triples_df.select(F.col("s").alias("u")))
        .union(obj_triples_df.select(F.col("o").alias("u")))
        .filter(~F.col("u").startswith("_:"))
        .distinct()
        .join(typed_entities.select(F.col("s").alias("u")), on="u", how="left_anti")
    )

    prefix_inferred = (
        candidate_uris.withColumn(
            "u_local", F.regexp_extract(F.col("u"), r"([^/#>:]+)[/#>]*$", 1)
        )
        .filter(F.col("u_local").contains("_"))
        .withColumn(
            "prefix_norm",
            F.lower(F.regexp_replace(F.split(F.col("u_local"), "_").getItem(0), r"[^A-Za-z0-9]", "")),
        )
        .join(
            F.broadcast(class_map_df),
            F.col("prefix_norm") == class_map_df["class_norm"],
            how="inner",
        )
        .withColumn("rn", F.row_number().over(Window.partitionBy("u").orderBy(F.col("specificity_rank").desc())))
        .filter(F.col("rn") == 1)
        .select(
            F.col("u").alias("s"),
            F.col("table_name"),
            F.col("class_local").alias("leaf_class"),
            F.col("is_flattened_subclass"),
        )
    )

    entity_table_df = typed_entities.unionByName(prefix_inferred)

    unambig_subj = [(p, next(iter(ts))) for p, ts in subj_tables_by_prop.items() if len(ts) == 1]
    unambig_obj = [(p, next(iter(ts))) for p, ts in obj_tables_by_prop.items() if len(ts) == 1]
    if unambig_subj or unambig_obj:
        prop_inferred_parts = []
        if unambig_subj:
            us_df = spark.createDataFrame(unambig_subj, ["p_norm", "inferred_table"])
            prop_inferred_parts.append(
                obj_triples_df.join(F.broadcast(us_df), on="p_norm", how="inner")
                .select(F.col("s"), F.col("inferred_table").alias("table_name"))
            )
        if unambig_obj:
            uo_df = spark.createDataFrame(unambig_obj, ["p_norm", "inferred_table"])
            prop_inferred_parts.append(
                obj_triples_df.join(F.broadcast(uo_df), on="p_norm", how="inner")
                .select(F.col("o").alias("s"), F.col("inferred_table").alias("table_name"))
            )
        combined_prop_inf = prop_inferred_parts[0]
        for extra_p in prop_inferred_parts[1:]:
            combined_prop_inf = combined_prop_inf.unionByName(extra_p)
        dedup_prop_inf = (
            combined_prop_inf.join(entity_table_df.select("s"), on="s", how="left_anti")
            .groupBy("s")
            .agg(F.first("table_name").alias("table_name"))
            .withColumn("leaf_class", F.lit(""))
            .withColumn("is_flattened_subclass", F.lit(False))
        )
        entity_table_df = entity_table_df.unionByName(dedup_prop_inf)

    # 6. Resolve Primary Keys Globally per Entity URI
    pk_meta_rows = []
    for t_name, t_def in tables_meta.items():
        own_pk_col = t_def["primary_keys"][-1]
        col_meta = t_def["columns"].get(own_pk_col, {})
        max_l = col_meta.get("max_length")
        pk_meta_rows.append((t_name, pk_prop_by_table.get(t_name, ""), int(max_l) if max_l else -1))

    pk_meta_df = spark.createDataFrame(
        pk_meta_rows,
        schema=T.StructType([
            T.StructField("table_name", T.StringType(), False),
            T.StructField("pk_prop_norm", T.StringType(), False),
            T.StructField("pk_max_len", T.IntegerType(), False),
        ]),
    )

    raw_nat_pks = (
        all_lits_df.filter(F.col("n_norm") == "")
        .join(
            entity_table_df.join(F.broadcast(pk_meta_df), on="table_name"),
            on="s",
            how="inner",
        )
        .filter((F.col("pk_prop_norm") != "") & (F.col("p_norm") == F.col("pk_prop_norm")))
        .groupBy("s", "table_name")
        .agg(F.first("lit_val").alias("nat_pk"))
    )

    # Only use nat_pk as Primary Key when it is 1-to-1 unique across entities in that table
    # (prevents relative IDs like cardId="FModule" or portId="101" from collapsing distinct entities)
    nat_pk_candidates = (
        raw_nat_pks.groupBy("table_name", "nat_pk")
        .agg(F.count("s").alias("_subj_cnt"), F.first("s").alias("s"))
        .filter(F.col("_subj_cnt") == 1)
        .select("s", "nat_pk")
    )

    raw_local_expr = F.regexp_extract(F.col("s"), r"([^/#>:]+)[/#>]*$", 1)
    ns_module_expr = F.regexp_extract(F.col("s"), r"/ind/([^/#]+)#", 1)
    s_local_expr = F.when(
        (F.length(ns_module_expr) > 0) & (ns_module_expr != F.lit("ref")),
        F.concat_ws("_", ns_module_expr, raw_local_expr),
    ).otherwise(raw_local_expr)

    md5_hex = F.md5(F.col("s"))
    uuid_md5_expr = F.concat_ws(
        "-",
        F.substring(md5_hex, 1, 8),
        F.substring(md5_hex, 9, 4),
        F.substring(md5_hex, 13, 4),
        F.substring(md5_hex, 17, 4),
        F.substring(md5_hex, 21, 12),
    )

    entity_pk_df = (
        entity_table_df.join(F.broadcast(pk_meta_df), on="table_name", how="inner")
        .join(nat_pk_candidates, on="s", how="left")
        .withColumn(
            "own_pk",
            F.when(
                F.col("nat_pk").isNotNull()
                & ((F.col("pk_max_len") < 0) | (F.length(F.col("nat_pk")) <= F.col("pk_max_len"))),
                F.col("nat_pk"),
            )
            .when(
                (F.col("pk_max_len") < 0) | (F.length(s_local_expr) <= F.col("pk_max_len")),
                s_local_expr,
            )
            .otherwise(F.substring(uuid_md5_expr, 1, 36)),
        )
    )
    def _checkpoint_df(df: Any) -> Any:
        """Materializes df on executors and severs its Catalyst logical plan lineage
        so multi-hop FK joins keep O(1) driver AST size and eventLog memory."""
        try:
            return df.localCheckpoint(eager=True)
        except Exception:
            return spark.createDataFrame(df.rdd, df.schema).persist(StorageLevel.MEMORY_AND_DISK)

    # Apply exact pk_max_len truncation when pk_max_len > 0 and < 36
    entity_pk_df = _checkpoint_df(
        entity_pk_df.withColumn(
            "own_pk",
            F.when(
                (F.col("pk_max_len") > 0) & (F.length(F.col("own_pk")) > F.col("pk_max_len")),
                F.substring(uuid_md5_expr, 1, 36),
            ).otherwise(F.col("own_pk")),
        )
        .withColumn(
            "own_pk",
            F.when(
                (F.col("pk_max_len") > 0) & (F.length(F.col("own_pk")) > F.col("pk_max_len")),
                F.expr("substring(own_pk, 1, pk_max_len)"),
            ).otherwise(F.col("own_pk")),
        )
        .select("s", "table_name", "own_pk", "leaf_class", "is_flattened_subclass")
    )

    # 7. Single-Pass Global Datatype & Object Property Pre-Aggregation
    all_node_dt_df = _checkpoint_df(
        all_lits_df.join(entity_pk_df.select("s", "table_name", "own_pk"), on="s", how="inner")
        .join(
            F.broadcast(dt_map_df.filter(~F.col("is_pk"))),
            on=["table_name", "p_norm", "n_norm"],
            how="inner",
        )
        .groupBy("table_name", "own_pk", "column_name")
        .agg(
            F.first("lit_val", ignorenulls=True).alias("scalar_val"),
            F.collect_set("lit_val").alias("arr_val"),
        )
    )

    src_lookup = entity_pk_df.select(
        F.col("s"),
        F.col("table_name").alias("subject_table"),
        F.col("own_pk").alias("s_pk"),
    )
    dst_lookup = entity_pk_df.select(
        F.col("s").alias("o"),
        F.col("table_name").alias("object_table"),
        F.col("own_pk").alias("o_pk"),
    )
    resolved_obj_base = (
        obj_triples_df.join(src_lookup, on="s", how="inner")
        .join(dst_lookup, on="o", how="inner")
    )
    if reified_df is not None:
        resolved_obj_base = resolved_obj_base.join(
            reified_df,
            (resolved_obj_base["s"] == reified_df["r_s"])
            & (resolved_obj_base["p_norm"] == reified_df["r_p_norm"])
            & (resolved_obj_base["o"] == reified_df["r_o"]),
            how="left",
        ).drop("r_s", "r_p_norm", "r_o")
    else:
        resolved_obj_base = resolved_obj_base.withColumn(
            "reified_map", F.lit(None).cast(T.MapType(T.StringType(), T.StringType()))
        )

    resolved_obj_df = _checkpoint_df(
        resolved_obj_base.join(
            F.broadcast(obj_map_df),
            on=["p_norm", "subject_table", "object_table"],
            how="inner",
        )
    )

    # Release raw parsed_df and pre-index active table counts in 3 tiny aggregations
    parsed_df.unpersist()
    stmt_subjects.unpersist()

    node_table_counts: dict[str, int] = {
        r[0]: int(r[1]) for r in entity_pk_df.groupBy("table_name").count().collect()
    }
    edge_table_counts: dict[str, int] = {
        r[0]: int(r[1])
        for r in resolved_obj_df.filter(F.col("mapping_type") == "EDGE_TABLE")
        .groupBy("edge_table")
        .count()
        .collect()
    }
    emb_fk_table_counts: dict[str, int] = {
        r[0]: int(r[1])
        for r in resolved_obj_df.filter(F.col("mapping_type") == "EMBEDDED_FK")
        .groupBy("fk_table")
        .count()
        .collect()
    }

    # 8. Materialize Each Table in Topological Order, Enforce Constraints, Emit Shards & Load Spanner
    valid_pks_by_table: dict[str, Any] = {}
    valid_pks_nonempty: set[str] = set()
    table_row_counts: dict[str, int] = {}
    table_stmt_counts: dict[str, int] = {}
    orphan_rows_dropped: dict[str, int] = {}
    shard_directories: list[str] = []

    for idx_t, t_name in enumerate(topological_tables):
        t_def = tables_meta[t_name]
        pk_cols: list[str] = t_def["primary_keys"]
        own_pk_col: str = pk_cols[-1]
        cols_meta: dict[str, dict[str, Any]] = t_def["columns"]
        insertable_cols: list[dict[str, Any]] = [
            cols_meta[c_n] for c_n in t_def["column_order"] if not cols_meta[c_n].get("is_generated")
        ]

        has_node_rows = node_table_counts.get(t_name, 0) > 0
        has_edge_rows = edge_table_counts.get(t_name, 0) > 0
        if not has_node_rows and not has_edge_rows:
            continue

        # A. Build Node Rows (if any entities belong to t_name)
        table_df = None
        if has_node_rows:
            node_entities = (
                entity_pk_df.filter(F.col("table_name") == t_name)
                .groupBy("own_pk")
                .agg(
                    F.first("leaf_class", ignorenulls=True).alias("_leaf_class"),
                    F.max("is_flattened_subclass").alias("_is_flattened"),
                )
                .withColumnRenamed("own_pk", own_pk_col)
            )
            t_dt = all_node_dt_df.filter(F.col("table_name") == t_name)
            dt_pivoted = (
                t_dt.groupBy("own_pk")
                .agg(
                    F.map_from_entries(F.collect_list(F.struct("column_name", "scalar_val"))).alias("_dt_scalars"),
                    F.map_from_entries(F.collect_list(F.struct("column_name", "arr_val"))).alias("_dt_arrays"),
                )
                .withColumnRenamed("own_pk", own_pk_col)
            )

            has_emb_fk = emb_fk_table_counts.get(t_name, 0) > 0
            emb_fks = None
            if has_emb_fk:
                emb_fks = (
                    resolved_obj_df.filter(
                        (F.col("mapping_type") == "EMBEDDED_FK") & (F.col("fk_table") == t_name)
                    )
                    .withColumn(
                        "_target_pk",
                        F.when(F.col("fk_on_subject"), F.col("s_pk")).otherwise(F.col("o_pk")),
                    )
                    .withColumn(
                        "_ref_pk",
                        F.when(F.col("fk_on_subject"), F.col("o_pk")).otherwise(F.col("s_pk")),
                    )
                )
                fk_pivoted = (
                    emb_fks.groupBy("_target_pk", "fk_column")
                    .agg(
                        F.first("_ref_pk", ignorenulls=True).alias("fk_scalar"),
                        F.collect_set("_ref_pk").alias("fk_arr"),
                    )
                    .groupBy("_target_pk")
                    .agg(
                        F.map_from_entries(F.collect_list(F.struct("fk_column", "fk_scalar"))).alias("_fk_scalars"),
                        F.map_from_entries(F.collect_list(F.struct("fk_column", "fk_arr"))).alias("_fk_arrays"),
                    )
                    .withColumnRenamed("_target_pk", own_pk_col)
                )
                joined_nodes = node_entities.join(dt_pivoted, on=own_pk_col, how="left").join(
                    fk_pivoted, on=own_pk_col, how="left"
                )
            else:
                joined_nodes = node_entities.join(dt_pivoted, on=own_pk_col, how="left")

            select_exprs = []
            for c_spec in insertable_cols:
                c_n = c_spec["name"]
                if c_n == own_pk_col:
                    select_exprs.append(F.col(own_pk_col))
                elif c_spec.get("is_array"):
                    if has_emb_fk:
                        select_exprs.append(
                            F.coalesce(
                                F.col("_dt_arrays").getItem(c_n),
                                F.col("_fk_arrays").getItem(c_n),
                            ).alias(c_n)
                        )
                    else:
                        select_exprs.append(F.col("_dt_arrays").getItem(c_n).alias(c_n))
                else:
                    if has_emb_fk:
                        base_val = F.coalesce(
                            F.col("_dt_scalars").getItem(c_n),
                            F.col("_fk_scalars").getItem(c_n),
                        )
                    else:
                        base_val = F.col("_dt_scalars").getItem(c_n)
                    c_norm_low = norm_token(c_n)
                    if c_norm_low.endswith("type") or c_norm_low.endswith("category") or c_norm_low.endswith("class"):
                        base_val = F.when(
                            base_val.isNull() & F.col("_is_flattened") & (F.length(F.col("_leaf_class")) > 0),
                            F.col("_leaf_class"),
                        ).otherwise(base_val)
                    select_exprs.append(base_val.alias(c_n))

            table_df = joined_nodes.select(*select_exprs)

            if has_reifications and has_emb_fk and emb_fks is not None:
                reified_specs = [
                    o for o in mapping_spec.get("object_properties", [])
                    if o.get("mapping_type") == "EMBEDDED_FK"
                    and o.get("fk_table") == t_name
                    and o.get("reified_edge_properties")
                ]
                for r_spec in reified_specs:
                    for rp_local, rp_col in (r_spec.get("reified_edge_properties") or {}).items():
                        if rp_col in cols_meta and not cols_meta[rp_col].get("is_generated"):
                            rp_norm = norm_token(rp_local)
                            rp_vals = (
                                emb_fks.select(
                                    F.col("_target_pk").alias(own_pk_col),
                                    F.col("reified_map").getItem(rp_norm).alias("_rp_v"),
                                )
                                .filter(F.col("_rp_v").isNotNull())
                                .groupBy(own_pk_col)
                                .agg(F.first("_rp_v").alias("_rp_v"))
                            )
                            table_df = (
                                table_df.join(rp_vals, on=own_pk_col, how="left")
                                .withColumn(rp_col, F.coalesce(F.col(rp_col), F.col("_rp_v")))
                                .drop("_rp_v")
                            )

        # B. Build Dedicated Edge Rows in a Single Vectorized Projection (Zero Union Loop)
        if has_edge_rows:
            edge_matches = resolved_obj_df.filter(
                (F.col("mapping_type") == "EDGE_TABLE") & (F.col("edge_table") == t_name)
            )
            if t_def.get("no_self_loop_pairs"):
                edge_matches = edge_matches.filter(F.col("s_pk") != F.col("o_pk"))

            edge_specs = [
                o for o in mapping_spec.get("object_properties", [])
                if o.get("mapping_type") == "EDGE_TABLE" and o.get("edge_table") == t_name
            ]
            reified_col_to_norms: dict[str, list[str]] = {}
            extra_col_values: dict[str, list[tuple[str, str]]] = {}
            for e_spec in edge_specs:
                p_n = norm_token(e_spec["local_name"])
                for ex_c, ex_v in (e_spec.get("extra_columns") or {}).items():
                    extra_col_values.setdefault(ex_c, []).append((p_n, str(ex_v)))
                for rp_l, rp_c in (e_spec.get("reified_edge_properties") or {}).items():
                    reified_col_to_norms.setdefault(rp_c, []).append(norm_token(rp_l))

            e_exprs = []
            for c_spec in insertable_cols:
                c_n = c_spec["name"]
                max_l = c_spec.get("max_length") or 36
                synth_expr = F.concat(
                    F.lit("edge_"),
                    F.substring(
                        F.md5(F.concat_ws("|", F.col("s_pk"), F.col("p_norm"), F.col("o_pk"))),
                        1,
                        max(8, int(max_l) - 5),
                    ),
                )
                col_expr = (
                    F.when(F.col("subject_fk_column") == F.lit(c_n), F.col("s_pk"))
                    .when(F.col("object_fk_column") == F.lit(c_n), F.col("o_pk"))
                    .when(F.col("synthetic_edge_pk_column") == F.lit(c_n), synth_expr)
                )
                if c_n in extra_col_values:
                    for p_n_match, ex_str in extra_col_values[c_n]:
                        col_expr = col_expr.when(F.col("p_norm") == F.lit(p_n_match), F.lit(ex_str))
                if has_reifications and c_n in reified_col_to_norms:
                    rp_candidates = [F.col("reified_map").getItem(rn) for rn in reified_col_to_norms[c_n]]
                    col_expr = col_expr.otherwise(F.coalesce(*rp_candidates))
                elif c_spec.get("is_array"):
                    col_expr = col_expr.otherwise(F.lit(None).cast(T.ArrayType(T.StringType())))
                elif c_n in pk_cols:
                    disc_expr = F.substring(F.col("p_norm"), 1, int(max_l)) if c_spec.get("max_length") else F.col("p_norm")
                    col_expr = col_expr.otherwise(disc_expr)
                else:
                    col_expr = col_expr.otherwise(F.lit(None).cast(T.StringType()))

                e_exprs.append(col_expr.alias(c_n))

            projected_edges = edge_matches.select(*e_exprs)
            non_pk_cols = [c["name"] for c in insertable_cols if c["name"] not in pk_cols]
            if non_pk_cols:
                agg_exprs = [F.first(c_n, ignorenulls=True).alias(c_n) for c_n in non_pk_cols]
                combined_edges = projected_edges.groupBy(*pk_cols).agg(*agg_exprs).select(
                    *[c["name"] for c in insertable_cols]
                )
            else:
                combined_edges = projected_edges.dropDuplicates(pk_cols)

            table_df = combined_edges if table_df is None else table_df.unionByName(combined_edges).dropDuplicates(pk_cols)

        if table_df is None:
            continue

        # C. Validate Interleaved Parent PK & Cross-Table Foreign Keys
        interleave_parent = t_def.get("interleaved_parent")
        if interleave_parent and interleave_parent != t_name:
            if interleave_parent not in valid_pks_nonempty:
                continue
            parent_pks = tables_meta[interleave_parent]["primary_keys"]
            if len(pk_cols) >= len(parent_pks):
                ref_df = valid_pks_by_table[interleave_parent].toDF(
                    *[f"_ipk_{i}" for i in range(len(parent_pks))]
                )
                cond = None
                for i, child_pk_col in enumerate(pk_cols[: len(parent_pks)]):
                    eq = F.col(child_pk_col) == F.col(f"_ipk_{i}")
                    cond = eq if cond is None else (cond & eq)
                table_df = table_df.join(ref_df, cond, how="inner").drop(
                    *[f"_ipk_{i}" for i in range(len(parent_pks))]
                )

        skip_table_due_to_empty_required_fk = False
        for fk in t_def.get("foreign_keys", []):
            ref_t = fk["ref_table"]
            fk_cols_list = fk["columns"]
            ref_cols_list = fk["ref_columns"]
            if ref_t == t_name or len(fk_cols_list) != 1:
                continue
            fk_col = fk_cols_list[0]
            ref_col = ref_cols_list[0]
            if fk_col not in cols_meta or cols_meta[fk_col].get("is_array"):
                continue

            is_required_fk = bool(cols_meta[fk_col].get("not_null")) or (fk_col in pk_cols)
            if ref_t not in valid_pks_nonempty:
                if is_required_fk:
                    skip_table_due_to_empty_required_fk = True
                    break
                else:
                    table_df = table_df.withColumn(fk_col, F.lit(None).cast(T.StringType()))
                    continue

            ref_valid = valid_pks_by_table[ref_t].select(F.col(ref_col).alias("_valid_ref_pk"))
            if is_required_fk:
                table_df = (
                    table_df.join(ref_valid, F.col(fk_col) == F.col("_valid_ref_pk"), how="inner")
                    .drop("_valid_ref_pk")
                )
            else:
                table_df = (
                    table_df.join(ref_valid, F.col(fk_col) == F.col("_valid_ref_pk"), how="left")
                    .withColumn(
                        fk_col,
                        F.when(F.col("_valid_ref_pk").isNotNull(), F.col(fk_col)).otherwise(
                            F.lit(None).cast(T.StringType())
                        ),
                    )
                    .drop("_valid_ref_pk")
                )

        if skip_table_due_to_empty_required_fk:
            continue

        # D. Enforce CHECK No-Self-Loops & NOT NULL Column Defaults
        for c1, c2 in t_def.get("no_self_loop_pairs", []):
            if c1 in pk_cols and c2 in pk_cols:
                table_df = table_df.filter(F.col(c1) != F.col(c2))
            elif c1 in pk_cols and c2 in cols_meta:
                table_df = table_df.withColumn(
                    c2, F.when(F.col(c1) == F.col(c2), F.lit(None).cast(T.StringType())).otherwise(F.col(c2))
                )
            elif c2 in pk_cols and c1 in cols_meta:
                table_df = table_df.withColumn(
                    c1, F.when(F.col(c1) == F.col(c2), F.lit(None).cast(T.StringType())).otherwise(F.col(c1))
                )

        for c_spec in insertable_cols:
            c_n = c_spec["name"]
            if c_spec.get("not_null") and c_n not in pk_cols:
                def_val = default_for_not_null(c_spec, "default")
                if c_spec.get("is_array"):
                    table_df = table_df.withColumn(
                        c_n, F.coalesce(F.col(c_n), F.array().cast(T.ArrayType(T.StringType())))
                    )
                elif c_spec.get("default_expr") is None and not c_spec.get("allowed_values") and str(c_spec.get("sql_type", "STRING")).upper() == "STRING":
                    max_l = c_spec.get("max_length")
                    fb_expr = F.concat(F.lit(f"{c_n}_"), F.col(own_pk_col))
                    if max_l:
                        fb_expr = F.substring(fb_expr, 1, int(max_l))
                    table_df = table_df.withColumn(c_n, F.coalesce(F.col(c_n), fb_expr))
                else:
                    table_df = table_df.withColumn(c_n, F.coalesce(F.col(c_n), F.lit(str(def_val))))

        # Checkpoint table_df BEFORE self-FK BFS to sever ancestor lineage
        table_df = _checkpoint_df(table_df)

        # E. Self-Referential Foreign Key Ordering (Iterative BFS Hierarchy Levels)
        self_fk_cols = [
            fk["columns"][0]
            for fk in t_def.get("foreign_keys", [])
            if fk["ref_table"] == t_name and len(fk["columns"]) == 1 and fk["columns"][0] not in pk_cols
        ]

        cycle_updates_df = None
        if self_fk_cols and len(pk_cols) == 1:
            sfk = self_fk_cols[0]
            own_valid_pks = table_df.select(F.col(own_pk_col).alias("_self_valid_pk")).distinct()
            table_df = _checkpoint_df(
                table_df.join(own_valid_pks, F.col(sfk) == F.col("_self_valid_pk"), how="left")
                .withColumn(
                    sfk,
                    F.when(F.col("_self_valid_pk").isNotNull(), F.col(sfk)).otherwise(
                        F.lit(None).cast(T.StringType())
                    ),
                )
                .drop("_self_valid_pk")
            )

            # Iterative BFS depth assignment
            assigned_pks = _checkpoint_df(
                table_df.filter(
                    F.col(sfk).isNull() | (F.col(sfk) == F.col(own_pk_col))
                ).select(F.col(own_pk_col).alias("_pk"), F.lit(0).alias("_h_level"))
            )

            remaining = _checkpoint_df(
                table_df.join(
                    assigned_pks.select(F.col("_pk").alias(own_pk_col)), on=own_pk_col, how="left_anti"
                ).select(own_pk_col, sfk)
            )

            max_bfs_depth = 15
            for depth in range(1, max_bfs_depth + 1):
                if remaining.limit(1).count() == 0:
                    break
                newly_resolved = _checkpoint_df(
                    remaining.join(
                        assigned_pks.select(F.col("_pk").alias("_parent_pk")),
                        F.col(sfk) == F.col("_parent_pk"),
                        how="inner",
                    )
                    .select(F.col(own_pk_col).alias("_pk"), F.lit(depth).alias("_h_level"))
                )
                if newly_resolved.limit(1).count() == 0:
                    break
                assigned_pks = _checkpoint_df(assigned_pks.unionByName(newly_resolved))
                remaining = _checkpoint_df(
                    remaining.join(
                        newly_resolved.select(F.col("_pk").alias(own_pk_col)), on=own_pk_col, how="left_anti"
                    )
                )

            table_df = table_df.join(
                assigned_pks.withColumnRenamed("_pk", own_pk_col), on=own_pk_col, how="left"
            )

            # Break any remaining cycles cleanly via NULL on INSERT + trailing UPDATE
            cyclic_rows = table_df.filter(F.col("_h_level").isNull())
            if cyclic_rows.limit(1).count() > 0:
                cycle_updates_df = _checkpoint_df(cyclic_rows.select(own_pk_col, F.col(sfk).alias("_orig_sfk")))
                table_df = table_df.withColumn(
                    sfk,
                    F.when(F.col("_h_level").isNull(), F.lit(None).cast(T.StringType())).otherwise(F.col(sfk)),
                ).withColumn(
                    "_h_level",
                    F.coalesce(F.col("_h_level"), F.lit(max_bfs_depth + 1)),
                )
            table_df = _checkpoint_df(table_df)
        else:
            table_df = table_df.withColumn("_h_level", F.lit(0))

        # Single action to compute count & distinct levels simultaneously
        level_counts = {
            int(r[0]): int(r[1])
            for r in table_df.groupBy("_h_level").count().collect()
            if r[0] is not None
        }
        final_count = sum(level_counts.values())
        if final_count == 0:
            continue

        valid_pks_by_table[t_name] = _checkpoint_df(table_df.select(*pk_cols).distinct())
        valid_pks_nonempty.add(t_name)

        table_row_counts[t_name] = int(final_count)
        levels = sorted(level_counts.keys())
        col_names_only = [c["name"] for c in insertable_cols]

        # F. Emit Sorted Multi-Row SQL DML Shards & Optional Cloud Spanner Direct Writes
        total_stmts_for_table = 0
        for lvl in levels:
            lvl_df = table_df.filter(F.col("_h_level") == lvl)
            lvl_count = level_counts[lvl]
            if lvl_count == 0:
                continue

            # Hash-shuffle across partitions to avoid Spanner tablet split hotspotting
            num_shards = max(1, min(64, int(math.ceil(lvl_count / 50000.0))))
            shuffled_df = (
                lvl_df.withColumn("_pk_hash", F.xxhash64(*[F.col(pk) for pk in pk_cols]))
                .repartition(num_shards, F.col("_pk_hash"))
                .sortWithinPartitions("_pk_hash")
                .select(*col_names_only)
            )

            if dml_shards_prefix:
                shard_dir = f"{dml_shards_prefix.rstrip('/')}/{idx_t:03d}_{t_name}/level_{lvl:02d}"
                cols_bcast = insertable_cols
                t_bcast = t_name
                mr_size = multi_row_size

                def _partition_to_sql(iterator: Iterator[Any]) -> Iterator[str]:
                    dict_rows = (row.asDict(recursive=True) for row in iterator)
                    return format_multirow_insert_statements(t_bcast, cols_bcast, dict_rows, mr_size)

                sql_rdd = shuffled_df.rdd.mapPartitions(_partition_to_sql)
                sql_rdd.saveAsTextFile(shard_dir)
                shard_directories.append(shard_dir)
                total_stmts_for_table += int(math.ceil(lvl_count / float(max(1, multi_row_size))))

            if target_spanner:
                spanner_selects = [
                    _cast_expr_for_spanner(F.col(c_spec["name"]), c_spec, F, T).alias(c_spec["name"])
                    for c_spec in insertable_cols
                ]
                spanner_df = shuffled_df.select(*spanner_selects)
                mutations_per_tx = max(500, min(10000, 40000 // max(1, len(insertable_cols))))
                (
                    spanner_df.write.format("cloud-spanner")
                    .option("projectId", target_spanner["project_id"])
                    .option("instanceId", target_spanner["instance_id"])
                    .option("databaseId", target_spanner["database_id"])
                    .option("table", t_name)
                    .option("mutationType", "insert_or_update")
                    .option("enablePartialRowUpdates", "true")
                    .option("mutationsPerTransaction", str(mutations_per_tx))
                    .mode("append")
                    .save()
                )

        # Emit trailing UPDATE statements if any self-referential cycles were broken
        if cycle_updates_df is not None and dml_shards_prefix and self_fk_cols:
            sfk_col = validate_sql_identifier(self_fk_cols[0])
            pk_col_safe = validate_sql_identifier(own_pk_col)
            safe_t = validate_sql_identifier(t_name)
            sfk_spec = cols_meta[sfk_col]
            pk_spec = cols_meta[pk_col_safe]
            cycle_dir = f"{dml_shards_prefix.rstrip('/')}/{idx_t:03d}_{t_name}/level_99_cycles"

            def _cycle_to_sql(iterator: Iterator[Any]) -> Iterator[str]:
                for r in iterator:
                    d = r.asDict()
                    if d.get("_orig_sfk") is not None and d.get(pk_col_safe) is not None:
                        fk_lit = format_googlesql_literal(d["_orig_sfk"], sfk_spec)
                        pk_lit = format_googlesql_literal(d[pk_col_safe], pk_spec)
                        yield f"UPDATE {safe_t} SET {sfk_col} = {fk_lit} WHERE {pk_col_safe} = {pk_lit};"

            cycle_updates_df.rdd.mapPartitions(_cycle_to_sql).saveAsTextFile(cycle_dir)
            shard_directories.append(cycle_dir)

        table_stmt_counts[t_name] = total_stmts_for_table
        table_df.unpersist()

    elapsed_sec = round(time.time() - t0, 2)
    summary = {
        "status": "SUCCESS",
        "triples_gcs_uri": triples_gcs_uri,
        "table_row_counts": table_row_counts,
        "table_statement_counts": table_stmt_counts,
        "orphan_rows_dropped": orphan_rows_dropped,
        "total_rows": sum(table_row_counts.values()),
        "total_statements": sum(table_stmt_counts.values()),
        "shard_directories": shard_directories,
        "elapsed_seconds": elapsed_sec,
    }

    if summary_gcs_uri:
        _write_text_to_gcs_via_hadoop(spark, summary_gcs_uri, json.dumps(summary, indent=2))

    spark.stop()
    return summary


def main() -> None:
    parser = argparse.ArgumentParser(description="Dataproc Serverless RDF N-Triples to Cloud Spanner Loader")
    parser.add_argument(
        "--manifest-gcs-uri",
        required=True,
        help="GCS URI (gs://...) pointing to the staged job_manifest.json",
    )
    args = parser.parse_args()
    summary = run_spark_ntriples_job(args.manifest_gcs_uri)
    print(json.dumps(summary, indent=2))


if __name__ == "__main__":
    main()
