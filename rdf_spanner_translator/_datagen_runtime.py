"""Pure-Python standard-library runtime engine for Cloud Spanner Property Graph data generation.

Zero third-party or package-internal imports so this module can run both inside
`rdf-spanner-translator generate-data` AND embedded verbatim inside standalone
customer-handoff scripts produced by `--export-script`.

Completely schema-agnostic: zero hardcoded table or column names. External pre-seeded
lookup/codebook/taxonomy tables are represented uniformly via `tier: "preseeded"`,
`preseeded_rows`, and `lookup_ref` column rules.
"""

from __future__ import annotations

import base64
import hashlib
import html
import json
import random
import re
from concurrent.futures import ThreadPoolExecutor
from datetime import date, datetime, timedelta, timezone
from decimal import Decimal, InvalidOperation, ROUND_HALF_UP
from typing import Any


# =============================================================================
# 1. BUILT-IN REVERSE-REGEX SAMPLER (ZERO EXTERNAL DEPENDENCIES)
# =============================================================================

_ASCII_WORD = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_"
_ASCII_DIGITS = "0123456789"
_ASCII_SAFE_PRINTABLE = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"


def _expand_char_class(body: str) -> str:
    """Expands a regex character class body (inside `[...]`) into candidate characters."""
    negated = False
    i = 0
    if body.startswith("^"):
        negated = True
        i = 1

    chars: list[str] = []
    n = len(body)
    while i < n:
        ch = body[i]
        if ch == "\\" and i + 1 < n:
            nxt = body[i + 1]
            if nxt == "d":
                chars.extend(_ASCII_DIGITS)
            elif nxt == "w":
                chars.extend(_ASCII_WORD)
            elif nxt == "s":
                chars.append(" ")
            elif nxt == "S":
                chars.extend(_ASCII_SAFE_PRINTABLE)
            else:
                chars.append(nxt)
            i += 2
            continue
        if i + 2 < n and body[i + 1] == "-":
            lo, hi = ord(body[i]), ord(body[i + 2])
            if lo <= hi and (hi - lo) <= 128:
                chars.extend(chr(c) for c in range(lo, hi + 1))
            else:
                chars.append(body[i])
                chars.append(body[i + 2])
            i += 3
            continue
        chars.append(ch)
        i += 1

    if negated:
        excl = set(chars)
        pool = [c for c in _ASCII_SAFE_PRINTABLE if c not in excl]
        return "".join(pool) if pool else "A"
    return "".join(chars) if chars else "A"


def _split_top_level_alternation(pattern: str) -> list[str]:
    """Splits a regex pattern on top-level `|` operators outside groups and `[...]`."""
    parts: list[str] = []
    buf: list[str] = []
    depth = 0
    in_class = False
    i = 0
    n = len(pattern)
    while i < n:
        ch = pattern[i]
        if ch == "\\" and i + 1 < n:
            buf.append(ch)
            buf.append(pattern[i + 1])
            i += 2
            continue
        if in_class:
            if ch == "]":
                in_class = False
            buf.append(ch)
            i += 1
            continue
        if ch == "[":
            in_class = True
            buf.append(ch)
            i += 1
            continue
        if ch == "(":
            depth += 1
            buf.append(ch)
            i += 1
            continue
        if ch == ")":
            depth = max(0, depth - 1)
            buf.append(ch)
            i += 1
            continue
        if ch == "|" and depth == 0:
            parts.append("".join(buf))
            buf = []
            i += 1
            continue
        buf.append(ch)
        i += 1
    parts.append("".join(buf))
    return parts


def _parse_quantifier(pattern: str, pos: int, rng: random.Random) -> tuple[int, int]:
    """Reads an optional quantifier at `pos` and returns (repeat_count, new_pos)."""
    n = len(pattern)
    if pos >= n:
        return 1, pos
    ch = pattern[pos]
    if ch == "?":
        return rng.randint(0, 1), pos + 1
    if ch == "*":
        return rng.randint(0, 3), pos + 1
    if ch == "+":
        return rng.randint(1, 3), pos + 1
    if ch == "{":
        close = pattern.find("}", pos + 1)
        if close != -1:
            spec = pattern[pos + 1 : close]
            m = re.fullmatch(r"(\d+)(?:,(\d*))?", spec)
            if m:
                lo = int(m.group(1))
                hi_s = m.group(2)
                if hi_s is None:
                    hi = lo
                elif hi_s == "":
                    hi = lo + 3
                else:
                    hi = max(lo, int(hi_s))
                hi = min(hi, lo + 24)
                return rng.randint(lo, hi), close + 1
    return 1, pos


def sample_from_regex(pattern: str, rng: random.Random) -> str:
    """Samples a string matching a practical subset of RE2/GoogleSQL regular expressions."""
    pat = pattern.strip()
    if pat.startswith("^"):
        pat = pat[1:]
    if pat.endswith("$") and not pat.endswith(r"\$"):
        pat = pat[:-1]

    alts = _split_top_level_alternation(pat)
    if len(alts) > 1:
        return sample_from_regex(rng.choice(alts), rng)

    out: list[str] = []
    i = 0
    n = len(pat)
    while i < n:
        ch = pat[i]
        if ch in ("^", "$"):
            i += 1
            continue

        if ch == "\\" and i + 1 < n:
            nxt = pat[i + 1]
            i += 2
            cnt, i = _parse_quantifier(pat, i, rng)
            if nxt == "d":
                out.extend(rng.choice(_ASCII_DIGITS) for _ in range(cnt))
            elif nxt == "w":
                out.extend(rng.choice(_ASCII_WORD) for _ in range(cnt))
            elif nxt == "s":
                out.extend(" " for _ in range(cnt))
            elif nxt == "S":
                out.extend(rng.choice(_ASCII_SAFE_PRINTABLE) for _ in range(cnt))
            elif nxt in ("b", "B"):
                continue
            else:
                out.extend(nxt for _ in range(cnt))
            continue

        if ch == "[":
            j = i + 1
            if j < n and pat[j] == "^":
                j += 1
            if j < n and pat[j] == "]":
                j += 1
            while j < n:
                if pat[j] == "\\" and j + 1 < n:
                    j += 2
                    continue
                if pat[j] == "]":
                    break
                j += 1
            body = pat[i + 1 : j]
            pool = _expand_char_class(body)
            i = j + 1 if j < n else n
            cnt, i = _parse_quantifier(pat, i, rng)
            out.extend(rng.choice(pool) for _ in range(cnt))
            continue

        if ch == "(":
            depth = 1
            j = i + 1
            in_cls = False
            while j < n and depth > 0:
                c = pat[j]
                if c == "\\" and j + 1 < n:
                    j += 2
                    continue
                if in_cls:
                    if c == "]":
                        in_cls = False
                elif c == "[":
                    in_cls = True
                elif c == "(":
                    depth += 1
                elif c == ")":
                    depth -= 1
                j += 1
            inner = pat[i + 1 : j - 1] if depth == 0 else pat[i + 1 :]
            if inner.startswith("?:"):
                inner = inner[2:]
            elif inner.startswith("?P<") and ">" in inner:
                inner = inner.split(">", 1)[1]
            i = j
            cnt, i = _parse_quantifier(pat, i, rng)
            for _ in range(cnt):
                out.append(sample_from_regex(inner, rng))
            continue

        if ch == ".":
            i += 1
            cnt, i = _parse_quantifier(pat, i, rng)
            out.extend(rng.choice(_ASCII_SAFE_PRINTABLE) for _ in range(cnt))
            continue

        i += 1
        cnt, i = _parse_quantifier(pat, i, rng)
        out.extend(ch for _ in range(cnt))

    return "".join(out)


# =============================================================================
# 2. SQL STATEMENT SPLITTING, COMPACTION, AND GENERIC SEED ROW EXTRACTION
# =============================================================================

def _split_sql_statements(sql_text: str) -> list[str]:
    """Splits a SQL script on `;` outside single/double/backtick quotes and line comments."""
    stmts: list[str] = []
    buf: list[str] = []
    in_quote: str | None = None
    in_line_comment = False
    i = 0
    n = len(sql_text)

    while i < n:
        ch = sql_text[i]
        if in_line_comment:
            if ch == "\n":
                in_line_comment = False
                buf.append(ch)
            i += 1
            continue

        if in_quote:
            buf.append(ch)
            if ch == "\\" and i + 1 < n:
                buf.append(sql_text[i + 1])
                i += 2
                continue
            if ch == in_quote:
                if i + 1 < n and sql_text[i + 1] == in_quote:
                    buf.append(sql_text[i + 1])
                    i += 2
                    continue
                in_quote = None
            i += 1
            continue

        if ch == "-" and i + 1 < n and sql_text[i + 1] == "-":
            in_line_comment = True
            i += 2
            continue
        if ch == "#":
            in_line_comment = True
            i += 1
            continue
        if ch in ("'", '"', "`"):
            in_quote = ch
            buf.append(ch)
            i += 1
            continue
        if ch == ";":
            stmt = "".join(buf).strip()
            if stmt:
                stmts.append(stmt)
            buf = []
            i += 1
            continue
        buf.append(ch)
        i += 1

    tail = "".join(buf).strip()
    if tail:
        stmts.append(tail)
    return stmts


def _compact_sql_inserts(stmts: list[str], rows_per_stmt: int = 100) -> list[str]:
    """Compacts consecutive single-row INSERT [OR UPDATE] statements with identical prefixes into multi-row VALUES."""
    compacted: list[str] = []
    cur_prefix: str | None = None
    cur_tuples: list[str] = []

    def _flush() -> None:
        nonlocal cur_prefix, cur_tuples
        if cur_prefix and cur_tuples:
            compacted.append(f"{cur_prefix} VALUES\n" + ",\n".join(cur_tuples))
        cur_prefix = None
        cur_tuples = []

    pat = re.compile(
        r"^(\s*INSERT(?:\s+OR\s+(?:UPDATE|IGNORE))?\s+INTO\s+[`\w.]+\s*\([^)]+\))\s+VALUES\s*(\(.+\))\s*$",
        re.IGNORECASE | re.DOTALL,
    )
    for raw in stmts:
        s = raw.strip().rstrip(";").strip()
        if not s:
            continue
        m = pat.match(s)
        if not m:
            _flush()
            compacted.append(s)
            continue
        prefix = re.sub(r"\s+", " ", m.group(1).strip())
        val_tuple = m.group(2).strip()
        if prefix == cur_prefix and len(cur_tuples) < rows_per_stmt:
            cur_tuples.append(val_tuple)
        else:
            _flush()
            cur_prefix = prefix
            cur_tuples = [val_tuple]
    _flush()
    return compacted


def _split_csv_sql_literals(tup_str: str) -> list[str]:
    """Splits comma-separated SQL literal tokens inside a single VALUES (...) tuple."""
    fields: list[str] = []
    buf: list[str] = []
    in_q = False
    depth = 0
    i = 0
    n = len(tup_str)
    while i < n:
        ch = tup_str[i]
        if in_q:
            buf.append(ch)
            if ch == "\\" and i + 1 < n:
                buf.append(tup_str[i + 1])
                i += 2
                continue
            if ch == "'":
                if i + 1 < n and tup_str[i + 1] == "'":
                    buf.append("'")
                    i += 2
                    continue
                in_q = False
            i += 1
            continue
        if ch == "'":
            in_q = True
            buf.append(ch)
        elif ch in ("(", "["):
            depth += 1
            buf.append(ch)
        elif ch in (")", "]"):
            depth = max(0, depth - 1)
            buf.append(ch)
        elif ch == "," and depth == 0:
            fields.append("".join(buf).strip())
            buf = []
        else:
            buf.append(ch)
        i += 1
    if buf:
        fields.append("".join(buf).strip())
    return fields


def _parse_sql_literal_token(tok: str) -> Any:
    """Decodes a basic GoogleSQL literal token into a Python scalar."""
    s = tok.strip()
    su = s.upper()
    if su == "NULL":
        return None
    if su == "TRUE":
        return True
    if su == "FALSE":
        return False
    if len(s) >= 2 and s[0] == "'" and s[-1] == "'":
        return s[1:-1].replace("''", "'").replace("\\'", "'")
    for pfx in ("DATE ", "TIMESTAMP ", "NUMERIC ", "JSON "):
        if su.startswith(pfx):
            inner = s[len(pfx) :].strip()
            if len(inner) >= 2 and inner[0] == "'" and inner[-1] == "'":
                return inner[1:-1].replace("''", "'").replace("\\'", "'")
    if re.fullmatch(r"-?\d+", s):
        return int(s)
    if re.fullmatch(r"-?\d+\.\d+", s):
        return float(s)
    return s


def _parse_rows_from_seed_sql(
    sql_text: str,
    target_tables: set[str] | None = None,
) -> dict[str, list[dict[str, Any]]]:
    """Generically extracts `table -> list[dict]` from INSERT [OR UPDATE] statements in any seed SQL."""
    rows_by_table: dict[str, list[dict[str, Any]]] = {}
    ci_targets = {t.lower(): t for t in target_tables} if target_tables is not None else None
    pat = re.compile(
        r"INSERT(?:\s+OR\s+(?:UPDATE|IGNORE))?\s+INTO\s+`?([A-Za-z_]\w*)`?\s*\(([^)]+)\)\s*VALUES\s*(.+)$",
        re.IGNORECASE | re.DOTALL,
    )

    for stmt in _split_sql_statements(sql_text):
        m = pat.match(stmt.strip())
        if not m:
            continue
        raw_tbl = m.group(1)
        if ci_targets is not None:
            if raw_tbl.lower() not in ci_targets:
                continue
            tbl = ci_targets[raw_tbl.lower()]
        else:
            tbl = raw_tbl

        cols = [c.strip().strip("`") for c in m.group(2).split(",")]
        vals_str = m.group(3).strip()
        depth = 0
        in_q = False
        start = -1
        for idx, ch in enumerate(vals_str):
            if ch == "'" and (idx == 0 or vals_str[idx - 1] != "\\"):
                in_q = not in_q
            elif not in_q:
                if ch == "(":
                    if depth == 0:
                        start = idx + 1
                    depth += 1
                elif ch == ")":
                    depth -= 1
                    if depth == 0 and start != -1:
                        tup = vals_str[start:idx]
                        fields = _split_csv_sql_literals(tup)
                        if len(fields) == len(cols):
                            row_d = {c: _parse_sql_literal_token(v) for c, v in zip(cols, fields)}
                            rows_by_table.setdefault(tbl, []).append(row_d)
                        start = -1
    return rows_by_table


# =============================================================================
# 3. TYPE COERCION & GOOGLE SQL LITERAL FORMATTING
# =============================================================================

def _coerce_scalar(val: Any, sql_type: str, max_length: int | None = None) -> Any:
    """Coerces a single scalar value to match a Cloud Spanner column type cleanly."""
    if val is None:
        return None
    st = sql_type.upper()

    if st == "STRING":
        s = val.strftime("%Y-%m-%d") if isinstance(val, date) and not isinstance(val, datetime) else str(val)
        if max_length is not None and len(s) > max_length:
            s = s[:max_length]
        return s

    if st == "INT64":
        if isinstance(val, bool):
            return 1 if val else 0
        if isinstance(val, int):
            return val
        try:
            return int(Decimal(str(val)))
        except (InvalidOperation, ValueError):
            return 0

    if st == "NUMERIC":
        if isinstance(val, Decimal):
            return val
        try:
            return Decimal(str(val))
        except (InvalidOperation, ValueError):
            return Decimal("0")

    if st == "FLOAT64":
        if isinstance(val, float):
            return val
        try:
            return float(val)
        except (ValueError, TypeError):
            return 0.0

    if st == "BOOL":
        if isinstance(val, bool):
            return val
        if isinstance(val, str):
            return val.strip().lower() in ("true", "1", "yes", "t")
        return bool(val)

    if st == "DATE":
        if isinstance(val, datetime):
            return val.date()
        if isinstance(val, date):
            return val
        s = str(val).strip()
        try:
            return date.fromisoformat(s[:10])
        except ValueError:
            return date(2026, 4, 1)

    if st == "TIMESTAMP":
        if isinstance(val, datetime):
            return val.astimezone(timezone.utc) if val.tzinfo else val.replace(tzinfo=timezone.utc)
        if isinstance(val, date):
            return datetime(val.year, val.month, val.day, 0, 0, 0, tzinfo=timezone.utc)
        s = str(val).strip()
        if s.endswith("Z"):
            s = s[:-1] + "+00:00"
        try:
            dt = datetime.fromisoformat(s)
            return dt.astimezone(timezone.utc) if dt.tzinfo else dt.replace(tzinfo=timezone.utc)
        except ValueError:
            return datetime(2026, 4, 1, 0, 0, 0, tzinfo=timezone.utc)

    if st == "JSON":
        if isinstance(val, str):
            try:
                json.loads(val)
                return val
            except Exception:
                return json.dumps({"value": val})
        return json.dumps(val, sort_keys=True)

    if st == "BYTES":
        if isinstance(val, (bytes, bytearray)):
            b = bytes(val)
        elif isinstance(val, str):
            try:
                b = bytes.fromhex(val)
            except ValueError:
                b = val.encode("utf-8")
        else:
            b = str(val).encode("utf-8")
        if max_length is not None and len(b) > max_length:
            b = b[:max_length]
        return b

    return str(val)


def _coerce_value(val: Any, col_meta: dict[str, Any]) -> Any:
    """Coerces a value according to `col_meta = {sql_type, is_array, max_length}`."""
    if val is None:
        return None
    st = str(col_meta.get("sql_type", "STRING")).upper()
    max_len = col_meta.get("max_length")
    if col_meta.get("is_array"):
        items = list(val) if isinstance(val, (list, tuple)) else [val]
        return [_coerce_scalar(x, st, max_len) for x in items]
    return _coerce_scalar(val, st, max_len)


def _sql_literal(val: Any, col_meta: dict[str, Any]) -> str:
    """Formats a Python value as a valid Cloud Spanner GoogleSQL literal."""
    if val is None:
        return "NULL"
    st = str(col_meta.get("sql_type", "STRING")).upper()
    if col_meta.get("is_array"):
        elem_meta = {"sql_type": st, "is_array": False, "max_length": col_meta.get("max_length")}
        inner = ", ".join(_sql_literal(x, elem_meta) for x in val)
        return f"[{inner}]"
    if st == "BOOL":
        return "TRUE" if val else "FALSE"
    if st == "INT64":
        return str(int(val))
    if st == "FLOAT64":
        return repr(float(val))
    if st == "NUMERIC":
        d = val if isinstance(val, Decimal) else Decimal(str(val))
        return f"NUMERIC '{format(d, 'f')}'"
    if st == "DATE":
        ds = val.strftime("%Y-%m-%d") if isinstance(val, date) else str(val)[:10]
        return f"DATE '{ds}'"
    if st == "TIMESTAMP":
        if isinstance(val, datetime):
            utc_dt = val.astimezone(timezone.utc) if val.tzinfo else val.replace(tzinfo=timezone.utc)
            ts = utc_dt.strftime("%Y-%m-%dT%H:%M:%SZ")
        else:
            ts = str(val)
        return f"TIMESTAMP '{ts}'"
    if st == "JSON":
        raw_j = val if isinstance(val, str) else json.dumps(val, sort_keys=True)
        esc = raw_j.replace("\\", "\\\\").replace("'", "\\'")
        return f"JSON '{esc}'"
    if st == "BYTES":
        b = bytes(val) if isinstance(val, (bytes, bytearray)) else str(val).encode("utf-8")
        return f"FROM_BASE64('{base64.b64encode(b).decode('ascii')}')"
    s = str(val).replace("\\", "\\\\").replace("'", "\\'").replace("\n", "\\n").replace("\r", "\\r")
    return f"'{s}'"


# =============================================================================
# 4. WAVE BUFFER (IN-MEMORY ATOMIC MUTATION ACCUMULATOR WITH PK DEDUP)
# =============================================================================

class WaveBuffer:
    """Accumulates generated rows across tables for a single atomic Spanner commit."""

    def __init__(self) -> None:
        self._cols: dict[str, list[str]] = {}
        self._rows: dict[str, list[list[Any]]] = {}
        self._seen_pks: dict[str, set[tuple[Any, ...]]] = {}

    def add_row(
        self,
        table: str,
        columns: list[str],
        row_dict: dict[str, Any],
        pk_cols: list[str],
    ) -> bool:
        """Appends a row if its PK is not already in this buffer. Returns True if added."""
        pk_key = tuple(row_dict.get(k) for k in pk_cols)
        seen = self._seen_pks.setdefault(table, set())
        if pk_key in seen:
            return False
        seen.add(pk_key)
        if table not in self._cols:
            self._cols[table] = list(columns)
            self._rows[table] = []
        self._rows[table].append([row_dict.get(c) for c in self._cols[table]])
        return True

    def total_rows(self) -> int:
        return sum(len(r) for r in self._rows.values())

    def total_cell_mutations(self) -> int:
        return sum(len(self._cols[t]) * len(rows) for t, rows in self._rows.items())

    def table_row_counts(self) -> dict[str, int]:
        return {t: len(rows) for t, rows in self._rows.items() if rows}

    def update_column_by_key(
        self,
        table: str,
        join_col: str,
        target_col: str,
        values_by_key: dict[Any, Any],
        col_meta: dict[str, Any],
    ) -> None:
        """Updates `target_col` in buffered rows of `table` matching `join_col` in `values_by_key`."""
        if table not in self._cols or table not in self._rows:
            return
        cols = self._cols[table]
        if join_col not in cols or target_col not in cols:
            return
        j_idx = cols.index(join_col)
        t_idx = cols.index(target_col)
        for row_vals in self._rows[table]:
            k = row_vals[j_idx]
            if k in values_by_key:
                row_vals[t_idx] = _coerce_value(values_by_key[k], col_meta)

    def to_ordered_batches(self, table_order: list[str]) -> list[tuple[str, list[str], list[list[Any]]]]:
        """Exports `(table, columns, rows)` strictly in topological parent-before-child order."""
        batches: list[tuple[str, list[str], list[list[Any]]]] = []
        seen_t: set[str] = set()
        for t in table_order:
            if t in self._rows and self._rows[t]:
                batches.append((t, self._cols[t], self._rows[t]))
                seen_t.add(t)
        for t, rows in self._rows.items():
            if t not in seen_t and rows:
                batches.append((t, self._cols[t], rows))
        return batches


# =============================================================================
# 5. CONNECTED SUBGRAPH GENERATOR ENGINE
# =============================================================================

_PLACEHOLDER_RE = re.compile(r"\{([^{}]+)\}")


def _norm_code(s: str) -> str:
    return re.sub(r"[^a-z0-9]", "", s.lower())


def _filter_val_matches(actual: Any, expected: Any) -> bool:
    """Compares a live/parsed row column value against a Blueprint filter value."""
    if isinstance(expected, bool):
        if isinstance(actual, bool):
            return actual is expected
        if isinstance(actual, str):
            return (actual.strip().lower() == "true") is expected
        return bool(actual) is expected
    if isinstance(expected, int) and not isinstance(expected, bool):
        try:
            return int(actual) == expected
        except (ValueError, TypeError):
            return False
    return str(actual) == str(expected)


def _rule_dependencies(rule: dict[str, Any], valid_cols: set[str]) -> set[str]:
    """Extracts intra-row column dependencies for topological column evaluation."""
    deps: set[str] = set()
    kind = str(rule.get("kind") or "").lower()
    if kind == "template":
        for m in _PLACEHOLDER_RE.finditer(str(rule.get("pattern") or "")):
            tok = m.group(1).split(":", 1)[0].strip()
            if tok in valid_cols:
                deps.add(tok)
    elif kind == "copy_col":
        c = rule.get("col")
        if c in valid_cols:
            deps.add(c)
    elif kind in ("date_offset", "timestamp_offset"):
        c = rule.get("base_col")
        if c in valid_cols:
            deps.add(c)
    elif kind == "timestamp_from_date":
        c = rule.get("date_col")
        if c in valid_cols:
            deps.add(c)
    elif kind == "expr":
        for k in ("a", "b"):
            v = rule.get(k)
            if isinstance(v, str) and v in valid_cols:
                deps.add(v)
    elif kind == "sha256":
        for inp in rule.get("inputs") or []:
            if isinstance(inp, str) and inp in valid_cols:
                deps.add(inp)
    elif kind == "fk_attr":
        fc = rule.get("fk_col")
        if isinstance(fc, str) and fc in valid_cols:
            deps.add(fc)
    elif kind == "fk_ref":
        ne = rule.get("not_equal_col")
        if isinstance(ne, str) and ne in valid_cols:
            deps.add(ne)
        where = rule.get("where")
        if isinstance(where, dict):
            for wv in where.values():
                if isinstance(wv, str):
                    for m in _PLACEHOLDER_RE.finditer(wv):
                        tok = m.group(1).strip()
                        if not tok.startswith(("parent.", "prev.")) and tok in valid_cols:
                            deps.add(tok)
    return deps


def _order_columns_by_deps(rules: dict[str, dict[str, Any]]) -> list[str]:
    """Topologically orders column names so dependencies evaluate before dependent templates/offsets."""
    cols = list(rules.keys())
    col_set = set(cols)
    indeg: dict[str, int] = {c: 0 for c in cols}
    adj: dict[str, list[str]] = {c: [] for c in cols}
    for c, r in rules.items():
        for dep in _rule_dependencies(r, col_set):
            if dep != c:
                adj[dep].append(c)
                indeg[c] += 1
    queue = [c for c in cols if indeg[c] == 0]
    ordered: list[str] = []
    while queue:
        cur = queue.pop(0)
        ordered.append(cur)
        for nxt in adj[cur]:
            indeg[nxt] -= 1
            if indeg[nxt] == 0:
                queue.append(nxt)
    for c in cols:
        if c not in ordered:
            ordered.append(c)
    return ordered


class ConnectedSubgraphGenerator:
    """High-throughput deterministic Blueprint evaluator generating zero-orphan connected subgraphs."""

    def __init__(
        self,
        schema_meta: dict[str, Any],
        blueprint: dict[str, Any],
        preseeded_rows: dict[str, list[dict[str, Any]]] | None = None,
        worker_id: int = 0,
        num_workers: int = 1,
        seed: int | None = None,
        run_tag: str | None = None,
    ) -> None:
        self.schema_meta = schema_meta
        self.blueprint = blueprint
        self.preseeded_rows = preseeded_rows or {}
        self.worker_id = worker_id
        self.num_workers = max(1, num_workers)

        base_seed = seed if seed is not None else random.randint(1, 2**31 - 1)
        self.seed = base_seed
        self.rng = random.Random(base_seed + worker_id * 1_000_003)
        self.run_tag = run_tag or f"W{worker_id}{self.rng.randint(100, 999)}"

        self.table_order: list[str] = list(schema_meta.get("table_order") or schema_meta.get("tables", {}).keys())
        self.tables_meta: dict[str, dict[str, Any]] = schema_meta.get("tables", {})
        self.preseeded_tables: set[str] = set(schema_meta.get("preseeded_tables") or [])
        self.lookup_bindings: dict[str, dict[str, Any]] = schema_meta.get("lookup_bindings", {})
        self.bp_tables: dict[str, dict[str, Any]] = blueprint.get("tables", {})
        self.post_aggregates: list[dict[str, Any]] = list(blueprint.get("post_aggregates") or [])

        # Precompute filtered lookup value cache: (table, col, sorted_filters_tuple) -> list[Any]
        self._lookup_cache: dict[tuple[str, str, tuple[tuple[str, Any], ...]], list[Any]] = {}

        # Compute set of tables referenced by any downstream NOT NULL FK or parent_table
        self._referenced_tables: set[str] = set()
        for tname, tmeta in self.tables_meta.items():
            if tmeta.get("interleaved_parent"):
                self._referenced_tables.add(tmeta["interleaved_parent"])
            for fk in tmeta.get("foreign_keys") or []:
                if fk.get("ref_table") != tname:
                    self._referenced_tables.add(fk["ref_table"])
        for tname, bpt in self.bp_tables.items():
            if bpt.get("parent_table"):
                self._referenced_tables.add(bpt["parent_table"])
            for cobj in bpt.get("constraints") or []:
                if cobj.get("source_table"):
                    self._referenced_tables.add(cobj["source_table"])

        anchor = blueprint.get("wave_anchor") or {}
        try:
            self.date_window_start = date.fromisoformat(str(anchor.get("date_window_start") or "2026-04-01")[:10])
        except ValueError:
            self.date_window_start = date(2026, 4, 1)
        self.date_window_days = max(1, int(anchor.get("date_window_days") or 120))

        self.ref_pool: dict[str, list[dict[str, Any]]] = {}
        self._seen_unique: dict[tuple[str, str], set[str]] = {}
        self._unique_int_counters: dict[tuple[str, str], int] = {}
        self._seq_stride: int = self.num_workers + 1
        self._global_seq: int = self.worker_id

    def _is_preseeded_tier(self, tname: str) -> bool:
        if tname in self.preseeded_tables:
            return True
        tier = str((self.bp_tables.get(tname) or {}).get("tier") or "").lower()
        return tier in ("preseeded", "taxonomy")

    def _writable_cols(self, table: str) -> list[str]:
        tmeta = self.tables_meta[table]
        return [c for c, cm in tmeta["columns"].items() if not cm.get("is_generated")]

    def _get_lookup_pool(self, table: str, col: str, filters: dict[str, Any] | None = None) -> list[Any]:
        filt_items = tuple(sorted((filters or {}).items(), key=lambda x: x[0]))
        ckey = (table, col, filt_items)
        if ckey in self._lookup_cache:
            return self._lookup_cache[ckey]
        rows = self.preseeded_rows.get(table) or []
        vals: list[Any] = []
        seen: set[Any] = set()
        for r in rows:
            if all(_filter_val_matches(r.get(fk), fv) for fk, fv in filt_items):
                v = r.get(col)
                if v is not None and v not in seen:
                    seen.add(v)
                    vals.append(v)
        # If strict filters matched nothing (e.g., optional flag absent in offline parse), retry string-only filters
        if not vals and filt_items:
            str_filts = [(fk, fv) for fk, fv in filt_items if not isinstance(fv, bool)]
            if len(str_filts) < len(filt_items):
                for r in rows:
                    if all(_filter_val_matches(r.get(fk), fv) for fk, fv in str_filts):
                        v = r.get(col)
                        if v is not None and v not in seen:
                            seen.add(v)
                            vals.append(v)
        self._lookup_cache[ckey] = vals
        return vals

    def _pick_lookup_value(
        self,
        table: str,
        col: str,
        filters: dict[str, Any] | None = None,
        preferred: list[Any] | None = None,
        allowed: list[Any] | None = None,
        exclude: list[Any] | None = None,
    ) -> Any:
        pool = list(self._get_lookup_pool(table, col, filters))
        if exclude:
            excl_set = set(exclude)
            filtered = [v for v in pool if v not in excl_set]
            if filtered:
                pool = filtered
        if allowed:
            allow_set = set(allowed)
            filtered = [v for v in pool if v in allow_set]
            if filtered:
                pool = filtered
        if pool:
            if preferred:
                valid_pref = [p for p in preferred if p in pool]
                if valid_pref:
                    return self.rng.choice(valid_pref)
            return self.rng.choice(pool)
        if allowed:
            return self.rng.choice(allowed)
        if preferred:
            return self.rng.choice(preferred)
        pin_hint = next((str(v) for v in (filters or {}).values() if isinstance(v, str)), table)
        return f"{pin_hint}_KEY_1"

    def _snap_lookup_value(self, table: str, col: str, val: Any, seed_idx: int) -> Any:
        bind = self.lookup_bindings.get(f"{table}.{col}")
        if not bind:
            return val
        pool = self._get_lookup_pool(bind["table"], bind["col"], bind.get("filters"))
        if not pool:
            return val
        if val in pool:
            return val
        if val is not None:
            norm_v = _norm_code(str(val))
            for cand in pool:
                if _norm_code(str(cand)) == norm_v:
                    return cand
        return pool[seed_idx % len(pool)]

    def _snap_reference_fks(self, table: str, row: dict[str, Any], seed_idx: int) -> None:
        """Ensures every reference_seed row satisfies pre-seeded lookup FKs and parent FKs cleanly."""
        tmeta = self.tables_meta[table]
        # 1. Pre-seeded lookup value snapping
        for col in list(row.keys()):
            if f"{table}.{col}" in self.lookup_bindings:
                if row[col] is not None or tmeta["columns"][col].get("not_null"):
                    row[col] = self._snap_lookup_value(table, col, row[col], seed_idx)

        # 2. Parent / FK snapping against already-emitted ref_pool or preseeded_rows
        for fk in tmeta.get("foreign_keys") or []:
            ref_t = fk.get("ref_table")
            if ref_t == table or ref_t in self.preseeded_tables:
                continue
            ref_rows = self.ref_pool.get(ref_t) or self.preseeded_rows.get(ref_t)
            if not ref_rows:
                continue
            fk_cols = fk.get("columns") or []
            ref_cols = fk.get("ref_columns") or []
            if len(fk_cols) == 1 and len(ref_cols) == 1:
                c, rc = fk_cols[0], ref_cols[0]
                if row.get(c) is None and not tmeta["columns"][c].get("not_null"):
                    continue
                valid_vals = {r.get(rc) for r in ref_rows}
                if row.get(c) not in valid_vals:
                    row[c] = ref_rows[seed_idx % len(ref_rows)].get(rc)
            elif len(fk_cols) > 1 and len(fk_cols) == len(ref_cols):
                cur_tup = tuple(row.get(c) for c in fk_cols)
                valid_tups = {tuple(r.get(rc) for rc in ref_cols) for r in ref_rows}
                if cur_tup not in valid_tups:
                    picked = ref_rows[seed_idx % len(ref_rows)]
                    for c, rc in zip(fk_cols, ref_cols):
                        if c in tmeta["columns"] and not tmeta["columns"][c].get("is_generated"):
                            row[c] = picked.get(rc)

    def generate_reference_batches(self) -> list[tuple[str, list[str], list[list[Any]]]]:
        """Generates all `reference` tier tables in topological order and populates `self.ref_pool`."""
        buf = WaveBuffer()
        wave_date = self.date_window_start
        for tname in self.table_order:
            if self._is_preseeded_tier(tname) or tname not in self.tables_meta:
                continue
            bpt = self.bp_tables.get(tname) or {}
            if bpt.get("tier") != "reference":
                continue

            tmeta = self.tables_meta[tname]
            writable = self._writable_cols(tname)
            pk_cols = tmeta["primary_keys"]
            seeds = bpt.get("reference_seeds")
            emitted_rows: list[dict[str, Any]] = []

            if isinstance(seeds, list) and seeds:
                for idx, raw_seed in enumerate(seeds):
                    if not isinstance(raw_seed, dict):
                        continue
                    row: dict[str, Any] = {}
                    for col in writable:
                        if col in raw_seed:
                            row[col] = _coerce_value(raw_seed[col], tmeta["columns"][col])
                        else:
                            row[col] = None
                    self._snap_reference_fks(tname, row, idx)
                    for col in writable:
                        row[col] = _coerce_value(row[col], tmeta["columns"][col])
                    if buf.add_row(tname, writable, row, pk_cols):
                        emitted_rows.append(row)
            else:
                temp_wave_pool: dict[str, list[dict[str, Any]]] = {}
                self._emit_table_rows(
                    tname=tname,
                    bpt=bpt,
                    buf=buf,
                    wave_pool=temp_wave_pool,
                    wave_idx=0,
                    wave_date=wave_date,
                )
                emitted_rows = temp_wave_pool.get(tname, [])

            self.ref_pool[tname] = emitted_rows

        return buf.to_ordered_batches(self.table_order)

    def generate_wave(self, buf: WaveBuffer, wave_idx: int) -> int:
        """Generates 1 connected transactional/join subgraph wave into `buf`. Returns rows added."""
        before = buf.total_rows()
        wave_date = self.date_window_start + timedelta(days=(wave_idx % self.date_window_days))
        wave_pool: dict[str, list[dict[str, Any]]] = {}

        for tname in self.table_order:
            if self._is_preseeded_tier(tname) or tname not in self.tables_meta:
                continue
            bpt = self.bp_tables.get(tname) or {}
            if bpt.get("tier") == "reference":
                continue
            self._emit_table_rows(
                tname=tname,
                bpt=bpt,
                buf=buf,
                wave_pool=wave_pool,
                wave_idx=wave_idx,
                wave_date=wave_date,
            )

        self._apply_post_aggregates(buf, wave_pool)
        return buf.total_rows() - before

    def _apply_post_aggregates(
        self,
        buf: WaveBuffer,
        wave_pool: dict[str, list[dict[str, Any]]],
    ) -> None:
        """Computes child-to-parent aggregates in-memory and patches WaveBuffer before commit."""
        if not self.post_aggregates:
            return
        for pa in self.post_aggregates:
            if not isinstance(pa, dict):
                continue
            target_table = pa.get("target_table")
            target_col = pa.get("target_col")
            join_col = pa.get("join_col")
            source_table = pa.get("source_table")
            source_join_col = pa.get("source_join_col") or join_col
            source_col = pa.get("source_col")
            agg = str(pa.get("agg") or "sum").lower()
            where = pa.get("where") if isinstance(pa.get("where"), dict) else None

            if not (target_table and target_col and join_col and source_table and source_join_col):
                continue
            tmeta = self.tables_meta.get(target_table)
            if not tmeta or target_col not in tmeta.get("columns", {}):
                continue
            tgt_rows = wave_pool.get(target_table) or []
            if not tgt_rows:
                continue
            src_rows = wave_pool.get(source_table) or []

            grouped: dict[Any, list[Any]] = {}
            for sr in src_rows:
                if where:
                    if not all(_filter_val_matches(sr.get(wk), wv) for wk, wv in where.items()):
                        continue
                k = sr.get(source_join_col)
                if k is None:
                    continue
                if agg == "count" and not source_col:
                    grouped.setdefault(k, []).append(1)
                else:
                    v = sr.get(source_col) if source_col else None
                    if v is not None:
                        grouped.setdefault(k, []).append(v)

            cmeta = tmeta["columns"][target_col]
            st = str(cmeta.get("sql_type", "")).upper()
            values_by_key: dict[Any, Any] = {}
            for tr in tgt_rows:
                k = tr.get(join_col)
                if k is None:
                    continue
                vals = grouped.get(k, [])
                if agg == "count":
                    res: Any = len(vals)
                elif agg == "sum":
                    if vals:
                        total = Decimal("0")
                        for v in vals:
                            try:
                                total += v if isinstance(v, Decimal) else Decimal(str(v))
                            except InvalidOperation:
                                pass
                        res = int(total) if st == "INT64" else total
                    else:
                        res = 0 if st == "INT64" else Decimal("0.00")
                elif agg == "avg":
                    if vals:
                        total = Decimal("0")
                        for v in vals:
                            try:
                                total += v if isinstance(v, Decimal) else Decimal(str(v))
                            except InvalidOperation:
                                pass
                        res = total / Decimal(len(vals))
                    else:
                        res = 0 if st == "INT64" else Decimal("0.00")
                elif agg == "min":
                    res = min(vals) if vals else None
                elif agg == "max":
                    res = max(vals) if vals else None
                else:
                    continue
                coerced = _coerce_value(res, cmeta)
                tr[target_col] = coerced
                values_by_key[k] = coerced

            if values_by_key:
                buf.update_column_by_key(target_table, join_col, target_col, values_by_key, cmeta)

    def _get_pool(self, table: str, wave_pool: dict[str, list[dict[str, Any]]]) -> list[dict[str, Any]]:
        if table in wave_pool and wave_pool[table]:
            return wave_pool[table]
        if table in self.ref_pool and self.ref_pool[table]:
            return self.ref_pool[table]
        if table in self.preseeded_rows and self.preseeded_rows[table]:
            return self.preseeded_rows[table]
        return []

    def _emit_table_rows(
        self,
        tname: str,
        bpt: dict[str, Any],
        buf: WaveBuffer,
        wave_pool: dict[str, list[dict[str, Any]]],
        wave_idx: int,
        wave_date: date,
    ) -> None:
        tmeta = self.tables_meta[tname]
        writable = self._writable_cols(tname)
        pk_cols = tmeta["primary_keys"]
        parent_table = bpt.get("parent_table")
        emitted: list[dict[str, Any]] = []
        wave_pool[tname] = emitted

        if parent_table:
            parents = self._get_pool(parent_table, wave_pool)
            if not parents:
                return
            if parent_table in self.ref_pool and parent_table not in wave_pool:
                cap = max(1, int(bpt.get("rows_per_wave") or min(len(parents), 4)))
                if len(parents) > cap:
                    parents = self.rng.sample(parents, cap)

            rpp = bpt.get("rows_per_parent") or {"min": 1, "max": 2, "probability": 1.0}
            p_min = max(0, int(rpp.get("min", 1)))
            p_max = max(p_min, int(rpp.get("max", max(1, p_min))))
            prob = float(rpp.get("probability", 1.0))

            for prow in parents:
                if prob < 1.0 and self.rng.random() > prob:
                    continue
                cnt = self.rng.randint(p_min, p_max)
                prev_sibling: dict[str, Any] | None = None
                for child_idx in range(1, cnt + 1):
                    row = self._build_single_row(
                        tname=tname,
                        bpt=bpt,
                        wave_pool=wave_pool,
                        wave_idx=wave_idx,
                        wave_date=wave_date,
                        parent_row=prow,
                        parent_child_index=child_idx,
                        buf=buf,
                        prev_sibling=prev_sibling,
                    )
                    if row is not None and buf.add_row(tname, writable, row, pk_cols):
                        emitted.append(row)
                        prev_sibling = row

            if not emitted and tname in self._referenced_tables and parents:
                row = self._build_single_row(
                    tname=tname,
                    bpt=bpt,
                    wave_pool=wave_pool,
                    wave_idx=wave_idx,
                    wave_date=wave_date,
                    parent_row=parents[0],
                    parent_child_index=1,
                    buf=buf,
                    prev_sibling=None,
                )
                if row is not None and buf.add_row(tname, writable, row, pk_cols):
                    emitted.append(row)
        else:
            count = max(1, int(bpt.get("rows_per_wave") or 2))
            prev_sibling = None
            for seq_i in range(1, count + 1):
                row = self._build_single_row(
                    tname=tname,
                    bpt=bpt,
                    wave_pool=wave_pool,
                    wave_idx=wave_idx,
                    wave_date=wave_date,
                    parent_row=None,
                    parent_child_index=seq_i,
                    buf=buf,
                    prev_sibling=prev_sibling,
                )
                if row is not None and buf.add_row(tname, writable, row, pk_cols):
                    emitted.append(row)
                    prev_sibling = row

        wave_pool[tname] = emitted

    def _build_single_row(
        self,
        tname: str,
        bpt: dict[str, Any],
        wave_pool: dict[str, list[dict[str, Any]]],
        wave_idx: int,
        wave_date: date,
        parent_row: dict[str, Any] | None,
        parent_child_index: int,
        buf: WaveBuffer,
        prev_sibling: dict[str, Any] | None = None,
    ) -> dict[str, Any] | None:
        tmeta = self.tables_meta[tname]
        writable = self._writable_cols(tname)
        pk_cols = tmeta["primary_keys"]
        seen_pks = buf._seen_pks.get(tname, set())

        max_tries = 10 if (bpt.get("tier") == "join" or bpt.get("constraints")) else 3
        for _attempt in range(max_tries):
            self._global_seq += self._seq_stride
            global_seq = self._global_seq
            row: dict[str, Any] = {}
            fk_selected_rows: dict[str, dict[str, Any]] = {}

            rules: dict[str, dict[str, Any]] = dict(bpt.get("columns") or {})
            profiles = bpt.get("profiles") or []
            if profiles:
                weights = [max(0.001, float(p.get("weight") or 1.0)) for p in profiles]
                chosen_prof = self.rng.choices(profiles, weights=weights, k=1)[0]
                for ov_col, ov_rule in (chosen_prof.get("overrides") or {}).items():
                    if isinstance(ov_rule, dict):
                        rules[ov_col] = ov_rule

            pair_cols: set[str] = set()
            constraint_failed = False
            for cobj in bpt.get("constraints") or []:
                if cobj.get("kind") != "distinct_pair":
                    continue
                ca, cb = cobj.get("col_a"), cobj.get("col_b")
                src_t = cobj.get("source_table")
                src_c = cobj.get("source_col")
                ordered = bool(cobj.get("ordered", False))
                same_col = cobj.get("same_col") or cobj.get("same_parent_col")
                chain_cols = cobj.get("chain_cols")
                pool_rows = self._get_pool(src_t, wave_pool)
                if same_col and parent_row and same_col in parent_row:
                    pv = parent_row[same_col]
                    filtered = [r for r in pool_rows if r.get(same_col) == pv]
                    if len(filtered) >= 2:
                        pool_rows = filtered
                    elif not filtered:
                        constraint_failed = True
                        break
                if isinstance(chain_cols, list) and len(chain_cols) == 2:
                    c_out, c_in = chain_cols[0], chain_cols[1]
                    pairs = [
                        (r1, r2)
                        for r1 in pool_rows
                        for r2 in pool_rows
                        if r1.get(src_c) != r2.get(src_c)
                        and r1.get(c_out) is not None
                        and r1.get(c_out) == r2.get(c_in)
                    ]
                    if not pairs:
                        constraint_failed = True
                        break
                    r1, r2 = self.rng.choice(pairs)
                    v1, v2 = r1.get(src_c), r2.get(src_c)
                    fk_selected_rows[ca] = r1
                    fk_selected_rows[cb] = r2
                else:
                    distinct_vals = list({r.get(src_c) for r in pool_rows if r.get(src_c) is not None})
                    if len(distinct_vals) < 2:
                        constraint_failed = True
                        break
                    v1, v2 = self.rng.sample(distinct_vals, 2)
                    if ordered and v1 > v2:
                        v1, v2 = v2, v1
                    for r in pool_rows:
                        if r.get(src_c) == v1 and ca not in fk_selected_rows:
                            fk_selected_rows[ca] = r
                        if r.get(src_c) == v2 and cb not in fk_selected_rows:
                            fk_selected_rows[cb] = r
                row[ca] = _coerce_value(v1, tmeta["columns"][ca])
                row[cb] = _coerce_value(v2, tmeta["columns"][cb])
                pair_cols.update([ca, cb])

            if constraint_failed:
                return None

            eval_rules = {c: r for c, r in rules.items() if c not in pair_cols and c in tmeta["columns"]}
            col_order = _order_columns_by_deps(eval_rules)
            aborted = False
            retry_profile = False
            for cname in col_order:
                cmeta = tmeta["columns"][cname]
                rule = eval_rules[cname]
                val = self._eval_rule(
                    table=tname,
                    col=cname,
                    cmeta=cmeta,
                    rule=rule,
                    row=row,
                    wave_pool=wave_pool,
                    wave_idx=wave_idx,
                    wave_date=wave_date,
                    parent_row=parent_row,
                    parent_child_index=parent_child_index,
                    global_seq=global_seq,
                    prev_sibling=prev_sibling,
                    fk_selected_rows=fk_selected_rows,
                )
                rkind = str(rule.get("kind")).lower()
                if val is None and rkind == "fk_ref" and rule.get("table") == tname and rule.get("null_probability") is None:
                    retry_profile = True
                    break
                if val is None and (cmeta.get("not_null") or cname in pk_cols):
                    if rkind in ("fk_ref", "parent_col", "fk_attr"):
                        aborted = True
                        break
                    val = self._fallback_non_null(tname, cname, cmeta, global_seq, wave_date)
                row[cname] = _coerce_value(val, cmeta)

            if retry_profile:
                continue
            if aborted:
                return None

            for cname in writable:
                if cname not in row:
                    cmeta = tmeta["columns"][cname]
                    if cmeta.get("not_null") or cname in pk_cols:
                        row[cname] = _coerce_value(
                            self._fallback_non_null(tname, cname, cmeta, global_seq, wave_date),
                            cmeta,
                        )
                    else:
                        row[cname] = None

            if not self._ensure_composite_fks(tname, row, wave_pool):
                return None

            pk_key = tuple(row.get(k) for k in pk_cols)
            if pk_key not in seen_pks:
                return row

        return None

    def _ensure_composite_fks(
        self,
        tname: str,
        row: dict[str, Any],
        wave_pool: dict[str, list[dict[str, Any]]],
    ) -> bool:
        """Aligns multi-column non-preseeded FKs to an actual row in the referenced table."""
        tmeta = self.tables_meta[tname]
        for fk in tmeta.get("foreign_keys") or []:
            ref_t = fk.get("ref_table")
            fk_cols = fk.get("columns") or []
            ref_cols = fk.get("ref_columns") or []
            if ref_t in self.preseeded_tables or ref_t == tname or len(fk_cols) <= 1 or len(fk_cols) != len(ref_cols):
                continue
            if all(row.get(c) is None for c in fk_cols):
                continue
            pool = self._get_pool(ref_t, wave_pool)
            if not pool:
                return False
            cur_tup = tuple(row.get(c) for c in fk_cols)
            valid_tups = {tuple(r.get(rc) for rc in ref_cols) for r in pool}
            if cur_tup not in valid_tups:
                parent_t = tmeta.get("interleaved_parent")
                parent_pks = set(self.tables_meta[parent_t]["primary_keys"]) if parent_t in self.tables_meta else set()
                cands = [
                    r for r in pool
                    if all(r.get(rc) == row.get(fc) for fc, rc in zip(fk_cols, ref_cols) if fc in parent_pks)
                ]
                chosen = self.rng.choice(cands or pool)
                for fc, rc in zip(fk_cols, ref_cols):
                    if fc in tmeta["columns"] and not tmeta["columns"][fc].get("is_generated"):
                        row[fc] = _coerce_value(chosen.get(rc), tmeta["columns"][fc])
        return True

    def _fallback_non_null(
        self,
        tname: str,
        cname: str,
        cmeta: dict[str, Any],
        global_seq: int,
        wave_date: date,
    ) -> Any:
        st = str(cmeta.get("sql_type", "STRING")).upper()
        if cmeta.get("is_array"):
            return [1] if st == "INT64" else ["item"]
        if st == "INT64":
            return global_seq
        if st == "NUMERIC":
            return Decimal("1.00")
        if st == "FLOAT64":
            return 1.0
        if st == "BOOL":
            return True
        if st == "DATE":
            return wave_date
        if st == "TIMESTAMP":
            return datetime(wave_date.year, wave_date.month, wave_date.day, 12, 0, 0, tzinfo=timezone.utc)
        if st == "JSON":
            return {"synthetic": True}
        if st == "BYTES":
            return hashlib.sha256(f"{tname}:{cname}:{global_seq}".encode()).digest()[:16]
        val = f"{self.run_tag}-{global_seq}"
        ml = cmeta.get("max_length")
        return val[:ml] if ml else val

    def _resolve_where_val(
        self,
        expr: Any,
        row: dict[str, Any],
        parent_row: dict[str, Any] | None,
        prev_sibling: dict[str, Any] | None,
    ) -> Any:
        if isinstance(expr, str):
            m = _PLACEHOLDER_RE.fullmatch(expr.strip())
            if m:
                tok = m.group(1).strip()
                if tok.startswith("parent."):
                    return parent_row.get(tok[7:]) if parent_row is not None else None
                if tok.startswith("prev."):
                    return prev_sibling.get(tok[5:]) if prev_sibling is not None else None
                if tok in row:
                    return row.get(tok)
                if parent_row is not None and tok in parent_row:
                    return parent_row.get(tok)
                return None
        return expr

    def _eval_rule(
        self,
        table: str,
        col: str,
        cmeta: dict[str, Any],
        rule: dict[str, Any],
        row: dict[str, Any],
        wave_pool: dict[str, list[dict[str, Any]]],
        wave_idx: int,
        wave_date: date,
        parent_row: dict[str, Any] | None,
        parent_child_index: int,
        global_seq: int,
        prev_sibling: dict[str, Any] | None = None,
        fk_selected_rows: dict[str, dict[str, Any]] | None = None,
    ) -> Any:
        kind = str(rule.get("kind") or "null").lower()

        null_p = rule.get("null_probability")
        if null_p is not None and not cmeta.get("not_null") and col not in self.tables_meta[table]["primary_keys"]:
            if self.rng.random() < float(null_p):
                return None

        if kind == "null":
            return None

        if kind == "const":
            return rule.get("value")

        if kind == "parent_col":
            pcol = rule.get("col") or col
            if parent_row and pcol in parent_row:
                return parent_row[pcol]
            return None

        if kind == "fk_attr":
            fk_col = str(rule.get("fk_col") or "")
            attr = str(rule.get("attr") or rule.get("col") or "")
            if fk_selected_rows and fk_col in fk_selected_rows:
                return fk_selected_rows[fk_col].get(attr)
            return None

        if kind == "fk_ref":
            rt = rule.get("table")
            rc = rule.get("col")
            pool = self._get_pool(table if rt == table else rt, wave_pool)
            if not pool:
                return None
            where = rule.get("where")
            if isinstance(where, dict) and where:
                for w_col, w_expr in where.items():
                    expected = self._resolve_where_val(w_expr, row, parent_row, prev_sibling)
                    if expected is None:
                        return None
                    pool = [r for r in pool if _filter_val_matches(r.get(w_col), expected)]
                    if not pool:
                        return None
            ne_col = rule.get("not_equal_col")
            if ne_col and ne_col in row and row[ne_col] is not None:
                excl = row[ne_col]
                filtered = [r for r in pool if r.get(rc) != excl]
                if filtered:
                    pool = filtered
            chosen = self.rng.choice(pool)
            if fk_selected_rows is not None:
                fk_selected_rows[col] = chosen
            return chosen.get(rc)

        if kind == "lookup_ref":
            lt = str(rule.get("table") or "")
            lc = str(rule.get("col") or "")
            filters = rule.get("filters") if isinstance(rule.get("filters"), dict) else {}
            preferred = rule.get("preferred") if isinstance(rule.get("preferred"), list) else None
            allowed = rule.get("allowed") if isinstance(rule.get("allowed"), list) else (
                rule.get("only") if isinstance(rule.get("only"), list) else None
            )
            exclude = rule.get("exclude") if isinstance(rule.get("exclude"), list) else None
            return self._pick_lookup_value(
                lt, lc, filters=filters, preferred=preferred, allowed=allowed, exclude=exclude
            )

        if kind == "skos_concept":
            # Backward-compatible alias for legacy cached blueprints
            bind = self.lookup_bindings.get(f"{table}.{col}")
            if bind:
                preferred = rule.get("preferred") if isinstance(rule.get("preferred"), list) else None
                return self._pick_lookup_value(bind["table"], bind["col"], filters=bind.get("filters"), preferred=preferred)
            filters = {"SchemeCode": str(rule.get("scheme") or "")}
            if rule.get("assignable_only", True):
                filters["IsAssignable"] = True
            preferred = rule.get("preferred") if isinstance(rule.get("preferred"), list) else None
            return self._pick_lookup_value("Concepts", "ConceptCode", filters=filters, preferred=preferred)

        if kind == "template":
            pattern = str(rule.get("pattern") or "")
            return self._render_template(
                pattern=pattern,
                row=row,
                parent_row=parent_row,
                wave_idx=wave_idx,
                wave_date=wave_date,
                parent_child_index=parent_child_index,
                global_seq=global_seq,
                prev_sibling=prev_sibling,
            )

        if kind == "regex":
            pat = str(rule.get("pattern") or "^[A-Z0-9]{6}$")
            unique = bool(rule.get("unique", False))
            if not unique:
                return sample_from_regex(pat, self.rng)
            seen = self._seen_unique.setdefault((table, col), set())
            if len(seen) >= 200_000:
                seen.clear()
            for _ in range(50):
                cand = sample_from_regex(pat, self.rng)
                if cand not in seen:
                    seen.add(cand)
                    return cand
            cand = sample_from_regex(pat, self.rng)
            seen.add(cand)
            return cand

        if kind == "enum":
            vals = rule.get("values") or ["DEFAULT"]
            return self.rng.choice(vals)

        if kind == "weighted_enum":
            vals = rule.get("values") or ["DEFAULT"]
            weights = rule.get("weights")
            if isinstance(weights, list) and len(weights) == len(vals):
                w = [max(0.0001, float(x)) for x in weights]
                return self.rng.choices(vals, weights=w, k=1)[0]
            return self.rng.choice(vals)

        if kind == "string_pool":
            vals = rule.get("values") or [f"{col}_{global_seq}"]
            return self.rng.choice(vals)

        if kind == "int_range":
            lo = int(rule.get("min", 0))
            hi = max(lo, int(rule.get("max", lo + 100)))
            return self.rng.randint(lo, hi)

        if kind == "int_str_range":
            lo = int(rule.get("min", 1))
            hi = max(lo, int(rule.get("max", lo + 999)))
            n = self.rng.randint(lo, hi)
            pad = rule.get("pad")
            return str(n).zfill(int(pad)) if pad else str(n)

        if kind == "unique_int":
            start = int(rule.get("start", 100_000))
            key = (table, col)
            cur = self._unique_int_counters.get(key, 0) + 1
            self._unique_int_counters[key] = cur
            return start + self.worker_id + cur * self._seq_stride

        if kind == "decimal_range":
            lo = float(rule.get("min", 1.0))
            hi = max(lo, float(rule.get("max", lo + 100.0)))
            scale = max(0, int(rule.get("scale", 2)))
            raw = self.rng.uniform(lo, hi)
            q = Decimal("1") if scale == 0 else Decimal("1." + "0" * scale)
            return Decimal(str(raw)).quantize(q, rounding=ROUND_HALF_UP)

        if kind == "float_range":
            lo = float(rule.get("min", 0.0))
            hi = max(lo, float(rule.get("max", lo + 1.0)))
            scale = max(0, int(rule.get("scale", 2)))
            return round(self.rng.uniform(lo, hi), scale)

        if kind == "bool":
            prob = float(rule.get("probability", 0.5))
            return self.rng.random() < prob

        if kind == "wave_date":
            return wave_date

        if kind == "date_range":
            try:
                d_lo = date.fromisoformat(str(rule.get("min") or "2020-01-01")[:10])
                d_hi = date.fromisoformat(str(rule.get("max") or "2026-12-31")[:10])
            except ValueError:
                return wave_date
            if d_hi < d_lo:
                d_hi = d_lo
            span = (d_hi - d_lo).days
            return d_lo + timedelta(days=self.rng.randint(0, span))

        if kind == "date_offset":
            base_col = rule.get("base_col")
            base_val = row.get(base_col) if base_col else wave_date
            if isinstance(base_val, datetime):
                base_d = base_val.date()
            elif isinstance(base_val, date):
                base_d = base_val
            elif isinstance(base_val, str):
                try:
                    base_d = date.fromisoformat(base_val[:10])
                except ValueError:
                    base_d = wave_date
            else:
                base_d = wave_date
            lo = int(rule.get("min_days", 1))
            hi = max(lo, int(rule.get("max_days", lo + 30)))
            return base_d + timedelta(days=self.rng.randint(lo, hi))

        if kind == "timestamp_from_date":
            dcol = rule.get("date_col")
            if not dcol or dcol == "wave_date":
                base_d = wave_date
            else:
                bv = row.get(dcol)
                if isinstance(bv, datetime):
                    base_d = bv.date()
                elif isinstance(bv, date):
                    base_d = bv
                elif isinstance(bv, str):
                    try:
                        base_d = date.fromisoformat(bv[:10])
                    except ValueError:
                        base_d = wave_date
                else:
                    base_d = wave_date
            h_lo = max(0, min(23, int(rule.get("hour_min", 0))))
            h_hi = max(h_lo, min(23, int(rule.get("hour_max", 23))))
            hh = self.rng.randint(h_lo, h_hi)
            mm = self.rng.randint(0, 59)
            ss = self.rng.randint(0, 59)
            return datetime(base_d.year, base_d.month, base_d.day, hh, mm, ss, tzinfo=timezone.utc)

        if kind == "timestamp_offset":
            base_col = rule.get("base_col")
            bv = row.get(base_col) if base_col else None
            if isinstance(bv, datetime):
                base_ts = bv.astimezone(timezone.utc) if bv.tzinfo else bv.replace(tzinfo=timezone.utc)
            elif isinstance(bv, date):
                base_ts = datetime(bv.year, bv.month, bv.day, 0, 0, 0, tzinfo=timezone.utc)
            elif isinstance(bv, str):
                base_ts = _coerce_scalar(bv, "TIMESTAMP")
            else:
                base_ts = datetime(wave_date.year, wave_date.month, wave_date.day, 0, 0, 0, tzinfo=timezone.utc)
            if "min_days" in rule or "max_days" in rule:
                lo_m = int(rule.get("min_days", 0)) * 1440
                hi_m = max(lo_m, int(rule.get("max_days", 7)) * 1440)
            elif "min_hours" in rule or "max_hours" in rule:
                lo_m = int(rule.get("min_hours", 1)) * 60
                hi_m = max(lo_m, int(rule.get("max_hours", 24)) * 60)
            else:
                lo_m = int(rule.get("min_minutes", 15))
                hi_m = max(lo_m, int(rule.get("max_minutes", lo_m + 180)))
            return base_ts + timedelta(minutes=self.rng.randint(lo_m, hi_m))

        if kind == "copy_col":
            src = row.get(rule.get("col"))
            mapping = rule.get("map")
            if isinstance(mapping, dict):
                if src in mapping:
                    return mapping[src]
                if str(src) in mapping:
                    return mapping[str(src)]
                if "default" in rule:
                    return rule["default"]
            return src

        if kind == "expr":
            op = str(rule.get("op") or "add").lower()
            va = self._resolve_num(rule.get("a"), row)
            vb = self._resolve_num(rule.get("b"), row)
            if op == "mul":
                res = va * vb
            elif op == "sub":
                res = va - vb
            elif op == "div":
                res = va / vb if vb != 0 else Decimal("0")
            else:
                res = va + vb
            return res

        if kind == "sha256":
            inputs = rule.get("inputs") or [str(global_seq)]
            parts = [str(row[x]) if isinstance(x, str) and x in row else str(x) for x in inputs]
            return hashlib.sha256("|".join(parts).encode("utf-8")).hexdigest()

        if kind == "uuid":
            bits = self.rng.getrandbits(128)
            bits = (bits & ~(0xF << 76)) | (0x4 << 76)
            bits = (bits & ~(0x3 << 62)) | (0x2 << 62)
            hx = f"{bits:032x}"
            return f"{hx[:8]}-{hx[8:12]}-{hx[12:16]}-{hx[16:20]}-{hx[20:]}"

        if kind == "json_obj":
            tmpl = rule.get("template")
            return tmpl if isinstance(tmpl, (dict, list)) else {"synthetic": True, "seq": global_seq}

        if kind == "bytes_hex":
            length = max(1, int(rule.get("length", 16)))
            return bytes(self.rng.getrandbits(8) for _ in range(length))

        if kind == "array_enum":
            vals = list(rule.get("values") or ["alpha", "beta"])
            lo = max(0, int(rule.get("min_items", 1)))
            hi = max(lo, min(len(vals), int(rule.get("max_items", min(2, len(vals))))))
            k = self.rng.randint(lo, hi) if hi > 0 else 0
            return self.rng.sample(vals, k) if k > 0 else []

        if kind == "array_int":
            lo = int(rule.get("min", 1))
            hi = max(lo, int(rule.get("max", lo + 100)))
            lo_i = max(0, int(rule.get("min_items", 1)))
            hi_i = max(lo_i, int(rule.get("max_items", 3)))
            k = self.rng.randint(lo_i, hi_i)
            return [self.rng.randint(lo, hi) for _ in range(k)]

        return None

    def _resolve_num(self, operand: Any, row: dict[str, Any]) -> Decimal:
        raw = row.get(operand, operand) if isinstance(operand, str) else operand
        if isinstance(raw, Decimal):
            return raw
        try:
            return Decimal(str(raw if raw is not None else 0))
        except InvalidOperation:
            return Decimal("0")

    def _render_template(
        self,
        pattern: str,
        row: dict[str, Any],
        parent_row: dict[str, Any] | None,
        wave_idx: int,
        wave_date: date,
        parent_child_index: int,
        global_seq: int,
        prev_sibling: dict[str, Any] | None = None,
    ) -> str:
        builtins: dict[str, Any] = {
            "run_tag": self.run_tag,
            "wave_seq": wave_idx + 1,
            "wave_idx": wave_idx,
            "global_seq": global_seq,
            "parent_child_index": parent_child_index,
            "worker_id": self.worker_id,
            "date": wave_date,
            "wave_date": wave_date,
        }

        def _repl(m: re.Match[str]) -> str:
            expr = m.group(1)
            if ":" in expr:
                key, fmt = expr.split(":", 1)
            else:
                key, fmt = expr, None
            key = key.strip()

            val: Any = None
            if key.startswith("parent.") and parent_row is not None:
                val = parent_row.get(key[7:])
            elif key.startswith("prev.") and prev_sibling is not None:
                val = prev_sibling.get(key[5:])
            elif key in row:
                val = row[key]
            elif key in builtins:
                val = builtins[key]
            elif parent_row is not None and key in parent_row:
                val = parent_row[key]
            else:
                return m.group(0)

            if val is None:
                return ""
            if fmt:
                if "%" in fmt and isinstance(val, (date, datetime)):
                    return val.strftime(fmt)
                try:
                    w_m = re.fullmatch(r"0(\d+)d", fmt)
                    if w_m and isinstance(val, int) and not isinstance(val, bool):
                        val = abs(val) % (10 ** int(w_m.group(1)))
                    return format(val, fmt)
                except Exception:
                    return str(val)
            if isinstance(val, datetime):
                return val.strftime("%Y%m%d%H%M%S")
            if isinstance(val, date):
                return val.strftime("%Y%m%d")
            return str(val)

        return _PLACEHOLDER_RE.sub(_repl, pattern)


# =============================================================================
# 6. OFFLINE COMPACTED SQL WRITER & DYNAMIC GRAPH VERIFIER
# =============================================================================

def write_batches_as_sql(
    batches: list[tuple[str, list[str], list[list[Any]]]],
    schema_meta: dict[str, Any],
    fp,
    rows_per_stmt: int = 50,
) -> int:
    """Writes `(table, cols, rows)` batches as compacted multi-row GoogleSQL `INSERT OR UPDATE` statements."""
    tables_meta = schema_meta.get("tables", {})
    total_rows = 0
    for tname, cols, rows in batches:
        if not rows:
            continue
        tcols = tables_meta.get(tname, {}).get("columns", {})
        col_list = ", ".join(cols)
        for start in range(0, len(rows), rows_per_stmt):
            chunk = rows[start : start + rows_per_stmt]
            tuple_strs: list[str] = []
            for r in chunk:
                lits = [_sql_literal(v, tcols.get(c, {"sql_type": "STRING"})) for c, v in zip(cols, r)]
                tuple_strs.append("  (" + ", ".join(lits) + ")")
            fp.write(f"INSERT OR UPDATE INTO {tname} ({col_list}) VALUES\n")
            fp.write(",\n".join(tuple_strs) + ";\n")
            total_rows += len(chunk)
    return total_rows


def _run_queries_concurrently(client: Any, tasks: list[tuple[Any, str]], max_workers: int = 8) -> dict[Any, tuple[list[dict[str, Any]] | None, str | None]]:
    """Executes read-only SQL queries concurrently when multiple queries are queued."""
    results: dict[Any, tuple[list[dict[str, Any]] | None, str | None]] = {}
    if len(tasks) <= 4 or max_workers <= 1:
        for key, sql in tasks:
            try:
                results[key] = (client.query(sql), None)
            except Exception as exc:
                results[key] = (None, str(exc))
        return results

    def _exec(item: tuple[Any, str]) -> tuple[Any, list[dict[str, Any]] | None, str | None]:
        k, s = item
        try:
            return k, client.query(s), None
        except Exception as exc:
            return k, None, str(exc)

    with ThreadPoolExecutor(max_workers=min(max_workers, len(tasks))) as pool:
        for k, rows, err in pool.map(_exec, tasks):
            results[k] = (rows, err)
    return results


def verify_generated_graph(
    client: Any,
    schema_meta: dict[str, Any],
    blueprint: dict[str, Any],
    shacl_text: str | None = None,
    check_counts: bool = True,
    check_orphans: bool = True,
    check_gql: bool = True,
) -> dict[str, Any]:
    """Runs 4-layer verification: 100% table/FK/edge checks, Blueprint invariants, optional SHACL/Taxonomy checks, and GQL queries."""
    tables_meta: dict[str, dict[str, Any]] = schema_meta.get("tables") or {}
    preseeded = set(schema_meta.get("preseeded_tables") or [])
    lookup_bindings: dict[str, dict[str, Any]] = schema_meta.get("lookup_bindings") or {}
    table_list = list(schema_meta.get("table_order") or tables_meta.keys())

    # 1. Per-table COUNT(*) across ALL tables
    table_counts: dict[str, int] = {}
    if check_counts:
        count_tasks = [(tname, f"SELECT COUNT(*) AS cnt FROM `{tname}`") for tname in table_list]
        count_res = _run_queries_concurrently(client, count_tasks)
        for tname in table_list:
            rows, err = count_res.get(tname, (None, "missing"))
            table_counts[tname] = int(rows[0]["cnt"]) if (rows and not err) else -1
    empty_tables = [t for t, c in table_counts.items() if c == 0]

    # 2. 100% Edge & Foreign Key Orphan Audit (no 15-check cap)
    # Physical FKs are strict single-target checks; non-FK Property Graph edge endpoints sharing
    # (table, side, keys) across multiple target tables are checked as a polymorphic union.
    single_specs: list[tuple[str, str, list[str], str, list[str]]] = []
    fk_sigs: set[tuple[str, tuple[str, ...], str]] = set()
    edge_tables: set[str] = set()
    total_ddl_fks = 0
    orphan_checks: list[dict[str, Any]] = []
    if check_orphans:
        for tname, tmeta in tables_meta.items():
            for fk in tmeta.get("foreign_keys") or []:
                total_ddl_fks += 1
                fcols = fk.get("columns") or []
                ref_t = fk.get("ref_table") or ""
                rcols = fk.get("ref_columns") or []
                if not fcols or len(fcols) != len(rcols) or ref_t not in tables_meta:
                    continue
                sig = (tname, tuple(fcols), ref_t)
                if sig not in fk_sigs:
                    fk_sigs.add(sig)
                    single_specs.append((tname, "fk", fcols, ref_t, rcols))

        poly_groups: dict[tuple[str, str, tuple[str, ...]], list[tuple[str, list[str]]]] = {}
        seen_edge_sigs: set[tuple[str, tuple[str, ...], str]] = set(fk_sigs)
        for edge in schema_meta.get("edge_defs") or []:
            pt = edge["physical_table"]
            edge_tables.add(pt)
            for side_label, ekeys, ref_t, ref_keys in (
                ("source", edge.get("source_keys") or [], edge.get("source_ref_table") or "", edge.get("source_ref_keys") or []),
                ("dest", edge.get("dest_keys") or [], edge.get("dest_ref_table") or "", edge.get("dest_ref_keys") or []),
            ):
                if not ekeys or len(ekeys) != len(ref_keys) or ref_t not in tables_meta:
                    continue
                sig = (pt, tuple(ekeys), ref_t)
                if sig in seen_edge_sigs:
                    continue
                seen_edge_sigs.add(sig)
                gkey = (pt, side_label, tuple(ekeys))
                poly_groups.setdefault(gkey, []).append((ref_t, ref_keys))

        # Build query tasks: tuple of (pt, side_label, ref_display, sql)
        check_meta: list[tuple[str, str, str, str]] = []
        for pt, side_label, ekeys, ref_t, ref_keys in single_specs:
            join_cond = " AND ".join(f"e.`{ek}` = r.`{rk}`" for ek, rk in zip(ekeys, ref_keys))
            not_null_cond = " AND ".join(f"e.`{ek}` IS NOT NULL" for ek in ekeys)
            sql = (
                f"SELECT COUNT(*) AS orphans FROM `{pt}` e "
                f"LEFT JOIN `{ref_t}` r ON {join_cond} "
                f"WHERE {not_null_cond} AND r.`{ref_keys[0]}` IS NULL"
            )
            check_meta.append((pt, side_label, ref_t, sql))

        for (pt, side_label, ekeys_tup), targets in poly_groups.items():
            ekeys = list(ekeys_tup)
            not_null_cond = " AND ".join(f"e.`{ek}` IS NOT NULL" for ek in ekeys)
            if len(targets) == 1:
                ref_t, ref_keys = targets[0]
                join_cond = " AND ".join(f"e.`{ek}` = r.`{rk}`" for ek, rk in zip(ekeys, ref_keys))
                sql = (
                    f"SELECT COUNT(*) AS orphans FROM `{pt}` e "
                    f"LEFT JOIN `{ref_t}` r ON {join_cond} "
                    f"WHERE {not_null_cond} AND r.`{ref_keys[0]}` IS NULL"
                )
                check_meta.append((pt, side_label, ref_t, sql))
            else:
                not_exists_clauses = []
                for t_idx, (ref_t, ref_keys) in enumerate(targets):
                    alias = f"r{t_idx}"
                    eq_cond = " AND ".join(f"e.`{ek}` = {alias}.`{rk}`" for ek, rk in zip(ekeys, ref_keys))
                    not_exists_clauses.append(
                        f"NOT EXISTS (SELECT 1 FROM `{ref_t}` {alias} WHERE {eq_cond})"
                    )
                sql = (
                    f"SELECT COUNT(*) AS orphans FROM `{pt}` e "
                    f"WHERE {not_null_cond} AND " + " AND ".join(not_exists_clauses)
                )
                ref_display = " | ".join(rt for rt, _ in targets)
                check_meta.append((pt, side_label, ref_display, sql))

        orphan_tasks = [(idx, item[3]) for idx, item in enumerate(check_meta)]
        orphan_res = _run_queries_concurrently(client, orphan_tasks)
        for idx, (pt, side_label, ref_display, _sql) in enumerate(check_meta):
            rows, err = orphan_res.get(idx, (None, "missing"))
            if err is None and rows is not None:
                cnt = int(rows[0]["orphans"]) if rows else 0
                orphan_checks.append(
                    {"edge_table": pt, "side": side_label, "ref_table": ref_display, "orphans": cnt, "ok": cnt == 0}
                )
            else:
                orphan_checks.append(
                    {"edge_table": pt, "side": side_label, "ref_table": ref_display, "orphans": -1, "ok": False, "error": err or "query failed"}
                )

    # 3. Blueprint, SHACL (optional), & Taxonomy (optional) Invariant Checks
    invariant_specs: list[dict[str, Any]] = []

    # 3a. Blueprint self-checks (distinct_pair & post_aggregates)
    for tname, bpt in (blueprint.get("tables") or {}).items():
        if tname not in tables_meta or not isinstance(bpt, dict):
            continue
        for cobj in bpt.get("constraints") or []:
            if isinstance(cobj, dict) and cobj.get("kind") == "distinct_pair":
                ca, cb = cobj.get("col_a"), cobj.get("col_b")
                if ca in tables_meta[tname].get("columns", {}) and cb in tables_meta[tname].get("columns", {}):
                    invariant_specs.append(
                        {
                            "layer": "Blueprint",
                            "name": f"distinct_pair ({ca} != {cb})",
                            "table": tname,
                            "sql": f"SELECT COUNT(*) AS v FROM `{tname}` WHERE `{ca}` = `{cb}`",
                        }
                    )

    for pa in blueprint.get("post_aggregates") or []:
        if not isinstance(pa, dict):
            continue
        tt, tc = pa.get("target_table"), pa.get("target_col")
        jc = pa.get("join_col")
        st, sjc = pa.get("source_table"), pa.get("source_join_col") or pa.get("join_col")
        sc = pa.get("source_col")
        agg = str(pa.get("agg") or "sum").lower()
        where = pa.get("where") if isinstance(pa.get("where"), dict) else None
        if tt in tables_meta and st in tables_meta and tc and jc and sjc and agg in ("sum", "count", "min", "max"):
            agg_expr = "COUNT(*)" if (agg == "count" and not sc) else f"{agg.upper()}(`{sc}`)"
            where_sql = ""
            if where:
                preds = []
                for wk, wv in where.items():
                    if isinstance(wv, bool):
                        preds.append(f"`{wk}` = {'TRUE' if wv else 'FALSE'}")
                    elif isinstance(wv, (int, float)):
                        preds.append(f"`{wk}` = {wv}")
                    else:
                        preds.append(f"`{wk}` = '{str(wv).replace(chr(39), chr(39)*2)}'")
                if preds:
                    where_sql = " WHERE " + " AND ".join(preds)
            zero_fallback = "0" if agg in ("sum", "count") else "NULL"
            sql = (
                f"SELECT COUNT(*) AS v FROM `{tt}` t "
                f"LEFT JOIN (SELECT `{sjc}` AS k, {agg_expr} AS agg_v FROM `{st}`{where_sql} GROUP BY `{sjc}`) s "
                f"ON t.`{jc}` = s.k "
                f"WHERE COALESCE(t.`{tc}`, {zero_fallback}) != COALESCE(s.agg_v, {zero_fallback})"
            )
            invariant_specs.append(
                {
                    "layer": "Blueprint",
                    "name": f"post_aggregate {agg.upper()}({st}.{sc or '*'}) -> {tt}.{tc}",
                    "table": tt,
                    "sql": sql,
                }
            )

    # 3b. Optional SHACL checks (when shacl_text is supplied)
    shacl_enabled = bool(shacl_text and shacl_text.strip())
    if shacl_enabled:
        try:
            import rdflib
            from rdflib.namespace import RDF, SH

            g = rdflib.Graph()
            g.parse(data=shacl_text, format="turtle")

            def _lname(node: Any) -> str:
                s = str(node)
                return s.rsplit("#", 1)[-1] if "#" in s else s.rstrip("/").rsplit("/", 1)[-1]

            norm_tables = {_norm_code(t): t for t in tables_meta}
            for shape in g.subjects(RDF.type, SH.NodeShape):
                for tgt in g.objects(shape, SH.targetClass):
                    cls_norm = _norm_code(_lname(tgt))
                    matched_t = norm_tables.get(cls_norm) or norm_tables.get(cls_norm + "s")
                    if not matched_t:
                        continue
                    norm_cols = {_norm_code(c): c for c in tables_meta[matched_t].get("columns", {})}
                    for ps in g.objects(shape, SH.property):
                        path = g.value(ps, SH.path)
                        if not path:
                            continue
                        c1 = norm_cols.get(_norm_code(_lname(path)))
                        if not c1:
                            continue
                        for pred, op in ((SH.lessThan, "<"), (SH.lessThanOrEquals, "<="), (SH.equals, "=")):
                            for tgt_p in g.objects(ps, pred):
                                c2 = norm_cols.get(_norm_code(_lname(tgt_p)))
                                if c2 and c1 != c2:
                                    invariant_specs.append(
                                        {
                                            "layer": "SHACL",
                                            "name": f"{matched_t}: {c1} {op} {c2}",
                                            "table": matched_t,
                                            "sql": (
                                                f"SELECT COUNT(*) AS v FROM `{matched_t}` "
                                                f"WHERE `{c1}` IS NOT NULL AND `{c2}` IS NOT NULL AND NOT (`{c1}` {op} `{c2}`)"
                                            ),
                                        }
                                    )
        except Exception:
            pass

    # 3c. Optional Taxonomy / Lookup checks (when preseeded/SKOS tables exist)
    taxonomy_enabled = bool(preseeded or "Concepts" in tables_meta or "ConceptBroaderEdges" in tables_meta)
    if "ConceptBroaderEdges" in tables_meta:
        cols = tables_meta["ConceptBroaderEdges"].get("columns", {})
        if "ChildConceptCode" in cols and "ParentConceptCode" in cols:
            invariant_specs.append(
                {
                    "layer": "Taxonomy",
                    "name": "ConceptBroaderEdges no self-loops",
                    "table": "ConceptBroaderEdges",
                    "sql": "SELECT COUNT(*) AS v FROM `ConceptBroaderEdges` WHERE `ChildConceptCode` = `ParentConceptCode`",
                }
            )
    if "Concepts" in tables_meta and "IsAssignable" in tables_meta["Concepts"].get("columns", {}):
        for target_ref, bind in lookup_bindings.items():
            if "." not in target_ref or bind.get("table") != "Concepts":
                continue
            lt, lc = target_ref.split(".", 1)
            if lt in tables_meta and lc in tables_meta[lt].get("columns", {}) and bind.get("filters", {}).get("IsAssignable") is True:
                scheme = str(bind["filters"].get("SchemeCode") or "").replace("'", "''")
                scheme_pred = f" AND c.`SchemeCode` = '{scheme}'" if scheme else ""
                invariant_specs.append(
                    {
                        "layer": "Taxonomy",
                        "name": f"Leaf-only IsAssignable ({lt}.{lc})",
                        "table": lt,
                        "sql": (
                            f"SELECT COUNT(*) AS v FROM `{lt}` t "
                            f"JOIN `Concepts` c ON t.`{lc}` = c.`ConceptCode` "
                            f"WHERE t.`{lc}` IS NOT NULL{scheme_pred} AND c.`IsAssignable` = FALSE"
                        ),
                    }
                )

    inv_tasks = [(idx, spec["sql"]) for idx, spec in enumerate(invariant_specs)]
    inv_res = _run_queries_concurrently(client, inv_tasks)
    invariant_checks: list[dict[str, Any]] = []
    for idx, spec in enumerate(invariant_specs):
        rows, err = inv_res.get(idx, (None, "missing"))
        if err is None and rows is not None:
            v = int(rows[0]["v"]) if rows else 0
            invariant_checks.append({**spec, "violations": v, "ok": v == 0})
        else:
            invariant_checks.append({**spec, "violations": -1, "ok": False, "error": err or "query failed"})

    # 4. Live GQL Queries
    def _auto_alias_gql_return(query_str: str) -> str:
        m = re.search(
            r"\bRETURN\s+(.*?)(?=\s+\b(?:ORDER\s+BY|GROUP\s+BY|LIMIT|OFFSET)\b|\s*;?\s*$)",
            query_str,
            re.IGNORECASE | re.DOTALL,
        )
        if not m:
            return query_str
        ret_body = m.group(1).strip()
        items = [it.strip() for it in ret_body.split(",") if it.strip()]
        bare_names: list[str | None] = []
        for it in items:
            if re.search(r"\bAS\s+\w+\s*$", it, re.IGNORECASE):
                bare_names.append(None)
            else:
                m_dot = re.match(r"^([A-Za-z_]\w*)\.([A-Za-z_]\w*)$", it)
                bare_names.append(m_dot.group(2) if m_dot else None)
        counts: dict[str, int] = {}
        for bn in bare_names:
            if bn:
                counts[bn] = counts.get(bn, 0) + 1
        if not any(c > 1 for c in counts.values()):
            return query_str
        new_items = []
        for it, bn in zip(items, bare_names):
            if bn and counts.get(bn, 0) > 1:
                m_dot = re.match(r"^([A-Za-z_]\w*)\.([A-Za-z_]\w*)$", it)
                if m_dot:
                    new_items.append(f"{it} AS {m_dot.group(1)}_{m_dot.group(2)}")
                    continue
            new_items.append(it)
        return query_str[: m.start(1)] + ", ".join(new_items) + query_str[m.end(1) :]

    gql_results: list[dict[str, Any]] = []
    if check_gql:
        for q in blueprint.get("verify_queries") or []:
            name = str(q.get("name") or "GQL Query")
            gql = _auto_alias_gql_return(str(q.get("gql") or "").strip())
            if not gql:
                continue
            try:
                rows = client.query(gql)
                gql_results.append({"name": name, "gql": gql, "ok": True, "row_count": len(rows), "sample": rows[:3]})
            except Exception as exc:
                gql_results.append({"name": name, "gql": gql, "ok": False, "row_count": 0, "error": str(exc)})

    total_orphans = sum(c["orphans"] for c in orphan_checks if c["orphans"] > 0)
    total_rows = sum(v for v in table_counts.values() if v > 0)
    populated_tables = sum(1 for v in table_counts.values() if v > 0)

    def _layer_summary(layer_name: str, enabled: bool) -> dict[str, Any]:
        items = [c for c in invariant_checks if c["layer"] == layer_name]
        if not enabled and not items:
            return {"name": layer_name, "enabled": False, "passed": 0, "total": 0, "status": "SKIPPED"}
        passed = sum(1 for c in items if c["ok"])
        return {
            "name": layer_name,
            "enabled": True,
            "passed": passed,
            "total": len(items),
            "status": "PASS" if all(c["ok"] for c in items) else "FAIL",
        }

    layers = [
        {
            "name": "Schema & Graph Integrity",
            "enabled": True,
            "passed": sum(1 for c in orphan_checks if c["ok"]),
            "total": len(orphan_checks),
            "status": "PASS" if (all(c["ok"] for c in orphan_checks) and (not check_counts or populated_tables > 0)) else "FAIL",
        },
        _layer_summary("Blueprint", any(c["layer"] == "Blueprint" for c in invariant_checks)),
        _layer_summary("SHACL", shacl_enabled),
        _layer_summary("Taxonomy", taxonomy_enabled),
    ]

    all_ok = (
        all(c["ok"] for c in orphan_checks)
        and all(c["ok"] for c in invariant_checks)
        and all(g["ok"] for g in gql_results)
        and (not check_counts or total_rows > 0)
    )
    return {
        "ok": all_ok,
        "table_counts": table_counts,
        "empty_tables": empty_tables,
        "total_rows": total_rows,
        "populated_tables": populated_tables,
        "total_tables": len(table_list),
        "graph_coverage": {
            "total_tables": len(table_list),
            "populated_tables": populated_tables,
            "empty_tables": len(empty_tables),
            "total_ddl_fks": total_ddl_fks,
            "mapped_edge_defs": len(schema_meta.get("edge_defs") or []),
            "edge_tables_count": len(edge_tables),
        },
        "orphan_checks": orphan_checks,
        "total_orphans": total_orphans,
        "invariant_checks": invariant_checks,
        "layers": layers,
        "gql_results": gql_results,
    }


def render_verification_html_report(
    report: dict[str, Any],
    ddl_path: str = "",
    database: str = "",
    title: str = "Spanner Graph Data Verification Report",
) -> str:
    """Renders a standalone styled HTML verification report from `verify_generated_graph()` output."""
    overall_ok = bool(report.get("ok"))
    status_badge = (
        '<span class="badge pass">PASS</span>' if overall_ok else '<span class="badge fail">ISSUES FOUND</span>'
    )
    table_counts: dict[str, int] = report.get("table_counts") or {}
    orphan_checks: list[dict[str, Any]] = report.get("orphan_checks") or []
    invariant_checks: list[dict[str, Any]] = report.get("invariant_checks") or []
    gql_results: list[dict[str, Any]] = report.get("gql_results") or []
    layers: list[dict[str, Any]] = report.get("layers") or []
    gc = report.get("graph_coverage") or {}

    inv_pass = sum(1 for c in invariant_checks if c.get("ok"))
    gql_pass = sum(1 for g in gql_results if g.get("ok"))

    layer_rows = "".join(
        f"<tr><td>{html.escape(str(ly['name']))}</td>"
        f"<td>{'Enabled' if ly['enabled'] else 'Not Provided'}</td>"
        f"<td>{ly['passed']} / {ly['total']}</td>"
        f"<td><span class='badge {str(ly['status']).lower()}'>{html.escape(str(ly['status']))}</span></td></tr>"
        for ly in layers
    )

    inv_rows = "".join(
        f"<tr><td>{html.escape(str(c.get('layer', '')))}</td>"
        f"<td><code>{html.escape(str(c.get('table', '')))}</code></td>"
        f"<td>{html.escape(str(c.get('name', '')))}</td>"
        f"<td class='num'>{c.get('violations', 0)}</td>"
        f"<td><span class='badge {'pass' if c.get('ok') else 'fail'}'>{'PASS' if c.get('ok') else 'FAIL'}</span></td></tr>"
        for c in invariant_checks
    ) or "<tr><td colspan='5' class='muted'>No Blueprint / SHACL / Taxonomy invariant rules applicable.</td></tr>"

    orphan_rows = "".join(
        f"<tr><td><code>{html.escape(str(c.get('edge_table', '')))}</code></td>"
        f"<td>{html.escape(str(c.get('side', '')))}</td>"
        f"<td><code>{html.escape(str(c.get('ref_table', '')))}</code></td>"
        f"<td class='num'>{c.get('orphans', 0)}</td>"
        f"<td><span class='badge {'pass' if c.get('ok') else 'fail'}'>{'PASS' if c.get('ok') else 'FAIL'}</span></td></tr>"
        for c in orphan_checks
    ) or "<tr><td colspan='5' class='muted'>No foreign key or graph edge checks found.</td></tr>"

    tbl_rows = "".join(
        f"<tr><td><code>{html.escape(t)}</code></td>"
        f"<td class='num'>{cnt:,}</td>"
        f"<td><span class='badge {'pass' if cnt > 0 else 'warn'}'>{'POPULATED' if cnt > 0 else 'EMPTY'}</span></td></tr>"
        for t, cnt in sorted(table_counts.items(), key=lambda x: (-x[1], x[0]))
    )

    gql_cards = "".join(
        f"<div class='card'><h4>{html.escape(str(g.get('name', 'GQL')))} "
        f"<span class='badge {'pass' if g.get('ok') else 'fail'}'>{'PASS' if g.get('ok') else 'FAIL'}</span> "
        f"<span class='muted'>({g.get('row_count', 0)} rows)</span></h4>"
        f"<pre>{html.escape(str(g.get('gql', '')))}</pre>"
        f"<pre class='sample'>{html.escape(json.dumps(g.get('sample') or g.get('error') or [], indent=2))}</pre></div>"
        for g in gql_results
    ) or "<p class='muted'>No GQL verification queries configured.</p>"

    return f"""<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>{html.escape(title)}</title>
<style>
  body {{ font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif; margin: 24px auto; max-width: 1180px; color: #1f2937; background: #f8fafc; padding: 0 16px; }}
  h1, h2 {{ color: #0f172a; }}
  .meta {{ color: #475569; font-size: 14px; margin-bottom: 18px; }}
  .kpis {{ display: grid; grid-template-columns: repeat(auto-fit, minmax(160px, 1fr)); gap: 12px; margin-bottom: 24px; }}
  .kpi {{ background: #fff; border: 1px solid #e2e8f0; border-radius: 10px; padding: 14px; }}
  .kpi .label {{ font-size: 12px; color: #64748b; text-transform: uppercase; }}
  .kpi .val {{ font-size: 24px; font-weight: 700; margin-top: 4px; color: #0f172a; }}
  table {{ width: 100%; border-collapse: collapse; background: #fff; border: 1px solid #e2e8f0; border-radius: 8px; overflow: hidden; margin-bottom: 24px; font-size: 13px; }}
  th, td {{ padding: 8px 12px; border-bottom: 1px solid #f1f5f9; text-align: left; }}
  th {{ background: #f1f5f9; font-weight: 600; color: #334155; }}
  td.num {{ text-align: right; font-variant-numeric: tabular-nums; }}
  .badge {{ display: inline-block; padding: 2px 8px; border-radius: 999px; font-size: 11px; font-weight: 700; }}
  .badge.pass {{ background: #dcfce7; color: #166534; }}
  .badge.fail {{ background: #fee2e2; color: #991b1b; }}
  .badge.skipped, .badge.warn {{ background: #fef3c7; color: #92400e; }}
  .card {{ background: #fff; border: 1px solid #e2e8f0; border-radius: 8px; padding: 14px; margin-bottom: 14px; }}
  pre {{ background: #0f172a; color: #e2e8f0; padding: 10px; border-radius: 6px; overflow-x: auto; font-size: 12px; }}
  pre.sample {{ background: #f8fafc; color: #334155; border: 1px solid #e2e8f0; }}
  .muted {{ color: #64748b; font-size: 13px; }}
</style>
</head>
<body>
  <h1>{html.escape(title)} {status_badge}</h1>
  <div class="meta">
    <strong>DDL:</strong> <code>{html.escape(ddl_path or 'N/A')}</code> &nbsp;|&nbsp;
    <strong>Database:</strong> <code>{html.escape(database or 'N/A')}</code> &nbsp;|&nbsp;
    <strong>Generated:</strong> {datetime.now(timezone.utc).strftime('%Y-%m-%d %H:%M:%SZ')}
  </div>

  <div class="kpis">
    <div class="kpi"><div class="label">Total Rows</div><div class="val">{report.get('total_rows', 0):,}</div></div>
    <div class="kpi"><div class="label">Populated Tables</div><div class="val">{gc.get('populated_tables', 0)} / {gc.get('total_tables', 0)}</div></div>
    <div class="kpi"><div class="label">Edge / FK Checks</div><div class="val">{len(orphan_checks)}</div></div>
    <div class="kpi"><div class="label">Orphan Edges</div><div class="val">{report.get('total_orphans', 0)}</div></div>
    <div class="kpi"><div class="label">Invariants Passed</div><div class="val">{inv_pass} / {len(invariant_checks)}</div></div>
    <div class="kpi"><div class="label">GQL Queries</div><div class="val">{gql_pass} / {len(gql_results)}</div></div>
  </div>

  <h2>1. 4-Layer Verification Summary</h2>
  <table><thead><tr><th>Layer</th><th>Mode</th><th>Checks Passed</th><th>Status</th></tr></thead><tbody>{layer_rows}</tbody></table>

  <h2>2. Blueprint, SHACL &amp; Taxonomy Invariants</h2>
  <table><thead><tr><th>Layer</th><th>Table</th><th>Invariant Rule</th><th>Violations</th><th>Status</th></tr></thead><tbody>{inv_rows}</tbody></table>

  <h2>3. Full Edge &amp; Foreign Key Orphan Audit ({len(orphan_checks)} endpoints)</h2>
  <table><thead><tr><th>Table</th><th>Side</th><th>Referenced Table</th><th>Orphans</th><th>Status</th></tr></thead><tbody>{orphan_rows}</tbody></table>

  <h2>4. Live GQL Verification</h2>
  {gql_cards}

  <h2>5. Table Row Distribution ({len(table_counts)} tables)</h2>
  <table><thead><tr><th>Table</th><th>Rows</th><th>Status</th></tr></thead><tbody>{tbl_rows}</tbody></table>
</body>
</html>
"""

