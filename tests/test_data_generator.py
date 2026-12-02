"""Unit tests for scalable zero-orphan Cloud Spanner Graph data generator (Phase 1)."""

from __future__ import annotations

import json
import py_compile
import random
import re
import subprocess
import sys
import tempfile
import unittest
from datetime import date, datetime, timezone
from decimal import Decimal
from pathlib import Path

from click.testing import CliRunner

from rdf_spanner_translator._datagen_runtime import (
    ConnectedSubgraphGenerator,
    WaveBuffer,
    _compact_sql_inserts,
    _parse_rows_from_seed_sql,
    sample_from_regex,
)
from rdf_spanner_translator.cli import main
from rdf_spanner_translator.data_blueprint import (
    build_heuristic_blueprint,
    detect_preseeded_tables,
    extract_lookup_bindings,
    ground_and_validate_blueprint,
)
from rdf_spanner_translator.data_generator import (
    _identify_failing_table,
    auto_discover_seed_sql,
    parsed_ddl_to_schema_meta,
    run_data_generator,
)
from rdf_spanner_translator.triple_loader import parse_spanner_ddl
from rdf_spanner_translator.validator import encode_spanner_rest_value

REPO_ROOT = Path(__file__).resolve().parent.parent
FINTECH_DDL = REPO_ROOT / "industry_ontologies/fintech/fintech_schema.sql"
TELCO_DDL = REPO_ROOT / "industry_ontologies/telco_3gpp_nrm/telco_3gpp_nrm_schema.sql"
AVIATION_DDL = REPO_ROOT / "industry_ontologies/aviation_enterprise/aviation_enterprise_schema.sql"
AVIATION_SEED = REPO_ROOT / "industry_ontologies/aviation_enterprise/aviation_enterprise_taxonomy_seed.sql"


class TestDataGeneratorPhase1(unittest.TestCase):
    # =========================================================================
    # 1. REVERSE-REGEX SAMPLER
    # =========================================================================

    def test_sample_from_regex_matches_re(self) -> None:
        patterns = [
            r"^[A-Z]{3}$",
            r"^[A-Z0-9]{6}$",
            r"^[A-Z]{2}\d{1,4}[A-Z]?$",
            r"^[0-9]{3}-[0-9]{10}$",
            r"^(?:USD|EUR|GBP)-[0-9]{4}$",
            r"^[A-Z]{2}-[A-Z0-9]{3,5}$",
            r"^\w{4,8}$",
            r"^[^0-9]{3}\d{2}$",
        ]
        rng = random.Random(42)
        for pattern in patterns:
            with self.subTest(pattern=pattern):
                for _ in range(25):
                    val = sample_from_regex(pattern, rng)
                    self.assertIsNotNone(re.fullmatch(pattern, val), f"{val!r} did not match {pattern!r}")

    # =========================================================================
    # 2. GENERIC 3-LAYER PRESEEDED DISCOVERY & DDL PARSER ENHANCEMENTS
    # =========================================================================

    def test_generic_preseeded_detection_with_custom_codebook_names(self) -> None:
        """Proves structural pre-seeded discovery works on arbitrary table/column names (zero SKOS hardcoding)."""
        custom_ddl = """
        CREATE TABLE VocabDomains (
          DomainKey STRING(32) NOT NULL,
          Label STRING(MAX) NOT NULL
        ) PRIMARY KEY (DomainKey);

        CREATE TABLE VocabEntries (
          DomainKey STRING(32) NOT NULL,
          EntryCode STRING(32) NOT NULL,
          IsActive BOOL NOT NULL,
          CONSTRAINT FK_Entries_Domain FOREIGN KEY (DomainKey) REFERENCES VocabDomains (DomainKey)
        ) PRIMARY KEY (DomainKey, EntryCode);

        CREATE TABLE VocabParentLinks (
          DomainKey STRING(32) NOT NULL,
          ChildCode STRING(32) NOT NULL,
          ParentCode STRING(32) NOT NULL,
          CONSTRAINT FK_VPL_Child FOREIGN KEY (DomainKey, ChildCode) REFERENCES VocabEntries (DomainKey, EntryCode),
          CONSTRAINT FK_VPL_Parent FOREIGN KEY (DomainKey, ParentCode) REFERENCES VocabEntries (DomainKey, EntryCode)
        ) PRIMARY KEY (DomainKey, ChildCode, ParentCode);

        CREATE TABLE Shipments (
          ShipmentId STRING(36) NOT NULL,
          RegionCode STRING(32) NOT NULL,
          RegionDomain STRING(32) AS (IF(RegionCode IS NOT NULL, 'REGION', NULL)) STORED,
          RegionActive BOOL AS (IF(RegionCode IS NOT NULL, TRUE, NULL)) STORED,
          CONSTRAINT FK_Ship_Region FOREIGN KEY (RegionDomain, RegionCode, RegionActive)
            REFERENCES VocabEntries (DomainKey, EntryCode, IsActive)
        ) PRIMARY KEY (ShipmentId);
        """
        parsed = parse_spanner_ddl(custom_ddl)
        preseeded = detect_preseeded_tables(parsed)
        self.assertEqual(preseeded, {"VocabDomains", "VocabEntries", "VocabParentLinks"})

        bindings = extract_lookup_bindings(parsed, preseeded)
        self.assertEqual(
            bindings[("Shipments", "RegionCode")],
            {"table": "VocabEntries", "col": "EntryCode", "filters": {"DomainKey": "REGION", "IsActive": True}},
        )

        # Verify lookup_ref filtering honors both string partition and boolean active flag
        meta = parsed_ddl_to_schema_meta(parsed, preseeded_tables=preseeded)
        bp = build_heuristic_blueprint(parsed, preseeded_tables=preseeded)
        self.assertEqual(bp["tables"]["VocabEntries"], {"tier": "preseeded"})
        self.assertEqual(bp["tables"]["Shipments"]["columns"]["RegionCode"]["kind"], "lookup_ref")

        seed_sql = """
        INSERT OR UPDATE INTO VocabEntries (DomainKey, EntryCode, IsActive) VALUES
          ('REGION', 'EMEA', TRUE),
          ('REGION', 'DEPRECATED_REGION', FALSE),
          ('OTHER', 'X1', TRUE);
        """
        parsed_rows = _parse_rows_from_seed_sql(seed_sql, target_tables=preseeded)
        gen = ConnectedSubgraphGenerator(meta, bp, preseeded_rows=parsed_rows, seed=7, run_tag="T")
        buf = WaveBuffer()
        gen.generate_wave(buf, 0)
        batches = {t: (cols, rows) for t, cols, rows in buf.to_ordered_batches(meta["table_order"])}
        s_cols, s_rows = batches["Shipments"]
        self.assertEqual(len(s_rows), 3)
        for r in s_rows:
            rd = dict(zip(s_cols, r))
            self.assertEqual(rd["RegionCode"], "EMEA")

        # Verify grounding preserves explicit const and lookup_ref(exclude=...) inside profiles
        prof_bp = {
            "version": "1.0",
            "tables": {
                "Shipments": {
                    "tier": "transactional",
                    "rows_per_wave": 2,
                    "columns": {"ShipmentId": {"kind": "uuid"}},
                    "profiles": [
                        {"name": "emea", "weight": 0.5, "overrides": {"RegionCode": {"kind": "const", "value": "EMEA"}}},
                        {
                            "name": "other",
                            "weight": 0.5,
                            "overrides": {"RegionCode": {"kind": "lookup_ref", "table": "VocabEntries", "col": "EntryCode", "exclude": ["EMEA"]}},
                        },
                    ],
                }
            },
        }
        grounded_prof = ground_and_validate_blueprint(prof_bp, parsed, preseeded_tables=preseeded)
        profs = grounded_prof["tables"]["Shipments"]["profiles"]
        self.assertEqual(profs[0]["overrides"]["RegionCode"], {"kind": "const", "value": "EMEA"})
        self.assertEqual(profs[1]["overrides"]["RegionCode"]["exclude"], ["EMEA"])
        self.assertEqual(profs[1]["overrides"]["RegionCode"]["filters"], {"DomainKey": "REGION", "IsActive": True})

    def test_preseeded_detection_across_real_schemas(self) -> None:
        # Fintech & Telco have zero preseeded tables
        self.assertEqual(detect_preseeded_tables(parse_spanner_ddl(FINTECH_DDL.read_text(encoding="utf-8"))), set())
        self.assertEqual(detect_preseeded_tables(parse_spanner_ddl(TELCO_DDL.read_text(encoding="utf-8"))), set())

        # Aviation has a structurally detected 4-table preseeded taxonomy cluster (no hardcoded names!)
        parsed_av = parse_spanner_ddl(AVIATION_DDL.read_text(encoding="utf-8"))
        detected = detect_preseeded_tables(parsed_av)
        self.assertEqual(detected, {"ConceptSchemes", "Concepts", "ConceptBroaderEdges", "ConceptRelatedEdges"})

        bindings = extract_lookup_bindings(parsed_av, detected)
        self.assertGreaterEqual(len(bindings), 10)
        schemes = {b["filters"].get("SchemeCode") for b in bindings.values()}
        self.assertGreaterEqual(len(schemes), 8)
        self.assertTrue(any(b["filters"].get("IsAssignable") is True for b in bindings.values()))

        # Explicit --preseeded-tables layer works on any schema
        parsed_fin = parse_spanner_ddl(FINTECH_DDL.read_text(encoding="utf-8"))
        self.assertEqual(detect_preseeded_tables(parsed_fin, explicit_tables=["Organizations"]), {"Organizations"})

    def test_ordering_pairs_extracted(self) -> None:
        parsed_av = parse_spanner_ddl(AVIATION_DDL.read_text(encoding="utf-8"))
        all_orderings = [pair for t in parsed_av.tables.values() for pair in t.ordering_pairs]
        self.assertIn(("EffectiveFrom", "EffectiveTo"), all_orderings)

        sym_ddl = """
        CREATE TABLE Nodes (Id STRING(16) NOT NULL) PRIMARY KEY (Id);
        CREATE TABLE SymEdge (
          Id1 STRING(16) NOT NULL,
          Id2 STRING(16) NOT NULL,
          CONSTRAINT CK_Sym CHECK (Id1 < Id2),
          FOREIGN KEY (Id1) REFERENCES Nodes (Id),
          FOREIGN KEY (Id2) REFERENCES Nodes (Id)
        ) PRIMARY KEY (Id1, Id2);
        """
        parsed_sym = parse_spanner_ddl(sym_ddl)
        self.assertEqual(parsed_sym.tables["SymEdge"].ordering_pairs, [("Id1", "Id2")])

    def test_parse_rows_from_aviation_seed(self) -> None:
        rows = _parse_rows_from_seed_sql(AVIATION_SEED.read_text(encoding="utf-8"))
        self.assertIn("Concepts", rows)
        self.assertGreaterEqual(len(rows["Concepts"]), 50)
        schemes = {r["SchemeCode"] for r in rows["Concepts"]}
        self.assertGreaterEqual(len(schemes), 10)

    def test_compact_sql_inserts(self) -> None:
        stmts = [
            f"INSERT OR UPDATE INTO LookupTable (DomainCode, ItemCode) VALUES ('D1', 'C{i}')"
            for i in range(12)
        ]
        compacted = _compact_sql_inserts(stmts, rows_per_stmt=5)
        self.assertEqual(len(compacted), 3)
        self.assertEqual(compacted[0].count("('D1',"), 5)
        self.assertEqual(compacted[1].count("('D1',"), 5)
        self.assertEqual(compacted[2].count("('D1',"), 2)

    # =========================================================================
    # 3. BLUEPRINT GROUNDING & DETERMINISTIC HEURISTIC
    # =========================================================================

    def test_ground_and_validate_strips_stored_and_unknown_and_locks_preseeded(self) -> None:
        ddl_text = AVIATION_DDL.read_text(encoding="utf-8")
        parsed = parse_spanner_ddl(ddl_text)
        preseeded = detect_preseeded_tables(parsed)
        stored_tbl = next(
            t for t in parsed.tables.values()
            if t.name not in preseeded and any(c.is_generated for c in t.columns.values())
        )
        stored_col = next(c.name for c in stored_tbl.columns.values() if c.is_generated)

        dirty_bp = {
            "version": "1.0",
            "graph_name": "WrongGraphName",
            "tables": {
                "PhantomTable": {"tier": "transactional", "columns": {"X": {"kind": "const", "value": 1}}},
                "Concepts": {"tier": "transactional", "columns": {"ConceptCode": {"kind": "const", "value": "BAD"}}},
                stored_tbl.name: {
                    "tier": "transactional",
                    "rows_per_wave": 2,
                    "columns": {
                        stored_col: {"kind": "const", "value": "SHOULD_BE_STRIPPED"},
                        "NonExistentCol": {"kind": "const", "value": "DROP_ME"},
                    },
                },
            },
        }
        grounded = ground_and_validate_blueprint(dirty_bp, parsed, preseeded_tables=preseeded)
        self.assertNotIn("PhantomTable", grounded["tables"])
        self.assertEqual(grounded["graph_name"], parsed.graph_name)
        self.assertEqual(grounded["tables"]["Concepts"], {"tier": "preseeded"})
        self.assertNotIn(stored_col, grounded["tables"][stored_tbl.name]["columns"])
        self.assertNotIn("NonExistentCol", grounded["tables"][stored_tbl.name]["columns"])
        self.assertEqual(set(grounded["tables"].keys()), set(parsed.tables.keys()))
        for cname, cdef in stored_tbl.columns.items():
            if not cdef.is_generated and (cdef.not_null or cname in stored_tbl.primary_keys):
                self.assertIn(cname, grounded["tables"][stored_tbl.name]["columns"])

    # =========================================================================
    # 4. ENGINE: PROFILES, TEMPLATES, DISTINCT_PAIR, EXPRESSIONS, WORKER DISJOINTNESS
    # =========================================================================

    def test_engine_profiles_templates_distinct_pair_and_expressions(self) -> None:
        ddl = """
        CREATE TABLE Account (
          AccountId STRING(32) NOT NULL,
          AccountCode STRING(16) NOT NULL,
          Status STRING(16) NOT NULL,
          ClosedAt TIMESTAMP,
          UnitPrice NUMERIC NOT NULL,
          Qty INT64 NOT NULL,
          TotalAmount NUMERIC NOT NULL,
          RowHash STRING(64) NOT NULL,
          Tags ARRAY<STRING(16)>,
          Meta JSON,
          RawToken BYTES(16),
          CheckInDate DATE NOT NULL,
          CheckOutDate DATE NOT NULL,
          CONSTRAINT CK_Status CHECK ((Status = 'CLOSED' AND ClosedAt IS NOT NULL) OR (Status = 'OPEN' AND ClosedAt IS NULL)),
          CONSTRAINT CK_Dates CHECK (CheckInDate <= CheckOutDate)
        ) PRIMARY KEY (AccountId);

        CREATE TABLE AccountLink (
          AccId1 STRING(32) NOT NULL,
          AccId2 STRING(32) NOT NULL,
          CONSTRAINT CK_Sym CHECK (AccId1 < AccId2),
          FOREIGN KEY (AccId1) REFERENCES Account (AccountId),
          FOREIGN KEY (AccId2) REFERENCES Account (AccountId)
        ) PRIMARY KEY (AccId1, AccId2);
        """
        parsed = parse_spanner_ddl(ddl)
        meta = parsed_ddl_to_schema_meta(parsed)
        bp = {
            "version": "1.0",
            "graph_name": "TestGraph",
            "wave_anchor": {"date_window_start": "2026-05-01", "date_window_days": 30},
            "tables": {
                "Account": {
                    "tier": "transactional",
                    "rows_per_wave": 4,
                    "columns": {
                        "AccountCode": {"kind": "regex", "pattern": "^ACC-[0-9]{4}$", "unique": True},
                        "AccountId": {"kind": "template", "pattern": "{AccountCode}-{CheckInDate:%Y%m%d}-{global_seq:04d}"},
                        "UnitPrice": {"kind": "decimal_range", "min": 10.0, "max": 20.0, "scale": 2},
                        "Qty": {"kind": "int_range", "min": 2, "max": 5},
                        "TotalAmount": {"kind": "expr", "op": "mul", "a": "UnitPrice", "b": "Qty"},
                        "RowHash": {"kind": "sha256", "inputs": ["AccountId", "AccountCode"]},
                        "Tags": {"kind": "array_enum", "values": ["vip", "std", "new"], "min_items": 1, "max_items": 2},
                        "Meta": {"kind": "json_obj", "template": {"env": "test"}},
                        "RawToken": {"kind": "bytes_hex", "length": 16},
                        "CheckInDate": {"kind": "wave_date"},
                        "CheckOutDate": {"kind": "date_offset", "base_col": "CheckInDate", "min_days": 1, "max_days": 5},
                    },
                    "profiles": [
                        {
                            "name": "open",
                            "weight": 0.5,
                            "overrides": {
                                "Status": {"kind": "const", "value": "OPEN"},
                                "ClosedAt": {"kind": "null"},
                            },
                        },
                        {
                            "name": "closed",
                            "weight": 0.5,
                            "overrides": {
                                "Status": {"kind": "const", "value": "CLOSED"},
                                "ClosedAt": {"kind": "timestamp_from_date", "date_col": "CheckOutDate", "hour_min": 8, "hour_max": 18},
                            },
                        },
                    ],
                },
                "AccountLink": {
                    "tier": "join",
                    "rows_per_wave": 3,
                    "constraints": [
                        {
                            "kind": "distinct_pair",
                            "col_a": "AccId1",
                            "col_b": "AccId2",
                            "source_table": "Account",
                            "source_col": "AccountId",
                            "ordered": True,
                        }
                    ],
                    "columns": {},
                },
            },
        }

        gen = ConnectedSubgraphGenerator(meta, bp, seed=123, run_tag="T1")
        buf = WaveBuffer()
        added = gen.generate_wave(buf, 0)
        self.assertGreaterEqual(added, 5)
        batches = {t: (cols, rows) for t, cols, rows in buf.to_ordered_batches(meta["table_order"])}

        acc_cols, acc_rows = batches["Account"]
        self.assertEqual(len(acc_rows), 4)
        for r in acc_rows:
            rd = dict(zip(acc_cols, r))
            self.assertTrue(rd["AccountId"].startswith(rd["AccountCode"] + "-20260501-"))
            self.assertLess(rd["CheckInDate"], rd["CheckOutDate"])
            self.assertEqual(rd["TotalAmount"], rd["UnitPrice"] * Decimal(rd["Qty"]))
            self.assertEqual(len(rd["RowHash"]), 64)
            self.assertIsInstance(rd["RawToken"], bytes)
            self.assertEqual(len(rd["RawToken"]), 16)
            self.assertIsInstance(rd["Tags"], list)
            self.assertTrue(1 <= len(rd["Tags"]) <= 2)
            if rd["Status"] == "OPEN":
                self.assertIsNone(rd["ClosedAt"])
            else:
                self.assertEqual(rd["Status"], "CLOSED")
                self.assertIsInstance(rd["ClosedAt"], datetime)

        link_cols, link_rows = batches["AccountLink"]
        self.assertGreaterEqual(len(link_rows), 1)
        seen_pairs = set()
        for r in link_rows:
            rd = dict(zip(link_cols, r))
            self.assertLess(rd["AccId1"], rd["AccId2"])
            self.assertNotIn((rd["AccId1"], rd["AccId2"]), seen_pairs)
            seen_pairs.add((rd["AccId1"], rd["AccId2"]))

        # Disjoint PKs across workers
        gen0 = ConnectedSubgraphGenerator(meta, bp, worker_id=0, num_workers=2, seed=99, run_tag="R1W0")
        gen1 = ConnectedSubgraphGenerator(meta, bp, worker_id=1, num_workers=2, seed=99, run_tag="R1W1")
        b0, b1 = WaveBuffer(), WaveBuffer()
        gen0.generate_wave(b0, 0)
        gen1.generate_wave(b1, 1)
        pks0 = {r[0] for r in {t: rows for t, _, rows in b0.to_ordered_batches(meta["table_order"])}["Account"]}
        pks1 = {r[0] for r in {t: rows for t, _, rows in b1.to_ordered_batches(meta["table_order"])}["Account"]}
        self.assertTrue(pks0.isdisjoint(pks1))

    # =========================================================================
    # 5. THREE DIVERSE REAL INDUSTRY SCHEMAS (HEURISTIC + SQL + EXPORT SCRIPT)
    # =========================================================================

    def test_heuristic_generation_across_three_industry_schemas(self) -> None:
        for ddl_path in (FINTECH_DDL, TELCO_DDL, AVIATION_DDL):
            with self.subTest(schema=ddl_path.name):
                parsed = parse_spanner_ddl(ddl_path.read_text(encoding="utf-8"))
                seed_path = auto_discover_seed_sql(str(ddl_path))
                seed_txt = Path(seed_path).read_text(encoding="utf-8") if seed_path else None
                preseeded = detect_preseeded_tables(parsed, seed_sql_text=seed_txt)
                meta = parsed_ddl_to_schema_meta(parsed, preseeded_tables=preseeded)
                bp = build_heuristic_blueprint(parsed, preseeded_tables=preseeded)
                preseeded_rows = _parse_rows_from_seed_sql(seed_txt, target_tables=preseeded) if (seed_txt and preseeded) else {}

                gen = ConnectedSubgraphGenerator(meta, bp, preseeded_rows=preseeded_rows, seed=77, run_tag="TST")
                ref_batches = gen.generate_reference_batches()
                buf = WaveBuffer()
                gen.generate_wave(buf, 0)
                gen.generate_wave(buf, 1)
                all_batches = ref_batches + buf.to_ordered_batches(meta["table_order"])
                self.assertGreaterEqual(len(all_batches), 1)

                for tname, cols, rows in all_batches:
                    tdef = parsed.tables[tname]
                    for c in cols:
                        self.assertFalse(tdef.columns[c].is_generated, f"STORED column {tname}.{c} written!")
                    for r in rows:
                        rd = dict(zip(cols, r))
                        for cname, cdef in tdef.columns.items():
                            if not cdef.is_generated and (cdef.not_null or cname in tdef.primary_keys):
                                self.assertIsNotNone(rd.get(cname), f"NULL in NOT NULL {tname}.{cname}")

    def test_output_sql_and_export_standalone_script(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            sql_out = tmp_path / "fintech_mock.sql"
            script_out = tmp_path / "fintech_loader.py"
            bp_out = tmp_path / "fintech_bp.json"

            res = run_data_generator(
                ddl_path=str(FINTECH_DDL),
                no_llm=True,
                waves=3,
                seed=42,
                output_sql=str(sql_out),
                save_blueprint=str(bp_out),
                export_script=str(script_out),
            )
            self.assertTrue(res["ok"])
            self.assertGreater(res["total_rows"], 0)
            self.assertTrue(sql_out.is_file())
            self.assertIn("INSERT OR UPDATE INTO", sql_out.read_text(encoding="utf-8"))
            self.assertTrue(bp_out.is_file())
            self.assertEqual(json.loads(bp_out.read_text(encoding="utf-8"))["version"], "1.0")

            self.assertTrue(script_out.is_file())
            req_file = tmp_path / "requirements.txt"
            self.assertTrue(req_file.is_file())
            req_txt = req_file.read_text(encoding="utf-8")
            self.assertIn("google-auth", req_txt)
            self.assertIn("httpx", req_txt)

            script_txt = script_out.read_text(encoding="utf-8")
            self.assertNotIn("google.genai", script_txt)
            self.assertNotIn("rdf_spanner_translator", script_txt)
            py_compile.compile(str(script_out), doraise=True)

            proc = subprocess.run(
                [sys.executable, str(script_out), "--dry-run", "--waves", "2", "--seed", "7"],
                capture_output=True,
                text=True,
                check=True,
            )
            self.assertIn("[DRY-RUN] Generated", proc.stdout)

    # =========================================================================
    # 6. CLI WIRING, REST ENCODING & SELF-HEALING TABLE IDENTIFICATION
    # =========================================================================

    def test_cli_generate_data_help_and_dry_run(self) -> None:
        runner = CliRunner()
        res_help = runner.invoke(main, ["generate-data", "--help"])
        self.assertEqual(res_help.exit_code, 0)
        self.assertIn("--seed-sql", res_help.output)
        self.assertIn("--preseeded-tables", res_help.output)
        self.assertIn("--export-script", res_help.output)

        res_dry = runner.invoke(
            main,
            ["generate-data", "--ddl", str(TELCO_DDL), "--no-llm", "--dry-run", "--waves", "2", "--seed", "11"],
        )
        self.assertEqual(res_dry.exit_code, 0, res_dry.output)
        self.assertIn("Dry-Run Complete", res_dry.output)

    def test_encode_spanner_rest_value(self) -> None:
        self.assertIsNone(encode_spanner_rest_value(None))
        self.assertIs(encode_spanner_rest_value(True), True)
        self.assertEqual(encode_spanner_rest_value(42), "42")
        self.assertEqual(encode_spanner_rest_value(Decimal("123.45")), "123.45")
        self.assertEqual(encode_spanner_rest_value(date(2026, 4, 15)), "2026-04-15")
        self.assertEqual(
            encode_spanner_rest_value(datetime(2026, 4, 15, 9, 30, 0, tzinfo=timezone.utc)),
            "2026-04-15T09:30:00Z",
        )
        self.assertEqual(encode_spanner_rest_value(b"abc"), "YWJj")
        self.assertEqual(encode_spanner_rest_value({"a": 1}), '{"a": 1}')
        self.assertEqual(encode_spanner_rest_value([1, 2]), ["1", "2"])

    def test_identify_failing_table(self) -> None:
        ddl_text = AVIATION_DDL.read_text(encoding="utf-8")
        parsed = parse_spanner_ddl(ddl_text)
        preseeded = detect_preseeded_tables(parsed)
        sample_tbl = next(t for t in parsed.tables.keys() if t not in preseeded)
        err = f"Spanner REST POST failed (400): Check constraint `CK_Test` on table `{sample_tbl}` is violated."
        self.assertEqual(_identify_failing_table(err, parsed, ddl_text, preseeded), sample_tbl)


class TestPhase2CrossTablePrimitives(unittest.TestCase):
    """Covers Phase 2 cross-table SHACL primitives, Blueprint topological sort, and --shacl CLI."""

    PHASE2_DDL = """
    CREATE TABLE Orders (
      OrderId STRING(64) NOT NULL,
      RegionCode STRING(16) NOT NULL,
      ItemCount INT64 NOT NULL,
      TotalAmount NUMERIC NOT NULL,
      VerifiedCount INT64 NOT NULL,
    ) PRIMARY KEY (OrderId);

    CREATE TABLE Warehouses (
      WarehouseId STRING(64) NOT NULL,
      RegionCode STRING(16) NOT NULL,
      City STRING(64) NOT NULL,
    ) PRIMARY KEY (WarehouseId);

    CREATE TABLE OrderSegments (
      SegmentId STRING(64) NOT NULL,
      OrderId STRING(64) NOT NULL,
      SeqNo INT64 NOT NULL,
      OriginHub STRING(16) NOT NULL,
      DestHub STRING(16) NOT NULL,
      Amount NUMERIC NOT NULL,
      IsVerified BOOL NOT NULL,
      FOREIGN KEY (OrderId) REFERENCES Orders (OrderId),
    ) PRIMARY KEY (SegmentId);

    CREATE TABLE Shipments (
      ShipmentId STRING(64) NOT NULL,
      OrderId STRING(64) NOT NULL,
      SegmentId STRING(64) NOT NULL,
      WarehouseId STRING(64) NOT NULL,
      WarehouseCity STRING(64) NOT NULL,
      PrevSegmentId STRING(64),
      RouteTrace STRING(128) NOT NULL,
      FOREIGN KEY (OrderId) REFERENCES Orders (OrderId),
      FOREIGN KEY (SegmentId) REFERENCES OrderSegments (SegmentId),
      FOREIGN KEY (WarehouseId) REFERENCES Warehouses (WarehouseId),
    ) PRIMARY KEY (ShipmentId);

    CREATE TABLE Transfers (
      TransferId STRING(64) NOT NULL,
      OrderId STRING(64) NOT NULL,
      FromSegmentId STRING(64) NOT NULL,
      ToSegmentId STRING(64) NOT NULL,
      FOREIGN KEY (OrderId) REFERENCES Orders (OrderId),
      FOREIGN KEY (FromSegmentId) REFERENCES OrderSegments (SegmentId),
      FOREIGN KEY (ToSegmentId) REFERENCES OrderSegments (SegmentId),
    ) PRIMARY KEY (TransferId);
    """

    def test_runtime_where_fk_attr_prev_sibling_chain_and_post_aggregates(self) -> None:
        from decimal import Decimal
        from rdf_spanner_translator.triple_loader import parse_spanner_ddl
        from rdf_spanner_translator.data_blueprint import ground_and_validate_blueprint
        from rdf_spanner_translator.data_generator import parsed_ddl_to_schema_meta, sort_tables_with_blueprint
        from rdf_spanner_translator._datagen_runtime import ConnectedSubgraphGenerator, WaveBuffer

        parsed = parse_spanner_ddl(self.PHASE2_DDL)
        raw_bp = {
            "tables": {
                "Warehouses": {
                    "tier": "reference",
                    "reference_seeds": [
                        {"WarehouseId": "WH-EU", "RegionCode": "EU", "City": "Frankfurt"},
                        {"WarehouseId": "WH-US", "RegionCode": "US", "City": "Chicago"},
                    ],
                },
                "Orders": {
                    "tier": "transactional",
                    "rows_per_wave": 2,
                    "columns": {
                        "OrderId": {"kind": "template", "pattern": "ORD-{global_seq}"},
                        "RegionCode": {"kind": "enum", "values": ["EU", "US"]},
                        "ItemCount": {"kind": "const", "value": 0},
                        "TotalAmount": {"kind": "const", "value": 0},
                        "VerifiedCount": {"kind": "const", "value": 0},
                    },
                },
                "OrderSegments": {
                    "tier": "transactional",
                    "parent_table": "Orders",
                    "rows_per_parent": {"min": 2, "max": 2, "probability": 1.0},
                    "columns": {
                        "SegmentId": {"kind": "template", "pattern": "SEG-{global_seq}"},
                        "OrderId": {"kind": "parent_col", "col": "OrderId"},
                        "SeqNo": {"kind": "template", "pattern": "{parent_child_index}"},
                        "OriginHub": {"kind": "const", "value": "HUB-A"},
                        "DestHub": {"kind": "const", "value": "HUB-B"},
                        "Amount": {"kind": "decimal_range", "min": 10.0, "max": 20.0, "scale": 2},
                        "IsVerified": {"kind": "bool", "probability": 0.5},
                    },
                    "profiles": [
                        {
                            "name": "chain_hub",
                            "weight": 1.0,
                            "overrides": {},
                        }
                    ],
                },
                "Shipments": {
                    "tier": "transactional",
                    "parent_table": "OrderSegments",
                    "rows_per_parent": {"min": 2, "max": 2, "probability": 1.0},
                    "columns": {
                        "ShipmentId": {"kind": "template", "pattern": "SHP-{global_seq}"},
                        "OrderId": {"kind": "parent_col", "col": "OrderId"},
                        "SegmentId": {"kind": "parent_col", "col": "SegmentId"},
                        "WarehouseId": {
                            "kind": "fk_ref",
                            "table": "Warehouses",
                            "col": "WarehouseId",
                            "where": {"RegionCode": "{parent.OrderId}"} if False else {"WarehouseId": "WH-EU"},
                        },
                        "WarehouseCity": {"kind": "fk_attr", "fk_col": "WarehouseId", "attr": "City"},
                        "PrevSegmentId": {"kind": "template", "pattern": "{prev.ShipmentId}"},
                        "RouteTrace": {"kind": "template", "pattern": "{parent.SegmentId}:{WarehouseCity}"},
                    },
                },
                "Transfers": {
                    "tier": "join",
                    "parent_table": "Orders",
                    "rows_per_parent": {"min": 1, "max": 1, "probability": 1.0},
                    "constraints": [
                        {
                            "kind": "distinct_pair",
                            "col_a": "FromSegmentId",
                            "col_b": "ToSegmentId",
                            "source_table": "OrderSegments",
                            "source_col": "SegmentId",
                            "same_col": "OrderId",
                            "chain_cols": ["DestHub", "OriginHub"],
                        }
                    ],
                    "columns": {
                        "TransferId": {"kind": "template", "pattern": "TRF-{global_seq}"},
                        "OrderId": {"kind": "parent_col", "col": "OrderId"},
                    },
                },
            },
            "post_aggregates": [
                {
                    "target_table": "Orders",
                    "target_col": "ItemCount",
                    "join_col": "OrderId",
                    "source_table": "OrderSegments",
                    "source_join_col": "OrderId",
                    "agg": "count",
                },
                {
                    "target_table": "Orders",
                    "target_col": "TotalAmount",
                    "join_col": "OrderId",
                    "source_table": "OrderSegments",
                    "source_join_col": "OrderId",
                    "source_col": "Amount",
                    "agg": "sum",
                },
                {
                    "target_table": "Orders",
                    "target_col": "VerifiedCount",
                    "join_col": "OrderId",
                    "source_table": "OrderSegments",
                    "source_join_col": "OrderId",
                    "agg": "count",
                    "where": {"IsVerified": True},
                },
            ],
        }
        # Override OrderSegments so leg1 -> leg2 forms a valid DestHub == OriginHub chain
        raw_bp["tables"]["OrderSegments"]["columns"]["OriginHub"] = {
            "kind": "copy_col",
            "col": "SeqNo",
            "map": {"1": "HUB-A", "2": "HUB-B"},
            "default": "HUB-C",
        }
        raw_bp["tables"]["OrderSegments"]["columns"]["DestHub"] = {
            "kind": "copy_col",
            "col": "SeqNo",
            "map": {"1": "HUB-B", "2": "HUB-C"},
            "default": "HUB-D",
        }

        bp = ground_and_validate_blueprint(raw_bp, parsed)
        self.assertEqual(len(bp.get("post_aggregates") or []), 3)

        schema_meta = parsed_ddl_to_schema_meta(parsed)
        schema_meta["table_order"] = sort_tables_with_blueprint(parsed, bp)
        self.assertLess(
            schema_meta["table_order"].index("OrderSegments"),
            schema_meta["table_order"].index("Shipments"),
        )

        gen = ConnectedSubgraphGenerator(schema_meta=schema_meta, blueprint=bp, seed=7)
        gen.generate_reference_batches()
        buf = WaveBuffer()
        gen.generate_wave(wave_idx=0, buf=buf)
        batches = {t: (cols, rows) for t, cols, rows in buf.to_ordered_batches(schema_meta["table_order"])}

        # Check fk_ref.where + fk_attr + prev_sibling
        s_cols, s_rows = batches["Shipments"]
        self.assertEqual(len(s_rows), 8)  # 2 orders * 2 segments * 2 shipments
        wh_idx = s_cols.index("WarehouseId")
        city_idx = s_cols.index("WarehouseCity")
        prev_idx = s_cols.index("PrevSegmentId")
        for i, r in enumerate(s_rows):
            self.assertEqual(r[wh_idx], "WH-EU")
            self.assertEqual(r[city_idx], "Frankfurt")
            if i % 2 == 1:
                self.assertEqual(r[prev_idx], s_rows[i - 1][s_cols.index("ShipmentId")])

        # Check distinct_pair same_col + chain_cols
        seg_cols, seg_rows = batches["OrderSegments"]
        seg_by_id = {r[seg_cols.index("SegmentId")]: r for r in seg_rows}
        trf_cols, trf_rows = batches["Transfers"]
        self.assertEqual(len(trf_rows), 2)
        for tr in trf_rows:
            s1 = seg_by_id[tr[trf_cols.index("FromSegmentId")]]
            s2 = seg_by_id[tr[trf_cols.index("ToSegmentId")]]
            self.assertEqual(s1[seg_cols.index("OrderId")], tr[trf_cols.index("OrderId")])
            self.assertEqual(s2[seg_cols.index("OrderId")], tr[trf_cols.index("OrderId")])
            self.assertEqual(s1[seg_cols.index("DestHub")], s2[seg_cols.index("OriginHub")])

        # Check post_aggregates patched WaveBuffer rows for Orders
        o_cols, o_rows = batches["Orders"]
        for orow in o_rows:
            oid = orow[o_cols.index("OrderId")]
            my_segs = [r for r in seg_rows if r[seg_cols.index("OrderId")] == oid]
            expected_sum = sum(Decimal(str(r[seg_cols.index("Amount")])) for r in my_segs)
            expected_ver = sum(1 for r in my_segs if r[seg_cols.index("IsVerified")] is True)
            self.assertEqual(orow[o_cols.index("ItemCount")], len(my_segs))
            self.assertEqual(Decimal(str(orow[o_cols.index("TotalAmount")])), expected_sum)
            self.assertEqual(orow[o_cols.index("VerifiedCount")], expected_ver)

    def test_extract_shacl_summary_and_cli_dry_run(self) -> None:
        import os
        from click.testing import CliRunner
        from rdf_spanner_translator.cli import main
        from rdf_spanner_translator.data_blueprint import extract_shacl_summary_for_prompt

        shacl_ttl = """
        @prefix sh: <http://www.w3.org/ns/shacl#> .
        @prefix ex: <http://example.org/ns#> .

        ex:OrderShape a sh:NodeShape ;
          sh:targetClass ex:Order ;
          sh:property [
            sh:path ex:startDate ;
            sh:lessThanOrEquals ex:endDate ;
          ] ;
          sh:sparql [
            sh:message "Order total must match sum of segments." ;
            sh:select "SELECT $this WHERE { $this ex:totalAmount ?t . }" ;
          ] .
        """
        summary = extract_shacl_summary_for_prompt(shacl_ttl)
        self.assertIn("OrderShape", summary)
        self.assertIn("<= endDate", summary)
        self.assertIn("Order total must match sum of segments.", summary)

        with tempfile.TemporaryDirectory() as tmpdir:
            ddl_p = os.path.join(tmpdir, "schema.sql")
            shacl_p = os.path.join(tmpdir, "shapes.ttl")
            with open(ddl_p, "w", encoding="utf-8") as f:
                f.write(self.PHASE2_DDL)
            with open(shacl_p, "w", encoding="utf-8") as f:
                f.write(shacl_ttl)

            runner = CliRunner()
            res = runner.invoke(
                main,
                ["generate-data", "--ddl", ddl_p, "--shacl", shacl_p, "--no-llm", "--dry-run", "--waves", "2"],
            )
            self.assertEqual(res.exit_code, 0, msg=res.output)

    def test_four_layer_verify_and_html_report(self) -> None:
        from rdf_spanner_translator.triple_loader import parse_spanner_ddl
        from rdf_spanner_translator.data_generator import parsed_ddl_to_schema_meta
        from rdf_spanner_translator._datagen_runtime import verify_generated_graph, render_verification_html_report

        parsed = parse_spanner_ddl(self.PHASE2_DDL)
        schema_meta = parsed_ddl_to_schema_meta(parsed)
        bp = {
            "tables": {
                "Transfers": {
                    "constraints": [
                        {
                            "kind": "distinct_pair",
                            "col_a": "FromSegmentId",
                            "col_b": "ToSegmentId",
                            "source_table": "OrderSegments",
                            "source_col": "SegmentId",
                        }
                    ]
                }
            },
            "post_aggregates": [
                {
                    "target_table": "Orders",
                    "target_col": "ItemCount",
                    "join_col": "OrderId",
                    "source_table": "OrderSegments",
                    "source_join_col": "OrderId",
                    "agg": "count",
                }
            ],
            "verify_queries": [{"name": "SampleGQL", "gql": "SELECT 1 AS x"}],
        }

        class _MockClient:
            def __init__(self) -> None:
                self.queries: list[str] = []

            def query(self, sql: str) -> list[dict]:
                self.queries.append(sql)
                if "AS cnt" in sql:
                    return [{"cnt": 10}]
                if "AS orphans" in sql:
                    return [{"orphans": 0}]
                if "AS v" in sql:
                    return [{"v": 0}]
                return [{"x": 1}]

        client = _MockClient()
        # 1) Without SHACL: SHACL & Taxonomy layers should report SKIPPED
        rep_no_shacl = verify_generated_graph(client, schema_meta, bp, shacl_text=None)
        self.assertTrue(rep_no_shacl["ok"])
        layer_map = {ly["name"]: ly for ly in rep_no_shacl["layers"]}
        self.assertEqual(layer_map["SHACL"]["status"], "SKIPPED")
        self.assertEqual(layer_map["Taxonomy"]["status"], "SKIPPED")
        self.assertEqual(layer_map["Blueprint"]["status"], "PASS")
        self.assertEqual(len(rep_no_shacl["orphan_checks"]), 7)  # all 7 FKs checked

        # 2) With SHACL matching OrderSegments(OriginHub <= DestHub)
        shacl_ttl = """
        @prefix sh: <http://www.w3.org/ns/shacl#> .
        @prefix ex: <http://example.org/ns#> .
        ex:OrderSegmentShape a sh:NodeShape ;
          sh:targetClass ex:OrderSegment ;
          sh:property [ sh:path ex:originHub ; sh:lessThanOrEquals ex:destHub ; ] .
        """
        rep_with_shacl = verify_generated_graph(client, schema_meta, bp, shacl_text=shacl_ttl)
        self.assertTrue(rep_with_shacl["ok"])
        layer_map2 = {ly["name"]: ly for ly in rep_with_shacl["layers"]}
        self.assertEqual(layer_map2["SHACL"]["status"], "PASS")
        self.assertEqual(layer_map2["SHACL"]["total"], 1)

        html_doc = render_verification_html_report(rep_with_shacl, ddl_path="schema.sql", database="db")
        self.assertIn("4-Layer Verification Summary", html_doc)
        self.assertIn("Full Edge &amp; Foreign Key Orphan Audit", html_doc)
        self.assertIn("SampleGQL", html_doc)

    def test_regex_prevalidation_and_fk_density_guard(self) -> None:
        from rdf_spanner_translator.triple_loader import parse_spanner_ddl
        from rdf_spanner_translator.data_blueprint import ground_and_validate_blueprint

        ddl = """
        CREATE TABLE Parents (
          ParentId STRING(32) NOT NULL,
        ) PRIMARY KEY (ParentId);

        CREATE TABLE Children (
          ChildId STRING(32) NOT NULL,
          ParentId STRING(32),
          Code STRING(16) NOT NULL,
          CONSTRAINT CK_Code CHECK (REGEXP_CONTAINS(Code, r'^[A-Z]{2}-[0-9]{4}$')),
          FOREIGN KEY (ParentId) REFERENCES Parents (ParentId),
        ) PRIMARY KEY (ChildId);
        """
        parsed = parse_spanner_ddl(ddl)
        raw_bp = {
            "tables": {
                "Parents": {"tier": "transactional", "columns": {"ParentId": {"kind": "template", "pattern": "P-{global_seq}"}}},
                "Children": {
                    "tier": "transactional",
                    "columns": {
                        "ChildId": {"kind": "template", "pattern": "C-{global_seq}"},
                        "ParentId": {"kind": "fk_ref", "table": "Parents", "col": "ParentId", "null_probability": 0.95},
                        "Code": {"kind": "template", "pattern": "BAD_{global_seq}"},
                    },
                },
            }
        }
        bp = ground_and_validate_blueprint(raw_bp, parsed)
        c_cols = bp["tables"]["Children"]["columns"]
        self.assertEqual(c_cols["ParentId"]["null_probability"], 0.5)
        self.assertEqual(c_cols["Code"]["kind"], "regex")
        self.assertEqual(c_cols["Code"]["pattern"], r"^[A-Z]{2}-[0-9]{4}$")

    def test_unbound_template_fallback_label_parity_and_deprecated_strip(self) -> None:
        from rdf_spanner_translator.data_blueprint import ground_and_validate_blueprint
        from rdf_spanner_translator.translator import (
            _strip_deprecated_columns_from_ddl,
            validate_graph_edge_coverage,
        )
        from rdf_spanner_translator.triple_loader import parse_spanner_ddl

        ddl = """
        CREATE TABLE Items (
          ItemId STRING(32) NOT NULL,
          Code STRING(16) NOT NULL,
          LegacyField TIMESTAMP,
          CONSTRAINT CK_Code CHECK (REGEXP_CONTAINS(Code, r'^[A-Z]{3}-[0-9]{2}$'))
        ) PRIMARY KEY (ItemId);
        CREATE TABLE Orders (
          OrderId STRING(32) NOT NULL,
          ItemId STRING(32) NOT NULL,
          FOREIGN KEY (ItemId) REFERENCES Items (ItemId)
        ) PRIMARY KEY (OrderId);
        CREATE OR REPLACE PROPERTY GRAPH TestGraph
          NODE TABLES (
            Items KEY (ItemId) LABEL Entity PROPERTIES (ItemId, Code),
            Orders KEY (OrderId) LABEL Entity PROPERTIES (OrderId)
          )
          EDGE TABLES (
            Orders AS OrderItemEdge
              SOURCE KEY (OrderId) REFERENCES Orders (OrderId)
              DESTINATION KEY (ItemId) REFERENCES Items (ItemId)
              LABEL HAS_ITEM NO PROPERTIES
          );
        """
        # 1.1: Shared LABEL Entity property mismatch should be flagged
        issues, _ = validate_graph_edge_coverage(ddl)
        self.assertTrue(any("Label Property Mismatch" in i and "Entity" in i for i in issues))

        # 1.2: Zero-LLM stripping of unreferenced deprecated column
        stripped, remaining = _strip_deprecated_columns_from_ddl(ddl, ["LegacyField", "Code"])
        self.assertNotIn("LegacyField", stripped)
        self.assertEqual(remaining, ["Code"])  # Code is referenced in CHECK + graph, so kept

        # 2.1: Unbound template placeholder falls back to CHECK regex
        parsed = parse_spanner_ddl(ddl)
        raw_bp = {
            "tables": {
                "Items": {
                    "tier": "transactional",
                    "columns": {
                        "ItemId": {"kind": "template", "pattern": "I-{global_seq}"},
                        "Code": {"kind": "template", "pattern": "{_UnboundRef}-{global_seq}"},
                    },
                },
                "Orders": {
                    "tier": "transactional",
                    "columns": {
                        "OrderId": {"kind": "template", "pattern": "O-{global_seq}"},
                        "ItemId": {"kind": "fk_ref", "table": "Items", "col": "ItemId"},
                    },
                },
            }
        }
        bp = ground_and_validate_blueprint(raw_bp, parsed)
        self.assertEqual(bp["tables"]["Items"]["columns"]["Code"]["kind"], "regex")
        self.assertEqual(bp["tables"]["Items"]["columns"]["Code"]["pattern"], r"^[A-Z]{3}-[0-9]{2}$")


if __name__ == "__main__":
    unittest.main()

