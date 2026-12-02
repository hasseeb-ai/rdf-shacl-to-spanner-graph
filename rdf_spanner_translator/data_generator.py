"""Scalable, zero-orphan Cloud Spanner Graph synthetic data generator & loader.

Drives a 1-shot LLM Domain Generation Blueprint (or deterministic `--no-llm` fallback)
through the zero-dependency `_datagen_runtime` engine and thread-safe
`SpannerMutationClient`, supporting:
  - Generic 3-layer pre-seeded lookup/taxonomy discovery (zero hardcoded table names)
  - 1-wave self-healing against live Cloud Spanner constraints
  - Single-RPC atomic `singleUseTransaction` mutations (zero orphans guaranteed)
  - Multi-worker parallel ingestion (`--workers N`) & continuous streaming (`--continuous`)
  - Offline compacted GoogleSQL export (`--output-sql`) and `--dry-run`
  - Standalone zero-Gemini customer handoff script export (`--export-script`)
"""

from __future__ import annotations

import copy
import json
import os
import random
import re
import signal
import threading
import time
from concurrent.futures import ThreadPoolExecutor, as_completed
from pathlib import Path
from typing import Any

from rich.console import Console
from rich.markup import escape as rich_escape
from rich.progress import (
    BarColumn,
    MofNCompleteColumn,
    Progress,
    SpinnerColumn,
    TaskProgressColumn,
    TextColumn,
    TimeElapsedColumn,
    TimeRemainingColumn,
)
from rich.table import Table

from .config import DEFAULT_GEMINI_MODEL
from .data_blueprint import (
    build_heuristic_blueprint,
    detect_preseeded_tables,
    extract_lookup_bindings,
    ground_and_validate_blueprint,
    repair_table_blueprint,
    synthesize_blueprint,
)
from ._datagen_runtime import (
    ConnectedSubgraphGenerator,
    WaveBuffer,
    _compact_sql_inserts,
    _parse_rows_from_seed_sql,
    _split_sql_statements,
    render_verification_html_report,
    verify_generated_graph,
    write_batches_as_sql,
)
from .triple_loader import ParsedSpannerDDL, _topological_sort_tables, parse_spanner_ddl
from .validator import SpannerMutationClient

console = Console()

MAX_CELLS_PER_TX = 12_000


def sort_tables_with_blueprint(
    parsed_ddl: ParsedSpannerDDL,
    blueprint: dict[str, Any],
) -> list[str]:
    """Topologically sorts DDL tables honoring both DDL FKs/interleaving and Blueprint parent_table/fk_ref dependencies."""
    base_order = _topological_sort_tables(parsed_ddl)
    base_rank = {t: i for i, t in enumerate(base_order)}
    all_tables = set(parsed_ddl.tables.keys())
    deps: dict[str, set[str]] = {t: set() for t in all_tables}
    children: dict[str, set[str]] = {t: set() for t in all_tables}

    def _add_dep(parent_t: str | None, child_t: str) -> None:
        if parent_t and parent_t in all_tables and parent_t != child_t:
            if parent_t not in deps[child_t]:
                deps[child_t].add(parent_t)
                children[parent_t].add(child_t)

    for tname, tdef in parsed_ddl.tables.items():
        if tdef.interleaved_parent:
            _add_dep(tdef.interleaved_parent, tname)
        for fk in tdef.foreign_keys:
            _add_dep(fk.ref_table, tname)
    for edge in parsed_ddl.edge_defs:
        _add_dep(edge.source_ref_table, edge.physical_table)
        _add_dep(edge.dest_ref_table, edge.physical_table)

    bp_tables = blueprint.get("tables") or {}
    for tname, entry in bp_tables.items():
        if tname not in all_tables or not isinstance(entry, dict):
            continue
        _add_dep(entry.get("parent_table"), tname)
        for rule in (entry.get("columns") or {}).values():
            if isinstance(rule, dict) and str(rule.get("kind") or "").lower() == "fk_ref":
                _add_dep(rule.get("table"), tname)
        for prof in entry.get("profiles") or []:
            if not isinstance(prof, dict):
                continue
            for rule in (prof.get("overrides") or {}).values():
                if isinstance(rule, dict) and str(rule.get("kind") or "").lower() == "fk_ref":
                    _add_dep(rule.get("table"), tname)
        for cobj in entry.get("constraints") or []:
            if isinstance(cobj, dict) and cobj.get("kind") == "distinct_pair":
                _add_dep(cobj.get("source_table"), tname)

    indeg = {t: len(d) for t, d in deps.items()}
    ready = sorted([t for t, deg in indeg.items() if deg == 0], key=lambda x: base_rank.get(x, 0))
    ordered: list[str] = []
    while ready:
        cur = ready.pop(0)
        ordered.append(cur)
        for nxt in sorted(children[cur], key=lambda x: base_rank.get(x, 0)):
            indeg[nxt] -= 1
            if indeg[nxt] == 0:
                ready.append(nxt)
        ready.sort(key=lambda x: base_rank.get(x, 0))

    for t in base_order:
        if t not in ordered:
            ordered.append(t)
    return ordered


def parsed_ddl_to_schema_meta(
    parsed_ddl: ParsedSpannerDDL,
    preseeded_tables: set[str] | None = None,
) -> dict[str, Any]:
    """Converts a `ParsedSpannerDDL` object into a plain JSON-serializable metadata dictionary."""
    preseeded = set(preseeded_tables) if preseeded_tables is not None else detect_preseeded_tables(parsed_ddl)
    lookup_bindings = extract_lookup_bindings(parsed_ddl, preseeded)
    table_order = _topological_sort_tables(parsed_ddl)

    tables_dict: dict[str, Any] = {}
    for tname, tdef in parsed_ddl.tables.items():
        cols_dict: dict[str, Any] = {}
        for cname, cdef in tdef.columns.items():
            cols_dict[cname] = {
                "sql_type": cdef.sql_type,
                "is_array": cdef.is_array,
                "max_length": cdef.max_length,
                "not_null": cdef.not_null,
                "is_generated": cdef.is_generated,
                "allowed_values": list(cdef.allowed_values),
                "stored_const_pin": cdef.stored_const_pin,
            }
        tables_dict[tname] = {
            "columns": cols_dict,
            "primary_keys": list(tdef.primary_keys),
            "interleaved_parent": tdef.interleaved_parent,
            "foreign_keys": [
                {
                    "columns": list(fk.columns),
                    "ref_table": fk.ref_table,
                    "ref_columns": list(fk.ref_columns),
                }
                for fk in tdef.foreign_keys
            ],
        }

    edge_defs = [
        {
            "physical_table": e.physical_table,
            "alias": e.alias,
            "source_keys": list(e.source_keys),
            "source_ref_table": e.source_ref_table,
            "source_ref_keys": list(e.source_ref_keys),
            "dest_keys": list(e.dest_keys),
            "dest_ref_table": e.dest_ref_table,
            "dest_ref_keys": list(e.dest_ref_keys),
            "labels": list(e.labels),
        }
        for e in parsed_ddl.edge_defs
    ]

    return {
        "graph_name": parsed_ddl.graph_name or "",
        "table_order": table_order,
        "tables": tables_dict,
        "edge_defs": edge_defs,
        "preseeded_tables": sorted(preseeded),
        "lookup_bindings": {f"{t}.{c}": bind for (t, c), bind in lookup_bindings.items()},
    }


def auto_discover_seed_sql(ddl_path: str) -> str | None:
    """Finds a companion seed SQL file (`*_seed.sql` / `*_taxonomy_seed.sql`) adjacent to the DDL."""
    p = Path(ddl_path)
    parent = p.parent
    name = p.name
    candidates: list[Path] = []
    if name.endswith("_schema.sql"):
        stem = name[:-11]
        candidates.append(parent / f"{stem}_taxonomy_seed.sql")
        candidates.append(parent / f"{stem}_seed.sql")
    if name.endswith(".sql"):
        stem = name[:-4]
        candidates.append(parent / f"{stem}_taxonomy_seed.sql")
        candidates.append(parent / f"{stem}_seed.sql")
    candidates.append(parent / "taxonomy_seed.sql")
    candidates.append(parent / "seed.sql")
    for cand in candidates:
        if cand.is_file():
            return str(cand)
    matches = sorted(parent.glob("*_seed.sql"))
    if len(matches) == 1:
        return str(matches[0])
    return None


def _identify_failing_table(
    error_msg: str,
    parsed_ddl: ParsedSpannerDDL,
    ddl_content: str,
    preseeded_tables: set[str] | None = None,
) -> str | None:
    """Identifies the physical Spanner table responsible for a CHECK/FK/column commit error."""
    skip = preseeded_tables or set()

    for m in re.finditer(r"\btable\s+[`'\"]?([A-Za-z_]\w*)[`'\"]?", error_msg, re.IGNORECASE):
        cand = m.group(1)
        if cand in parsed_ddl.tables:
            return cand

    constraint_to_table: dict[str, str] = {}
    for stmt in _split_sql_statements(ddl_content):
        tm = re.match(r"\s*CREATE\s+TABLE\s+`?([A-Za-z_]\w*)`?", stmt, re.IGNORECASE)
        if not tm:
            continue
        tname = tm.group(1)
        if tname not in parsed_ddl.tables:
            continue
        for cm in re.finditer(r"\bCONSTRAINT\s+`?([A-Za-z_]\w*)`?", stmt, re.IGNORECASE):
            constraint_to_table[cm.group(1)] = tname

    for cname, tname in sorted(constraint_to_table.items(), key=lambda x: len(x[0]), reverse=True):
        if re.search(rf"\b{re.escape(cname)}\b", error_msg):
            return tname

    for tname in sorted(parsed_ddl.tables.keys(), key=len, reverse=True):
        if tname in skip:
            continue
        if re.search(rf"\b{re.escape(tname)}\b", error_msg):
            return tname

    return None


def _needed_preseeded_columns(
    schema_meta: dict[str, Any],
    blueprint: dict[str, Any],
) -> dict[str, list[str]]:
    """Computes the exact columns required from each referenced pre-seeded lookup table."""
    preseeded = set(schema_meta.get("preseeded_tables") or [])
    tables_meta = schema_meta.get("tables") or {}
    needed: dict[str, set[str]] = {}

    for bind in (schema_meta.get("lookup_bindings") or {}).values():
        lt = bind.get("table")
        if lt in tables_meta:
            cols = needed.setdefault(lt, set())
            if bind.get("col"):
                cols.add(bind["col"])
            for fcol in (bind.get("filters") or {}).keys():
                cols.add(fcol)

    for bpt in (blueprint.get("tables") or {}).values():
        if not isinstance(bpt, dict):
            continue
        all_rules = list((bpt.get("columns") or {}).values())
        for prof in bpt.get("profiles") or []:
            all_rules.extend((prof.get("overrides") or {}).values())
        for rule in all_rules:
            if not isinstance(rule, dict):
                continue
            kind = str(rule.get("kind") or "").lower()
            if kind == "lookup_ref":
                lt = rule.get("table")
                if lt in tables_meta:
                    cols = needed.setdefault(lt, set())
                    if rule.get("col"):
                        cols.add(rule["col"])
                    for fcol in (rule.get("filters") or {}).keys():
                        cols.add(fcol)
            elif kind == "fk_ref":
                rt = rule.get("table")
                if rt in preseeded and rt in tables_meta:
                    cols = needed.setdefault(rt, set())
                    if rule.get("col"):
                        cols.add(rule["col"])

    out: dict[str, list[str]] = {}
    for lt, cols in needed.items():
        valid_cols = set(tables_meta[lt]["columns"].keys())
        cols.update(tables_meta[lt].get("primary_keys") or [])
        out[lt] = sorted(cols & valid_cols)
    return out


def _seed_and_load_preseeded(
    client: SpannerMutationClient,
    schema_meta: dict[str, Any],
    blueprint: dict[str, Any],
    seed_sql_path: str | None,
    force_reseed: bool = False,
) -> dict[str, list[dict[str, Any]]]:
    """Seeds external pre-seeded tables if empty (or forced), then loads their live lookup rows."""
    preseeded_tables = list(schema_meta.get("preseeded_tables") or [])
    if not preseeded_tables:
        return {}

    needed_cols = _needed_preseeded_columns(schema_meta, blueprint)
    check_tables = list(needed_cols.keys()) or preseeded_tables[:1]

    any_empty = False
    existing_total = 0
    for tname in check_tables:
        cnt_rows = client.query(f"SELECT COUNT(*) AS cnt FROM `{tname}`")
        cnt = int(cnt_rows[0]["cnt"]) if cnt_rows else 0
        existing_total += cnt
        if cnt == 0:
            any_empty = True

    if any_empty or force_reseed:
        if not seed_sql_path or not os.path.isfile(seed_sql_path):
            if any_empty:
                console.print(
                    f"[yellow]Warning:[/yellow] Pre-seeded table(s) {check_tables} are empty and no `--seed-sql` "
                    "file was found. Downstream lookup foreign keys may fail unless pre-populated."
                )
        else:
            with open(seed_sql_path, "r", encoding="utf-8") as f:
                seed_sql = f.read()
            raw_stmts = _split_sql_statements(seed_sql)
            compacted = _compact_sql_inserts(raw_stmts, rows_per_stmt=100)
            t0 = time.monotonic()
            client.execute_batch_dml(compacted, chunk_size=10)
            elapsed = time.monotonic() - t0
            console.print(
                f"[green]✓ Applied external seed SQL[/green] from [cyan]{seed_sql_path}[/cyan] "
                f"({len(raw_stmts)} statements compacted to {len(compacted)} multi-row statements in {elapsed:.1f}s)."
            )
    else:
        console.print(
            f"[dim]Skipping external seed SQL: pre-seeded lookup tables already contain {existing_total:,} rows "
            "(use --force-reseed to re-apply).[/dim]"
        )

    preseeded_rows: dict[str, list[dict[str, Any]]] = {}
    for tname, cols in needed_cols.items():
        if not cols:
            continue
        col_sql = ", ".join(f"`{c}`" for c in cols)
        preseeded_rows[tname] = client.query(f"SELECT {col_sql} FROM `{tname}`")
    return preseeded_rows


def _print_verification_summary(report: dict[str, Any]) -> None:
    """Renders a Rich summary of 4-layer verification, zero-orphan checks, invariants, and GQL queries."""
    tbl = Table(title="Spanner Table Row Distribution (Live COUNT)")
    tbl.add_column("Table", style="cyan")
    tbl.add_column("Rows", justify="right", style="green")
    non_zero = [(t, c) for t, c in report["table_counts"].items() if c > 0]
    for t, c in sorted(non_zero, key=lambda x: (-x[1], x[0])):
        tbl.add_row(t, f"{c:,}")
    zero_tables = [t for t, c in report["table_counts"].items() if c == 0]
    if zero_tables:
        tbl.add_row(f"[dim]({len(zero_tables)} empty tables)[/dim]", "[dim]0[/dim]")
    tbl.add_section()
    tbl.add_row("[bold]TOTAL ROWS[/bold]", f"[bold]{report['total_rows']:,}[/bold]")
    console.print(tbl)

    layers = report.get("layers") or []
    if layers:
        ltbl = Table(title="4-Layer Verification Summary")
        ltbl.add_column("Layer", style="cyan")
        ltbl.add_column("Mode")
        ltbl.add_column("Checks", justify="right")
        ltbl.add_column("Status")
        for ly in layers:
            st = ly["status"]
            st_disp = (
                "[bold green]PASS[/bold green]"
                if st == "PASS"
                else ("[bold red]FAIL[/bold red]" if st == "FAIL" else "[yellow]SKIPPED[/yellow]")
            )
            ltbl.add_row(ly["name"], "Enabled" if ly["enabled"] else "Not Provided", f"{ly['passed']}/{ly['total']}", st_disp)
        console.print(ltbl)

    orphans = report.get("orphan_checks") or []
    if orphans:
        failed_orphans = [c for c in orphans if not c["ok"]]
        shown = failed_orphans if len(orphans) > 25 and failed_orphans else orphans[:25]
        otbl = Table(title=f"Zero-Orphan Edge & FK Integrity ({sum(1 for c in orphans if c['ok'])}/{len(orphans)} Passed)")
        otbl.add_column("Edge Table", style="cyan")
        otbl.add_column("Side")
        otbl.add_column("Target Table", style="magenta")
        otbl.add_column("Orphans", justify="right")
        otbl.add_column("Status")
        for chk in shown:
            st = "[bold green]PASS[/bold green]" if chk["ok"] else "[bold red]FAIL[/bold red]"
            otbl.add_row(chk["edge_table"], chk["side"], chk["ref_table"], str(chk["orphans"]), st)
        if len(orphans) > len(shown):
            otbl.add_row(f"[dim]... +{len(orphans) - len(shown)} more passing checks (see HTML report)[/dim]", "", "", "0", "[green]PASS[/green]")
        console.print(otbl)

    invs = report.get("invariant_checks") or []
    if invs:
        itbl = Table(title=f"Blueprint / SHACL / Taxonomy Invariants ({sum(1 for c in invs if c['ok'])}/{len(invs)} Passed)")
        itbl.add_column("Layer", style="cyan")
        itbl.add_column("Table")
        itbl.add_column("Rule")
        itbl.add_column("Violations", justify="right")
        itbl.add_column("Status")
        for c in invs:
            st = "[bold green]PASS[/bold green]" if c["ok"] else "[bold red]FAIL[/bold red]"
            itbl.add_row(c["layer"], c["table"], c["name"], str(c["violations"]), st)
        console.print(itbl)

    gqls = report.get("gql_results") or []
    if gqls:
        gtbl = Table(title=f"Live GQL Verification ({sum(1 for g in gqls if g['ok'])}/{len(gqls)} Passed)")
        gtbl.add_column("Query", style="cyan")
        gtbl.add_column("Rows", justify="right")
        gtbl.add_column("Status")
        gtbl.add_column("Sample / Error")
        for g in gqls:
            st = "[bold green]PASS[/bold green]" if g["ok"] else "[bold red]FAIL[/bold red]"
            detail = (
                json.dumps(g["sample"][0])[:90]
                if (g["ok"] and g.get("sample"))
                else (rich_escape(g.get("error", "")[:90]) if not g["ok"] else "(0 rows)")
            )
            gtbl.add_row(g["name"], str(g["row_count"]), st, detail)
        console.print(gtbl)


# =============================================================================
# STANDALONE ZERO-GEMINI SCRIPT EXPORTER (`--export-script`)
# =============================================================================

_STANDALONE_REST_CLIENT_SRC = '''
# =============================================================================
# THREAD-SAFE SPANNER REST v1 MUTATION CLIENT (ZERO GRPC / ZERO GEMINI)
# =============================================================================

import google.auth
import google.auth.transport.requests
import httpx


def encode_spanner_rest_value(val):
    if val is None:
        return None
    if isinstance(val, bool):
        return val
    if isinstance(val, int):
        return str(val)
    if isinstance(val, Decimal):
        return format(val, "f")
    if isinstance(val, float):
        return val
    if isinstance(val, (bytes, bytearray)):
        return base64.b64encode(bytes(val)).decode("ascii")
    if isinstance(val, dict):
        return json.dumps(val, sort_keys=True)
    if isinstance(val, datetime):
        utc_dt = val.astimezone(timezone.utc) if val.tzinfo else val.replace(tzinfo=timezone.utc)
        return utc_dt.strftime("%Y-%m-%dT%H:%M:%SZ")
    if isinstance(val, date):
        return val.strftime("%Y-%m-%d")
    if isinstance(val, (list, tuple)):
        return [encode_spanner_rest_value(x) for x in val]
    return str(val)


class StandaloneSpannerClient:
    """Thread-safe Cloud Spanner / Emulator REST v1 client with per-worker sessions."""

    def __init__(self, database_path: str, use_emulator: bool = False, emulator_host: str | None = None, timeout: float = 120.0):
        self.use_emulator = bool(use_emulator or os.getenv("SPANNER_EMULATOR_HOST"))
        self.timeout = timeout
        self._lock = threading.Lock()
        self._local = threading.local()
        self._all_sessions: list[tuple[httpx.Client, str]] = []
        self._creds = None
        self._token: str | None = None

        if self.use_emulator:
            host = (emulator_host or os.getenv("SPANNER_EMULATOR_HOST") or "http://localhost:9020").strip()
            if not host.startswith(("http://", "https://")):
                host = f"http://{host}"
            self.base_url = host.rstrip("/")
        else:
            self.base_url = "https://spanner.googleapis.com"

        cleaned = database_path.strip("/")
        parts = cleaned.split("/")
        if len(parts) != 6 or parts[0] != "projects" or parts[2] != "instances" or parts[4] != "databases":
            raise ValueError("Expected projects/<PROJECT>/instances/<INSTANCE>/databases/<DATABASE>")
        self.project_id, self.instance_id, self.database_id = parts[1], parts[3], parts[5]
        self.instance_path = f"projects/{self.project_id}/instances/{self.instance_id}"
        self.database_path = cleaned

    def _get_http(self) -> httpx.Client:
        cli = getattr(self._local, "http", None)
        if cli is None:
            cli = httpx.Client(
                timeout=httpx.Timeout(connect=15.0, read=self.timeout, write=60.0, pool=15.0)
            )
            self._local.http = cli
        return cli

    def _reset_http(self) -> httpx.Client:
        old = getattr(self._local, "http", None)
        if old is not None:
            try:
                old.close()
            except Exception:
                pass
        self._local.http = None
        return self._get_http()

    def _headers(self, force_refresh: bool = False) -> dict[str, str]:
        if self.use_emulator:
            return {"Content-Type": "application/json"}
        with self._lock:
            if self._creds is None:
                self._creds, _ = google.auth.default(scopes=["https://www.googleapis.com/auth/cloud-platform"])
            if force_refresh or not self._creds.valid or not self._token:
                self._creds.refresh(google.auth.transport.requests.Request())
                self._token = self._creds.token
            tok = self._token
        return {"Authorization": f"Bearer {tok}", "Content-Type": "application/json"}

    def _request(self, method: str, path: str, json_body: dict | None = None) -> dict:
        url = f"{self.base_url}/v1/{path.lstrip('/')}"
        refreshed = False
        max_attempts = 8
        last_exc: Exception | None = None
        for attempt in range(max_attempts):
            http = self._get_http()
            try:
                resp = http.request(method, url, headers=self._headers(force_refresh=refreshed), json=json_body)
            except (httpx.TransportError, httpx.TimeoutException, OSError) as exc:
                last_exc = exc
                self._reset_http()
                if attempt < max_attempts - 1:
                    time.sleep(min(20.0, 0.4 * (2 ** attempt)) * random.uniform(0.8, 1.2))
                    continue
                raise RuntimeError(f"Spanner REST {method} {path} transport failed after {max_attempts} attempts: {exc}") from exc

            if resp.status_code in (200, 201):
                return resp.json() if resp.text else {}
            if resp.status_code == 401 and not self.use_emulator and not refreshed:
                refreshed = True
                continue
            if resp.status_code in (429, 500, 502, 503, 504) and attempt < max_attempts - 1:
                time.sleep(min(20.0, 0.4 * (2 ** attempt)) * random.uniform(0.8, 1.2))
                continue
            try:
                msg = resp.json().get("error", {}).get("message") or resp.text
            except Exception:
                msg = resp.text
            raise RuntimeError(f"Spanner REST {method} {path} failed ({resp.status_code}): {msg}")
        raise RuntimeError(f"Spanner REST {method} {path} exhausted retries: {last_exc}")

    def close(self) -> None:
        with self._lock:
            items = list(self._all_sessions)
            self._all_sessions.clear()
        seen: set[int] = set()
        for http, sess in items:
            try:
                http.delete(f"{self.base_url}/v1/{sess}", headers=self._headers())
            except Exception:
                pass
            if id(http) not in seen:
                seen.add(id(http))
                try:
                    http.close()
                except Exception:
                    pass

    def ensure_session(self) -> str:
        sess = getattr(self._local, "session", None)
        if not sess:
            sess = self._request("POST", f"{self.database_path}/sessions", {})["name"]
            self._local.session = sess
            with self._lock:
                self._all_sessions.append((self._get_http(), sess))
        return sess

    def _reset_session(self) -> str:
        self._local.session = None
        return self.ensure_session()

    def database_exists(self) -> bool:
        try:
            self._request("GET", self.database_path)
            return True
        except RuntimeError as exc:
            msg = str(exc).upper()
            if "(404)" in msg or "NOT_FOUND" in msg or "NOT FOUND" in msg:
                return False
            raise

    def _wait_lro(self, op_name: str, max_wait_sec: float = 900.0) -> None:
        deadline = time.monotonic() + max_wait_sec
        while True:
            op = self._request("GET", op_name)
            if op.get("done"):
                if "error" in op:
                    raise RuntimeError(f"DDL operation failed: {op['error'].get('message', op['error'])}")
                return
            if time.monotonic() >= deadline:
                raise RuntimeError(f"DDL operation timed out after {int(max_wait_sec)}s (operation: {op_name})")
            time.sleep(1.5)

    def create_database(self, ddl_statements: list[str]) -> None:
        op = self._request("POST", f"{self.instance_path}/databases", {"createStatement": f"CREATE DATABASE `{self.database_id}`", "extraStatements": ddl_statements})
        if op.get("name"):
            self._wait_lro(op["name"])

    def update_ddl(self, ddl_statements: list[str]) -> None:
        op = self._request("PATCH", f"{self.database_path}/ddl", {"statements": ddl_statements})
        if op.get("name"):
            self._wait_lro(op["name"])

    def query(self, sql: str) -> list[dict]:
        sess = self.ensure_session()
        for attempt in range(3):
            try:
                res = self._request("POST", f"{sess}:executeSql", {"transaction": {"singleUse": {"readOnly": {"strong": True}}}, "sql": sql})
                fields = [f["name"] for f in res.get("metadata", {}).get("rowType", {}).get("fields", [])]
                return [dict(zip(fields, row)) for row in res.get("rows", [])]
            except Exception as exc:
                if "SESSION NOT FOUND" in str(exc).upper() and attempt < 2:
                    sess = self._reset_session()
                    continue
                raise
        return []

    def execute_batch_dml(self, statements: list[str], chunk_size: int = 10) -> int:
        sess = self.ensure_session()
        total = 0
        for start in range(0, len(statements), chunk_size):
            chunk = statements[start : start + chunk_size]
            for attempt in range(5):
                tx_id = self._request("POST", f"{sess}:beginTransaction", {"options": {"readWrite": {}}})["id"]
                try:
                    resp = self._request("POST", f"{sess}:executeBatchDml", {"transaction": {"id": tx_id}, "statements": [{"sql": s} for s in chunk], "seqno": 1})
                    if resp.get("status", {}).get("code", 0) != 0:
                        raise RuntimeError(f"BatchDML error: {resp['status'].get('message', resp['status'])}")
                    self._request("POST", f"{sess}:commit", {"transactionId": tx_id})
                    total += len(chunk)
                    break
                except Exception as exc:
                    try:
                        self._request("POST", f"{sess}:rollback", {"transactionId": tx_id})
                    except Exception:
                        pass
                    if ("ABORTED" in str(exc).upper() or "SESSION NOT FOUND" in str(exc).upper()) and attempt < 4:
                        if "SESSION NOT FOUND" in str(exc).upper():
                            sess = self._reset_session()
                        time.sleep(0.3 * (2 ** attempt))
                        continue
                    raise
        return total

    def commit_mutations_atomic(self, table_batches: list[tuple[str, list[str], list[list]]]) -> int:
        mutations = []
        total_rows = 0
        for tname, cols, rows in table_batches:
            if not rows:
                continue
            mutations.append({"insertOrUpdate": {"table": tname, "columns": cols, "values": [[encode_spanner_rest_value(v) for v in r] for r in rows]}})
            total_rows += len(rows)
        if not mutations:
            return 0
        sess = self.ensure_session()
        payload = {"singleUseTransaction": {"readWrite": {}}, "mutations": mutations}
        for attempt in range(8):
            try:
                self._request("POST", f"{sess}:commit", payload)
                return total_rows
            except Exception as exc:
                msg = str(exc).upper()
                if any(k in msg for k in ("ABORTED", "SESSION NOT FOUND", "DEADLINE_EXCEEDED", "UNAVAILABLE")) and attempt < 7:
                    if "SESSION NOT FOUND" in msg:
                        sess = self._reset_session()
                    time.sleep(min(15.0, 0.25 * (2 ** attempt)) * random.uniform(0.75, 1.25))
                    continue
                raise
        raise RuntimeError("Atomic commit exhausted retries")
'''

_STANDALONE_MAIN_SRC = '''
# =============================================================================
# CLI ENTRYPOINT
# =============================================================================

MAX_CELLS_PER_TX = 12_000


def _standalone_needed_preseeded_cols() -> dict[str, list[str]]:
    preseeded = set(SCHEMA_META.get("preseeded_tables") or [])
    tables_meta = SCHEMA_META.get("tables") or {}
    needed: dict[str, set[str]] = {}
    for bind in (SCHEMA_META.get("lookup_bindings") or {}).values():
        lt = bind.get("table")
        if lt in tables_meta:
            cols = needed.setdefault(lt, set())
            if bind.get("col"):
                cols.add(bind["col"])
            for fcol in (bind.get("filters") or {}).keys():
                cols.add(fcol)
    for bpt in (BLUEPRINT.get("tables") or {}).values():
        if not isinstance(bpt, dict):
            continue
        all_rules = list((bpt.get("columns") or {}).values())
        for prof in bpt.get("profiles") or []:
            all_rules.extend((prof.get("overrides") or {}).values())
        for rule in all_rules:
            if not isinstance(rule, dict):
                continue
            kind = str(rule.get("kind") or "").lower()
            if kind == "lookup_ref":
                lt = rule.get("table")
                if lt in tables_meta:
                    cols = needed.setdefault(lt, set())
                    if rule.get("col"):
                        cols.add(rule["col"])
                    for fcol in (rule.get("filters") or {}).keys():
                        cols.add(fcol)
            elif kind == "fk_ref" and rule.get("table") in preseeded and rule.get("table") in tables_meta:
                cols = needed.setdefault(rule["table"], set())
                if rule.get("col"):
                    cols.add(rule["col"])
    out: dict[str, list[str]] = {}
    for lt, cols in needed.items():
        valid_cols = set(tables_meta[lt]["columns"].keys())
        cols.update(tables_meta[lt].get("primary_keys") or [])
        out[lt] = sorted(cols & valid_cols)
    return out


def main() -> None:
    parser = argparse.ArgumentParser(description="Standalone zero-orphan Cloud Spanner Graph synthetic data loader.")
    parser.add_argument("--project", default=os.getenv("GOOGLE_CLOUD_PROJECT"))
    parser.add_argument("--instance", default=os.getenv("SPANNER_INSTANCE"))
    parser.add_argument("--database", default=os.getenv("SPANNER_DATABASE"), help="Database ID or full projects/.../databases/... resource path.")
    parser.add_argument("--emulator", action="store_true", help="Target local Cloud Spanner Emulator.")
    parser.add_argument("--emulator-host", default=os.getenv("SPANNER_EMULATOR_HOST", "http://localhost:9020"))
    parser.add_argument("--ddl", default=None, help="Optional DDL file to apply with --create-db / --apply-ddl.")
    parser.add_argument("--create-db", action="store_true", help="Create the Spanner database using --ddl if it does not exist.")
    parser.add_argument("--apply-ddl", action="store_true", help="Apply --ddl to an empty existing database.")
    parser.add_argument("--seed-sql", "--taxonomy-seed", dest="seed_sql", default=None, help="Optional external seed SQL file for pre-seeded tables.")
    parser.add_argument("--force-reseed", "--force-reseed-taxonomy", dest="force_reseed", action="store_true")
    parser.add_argument("--waves", type=int, default=10, help="Number of connected subgraph waves (default: 10).")
    parser.add_argument("--target-rows", type=int, default=None, help="Stop once approximately this many total rows are written.")
    parser.add_argument("--continuous", action="store_true", help="Stream continuously until Ctrl-C (finishes active ACID commit cleanly).")
    parser.add_argument("--waves-per-tx", type=int, default=2, help="Waves packed per atomic commit (default: 2).")
    parser.add_argument("--workers", type=int, default=1, help="Parallel worker threads (default: 1).")
    parser.add_argument("--interval", type=float, default=0.0, help="Seconds to pause between commits.")
    parser.add_argument("--seed", type=int, default=None, help="Deterministic PRNG seed.")
    parser.add_argument("--output-sql", default=None, help="Write offline compacted GoogleSQL INSERT OR UPDATE file instead of committing.")
    parser.add_argument("--dry-run", action="store_true", help="Generate in-memory and report counts without touching Spanner.")
    parser.add_argument("--verify", action="store_true", help="Run zero-orphan checks, COUNT(*), and GQL queries after loading.")
    args = parser.parse_args()

    run_tag = f"R{random.randint(1000, 9999)}"
    preseeded_rows: dict[str, list[dict[str, Any]]] = {}
    preseeded_set = set(SCHEMA_META.get("preseeded_tables") or [])

    if args.dry_run or args.output_sql:
        if args.seed_sql and os.path.isfile(args.seed_sql):
            with open(args.seed_sql, "r", encoding="utf-8") as f:
                preseeded_rows = _parse_rows_from_seed_sql(f.read(), target_tables=preseeded_set or None)
        gen = ConnectedSubgraphGenerator(SCHEMA_META, BLUEPRINT, preseeded_rows, seed=args.seed, run_tag=run_tag)
        ref_batches = gen.generate_reference_batches()
        buf = WaveBuffer()
        waves = args.waves
        target = args.target_rows
        ref_rows = sum(len(r) for _, _, r in ref_batches)
        w_done = 0
        while (target is not None and (ref_rows + buf.total_rows()) < target) or (target is None and w_done < waves):
            gen.generate_wave(buf, w_done)
            w_done += 1
            if target is not None and w_done > 100_000:
                break
        wave_batches = buf.to_ordered_batches(SCHEMA_META["table_order"])
        total = ref_rows + buf.total_rows()
        if args.output_sql:
            out_dir = os.path.dirname(os.path.abspath(args.output_sql))
            if out_dir:
                os.makedirs(out_dir, exist_ok=True)
            with open(args.output_sql, "w", encoding="utf-8") as fp:
                write_batches_as_sql(ref_batches + wave_batches, SCHEMA_META, fp)
            print(f"Wrote {total:,} rows across {w_done} waves to {args.output_sql}")
        else:
            print(f"[DRY-RUN] Generated {total:,} rows ({ref_rows:,} reference + {buf.total_rows():,} transactional/join across {w_done} waves).")
        return

    db_path = args.database
    if db_path and not db_path.startswith("projects/"):
        if not args.project or not args.instance:
            raise SystemExit("Provide either full --database projects/.../databases/... or --project, --instance, and --database.")
        db_path = f"projects/{args.project}/instances/{args.instance}/databases/{db_path}"
    if not db_path:
        raise SystemExit("--database is required unless --dry-run or --output-sql is set.")

    client = StandaloneSpannerClient(db_path, use_emulator=args.emulator, emulator_host=args.emulator_host)
    stop_event = threading.Event()

    def _handle_sig(_signum, _frame):
        print("\\nGraceful shutdown requested — finishing active ACID commits (0 orphans)...")
        stop_event.set()

    prev_int = signal.signal(signal.SIGINT, _handle_sig)
    prev_term = signal.signal(signal.SIGTERM, _handle_sig)

    try:
        if args.create_db and not client.database_exists():
            if not args.ddl:
                raise SystemExit("--create-db requires --ddl.")
            with open(args.ddl, "r", encoding="utf-8") as f:
                client.create_database(_split_sql_statements(f.read()))
            print(f"Created database {client.database_path}")
        elif args.apply_ddl and args.ddl:
            tbls = client.query("SELECT table_name FROM information_schema.tables WHERE table_schema = ''")
            if not tbls:
                with open(args.ddl, "r", encoding="utf-8") as f:
                    client.update_ddl(_split_sql_statements(f.read()))
                print("Applied DDL to empty database.")

        if preseeded_set:
            needed = _standalone_needed_preseeded_cols()
            check_tbls = list(needed.keys()) or sorted(preseeded_set)[:1]
            any_empty = any(int((client.query(f"SELECT COUNT(*) AS cnt FROM `{t}`") or [{"cnt": 0}])[0]["cnt"]) == 0 for t in check_tbls)
            if (any_empty or args.force_reseed) and args.seed_sql and os.path.isfile(args.seed_sql):
                with open(args.seed_sql, "r", encoding="utf-8") as f:
                    compacted = _compact_sql_inserts(_split_sql_statements(f.read()), rows_per_stmt=100)
                client.execute_batch_dml(compacted, chunk_size=10)
                print(f"Applied external seed SQL ({len(compacted)} compacted statements).")
            for tname, cols in needed.items():
                if cols:
                    col_sql = ", ".join(f"`{c}`" for c in cols)
                    preseeded_rows[tname] = client.query(f"SELECT {col_sql} FROM `{tname}`")

        t0 = time.monotonic()
        master_gen = ConnectedSubgraphGenerator(SCHEMA_META, BLUEPRINT, preseeded_rows, worker_id=0, num_workers=args.workers, seed=args.seed, run_tag=run_tag)
        ref_batches = master_gen.generate_reference_batches()
        ref_rows = client.commit_mutations_atomic(ref_batches) if ref_batches else 0
        print(f"Committed reference world: {ref_rows:,} rows")

        shared_lock = threading.Lock()
        counters = {"rows": ref_rows, "waves": 0, "commits": 1 if ref_rows else 0, "next_wave": 0}

        def _claim_wave() -> int | None:
            with shared_lock:
                if stop_event.is_set():
                    return None
                if not args.continuous:
                    if args.target_rows is not None and counters["rows"] >= args.target_rows:
                        return None
                    if args.target_rows is None and counters["next_wave"] >= args.waves:
                        return None
                idx = counters["next_wave"]
                counters["next_wave"] += 1
                return idx

        def _worker(wid: int) -> None:
            wgen = ConnectedSubgraphGenerator(SCHEMA_META, BLUEPRINT, preseeded_rows, worker_id=wid + 1, num_workers=args.workers, seed=args.seed, run_tag=f"{run_tag}W{wid}")
            wgen.ref_pool = copy.deepcopy(master_gen.ref_pool)
            buf = WaveBuffer()
            w_in_tx = 0
            while not stop_event.is_set():
                w_idx = _claim_wave()
                if w_idx is None:
                    break
                wgen.generate_wave(buf, w_idx)
                w_in_tx += 1
                if w_in_tx >= max(1, args.waves_per_tx) or buf.total_cell_mutations() >= MAX_CELLS_PER_TX:
                    committed = client.commit_mutations_atomic(buf.to_ordered_batches(SCHEMA_META["table_order"]))
                    with shared_lock:
                        counters["rows"] += committed
                        counters["waves"] += w_in_tx
                        counters["commits"] += 1
                    buf = WaveBuffer()
                    w_in_tx = 0
                    if args.interval > 0 and not stop_event.is_set():
                        time.sleep(args.interval)
            if w_in_tx > 0 and buf.total_rows() > 0:
                committed = client.commit_mutations_atomic(buf.to_ordered_batches(SCHEMA_META["table_order"]))
                with shared_lock:
                    counters["rows"] += committed
                    counters["waves"] += w_in_tx
                    counters["commits"] += 1

        workers = max(1, args.workers)
        if workers == 1:
            _worker(0)
        else:
            with ThreadPoolExecutor(max_workers=workers) as pool:
                futs = [pool.submit(_worker, w) for w in range(workers)]
                for f in as_completed(futs):
                    f.result()

        elapsed = max(0.001, time.monotonic() - t0)
        print(f"Done! {counters['rows']:,} rows in {counters['commits']} ACID commits ({counters['waves']} waves) in {elapsed:.2f}s ({counters['rows']/elapsed:,.0f} rows/s).")

        if args.verify:
            rep = verify_generated_graph(client, SCHEMA_META, BLUEPRINT)
            print(f"Verification: {'PASS' if rep['ok'] else 'FAIL'} | Total DB Rows: {rep['total_rows']:,} | Orphans: {rep['total_orphans']} | GQL Passed: {sum(1 for g in rep['gql_results'] if g['ok'])}/{len(rep['gql_results'])}")
            for g in rep["gql_results"]:
                print(f"  - {g['name']}: {'PASS' if g['ok'] else 'FAIL'} ({g['row_count']} rows)")
            if not rep["ok"]:
                raise SystemExit(1)
    finally:
        signal.signal(signal.SIGINT, prev_int)
        signal.signal(signal.SIGTERM, prev_term)
        client.close()


if __name__ == "__main__":
    main()
'''


def export_standalone_script(
    blueprint: dict[str, Any],
    parsed_ddl: ParsedSpannerDDL,
    output_py_path: str,
    preseeded_tables: set[str] | None = None,
) -> tuple[str, str]:
    """Exports a self-contained zero-Gemini Python data loader + sibling `requirements.txt`."""
    schema_meta = parsed_ddl_to_schema_meta(parsed_ddl, preseeded_tables=preseeded_tables)
    runtime_path = Path(__file__).with_name("_datagen_runtime.py")
    runtime_src = runtime_path.read_text(encoding="utf-8")
    runtime_body = re.sub(r'^""".*?"""\s*', "", runtime_src, count=1, flags=re.DOTALL)
    runtime_body = re.sub(r"from __future__ import annotations\s*", "", runtime_body, count=1)

    header = '''#!/usr/bin/env python3
"""Standalone Cloud Spanner Graph Synthetic Data Loader (Zero-Gemini / Zero-Orphan).

Generated by `rdf-spanner-translator generate-data --export-script`.
Requires only: pip install -r requirements.txt (google-auth, httpx).
"""

from __future__ import annotations

import argparse
import copy
import os
import signal
import sys
import threading
import time
from concurrent.futures import ThreadPoolExecutor, as_completed
'''

    embedded_data = (
        "\n# =============================================================================\n"
        "# EMBEDDED SCHEMA METADATA & VERIFIED DOMAIN GENERATION BLUEPRINT\n"
        "# =============================================================================\n\n"
        f"SCHEMA_META = json.loads({json.dumps(json.dumps(schema_meta, indent=2))})\n\n"
        f"BLUEPRINT = json.loads({json.dumps(json.dumps(blueprint, indent=2))})\n"
    )

    full_script = (
        header
        + "\n"
        + runtime_body.strip()
        + "\n\n"
        + _STANDALONE_REST_CLIENT_SRC.strip()
        + "\n\n"
        + embedded_data
        + "\n\n"
        + _STANDALONE_MAIN_SRC.strip()
        + "\n"
    )

    out_path = Path(output_py_path)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text(full_script, encoding="utf-8")
    try:
        os.chmod(out_path, 0o755)
    except OSError:
        pass

    req_path = out_path.parent / "requirements.txt"
    req_path.write_text("google-auth>=2.29.0\nhttpx>=0.27.0\n", encoding="utf-8")
    return str(out_path), str(req_path)


# =============================================================================
# MAIN DATA GENERATOR ORCHESTRATOR
# =============================================================================

def run_data_generator(
    ddl_path: str,
    database: str | None = None,
    seed_sql: str | None = None,
    force_reseed: bool = False,
    preseeded_tables: list[str] | set[str] | None = None,
    shacl_path: str | None = None,
    blueprint_path: str | None = None,
    save_blueprint: str | None = None,
    no_llm: bool = False,
    model_name: str = DEFAULT_GEMINI_MODEL,
    create_db: bool = False,
    apply_ddl: bool = False,
    use_emulator: bool = False,
    emulator_host: str | None = None,
    waves: int = 10,
    target_rows: int | None = None,
    continuous: bool = False,
    waves_per_tx: int | None = None,
    workers: int = 1,
    interval: float = 0.0,
    seed: int | None = None,
    output_sql: str | None = None,
    export_script: str | None = None,
    dry_run: bool = False,
    verify: bool = False,
    max_heal_attempts: int = 5,
) -> dict[str, Any]:
    """Orchestrates Blueprint synthesis, 1-wave self-healing, parallel ACID loading, and verification."""
    with open(ddl_path, "r", encoding="utf-8") as f:
        ddl_content = f.read()

    shacl_text: str | None = None
    if shacl_path and os.path.isfile(shacl_path):
        with open(shacl_path, "r", encoding="utf-8") as f:
            shacl_text = f.read()

    parsed_ddl = parse_spanner_ddl(ddl_content)
    if not parsed_ddl.tables:
        raise ValueError(f"No CREATE TABLE statements found in DDL file: {ddl_path}")

    # Resolve optional external seed SQL and detect pre-seeded tables generically (3 layers)
    effective_seed_sql = seed_sql or auto_discover_seed_sql(ddl_path)
    seed_sql_text: str | None = None
    if effective_seed_sql and os.path.isfile(effective_seed_sql):
        with open(effective_seed_sql, "r", encoding="utf-8") as f:
            seed_sql_text = f.read()

    detected_preseeded = detect_preseeded_tables(
        parsed_ddl=parsed_ddl,
        seed_sql_text=seed_sql_text,
        explicit_tables=preseeded_tables,
    )
    schema_meta = parsed_ddl_to_schema_meta(parsed_ddl, preseeded_tables=detected_preseeded)
    if detected_preseeded:
        console.print(
            f"[dim]Detected {len(detected_preseeded)} pre-seeded external table(s): "
            f"{', '.join(sorted(detected_preseeded))}[/dim]"
        )

    # 1. Resolve Blueprint (loaded JSON / deterministic heuristic / 1-shot LLM)
    if blueprint_path:
        with open(blueprint_path, "r", encoding="utf-8") as f:
            raw_bp = json.load(f)
        blueprint = ground_and_validate_blueprint(raw_bp, parsed_ddl, preseeded_tables=detected_preseeded)
        console.print(f"[green]✓ Loaded & grounded Blueprint[/green] from [cyan]{blueprint_path}[/cyan]")
    elif no_llm:
        blueprint = build_heuristic_blueprint(parsed_ddl, preseeded_tables=detected_preseeded)
        console.print(f"[green]✓ Built offline heuristic Blueprint[/green] ({len(parsed_ddl.tables)} tables, 0 LLM calls)")
    else:
        with console.status(f"[cyan]Synthesizing Domain Generation Blueprint via {model_name} (1-shot)..."):
            blueprint = synthesize_blueprint(
                ddl_content,
                parsed_ddl,
                model_name=model_name,
                preseeded_tables=detected_preseeded,
                shacl_text=shacl_text,
            )
        tiers: dict[str, int] = {}
        for tinfo in blueprint.get("tables", {}).values():
            t = tinfo.get("tier", "unknown")
            tiers[t] = tiers.get(t, 0) + 1
        tier_summary = ", ".join(f"{k}={v}" for k, v in sorted(tiers.items()))
        console.print(f"[green]✓ Synthesized & grounded Blueprint[/green] ({len(parsed_ddl.tables)} tables: {tier_summary})")

    schema_meta["table_order"] = sort_tables_with_blueprint(parsed_ddl, blueprint)

    run_tag = f"R{random.Random(seed).randint(1000, 9999) if seed is not None else random.randint(1000, 9999)}"

    def _persist_outputs(bp: dict[str, Any]) -> None:
        if save_blueprint:
            out_dir = os.path.dirname(os.path.abspath(save_blueprint))
            if out_dir:
                os.makedirs(out_dir, exist_ok=True)
            with open(save_blueprint, "w", encoding="utf-8") as f:
                json.dump(bp, f, indent=2)
            console.print(f"[green]✓ Saved verified Blueprint JSON[/green] to [cyan]{save_blueprint}[/cyan]")
        if export_script:
            py_p, req_p = export_standalone_script(
                bp,
                parsed_ddl,
                export_script,
                preseeded_tables=detected_preseeded,
            )
            console.print(
                f"[green]✓ Exported standalone zero-Gemini script[/green] to [cyan]{py_p}[/cyan] "
                f"(+ [dim]{req_p}[/dim])"
            )

    # 2. Offline mode (--dry-run, --output-sql, or no live Spanner database target)
    is_emu = bool(use_emulator or os.getenv("SPANNER_EMULATOR_HOST"))
    offline_only = dry_run or bool(output_sql) or (not database and not is_emu)
    if offline_only:
        preseeded_rows: dict[str, list[dict[str, Any]]] = {}
        if seed_sql_text and detected_preseeded:
            preseeded_rows = _parse_rows_from_seed_sql(seed_sql_text, target_tables=detected_preseeded)

        t0 = time.monotonic()
        gen = ConnectedSubgraphGenerator(
            schema_meta=schema_meta,
            blueprint=blueprint,
            preseeded_rows=preseeded_rows,
            worker_id=0,
            num_workers=1,
            seed=seed,
            run_tag=run_tag,
        )
        ref_batches = gen.generate_reference_batches()
        ref_rows = sum(len(r) for _, _, r in ref_batches)
        buf = WaveBuffer()
        w_done = 0
        while (target_rows is not None and (ref_rows + buf.total_rows()) < target_rows) or (
            target_rows is None and w_done < waves
        ):
            gen.generate_wave(buf, w_done)
            w_done += 1
            if target_rows is not None and w_done > 100_000:
                break
        wave_batches = buf.to_ordered_batches(schema_meta["table_order"])
        all_batches = ref_batches + wave_batches
        total_rows = ref_rows + buf.total_rows()
        elapsed = max(0.001, time.monotonic() - t0)

        if output_sql:
            out_dir = os.path.dirname(os.path.abspath(output_sql))
            if out_dir:
                os.makedirs(out_dir, exist_ok=True)
            with open(output_sql, "w", encoding="utf-8") as fp:
                fp.write(f"-- Generated by rdf-spanner-translator generate-data ({total_rows:,} rows, {w_done} waves)\n")
                if effective_seed_sql and detected_preseeded:
                    fp.write(f"-- Note: Apply external seed SQL first via: {effective_seed_sql}\n")
                write_batches_as_sql(all_batches, schema_meta, fp)
            console.print(
                f"[bold green]✓ Wrote {total_rows:,} rows[/bold green] ({w_done} waves) to [cyan]{output_sql}[/cyan] "
                f"in {elapsed:.2f}s ({total_rows / elapsed:,.0f} rows/s)."
            )
        else:
            console.print(
                f"[bold green]✓ Dry-Run Complete:[/bold green] {total_rows:,} rows "
                f"({ref_rows:,} reference + {buf.total_rows():,} transactional/join across {w_done} waves) "
                f"in {elapsed:.2f}s ({total_rows / elapsed:,.0f} rows/s)."
            )

        _persist_outputs(blueprint)
        per_table: dict[str, int] = {}
        for t, _, rows in all_batches:
            per_table[t] = per_table.get(t, 0) + len(rows)
        return {
            "ok": True,
            "mode": "output_sql" if output_sql else "dry_run",
            "total_rows": total_rows,
            "waves_completed": w_done,
            "commits": 0,
            "elapsed_sec": elapsed,
            "table_counts": per_table,
            "blueprint": blueprint,
            "verification": None,
        }

    # 3. Live Cloud Spanner / Emulator mode
    client = SpannerMutationClient(
        database_path=database or "test-db",
        use_emulator=is_emu,
        emulator_host=emulator_host,
    )

    stop_event = threading.Event()
    is_main_thread = threading.current_thread() is threading.main_thread()
    prev_sigint = None
    prev_sigterm = None

    def _on_signal(_signum, _frame):
        console.print("\n[yellow]Graceful shutdown requested — completing active ACID commits (0 orphans)...[/yellow]")
        stop_event.set()

    if is_main_thread:
        prev_sigint = signal.signal(signal.SIGINT, _on_signal)
        prev_sigterm = signal.signal(signal.SIGTERM, _on_signal)

    try:
        # 3a. Optional DB creation / DDL application
        if create_db and not client.database_exists():
            with console.status(f"[cyan]Creating Spanner database `{client.database_id}` with DDL..."):
                client.create_database(_split_sql_statements(ddl_content))
            console.print(f"[green]✓ Created database[/green] [cyan]{client.database_path}[/cyan]")
        elif apply_ddl:
            existing_tbls = client.query(
                "SELECT table_name FROM information_schema.tables WHERE table_schema = ''"
            )
            if not existing_tbls:
                with console.status("[cyan]Applying DDL to empty Spanner database..."):
                    client.update_ddl(_split_sql_statements(ddl_content))
                console.print(f"[green]✓ Applied DDL[/green] ({len(parsed_ddl.tables)} tables)")

        # 3b. External pre-seeded lookup/taxonomy tables check, seeding & loading
        preseeded_rows = _seed_and_load_preseeded(
            client=client,
            schema_meta=schema_meta,
            blueprint=blueprint,
            seed_sql_path=effective_seed_sql,
            force_reseed=force_reseed,
        )

        # 3c. 1-Wave Self-Healing Trial (commits reference world + Wave #0 atomically)
        t0 = time.monotonic()
        master_gen: ConnectedSubgraphGenerator | None = None
        ref_rows = 0
        trial_wave_rows = 0
        healed_tables: list[str] = []

        wave1_cells = 0
        for attempt in range(max_heal_attempts + 1):
            master_gen = ConnectedSubgraphGenerator(
                schema_meta=schema_meta,
                blueprint=blueprint,
                preseeded_rows=preseeded_rows,
                worker_id=0,
                num_workers=max(1, workers),
                seed=seed,
                run_tag=run_tag,
            )
            try:
                ref_batches = master_gen.generate_reference_batches()
                ref_rows = client.commit_mutations_atomic(ref_batches) if ref_batches else 0
                trial_buf = WaveBuffer()
                if waves > 0 or target_rows is not None or continuous:
                    master_gen.generate_wave(trial_buf, 0)
                    wave1_cells = trial_buf.total_cell_mutations()
                    trial_wave_rows = (
                        client.commit_mutations_atomic(trial_buf.to_ordered_batches(schema_meta["table_order"]))
                        if trial_buf.total_rows() > 0
                        else 0
                    )
                    # Wave #1 Invariant Gate (Optimization 1.2)
                    has_invariants = bool(
                        shacl_text
                        or blueprint.get("post_aggregates")
                        or any(
                            isinstance(t, dict) and t.get("constraints")
                            for t in (blueprint.get("tables") or {}).values()
                        )
                    )
                    if has_invariants and trial_wave_rows > 0:
                        inv_rep = verify_generated_graph(
                            client,
                            schema_meta,
                            blueprint,
                            shacl_text=shacl_text,
                            check_counts=False,
                            check_orphans=False,
                            check_gql=False,
                        )
                        failed_inv = [c for c in inv_rep.get("invariant_checks") or [] if not c.get("ok")]
                        if failed_inv:
                            fi = failed_inv[0]
                            raise RuntimeError(
                                f"Wave #1 invariant violation on table `{fi['table']}`: "
                                f"{fi['name']} ({fi['violations']} violation(s))"
                            )
                break
            except Exception as exc:
                err_str = str(exc)
                failing_table = _identify_failing_table(err_str, parsed_ddl, ddl_content, detected_preseeded)
                if no_llm or attempt >= max_heal_attempts or not failing_table:
                    raise RuntimeError(
                        f"Trial Wave #1 failed on table `{failing_table or 'unknown'}`: {err_str}"
                    ) from exc
                short_err = err_str.split("): ", 1)[-1] if "): " in err_str else err_str
                console.print(
                    f"[yellow]Self-healing attempt {attempt + 1}/{max_heal_attempts}[/yellow] "
                    f"for table [bold cyan]{failing_table}[/bold cyan]: [dim]{rich_escape(short_err[:260])}[/dim]"
                )
                blueprint = repair_table_blueprint(
                    blueprint=blueprint,
                    table_name=failing_table,
                    ddl_content=ddl_content,
                    error_message=err_str,
                    parsed_ddl=parsed_ddl,
                    model_name=model_name,
                    preseeded_tables=detected_preseeded,
                )
                schema_meta["table_order"] = sort_tables_with_blueprint(parsed_ddl, blueprint)
                healed_tables.append(failing_table)

        assert master_gen is not None
        if waves_per_tx is None:
            eff_waves_per_tx = max(1, min(25, MAX_CELLS_PER_TX // max(1, wave1_cells))) if wave1_cells > 0 else 2
            console.print(
                f"[dim]Auto-packed batching: {eff_waves_per_tx} waves/tx "
                f"(~{wave1_cells:,} cells/wave, cap {MAX_CELLS_PER_TX:,} cells/tx)[/dim]"
            )
        else:
            eff_waves_per_tx = max(1, waves_per_tx)
        console.print(
            f"[green]✓ Trial Wave #1 committed atomically[/green] "
            f"({ref_rows:,} reference + {trial_wave_rows:,} wave rows; 0 constraint errors)."
        )

        # Persist verified blueprint & standalone script AFTER self-healing passes
        _persist_outputs(blueprint)

        # 3d. High-throughput Scale Phase (remaining waves, single-thread or multi-worker)
        shared_lock = threading.Lock()
        initial_waves = 1 if (waves > 0 or target_rows is not None or continuous) else 0
        initial_commits = (1 if ref_rows > 0 else 0) + (1 if trial_wave_rows > 0 else 0)
        scale_t0 = time.monotonic()
        counters = {
            "rows": ref_rows + trial_wave_rows,
            "waves": initial_waves,
            "commits": initial_commits,
            "next_wave": initial_waves,
            "last_log": scale_t0,
        }

        def _fmt_eta(done_val: int, goal_val: int, elapsed_s: float) -> str:
            if done_val <= 0 or goal_val <= done_val or elapsed_s <= 0.5:
                return "--"
            rem_s = int((goal_val - done_val) * (elapsed_s / done_val))
            m, s = divmod(rem_s, 60)
            h, m = divmod(m, 60)
            return f"{h}h{m:02d}m" if h else (f"{m}m{s:02d}s" if m else f"{s}s")

        def _claim_next_wave() -> int | None:
            with shared_lock:
                if stop_event.is_set():
                    return None
                if not continuous:
                    if target_rows is not None and counters["rows"] >= target_rows:
                        return None
                    if target_rows is None and counters["next_wave"] >= waves:
                        return None
                idx = counters["next_wave"]
                counters["next_wave"] += 1
                return idx

        eff_workers = max(1, workers)
        use_rich_bar = console.is_terminal
        prog_total: int | None = None
        if not continuous:
            prog_total = target_rows if target_rows is not None else max(1, waves)

        progress_ctx = (
            Progress(
                SpinnerColumn(),
                TextColumn("[bold cyan]{task.description}"),
                BarColumn(bar_width=28),
                TaskProgressColumn() if prog_total else TextColumn("[dim]streaming[/dim]"),
                MofNCompleteColumn() if prog_total else TextColumn("{task.completed:,} rows"),
                TextColumn("[green]{task.fields[stats]}[/green]"),
                TimeElapsedColumn(),
                TimeRemainingColumn() if prog_total else TextColumn(""),
                console=console,
                refresh_per_second=2,
                transient=False,
            )
            if use_rich_bar
            else None
        )

        prog_task_id = None
        if progress_ctx is not None:
            progress_ctx.start()
            init_done = counters["rows"] if (target_rows is not None or continuous) else counters["waves"]
            prog_task_id = progress_ctx.add_task(
                "Ingesting",
                total=prog_total,
                completed=min(init_done, prog_total) if prog_total else init_done,
                stats=f"0 rows/s | {eff_workers}w",
            )

        def _record_commit(committed: int, w_cnt: int) -> None:
            now = time.monotonic()
            with shared_lock:
                counters["rows"] += committed
                counters["waves"] += w_cnt
                counters["commits"] += 1
                dt = max(0.001, now - t0)
                rate_now = counters["rows"] / dt
                if progress_ctx is not None and prog_task_id is not None:
                    done_val = counters["rows"] if (target_rows is not None or continuous) else counters["waves"]
                    progress_ctx.update(
                        prog_task_id,
                        completed=min(done_val, prog_total) if prog_total else done_val,
                        stats=f"{rate_now:,.0f} rows/s | {counters['commits']:,} tx | {counters['waves']:,}w",
                    )
                elif now - counters["last_log"] >= 5.0:
                    counters["last_log"] = now
                    if target_rows is not None:
                        pct = min(100.0, 100.0 * counters["rows"] / max(1, target_rows))
                        eta = _fmt_eta(counters["rows"], target_rows, dt)
                        console.print(
                            f"  [cyan][Progress][/cyan] {counters['rows']:,} / {target_rows:,} rows ({pct:.1f}%) | "
                            f"{counters['waves']:,} waves | {counters['commits']:,} tx | "
                            f"[bold]{rate_now:,.0f} rows/s[/bold] | ETA {eta}"
                        )
                    elif not continuous:
                        pct = min(100.0, 100.0 * counters["waves"] / max(1, waves))
                        eta = _fmt_eta(counters["waves"], waves, dt)
                        console.print(
                            f"  [cyan][Progress][/cyan] {counters['rows']:,} rows | {counters['waves']:,} / {waves:,} waves ({pct:.1f}%) | "
                            f"{counters['commits']:,} tx | [bold]{rate_now:,.0f} rows/s[/bold] | ETA {eta}"
                        )
                    else:
                        console.print(
                            f"  [cyan][Progress][/cyan] {counters['rows']:,} rows | {counters['waves']:,} waves | "
                            f"{counters['commits']:,} tx | [bold]{rate_now:,.0f} rows/s[/bold]"
                        )

        def _worker_loop(wid: int) -> None:
            local_waves_per_tx = eff_waves_per_tx
            local_max_cells = MAX_CELLS_PER_TX
            try:
                wgen = ConnectedSubgraphGenerator(
                    schema_meta=schema_meta,
                    blueprint=blueprint,
                    preseeded_rows=preseeded_rows,
                    worker_id=wid + 1,
                    num_workers=eff_workers,
                    seed=seed,
                    run_tag=f"{run_tag}W{wid}",
                )
                wgen.ref_pool = copy.deepcopy(master_gen.ref_pool)
                buf = WaveBuffer()
                w_in_tx = 0
                while not stop_event.is_set():
                    w_idx = _claim_next_wave()
                    if w_idx is None:
                        break
                    wgen.generate_wave(buf, w_idx)
                    w_in_tx += 1
                    if w_in_tx >= max(1, local_waves_per_tx) or buf.total_cell_mutations() >= local_max_cells:
                        try:
                            committed = client.commit_mutations_atomic(buf.to_ordered_batches(schema_meta["table_order"]))
                        except Exception as mut_exc:
                            msg_l = str(mut_exc).lower()
                            if "mutation" in msg_l and ("exceed" in msg_l or "too many" in msg_l) and local_max_cells > 1000:
                                local_max_cells = max(1000, local_max_cells // 2)
                                local_waves_per_tx = max(1, local_waves_per_tx // 2)
                            raise
                        _record_commit(committed, w_in_tx)
                        buf = WaveBuffer()
                        w_in_tx = 0
                        if interval > 0 and not stop_event.is_set():
                            time.sleep(interval)
                if w_in_tx > 0 and buf.total_rows() > 0:
                    committed = client.commit_mutations_atomic(buf.to_ordered_batches(schema_meta["table_order"]))
                    _record_commit(committed, w_in_tx)
            except Exception:
                # Fail fast: signal all sibling workers to stop claiming waves immediately
                stop_event.set()
                raise

        try:
            if eff_workers == 1:
                _worker_loop(0)
            else:
                with ThreadPoolExecutor(max_workers=eff_workers) as pool:
                    futs = [pool.submit(_worker_loop, w) for w in range(eff_workers)]
                    for f in as_completed(futs):
                        f.result()
        finally:
            if progress_ctx is not None:
                if prog_task_id is not None:
                    done_val = counters["rows"] if (target_rows is not None or continuous) else counters["waves"]
                    dt = max(0.001, time.monotonic() - t0)
                    progress_ctx.update(
                        prog_task_id,
                        completed=min(done_val, prog_total) if prog_total else done_val,
                        stats=f"{counters['rows'] / dt:,.0f} rows/s | {counters['commits']:,} tx | {counters['waves']:,}w",
                    )
                progress_ctx.stop()

        elapsed = max(0.001, time.monotonic() - t0)
        rate = counters["rows"] / elapsed
        console.print(
            f"[bold green]✓ Ingestion Complete:[/bold green] {counters['rows']:,} rows committed across "
            f"{counters['waves']:,} waves in {counters['commits']:,} atomic ACID transactions "
            f"({elapsed:.2f}s, [bold cyan]{rate:,.0f} rows/s[/bold cyan], workers={eff_workers})."
        )

        verification_report = None
        verification_report_path = None
        if verify:
            with console.status("[cyan]Running 4-layer verification (100% FK/edge checks, invariants & GQL queries)..."):
                verification_report = verify_generated_graph(client, schema_meta, blueprint, shacl_text=shacl_text)
            _print_verification_summary(verification_report)
            ref_path = save_blueprint or blueprint_path or ddl_path
            ref_dir = os.path.dirname(os.path.abspath(ref_path)) if ref_path else os.getcwd()
            stem = Path(ddl_path).stem
            verification_report_path = os.path.join(ref_dir, f"{stem}_verification_report.html")
            html_out = render_verification_html_report(
                verification_report,
                ddl_path=ddl_path,
                database=database,
            )
            os.makedirs(ref_dir, exist_ok=True)
            with open(verification_report_path, "w", encoding="utf-8") as hf:
                hf.write(html_out)
            console.print(f"[green]✓ Verification HTML report saved[/green] to [cyan]{verification_report_path}[/cyan]")
            if verification_report["ok"]:
                console.print("[bold green]✓ Verification PASSED (0 orphan edges, all invariants & GQL queries succeeded).[/bold green]")
            else:
                console.print("[bold red]✗ Verification found issues — see tables / HTML report above.[/bold red]")

        return {
            "ok": True if verification_report is None else bool(verification_report["ok"]),
            "mode": "live",
            "total_rows": counters["rows"],
            "waves_completed": counters["waves"],
            "commits": counters["commits"],
            "elapsed_sec": elapsed,
            "rows_per_sec": rate,
            "healed_tables": healed_tables,
            "blueprint": blueprint,
            "verification": verification_report,
            "verification_report_path": verification_report_path,
        }
    finally:
        if is_main_thread and prev_sigint is not None:
            signal.signal(signal.SIGINT, prev_sigint)
        if is_main_thread and prev_sigterm is not None:
            signal.signal(signal.SIGTERM, prev_sigterm)
        client.close()
