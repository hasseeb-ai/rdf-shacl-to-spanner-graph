"""Domain Generation Blueprint synthesizer, deterministic DDL grounder, and table-level self-healer.

Operates from any Cloud Spanner DDL script (`CREATE TABLE` + optional `CREATE PROPERTY GRAPH`),
making at most 1 streamed Gemini call to learn domain semantics, curated master reference rows,
composite key templates, and multi-column CHECK profiles—or falling back to a 100% offline
deterministic heuristic blueprint (`--no-llm`).

External pre-seeded lookup/taxonomy tables are discovered completely generically (zero hardcoded
table or column names) from:
  1. An explicit `--seed-sql` script (`INSERT [OR UPDATE] INTO <Table>`),
  2. Explicit `--preseeded-tables` overrides, and/or
  3. Structural DDL analysis (composite FKs referencing a lookup table via `STORED` constant pins).
"""

from __future__ import annotations

import copy
import json
import re
from typing import Any

from google.genai import types

from .config import DEFAULT_GEMINI_MODEL
from .translator import _generate_with_retry, _get_client, load_skill_instructions
from .triple_loader import (
    ColumnDef,
    ParsedSpannerDDL,
    TableDef,
    _topological_sort_tables,
)


def extract_seed_sql_tables(seed_sql_text: str, valid_tables: set[str] | None = None) -> set[str]:
    """Extracts physical table names populated by INSERT statements in an external seed SQL file."""
    found: set[str] = set()
    lookup_ci = {t.lower(): t for t in valid_tables} if valid_tables else None
    for m in re.finditer(
        r"\bINSERT(?:\s+OR\s+(?:UPDATE|IGNORE))?\s+INTO\s+`?([A-Za-z_]\w*)`?",
        seed_sql_text,
        re.IGNORECASE,
    ):
        raw = m.group(1)
        if lookup_ci is None:
            found.add(raw)
        elif raw.lower() in lookup_ci:
            found.add(lookup_ci[raw.lower()])
    return found


def detect_preseeded_tables(
    parsed_ddl: ParsedSpannerDDL,
    seed_sql_text: str | None = None,
    explicit_tables: set[str] | list[str] | tuple[str, ...] | None = None,
) -> set[str]:
    """Deterministically identifies externally pre-seeded lookup/taxonomy tables with zero hardcoded names.

    Detection layers:
      1. Tables explicitly populated by `seed_sql_text` (exact INSERT targets).
      2. Tables explicitly specified via `explicit_tables` (`--preseeded-tables`).
      3. Structural DDL cluster detection: tables targeted by composite foreign keys that pin
         one or more partition/guard columns via `AS (...) STORED` constant expressions, plus
         their exclusive parent header tables and internal self-association edge tables.
    """
    valid_tables = set(parsed_ddl.tables.keys())
    preseeded: set[str] = set()

    # Layer 1: Exact INSERT targets from external seed SQL
    if seed_sql_text:
        preseeded.update(extract_seed_sql_tables(seed_sql_text, valid_tables=valid_tables))

    # Layer 2: Explicit user override (--preseeded-tables)
    if explicit_tables:
        ci_map = {t.lower(): t for t in valid_tables}
        for name in explicit_tables:
            cleaned = str(name).strip()
            if cleaned.lower() in ci_map:
                preseeded.add(ci_map[cleaned.lower()])

    # Layer 3: Structural DDL detection (STORED constant-pinned composite FKs)
    partitioned_targets: set[str] = set()
    for tname, tdef in parsed_ddl.tables.items():
        for fk in tdef.foreign_keys:
            if fk.ref_table == tname or fk.ref_table not in parsed_ddl.tables:
                continue
            if len(fk.columns) < 2:
                continue
            has_stored_pin = any(
                (tdef.columns.get(sc) is not None)
                and tdef.columns[sc].is_generated
                and (tdef.columns[sc].stored_const_pin is not None)
                for sc in fk.columns
            )
            if has_stored_pin:
                partitioned_targets.add(fk.ref_table)

    if partitioned_targets:
        cluster = set(partitioned_targets)
        # Inbound FK referrers per table
        inbound_referrers: dict[str, set[str]] = {t: set() for t in valid_tables}
        for tname, tdef in parsed_ddl.tables.items():
            for fk in tdef.foreign_keys:
                if fk.ref_table in inbound_referrers and fk.ref_table != tname:
                    inbound_referrers[fk.ref_table].add(tname)

        # Add exclusive parent header tables referenced only by tables in the lookup cluster
        for rname in list(cluster):
            rdef = parsed_ddl.tables[rname]
            for fk in rdef.foreign_keys:
                p = fk.ref_table
                if p != rname and p in valid_tables and p not in cluster:
                    if inbound_referrers[p] and inbound_referrers[p].issubset(cluster):
                        cluster.add(p)

        # Add exclusive internal association/hierarchy edge tables connecting >=2 entries inside `cluster`
        # (e.g., broader/narrower or cross-entry relation tables — never domain entities that pin a single partition via STORED)
        changed = True
        while changed:
            changed = False
            for tname, tdef in parsed_ddl.tables.items():
                if tname in cluster or len(tdef.foreign_keys) < 2:
                    continue
                if inbound_referrers[tname]:
                    continue
                fk_targets = {fk.ref_table for fk in tdef.foreign_keys if fk.ref_table != tname}
                uses_stored_pin = any(
                    (tdef.columns.get(sc) is not None)
                    and tdef.columns[sc].is_generated
                    and (tdef.columns[sc].stored_const_pin is not None)
                    for fk in tdef.foreign_keys
                    for sc in fk.columns
                )
                fk_cols = {sc for fk in tdef.foreign_keys for sc in fk.columns}
                pk_covered_by_fks = any(pk in fk_cols for pk in tdef.primary_keys)
                if (
                    fk_targets
                    and fk_targets.issubset(cluster)
                    and not uses_stored_pin
                    and pk_covered_by_fks
                    and tname not in parsed_ddl.node_table_labels
                ):
                    cluster.add(tname)
                    changed = True

        preseeded.update(cluster)

    return preseeded


def extract_lookup_bindings(
    parsed_ddl: ParsedSpannerDDL,
    preseeded_tables: set[str],
) -> dict[tuple[str, str], dict[str, Any]]:
    """Deterministically identifies `(table, writable_col) -> {table, col, filters}` for pre-seeded FKs."""
    bindings: dict[tuple[str, str], dict[str, Any]] = {}
    if not preseeded_tables:
        return bindings

    for tname, tdef in parsed_ddl.tables.items():
        if tname in preseeded_tables:
            continue
        for fk in tdef.foreign_keys:
            if fk.ref_table not in preseeded_tables:
                continue
            filters: dict[str, Any] = {}
            writable_pairs: list[tuple[str, str]] = []
            for src_col, ref_col in zip(fk.columns, fk.ref_columns):
                cdef = tdef.columns.get(src_col)
                if not cdef:
                    continue
                if cdef.is_generated:
                    if cdef.stored_const_pin is not None:
                        filters[ref_col] = cdef.stored_const_pin
                else:
                    writable_pairs.append((src_col, ref_col))
            if len(writable_pairs) == 1:
                src_col, ref_col = writable_pairs[0]
                bindings[(tname, src_col)] = {
                    "table": fk.ref_table,
                    "col": ref_col,
                    "filters": filters,
                }
    return bindings


def _extract_regex_map(tdef: TableDef) -> dict[str, str]:
    """Extracts col -> unconditional regex pattern from CHECK (REGEXP_CONTAINS(col, r'...'))."""
    out: dict[str, str] = {}
    for expr in tdef.check_expressions:
        # Skip conditional/negated CHECKs (e.g. `(Type = 'X' AND REGEXP_CONTAINS(...)) OR (...)`)
        if re.search(r"\bOR\b|\bNOT\s+REGEXP_CONTAINS\b", expr, re.IGNORECASE):
            continue
        for m in re.finditer(
            r"REGEXP_CONTAINS\s*\(\s*`?(\w+)`?\s*,\s*r?'([^']+)'\s*\)",
            expr,
            re.IGNORECASE,
        ):
            col, pat = m.group(1), m.group(2)
            if col in tdef.columns:
                prev = out.get(col)
                if prev and prev.startswith("^") and prev.endswith("$") and not (pat.startswith("^") and pat.endswith("$")):
                    continue
                out[col] = pat
    return out


def _extract_numeric_bounds(tdef: TableDef) -> dict[str, tuple[float | None, float | None]]:
    """Extracts approximate (min_val, max_val) bounds for numeric columns from CHECK expressions."""
    bounds: dict[str, list[float | None]] = {}
    for expr in tdef.check_expressions:
        for m in re.finditer(
            r"\b([A-Za-z_]\w*)\s*(>=|>|<=|<)\s*(-?\d+(?:\.\d+)?)\b",
            expr,
        ):
            col, op, raw_num = m.group(1), m.group(2), float(m.group(3))
            if col not in tdef.columns:
                continue
            lo, hi = bounds.setdefault(col, [None, None])
            if op == ">=":
                lo = raw_num if lo is None else max(lo, raw_num)
            elif op == ">":
                bump = raw_num + (1.0 if tdef.columns[col].sql_type == "INT64" else 0.1)
                lo = bump if lo is None else max(lo, bump)
            elif op == "<=":
                hi = raw_num if hi is None else min(hi, raw_num)
            elif op == "<":
                bump = raw_num - (1.0 if tdef.columns[col].sql_type == "INT64" else 0.1)
                hi = bump if hi is None else min(hi, bump)
            bounds[col] = [lo, hi]
    return {k: (v[0], v[1]) for k, v in bounds.items()}


def _is_pure_join_table(
    tdef: TableDef,
    parsed_ddl: ParsedSpannerDDL,
    preseeded_tables: set[str],
) -> bool:
    """Heuristically identifies M:N join tables (not in NODE TABLES, PK covered by >=2 FKs/edges)."""
    if tdef.name in preseeded_tables:
        return False
    if tdef.name in parsed_ddl.node_table_labels:
        return False
    if len(tdef.primary_keys) >= 2:
        fk_cols = {c for fk in tdef.foreign_keys for c in fk.columns}
        if all(pk in fk_cols for pk in tdef.primary_keys):
            return True
        if any(e.physical_table == tdef.name for e in parsed_ddl.edge_defs):
            return True
    return False


def _default_rule_for_column(
    tdef: TableDef,
    cdef: ColumnDef,
    parsed_ddl: ParsedSpannerDDL,
    preseeded_tables: set[str],
    lookup_bindings: dict[tuple[str, str], dict[str, Any]],
    regex_map: dict[str, str],
    bounds_map: dict[str, tuple[float | None, float | None]],
) -> dict[str, Any]:
    """Synthesizes a deterministic, constraint-safe column rule purely from ParsedSpannerDDL."""
    cname = cdef.name
    is_pk = cname in tdef.primary_keys

    # 1. Pre-seeded lookup binding
    if (tdef.name, cname) in lookup_bindings:
        bind = lookup_bindings[(tdef.name, cname)]
        return {
            "kind": "lookup_ref",
            "table": bind["table"],
            "col": bind["col"],
            "filters": dict(bind.get("filters") or {}),
        }

    # 2. Single-column non-self FK
    for fk in tdef.foreign_keys:
        if len(fk.columns) == 1 and fk.columns[0] == cname:
            if fk.ref_table == tdef.name:
                return (
                    {"kind": "null"}
                    if not cdef.not_null
                    else {"kind": "template", "pattern": f"{tdef.name[:4].upper()}-{{run_tag}}-{{global_seq:06d}}"}
                )
            return {"kind": "fk_ref", "table": fk.ref_table, "col": fk.ref_columns[0]}

    # 3. Logical EDGE TABLE endpoint without physical SQL FK
    for edge in parsed_ddl.edge_defs:
        if edge.physical_table != tdef.name:
            continue
        if len(edge.dest_keys) == 1 and edge.dest_keys[0] == cname and edge.dest_ref_table != tdef.name:
            if edge.dest_ref_table in parsed_ddl.tables and edge.dest_ref_table not in preseeded_tables:
                return {"kind": "fk_ref", "table": edge.dest_ref_table, "col": edge.dest_ref_keys[0]}
        if len(edge.source_keys) == 1 and edge.source_keys[0] == cname and edge.source_ref_table != tdef.name:
            if edge.source_ref_table in parsed_ddl.tables and edge.source_ref_table not in preseeded_tables:
                return {"kind": "fk_ref", "table": edge.source_ref_table, "col": edge.source_ref_keys[0]}

    # 4. Enum CHECK constraint
    if cdef.allowed_values:
        return {"kind": "enum", "values": list(cdef.allowed_values)}

    # 5. Regex CHECK constraint
    if cname in regex_map:
        return {"kind": "regex", "pattern": regex_map[cname], "unique": is_pk}

    # 6. Array columns
    if cdef.is_array:
        if cdef.sql_type == "INT64":
            return {"kind": "array_int", "min": 1, "max": 100, "min_items": 1, "max_items": 3}
        return {"kind": "array_enum", "values": ["alpha", "beta", "gamma"], "min_items": 1, "max_items": 2}

    # 7. Type-based defaults honoring numeric bounds & max_length
    lo, hi = bounds_map.get(cname, (None, None))
    stype = cdef.sql_type.upper()
    if stype == "INT64":
        if is_pk:
            return {"kind": "unique_int", "start": 100000}
        mn = int(lo) if lo is not None else 1
        mx = int(hi) if hi is not None else max(mn + 100, 1000)
        if mx < mn:
            mx = mn + 10
        return {"kind": "int_range", "min": mn, "max": mx}
    if stype == "NUMERIC":
        mn = lo if lo is not None else 1.0
        mx = hi if hi is not None else max(mn + 500.0, 500.0)
        if mx < mn:
            mx = mn + 10.0
        return {"kind": "decimal_range", "min": round(mn, 2), "max": round(mx, 2), "scale": 2}
    if stype == "FLOAT64":
        mn = lo if lo is not None else 0.0
        mx = hi if hi is not None else (1.0 if mn == 0.0 else mn + 100.0)
        if mx < mn:
            mx = mn + 1.0
        return {"kind": "float_range", "min": round(mn, 2), "max": round(mx, 2), "scale": 2}
    if stype == "BOOL":
        return {"kind": "bool", "probability": 0.5}
    if stype == "DATE":
        return {"kind": "wave_date"}
    if stype == "TIMESTAMP":
        return {"kind": "timestamp_from_date", "date_col": "wave_date", "hour_min": 0, "hour_max": 22}
    if stype == "JSON":
        return {"kind": "json_obj", "template": {"synthetic": True}}
    if stype == "BYTES":
        return {"kind": "bytes_hex", "length": min(cdef.max_length or 16, 16)}

    # STRING
    max_len = cdef.max_length
    if is_pk:
        if max_len is not None and max_len <= 4:
            return {"kind": "regex", "pattern": f"^[A-Z]{{{max_len}}}$", "unique": True}
        if max_len is not None and max_len < 16:
            return {"kind": "regex", "pattern": f"^[A-Z0-9]{{{max_len}}}$", "unique": True}
        pfx = re.sub(r"[^A-Z0-9]", "", tdef.name.upper())[:4] or "ID"
        return {"kind": "template", "pattern": f"{pfx}-{{run_tag}}-{{global_seq:06d}}"}
    if max_len is not None and max_len <= 6:
        return {"kind": "regex", "pattern": f"^[A-Z]{{{min(max_len, 3)}}}$"}
    return {"kind": "template", "pattern": f"{cname}_{{global_seq}}"}


def _build_default_verify_queries(
    parsed_ddl: ParsedSpannerDDL,
    preseeded_tables: set[str],
) -> list[dict[str, str]]:
    """Builds 1-2 safe default GQL verification queries directly from CREATE PROPERTY GRAPH."""
    if not parsed_ddl.graph_name or not parsed_ddl.edge_defs:
        return []
    queries: list[dict[str, str]] = []
    non_preseeded_edges = [e for e in parsed_ddl.edge_defs if e.physical_table not in preseeded_tables]
    preseeded_edges = [e for e in parsed_ddl.edge_defs if e.physical_table in preseeded_tables]
    candidates = non_preseeded_edges[:1] + preseeded_edges[:1]
    if not candidates:
        candidates = parsed_ddl.edge_defs[:1]

    for edge in candidates:
        src_lbl = (parsed_ddl.node_table_labels.get(edge.source_ref_table) or [edge.source_ref_table])[0]
        dst_lbl = (parsed_ddl.node_table_labels.get(edge.dest_ref_table) or [edge.dest_ref_table])[0]
        elbl = edge.labels[0] if edge.labels else "EDGE"
        queries.append(
            {
                "name": f"Edge traversal ({src_lbl})-[:{elbl}]->({dst_lbl})",
                "gql": (
                    f"GRAPH {parsed_ddl.graph_name} "
                    f"MATCH (a:{src_lbl})-[:{elbl}]->(b:{dst_lbl}) "
                    f"RETURN COUNT(*) AS edge_count"
                ),
            }
        )
    return queries


def build_heuristic_blueprint(
    parsed_ddl: ParsedSpannerDDL,
    preseeded_tables: set[str] | None = None,
) -> dict[str, Any]:
    """Builds a 100% deterministic offline Blueprint JSON purely from ParsedSpannerDDL (--no-llm)."""
    preseeded = set(preseeded_tables) if preseeded_tables is not None else detect_preseeded_tables(parsed_ddl)
    lookup_bindings = extract_lookup_bindings(parsed_ddl, preseeded)
    order = _topological_sort_tables(parsed_ddl)
    tables_bp: dict[str, Any] = {}

    for tname in order:
        tdef = parsed_ddl.tables[tname]
        if tname in preseeded:
            tables_bp[tname] = {"tier": "preseeded"}
            continue

        is_join = _is_pure_join_table(tdef, parsed_ddl, preseeded)
        regex_map = _extract_regex_map(tdef)
        bounds_map = _extract_numeric_bounds(tdef)

        entry: dict[str, Any] = {
            "tier": "join" if is_join else "transactional",
            "rows_per_wave": 2 if is_join else 3,
            "columns": {},
        }

        if tdef.interleaved_parent and tdef.interleaved_parent in parsed_ddl.tables:
            entry["parent_table"] = tdef.interleaved_parent
            entry["rows_per_parent"] = {"min": 1, "max": 2, "probability": 1.0}
            parent_pks = set(parsed_ddl.tables[tdef.interleaved_parent].primary_keys)
        else:
            parent_pks = set()

        # Constraints: symmetric (<) and non-self-loop (!=)
        constraints: list[dict[str, Any]] = []
        handled_pair_cols: set[str] = set()
        fk_lookup = {fk.columns[0]: (fk.ref_table, fk.ref_columns[0]) for fk in tdef.foreign_keys if len(fk.columns) == 1}
        for edge in parsed_ddl.edge_defs:
            if edge.physical_table == tname:
                if len(edge.source_keys) == 1 and edge.source_keys[0] not in fk_lookup:
                    fk_lookup[edge.source_keys[0]] = (edge.source_ref_table, edge.source_ref_keys[0])
                if len(edge.dest_keys) == 1 and edge.dest_keys[0] not in fk_lookup:
                    fk_lookup[edge.dest_keys[0]] = (edge.dest_ref_table, edge.dest_ref_keys[0])

        for c1, c2 in tdef.ordering_pairs:
            if c1 in tdef.columns and c2 in tdef.columns:
                if c1 in fk_lookup and c2 in fk_lookup and fk_lookup[c1] == fk_lookup[c2]:
                    ref_t, ref_c = fk_lookup[c1]
                    constraints.append(
                        {
                            "kind": "distinct_pair",
                            "col_a": c1,
                            "col_b": c2,
                            "source_table": ref_t,
                            "source_col": ref_c,
                            "ordered": True,
                        }
                    )
                    handled_pair_cols.update([c1, c2])

        for c1, c2 in tdef.no_self_loop_pairs:
            if c1 in tdef.columns and c2 in tdef.columns and c1 not in handled_pair_cols and c2 not in handled_pair_cols:
                if c1 in fk_lookup and c2 in fk_lookup and fk_lookup[c1] == fk_lookup[c2]:
                    ref_t, ref_c = fk_lookup[c1]
                    constraints.append(
                        {
                            "kind": "distinct_pair",
                            "col_a": c1,
                            "col_b": c2,
                            "source_table": ref_t,
                            "source_col": ref_c,
                            "ordered": False,
                        }
                    )
                    handled_pair_cols.update([c1, c2])

        if constraints:
            entry["constraints"] = constraints

        # Build column rules
        for cname, cdef in tdef.columns.items():
            if cdef.is_generated:
                continue
            if cname in handled_pair_cols:
                continue
            if cname in parent_pks:
                entry["columns"][cname] = {"kind": "parent_col", "col": cname}
                continue
            entry["columns"][cname] = _default_rule_for_column(
                tdef, cdef, parsed_ddl, preseeded, lookup_bindings, regex_map, bounds_map
            )

        # Enforce date/timestamp ordering pairs (Start <= End)
        for c1, c2 in tdef.ordering_pairs:
            if c1 in entry["columns"] and c2 in entry["columns"]:
                t1 = tdef.columns[c1].sql_type.upper()
                t2 = tdef.columns[c2].sql_type.upper()
                if t1 == "DATE" and t2 == "DATE":
                    entry["columns"][c2] = {"kind": "date_offset", "base_col": c1, "min_days": 1, "max_days": 180}
                elif t1 == "TIMESTAMP" and t2 == "TIMESTAMP":
                    entry["columns"][c2] = {"kind": "timestamp_offset", "base_col": c1, "min_minutes": 15, "max_minutes": 240}

        tables_bp[tname] = entry

    return {
        "version": "1.0",
        "graph_name": parsed_ddl.graph_name or "",
        "wave_anchor": {"date_window_start": "2026-04-01", "date_window_days": 120},
        "tables": tables_bp,
        "verify_queries": _build_default_verify_queries(parsed_ddl, preseeded),
    }


def ground_and_validate_blueprint(
    raw_blueprint: dict[str, Any],
    parsed_ddl: ParsedSpannerDDL,
    preseeded_tables: set[str] | None = None,
) -> dict[str, Any]:
    """Deterministically grounds an LLM-synthesized blueprint against ParsedSpannerDDL.

    Guarantees:
    - Every DDL table is present; unknown tables/columns are dropped.
    - Every STORED generated column is stripped from columns, reference_seeds, and profiles.
    - Detected pre-seeded tables are locked to tier='preseeded', and lookup FK columns locked to exact DDL filters.
    - INTERLEAVE IN PARENT tables always receive parent_col rules for parent PKs (unless reference_seeds).
    - Every NOT NULL writable column has a guaranteed rule.
    """
    preseeded = set(preseeded_tables) if preseeded_tables is not None else detect_preseeded_tables(parsed_ddl)
    fallback = build_heuristic_blueprint(parsed_ddl, preseeded_tables=preseeded)
    lookup_bindings = extract_lookup_bindings(parsed_ddl, preseeded)

    bp: dict[str, Any] = {
        "version": str(raw_blueprint.get("version") or "1.0"),
        "graph_name": parsed_ddl.graph_name or raw_blueprint.get("graph_name") or "",
        "wave_anchor": raw_blueprint.get("wave_anchor") or fallback["wave_anchor"],
        "tables": {},
        "verify_queries": raw_blueprint.get("verify_queries") or fallback["verify_queries"],
    }

    raw_tables = raw_blueprint.get("tables") or {}
    if not isinstance(raw_tables, dict):
        raw_tables = {}

    for tname in _topological_sort_tables(parsed_ddl):
        tdef = parsed_ddl.tables[tname]
        fb_entry = copy.deepcopy(fallback["tables"][tname])

        if tname in preseeded:
            bp["tables"][tname] = {"tier": "preseeded"}
            continue

        raw_t = raw_tables.get(tname)
        if not isinstance(raw_t, dict):
            bp["tables"][tname] = fb_entry
            continue

        entry = copy.deepcopy(raw_t)
        valid_writable = {c for c, cd in tdef.columns.items() if not cd.is_generated}

        # Normalize tier (never allow non-preseeded tables to be dropped as preseeded/taxonomy)
        tier = str(entry.get("tier") or fb_entry["tier"]).lower()
        if tier not in ("reference", "transactional", "join"):
            tier = fb_entry["tier"]
        entry["tier"] = tier

        # Clean reference_seeds (strip STORED/unknown cols)
        if "reference_seeds" in entry and isinstance(entry["reference_seeds"], list):
            cleaned_seeds: list[dict[str, Any]] = []
            for seed in entry["reference_seeds"]:
                if isinstance(seed, dict):
                    cleaned = {k: v for k, v in seed.items() if k in valid_writable}
                    if cleaned:
                        cleaned_seeds.append(cleaned)
            if cleaned_seeds:
                entry["reference_seeds"] = cleaned_seeds
            else:
                entry.pop("reference_seeds", None)

        # Clean columns dict
        raw_cols = entry.get("columns")
        cleaned_cols: dict[str, Any] = {}
        if isinstance(raw_cols, dict):
            for cname, rule in raw_cols.items():
                if cname in valid_writable and isinstance(rule, dict) and rule.get("kind"):
                    cleaned_cols[cname] = rule
        entry["columns"] = cleaned_cols

        # Clean profiles
        if "profiles" in entry and isinstance(entry["profiles"], list):
            cleaned_profs = []
            for prof in entry["profiles"]:
                if not isinstance(prof, dict):
                    continue
                ov = prof.get("overrides")
                if not isinstance(ov, dict):
                    continue
                clean_ov = {
                    k: v
                    for k, v in ov.items()
                    if k in valid_writable and isinstance(v, dict) and v.get("kind")
                }
                if clean_ov:
                    cleaned_profs.append(
                        {
                            "name": str(prof.get("name") or f"profile_{len(cleaned_profs) + 1}"),
                            "weight": float(prof.get("weight") or 1.0),
                            "overrides": clean_ov,
                        }
                    )
            if cleaned_profs:
                entry["profiles"] = cleaned_profs
            else:
                entry.pop("profiles", None)

        # Clean constraints
        pair_cols: set[str] = set()
        if "constraints" in entry and isinstance(entry["constraints"], list):
            cleaned_constraints = []
            for cobj in entry["constraints"]:
                if isinstance(cobj, dict) and cobj.get("kind") == "distinct_pair":
                    ca, cb = cobj.get("col_a"), cobj.get("col_b")
                    if ca in valid_writable and cb in valid_writable:
                        cleaned_constraints.append(cobj)
                        pair_cols.update([ca, cb])
            if cleaned_constraints:
                entry["constraints"] = cleaned_constraints
            else:
                entry.pop("constraints", None)
        elif "constraints" in fb_entry:
            entry["constraints"] = fb_entry["constraints"]
            for cobj in fb_entry["constraints"]:
                pair_cols.update([cobj.get("col_a", ""), cobj.get("col_b", "")])

        # Enforce pre-seeded lookup bindings deterministically without clobbering explicit
        # conditional-CHECK rules (const/enum/null/copy_col/parent_col/fk_attr) in columns or profiles.
        _PRESERVE_KINDS = {"const", "enum", "weighted_enum", "null", "copy_col", "parent_col", "fk_attr"}
        for (lt, lc), bind in lookup_bindings.items():
            if lt != tname:
                continue

            def _normalize_lookup_rule(rule: dict[str, Any]) -> dict[str, Any]:
                out: dict[str, Any] = {
                    "kind": "lookup_ref",
                    "table": bind["table"],
                    "col": bind["col"],
                    "filters": dict(bind.get("filters") or {}),
                }
                for opt_k in ("preferred", "allowed", "only", "exclude"):
                    if isinstance(rule.get(opt_k), list) and rule[opt_k]:
                        out[opt_k] = rule[opt_k]
                return out

            # Normalize any lookup_ref/skos_concept overrides inside profiles too
            for prof in entry.get("profiles") or []:
                ov = prof.get("overrides") or {}
                if lc in ov and isinstance(ov[lc], dict):
                    if str(ov[lc].get("kind") or "").lower() in ("lookup_ref", "skos_concept"):
                        ov[lc] = _normalize_lookup_rule(ov[lc])

            existing = entry["columns"].get(lc)
            if isinstance(existing, dict):
                ex_kind = str(existing.get("kind") or "").lower()
                if ex_kind in ("lookup_ref", "skos_concept"):
                    entry["columns"][lc] = _normalize_lookup_rule(existing)
                elif ex_kind in _PRESERVE_KINDS:
                    pass  # Keep explicit CHECK-driven const/enum/null rule intact
                elif lc not in _columns_covered_by_all_profiles(entry):
                    entry["columns"][lc] = _normalize_lookup_rule(existing)
            elif lc not in _columns_covered_by_all_profiles(entry):
                entry["columns"][lc] = _normalize_lookup_rule({})

        # Enforce INTERLEAVE IN PARENT parent_table + parent_col mapping
        if tdef.interleaved_parent and tdef.interleaved_parent in parsed_ddl.tables:
            if not (tier == "reference" and entry.get("reference_seeds")):
                entry["parent_table"] = tdef.interleaved_parent
                entry.setdefault("rows_per_parent", {"min": 1, "max": 2, "probability": 1.0})
                for ppk in parsed_ddl.tables[tdef.interleaved_parent].primary_keys:
                    if ppk in valid_writable:
                        entry["columns"][ppk] = {"kind": "parent_col", "col": ppk}

        # Validate parent_table exists
        if entry.get("parent_table") and entry["parent_table"] not in parsed_ddl.tables:
            entry.pop("parent_table", None)
            entry.pop("rows_per_parent", None)

        # Validate fk_ref target tables/columns exist & guard optional FK density (<= 0.5 null_probability)
        for cname, rule in list(entry["columns"].items()):
            if rule.get("kind") == "fk_ref":
                rt, rc = rule.get("table"), rule.get("col")
                if rt not in parsed_ddl.tables or rc not in parsed_ddl.tables[rt].columns:
                    entry["columns"][cname] = fb_entry["columns"].get(cname, {"kind": "null"})
                elif "null_probability" in rule and rule["null_probability"] is not None:
                    try:
                        rule["null_probability"] = min(0.5, max(0.0, float(rule["null_probability"])))
                    except (TypeError, ValueError):
                        rule.pop("null_probability", None)
        for prof in entry.get("profiles") or []:
            for _ov_c, ov_r in (prof.get("overrides") or {}).items():
                if isinstance(ov_r, dict) and ov_r.get("kind") == "fk_ref" and ov_r.get("null_probability") is not None:
                    try:
                        ov_r["null_probability"] = min(0.5, max(0.0, float(ov_r["null_probability"])))
                    except (TypeError, ValueError):
                        ov_r.pop("null_probability", None)

        # Local pre-flight CHECK regex validation (Optimization 1.1)
        regex_map = _extract_regex_map(tdef)
        if regex_map and not (tier == "reference" and entry.get("reference_seeds")):
            import random
            from ._datagen_runtime import sample_from_regex
            _chk_rng = random.Random(42)
            _builtins = {"run_tag", "wave_seq", "wave_idx", "global_seq", "parent_child_index", "worker_id", "date", "wave_date"}

            def _validate_regex_rule(cname: str, rule: dict[str, Any], pat: str) -> dict[str, Any]:
                kind = str(rule.get("kind") or "").lower()
                is_pk = cname in tdef.primary_keys
                try:
                    compiled = re.compile(pat)
                except re.error:
                    return rule
                if kind == "const":
                    if not compiled.search(str(rule.get("value") or "")):
                        return {"kind": "regex", "pattern": pat, **({"unique": True} if is_pk else {})}
                elif kind in ("enum", "weighted_enum"):
                    vals = rule.get("values") or []
                    if not any(compiled.search(str(v)) for v in vals):
                        return {"kind": "regex", "pattern": pat, **({"unique": True} if is_pk else {})}
                elif kind == "regex":
                    cand = sample_from_regex(str(rule.get("pattern") or pat), _chk_rng)
                    if not compiled.search(cand):
                        rule = dict(rule)
                        rule["pattern"] = pat
                        return rule
                elif kind == "template":
                    tmpl = str(rule.get("pattern") or "")
                    toks = [m.split(":", 1)[0].strip() for m in re.findall(r"\{([^{}]+)\}", tmpl)]
                    if all(t in _builtins for t in toks):
                        sample_s = re.sub(r"\{(?:date|wave_date)[^}]*\}", "20260401", tmpl)
                        sample_s = re.sub(r"\{run_tag[^}]*\}", "R123", sample_s)
                        sample_s = re.sub(r"\{[^}]+\}", "0001", sample_s)
                        if not compiled.search(sample_s):
                            return {"kind": "regex", "pattern": pat, **({"unique": True} if is_pk else {})}
                return rule

            for cname, pat in regex_map.items():
                if cname in entry["columns"]:
                    entry["columns"][cname] = _validate_regex_rule(cname, entry["columns"][cname], pat)
                for prof in entry.get("profiles") or []:
                    ov = prof.get("overrides") or {}
                    if cname in ov and isinstance(ov[cname], dict):
                        ov[cname] = _validate_regex_rule(cname, ov[cname], pat)

        # Pre-flight unbound {placeholder} check on template rules (catches unexpanded e.g. {_SegRef} before Wave #1)
        if not (tier == "reference" and entry.get("reference_seeds")):
            _tmpl_builtins = {"run_tag", "wave_seq", "wave_idx", "global_seq", "parent_child_index", "worker_id", "date", "wave_date"}
            _parent_cols = set(parsed_ddl.tables[entry["parent_table"]].columns.keys()) if entry.get("parent_table") in parsed_ddl.tables else set()

            def _has_unbound_token(rule: dict[str, Any], extra_keys: set[str]) -> bool:
                if str(rule.get("kind") or "").lower() != "template":
                    return False
                tmpl = str(rule.get("pattern") or "")
                known = _tmpl_builtins | set(tdef.columns.keys()) | set(entry["columns"].keys()) | extra_keys
                for raw_tok in re.findall(r"\{([^{}]+)\}", tmpl):
                    key = raw_tok.split(":", 1)[0].strip()
                    if key.startswith("parent."):
                        if key[7:] not in _parent_cols:
                            return True
                    elif key.startswith("prev."):
                        if key[5:] not in known:
                            return True
                    elif key not in known and key not in _parent_cols:
                        return True
                return False

            for cname, rule in list(entry["columns"].items()):
                if _has_unbound_token(rule, set()):
                    is_pk = cname in tdef.primary_keys
                    if cname in regex_map:
                        entry["columns"][cname] = {"kind": "regex", "pattern": regex_map[cname], **({"unique": True} if is_pk else {})}
                    elif cname in fb_entry["columns"]:
                        entry["columns"][cname] = fb_entry["columns"][cname]
            for prof in entry.get("profiles") or []:
                ov = prof.get("overrides") or {}
                extra = set(ov.keys())
                for cname, ov_r in list(ov.items()):
                    if isinstance(ov_r, dict) and _has_unbound_token(ov_r, extra):
                        is_pk = cname in tdef.primary_keys
                        if cname in regex_map:
                            ov[cname] = {"kind": "regex", "pattern": regex_map[cname], **({"unique": True} if is_pk else {})}
                        elif cname in fb_entry["columns"]:
                            ov[cname] = fb_entry["columns"][cname]

        # Ensure every NOT NULL writable column is covered (unless reference_seeds already provides it)
        if not (tier == "reference" and entry.get("reference_seeds")):
            prof_covered = _columns_covered_by_all_profiles(entry)
            for cname, cdef in tdef.columns.items():
                if cdef.is_generated:
                    continue
                if cname in pair_cols or cname in entry["columns"] or cname in prof_covered:
                    continue
                if cdef.not_null or cname in tdef.primary_keys:
                    entry["columns"][cname] = fb_entry["columns"][cname]
        else:
            # Verify reference_seeds cover every NOT NULL column; fill missing ones cleanly
            for seed_idx, seed in enumerate(entry["reference_seeds"]):
                for cname, cdef in tdef.columns.items():
                    if cdef.is_generated:
                        continue
                    if cname not in seed and (cdef.not_null or cname in tdef.primary_keys):
                        if cdef.allowed_values:
                            seed[cname] = cdef.allowed_values[0]
                        elif cdef.sql_type == "INT64":
                            seed[cname] = seed_idx + 1
                        elif cdef.sql_type in ("NUMERIC", "FLOAT64"):
                            seed[cname] = float(seed_idx + 1)
                        elif cdef.sql_type == "BOOL":
                            seed[cname] = True
                        elif cdef.sql_type == "DATE":
                            seed[cname] = "2026-01-01"
                        elif cdef.sql_type == "TIMESTAMP":
                            seed[cname] = "2026-01-01T00:00:00Z"
                        elif cdef.sql_type == "JSON":
                            seed[cname] = {"synthetic": True}
                        elif cdef.sql_type == "BYTES":
                            seed[cname] = "01020304"
                        else:
                            seed[cname] = f"{cname}_{seed_idx + 1}"

        # Ensure cardinality exists for non-seeded tables
        if not entry.get("reference_seeds") and not entry.get("parent_table"):
            entry.setdefault("rows_per_wave", fb_entry.get("rows_per_wave", 2))

        bp["tables"][tname] = entry

    # Cross-reference_seeds referential integrity guard (covers both physical FKs & non-FK graph edges)
    for tname, tdef in parsed_ddl.tables.items():
        seeds = (bp["tables"].get(tname) or {}).get("reference_seeds")
        if not seeds:
            continue
        col_targets: dict[str, list[tuple[str, str]]] = {}
        for fk in tdef.foreign_keys:
            if len(fk.columns) == 1 and len(fk.ref_columns) == 1:
                col_targets.setdefault(fk.columns[0], []).append((fk.ref_table, fk.ref_columns[0]))
        for ge in parsed_ddl.edge_defs:
            if ge.physical_table != tname:
                continue
            if len(ge.source_keys) == 1 and len(ge.source_ref_keys) == 1 and ge.source_ref_table:
                col_targets.setdefault(ge.source_keys[0], []).append((ge.source_ref_table, ge.source_ref_keys[0]))
            if len(ge.dest_keys) == 1 and len(ge.dest_ref_keys) == 1 and ge.dest_ref_table:
                col_targets.setdefault(ge.dest_keys[0], []).append((ge.dest_ref_table, ge.dest_ref_keys[0]))
        for col, targets in col_targets.items():
            # Only enforce when every target table is a reference_seeds table (so we know the full key set)
            if not all((bp["tables"].get(rt) or {}).get("reference_seeds") for rt, _ in targets):
                continue
            valid_vals = sorted({
                str(s[rc])
                for rt, rc in targets
                for s in (bp["tables"].get(rt) or {}).get("reference_seeds") or []
                if s.get(rc) is not None
            })
            if not valid_vals:
                continue
            for idx, seed in enumerate(seeds):
                val = seed.get(col)
                if val is not None and str(val) not in valid_vals:
                    seed[col] = valid_vals[idx % len(valid_vals)]

    # Validate and preserve top-level post_aggregates
    raw_pas = raw_blueprint.get("post_aggregates")
    if isinstance(raw_pas, list):
        valid_pas: list[dict[str, Any]] = []
        for pa in raw_pas:
            if not isinstance(pa, dict):
                continue
            tt = pa.get("target_table")
            tc = pa.get("target_col")
            jc = pa.get("join_col")
            st = pa.get("source_table")
            sjc = pa.get("source_join_col") or jc
            sc = pa.get("source_col")
            agg = str(pa.get("agg") or "sum").lower()
            if tt not in parsed_ddl.tables or tc not in parsed_ddl.tables[tt].columns:
                continue
            if jc not in parsed_ddl.tables[tt].columns:
                continue
            if st not in parsed_ddl.tables or sjc not in parsed_ddl.tables[st].columns:
                continue
            if sc and sc not in parsed_ddl.tables[st].columns:
                continue
            if agg not in ("sum", "count", "min", "max", "avg"):
                continue
            valid_pas.append(pa)
        if valid_pas:
            bp["post_aggregates"] = valid_pas
        else:
            bp.pop("post_aggregates", None)
    else:
        bp.pop("post_aggregates", None)

    return bp


def _columns_covered_by_all_profiles(table_entry: dict[str, Any]) -> set[str]:
    """Returns columns defined in EVERY profile override of a table."""
    profs = table_entry.get("profiles") or []
    if not profs:
        return set()
    common: set[str] | None = None
    for p in profs:
        ov_keys = set((p.get("overrides") or {}).keys())
        common = ov_keys if common is None else (common & ov_keys)
    return common or set()


def _parse_json_response(raw_text: str) -> dict[str, Any]:
    """Extracts and parses a JSON object from a Gemini response."""
    txt = raw_text.strip()
    m = re.search(r"```(?:json)?\s*(\{.*\})\s*```", txt, re.DOTALL | re.IGNORECASE)
    if m:
        txt = m.group(1).strip()
    else:
        first = txt.find("{")
        last = txt.rfind("}")
        if first != -1 and last != -1 and last > first:
            txt = txt[first : last + 1]
    try:
        return json.loads(txt)
    except json.JSONDecodeError:
        cleaned = re.sub(r",\s*([}\]])", r"\1", txt)
        return json.loads(cleaned)


def _format_ddl_summary_for_prompt(
    parsed_ddl: ParsedSpannerDDL,
    preseeded_tables: set[str],
) -> str:
    """Produces a compact deterministic summary of pre-seeded tables, PKs, FKs, lookup refs, and CHECKs."""
    lookup_bindings = extract_lookup_bindings(parsed_ddl, preseeded_tables)
    lines: list[str] = [f"Tables ({len(parsed_ddl.tables)}), Graph: {parsed_ddl.graph_name or 'None'}"]
    if preseeded_tables:
        lines.append(
            "Pre-seeded external tables (mark tier='preseeded', emit NO columns or reference_seeds): "
            + ", ".join(sorted(preseeded_tables))
        )
    else:
        lines.append(
            "Pre-seeded external tables: NONE (every table MUST be classified as reference, transactional, or join)."
        )

    for tname in _topological_sort_tables(parsed_ddl):
        tdef = parsed_ddl.tables[tname]
        if tname in preseeded_tables:
            lines.append(f"- `{tname}` [PRESEEDED EXTERNAL TABLE — tier='preseeded']")
            continue
        stored_cols = [c for c, cd in tdef.columns.items() if cd.is_generated]
        writable_cols = [
            f"{c}:{cd.sql_type}" + ("*" if cd.not_null else "")
            for c, cd in tdef.columns.items()
            if not cd.is_generated
        ]
        parts = [f"- `{tname}` PK=({', '.join(tdef.primary_keys)})"]
        if tdef.interleaved_parent:
            parts.append(f"INTERLEAVE={tdef.interleaved_parent}")
        if stored_cols:
            parts.append(f"SKIP_STORED={stored_cols}")
        lines.append(" | ".join(parts))
        lines.append(f"  writable: {', '.join(writable_cols)}")
        for fk in tdef.foreign_keys:
            lines.append(f"  FK: ({', '.join(fk.columns)}) -> {fk.ref_table}({', '.join(fk.ref_columns)})")
        for (lt, lc), bind in lookup_bindings.items():
            if lt == tname:
                lines.append(
                    f"  LOOKUP_REF: {lc} -> {bind['table']}({bind['col']}) filters={json.dumps(bind['filters'])}"
                )
        for chk in tdef.check_expressions:
            lines.append(f"  CHECK: {chk}")
    return "\n".join(lines)


def extract_shacl_summary_for_prompt(shacl_text: str, max_chars: int = 12000) -> str:
    """Extracts a compact, deterministic summary of SHACL property/SPARQL constraints for LLM synthesis."""
    if not shacl_text or not shacl_text.strip():
        return ""
    try:
        import rdflib
        from rdflib.namespace import RDF, SH

        g = rdflib.Graph()
        g.parse(data=shacl_text, format="turtle")

        def _lname(node: Any) -> str:
            s = str(node)
            if "#" in s:
                return s.rsplit("#", 1)[-1]
            return s.rstrip("/").rsplit("/", 1)[-1]

        lines: list[str] = []
        for shape in g.subjects(RDF.type, SH.NodeShape):
            targets = [_lname(t) for t in g.objects(shape, SH.targetClass)]
            shape_hdr = f"- Shape `{_lname(shape)}`"
            if targets:
                shape_hdr += f" (targetClass: {', '.join(targets)})"

            prop_notes: list[str] = []
            for ps in g.objects(shape, SH.property):
                path = g.value(ps, SH.path)
                if not path:
                    continue
                pname = _lname(path)
                details: list[str] = []
                for pred, label in (
                    (SH.lessThan, "<"),
                    (SH.lessThanOrEquals, "<="),
                    (SH.equals, "=="),
                ):
                    for target_p in g.objects(ps, pred):
                        details.append(f"{label} {_lname(target_p)}")
                for cls_n in g.objects(ps, SH["class"]):
                    details.append(f"class={_lname(cls_n)}")
                for hv in g.objects(ps, SH.hasValue):
                    details.append(f"hasValue={hv}")
                for pat in g.objects(ps, SH.pattern):
                    details.append(f"pattern=/{pat}/")
                if details:
                    prop_notes.append(f"  * `{pname}`: {'; '.join(details)}")

            sparql_notes: list[str] = []
            for sp_node in g.objects(shape, SH.sparql):
                msg = g.value(sp_node, SH.message)
                sel = g.value(sp_node, SH.select)
                note = f"  * SPARQL: {str(msg).strip()}" if msg else "  * SPARQL rule:"
                if sel:
                    compact_sel = " ".join(str(sel).split())
                    if len(compact_sel) > 320:
                        compact_sel = compact_sel[:317] + "..."
                    note += f" -> `{compact_sel}`"
                sparql_notes.append(note)

            if prop_notes or sparql_notes:
                lines.append(shape_hdr)
                lines.extend(prop_notes)
                lines.extend(sparql_notes)

        summary = "\n".join(lines).strip()
        if summary:
            return summary[:max_chars]
    except Exception:
        pass
    return shacl_text.strip()[:max_chars]


def synthesize_blueprint(
    ddl_content: str,
    parsed_ddl: ParsedSpannerDDL,
    model_name: str = DEFAULT_GEMINI_MODEL,
    preseeded_tables: set[str] | None = None,
    shacl_text: str | None = None,
) -> dict[str, Any]:
    """Synthesizes and grounds a Domain Generation Blueprint JSON from a Cloud Spanner DDL in 1 LLM call."""
    preseeded = set(preseeded_tables) if preseeded_tables is not None else detect_preseeded_tables(parsed_ddl)
    client = _get_client()
    sys_inst = load_skill_instructions(
        "spanner-graph-data-generator",
        fallback_prompt=(
            "You are a Google Cloud Spanner Data Architect. Synthesize a valid JSON Generation Blueprint "
            "covering all tables, foreign keys, CHECK constraints, and Property Graph queries in the DDL."
        ),
    )
    summary = _format_ddl_summary_for_prompt(parsed_ddl, preseeded)
    shacl_section = ""
    if shacl_text and shacl_text.strip():
        shacl_summary = extract_shacl_summary_for_prompt(shacl_text)
        if shacl_summary:
            shacl_section = (
                "\n### SHACL Cross-Table & Property Invariants "
                "(model via `fk_ref.where`, `fk_attr`, `distinct_pair` `same_col`/`chain_cols`, "
                "`{prev.<Col>}`, `parent_table` chaining, and `post_aggregates`):\n"
                f"{shacl_summary}\n"
            )
    compact_ddl = (
        ddl_content
        if len(parsed_ddl.tables) <= 30
        else re.sub(r"\n\s*\n+", "\n", re.sub(r"--[^\n]*", "", ddl_content)).strip()
    )
    ddl_section = f"### Full Cloud Spanner DDL:\n```sql\n{compact_ddl}\n```\n"
    prompt = f"""Synthesize a complete, compact, 100% constraint-compliant **Domain Generation Blueprint JSON** for the following Cloud Spanner DDL.

### Deterministic Schema & Constraint Checklist (every CHECK, FK, and LOOKUP_REF MUST be satisfied; NEVER write SKIP_STORED columns):
{summary}
{shacl_section}
{ddl_section}
Output ONLY the single valid JSON object matching the Blueprint schema. Keep `reference_seeds` concise (3–6 realistic rows per reference table) and ensure every multi-column conditional `CHECK` is modeled via weighted `profiles`.
"""
    raw_bp: dict[str, Any] | None = None
    for json_attempt in range(2):
        resp = _generate_with_retry(
            client=client,
            model=model_name,
            contents=prompt,
            config=types.GenerateContentConfig(
                system_instruction=sys_inst,
                temperature=0.0 if json_attempt == 0 else 0.1,
                response_mime_type="application/json",
            ),
        )
        try:
            raw_bp = _parse_json_response(resp.text)
            break
        except json.JSONDecodeError:
            if json_attempt == 1:
                raise
    assert raw_bp is not None
    return ground_and_validate_blueprint(raw_bp, parsed_ddl, preseeded_tables=preseeded)


def repair_table_blueprint(
    blueprint: dict[str, Any],
    table_name: str,
    ddl_content: str,
    error_message: str,
    parsed_ddl: ParsedSpannerDDL,
    model_name: str = DEFAULT_GEMINI_MODEL,
    preseeded_tables: set[str] | None = None,
) -> dict[str, Any]:
    """Targeted 1-table blueprint self-healing when Cloud Spanner rejects a CHECK or FK on wave #1."""
    preseeded = set(preseeded_tables) if preseeded_tables is not None else detect_preseeded_tables(parsed_ddl)
    client = _get_client()
    sys_inst = load_skill_instructions("spanner-graph-data-generator")

    tbl_m = re.search(
        rf"CREATE\s+TABLE\s+`?{re.escape(table_name)}`?\s*\(.*?\)\s*PRIMARY\s+KEY\s*\([^)]*\)(?:\s*,\s*INTERLEAVE\s+IN\s+PARENT\s+`?\w+`?(?:\s+ON\s+DELETE\s+(?:CASCADE|NO\s+ACTION))?)?\s*;",
        ddl_content,
        re.IGNORECASE | re.DOTALL,
    )
    table_ddl = tbl_m.group(0) if tbl_m else f"-- Table {table_name}"
    cur_entry = blueprint.get("tables", {}).get(table_name, {})

    prompt = f"""A single table `{table_name}` in our Domain Generation Blueprint failed Cloud Spanner validation on a trial commit with this exact error:
{error_message}

### Table DDL (`{table_name}`):
```sql
{table_ddl}
```

### Current Blueprint Entry for `{table_name}`:
```json
{json.dumps(cur_entry, indent=2)}
```

Fix ONLY the `{table_name}` blueprint entry so it 100% satisfies every `CHECK`, `NOT NULL`, `FOREIGN KEY`, and `PRIMARY KEY` constraint (NEVER include `STORED` generated columns).
Output ONLY a JSON object of the form:
{{"table": "{table_name}", "entry": {{ ... }}}}
"""
    resp = _generate_with_retry(
        client=client,
        model=model_name,
        contents=prompt,
        config=types.GenerateContentConfig(
            system_instruction=sys_inst,
            temperature=0.0,
            response_mime_type="application/json",
        ),
    )
    fixed = _parse_json_response(resp.text)
    new_entry = fixed.get("entry") if isinstance(fixed.get("entry"), dict) else fixed
    updated = copy.deepcopy(blueprint)
    updated.setdefault("tables", {})[table_name] = new_entry
    return ground_and_validate_blueprint(updated, parsed_ddl, preseeded_tables=preseeded)
