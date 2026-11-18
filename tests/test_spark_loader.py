"""Unit and regression tests for Dataproc Serverless Spark N-Triples loader & CLI routing."""

from __future__ import annotations

import os
import tempfile
import unittest

from click.testing import CliRunner

from rdf_spanner_translator.cli import _resolve_triples_engine, main
from rdf_spanner_translator.spark_jobs.ntriples_to_spanner_job import (
    default_for_not_null,
    format_googlesql_literal,
    format_multirow_insert_statements,
    normalize_pk_value,
    parse_ntriple_line,
    unescape_nt_literal,
    validate_sql_identifier,
)
from rdf_spanner_translator.spark_loader import (
    parse_spanner_database_uri,
    serialize_parsed_ddl,
    validate_gcp_region,
    validate_gcs_uri,
    widen_ddl_key_columns,
)
from rdf_spanner_translator.triple_loader import parse_spanner_ddl


class TestSparkNTriplesParserAndFormatter(unittest.TestCase):
    def test_unescape_nt_literal(self) -> None:
        raw = r'Line1\nLine2\t\"Quoted\"\\Backslash\u0041'
        self.assertEqual(unescape_nt_literal(raw), 'Line1\nLine2\t"Quoted"\\BackslashA')

    def test_parse_ntriple_line_types_literals_uris_and_bnodes(self) -> None:
        # Type triple
        t1 = parse_ntriple_line(
            "<http://ontology.com/ind/ref#Site_1> <http://www.w3.org/1999/02/22-rdf-syntax-ns#type> <http://ontology.com/voc/ref#Site> ."
        )
        self.assertEqual(
            t1,
            (
                "http://ontology.com/ind/ref#Site_1",
                False,
                "http://www.w3.org/1999/02/22-rdf-syntax-ns#type",
                "type",
                "http://ontology.com/voc/ref#Site",
                "TYPE",
            ),
        )

        # Typed decimal literal
        t2 = parse_ntriple_line(
            '<http://ontology.com/ind/ref#Site_1> <http://ontology.com/voc/ref#siteLatitude> "39.094711"^^<http://www.w3.org/2001/XMLSchema#decimal> .'
        )
        self.assertIsNotNone(t2)
        assert t2 is not None
        self.assertEqual(t2[3], "sitelatitude")
        self.assertEqual(t2[4], "39.094711")
        self.assertEqual(t2[5], "LIT")

        # Blank node subject & comment skip
        self.assertIsNone(parse_ntriple_line("  # comment line"))
        self.assertIsNone(parse_ntriple_line(""))
        t_bnode = parse_ntriple_line('_:b0 <http://example.org/street> "10 Downing St" .')
        self.assertIsNotNone(t_bnode)
        assert t_bnode is not None
        self.assertTrue(t_bnode[1])
        self.assertEqual(t_bnode[0], "_:b0")

    def test_sql_identifier_validation_blocks_injection(self) -> None:
        self.assertEqual(validate_sql_identifier("TerminationPoints"), "TerminationPoints")
        with self.assertRaises(ValueError):
            validate_sql_identifier("Sites; DROP TABLE Sites;--")
        with self.assertRaises(ValueError):
            validate_sql_identifier("123Invalid")

    def test_googlesql_literal_formatting_and_newline_escaping(self) -> None:
        str_col = {"name": "SiteComment", "sql_type": "STRING", "max_length": None, "is_array": False}
        lit = format_googlesql_literal("It's line 1\nline 2\\end", str_col)
        self.assertEqual(lit, r"'It\'s line 1\nline 2\\end'")
        self.assertNotIn("\n", lit)

        num_col = {"name": "SiteLatitude", "sql_type": "NUMERIC", "is_array": False}
        self.assertEqual(format_googlesql_literal("39.0947", num_col), "NUMERIC '39.0947'")

        arr_col = {"name": "Tags", "sql_type": "STRING", "is_array": True}
        self.assertEqual(format_googlesql_literal(["a", "b'c"], arr_col), r"['a', 'b\'c']")

        def_v = default_for_not_null({"name": "SegmentNumber", "sql_type": "INT64", "not_null": True}, "seg1")
        self.assertEqual(def_v, 1)

    def test_normalize_pk_value_deterministic(self) -> None:
        long_id = "OLT-4550/Frame0/Slot3/Port4/OnuID9_OLT-4550/Frame0/Slot3/Port4/OnuID9_GEMPORT"
        self.assertEqual(normalize_pk_value(long_id, 512), long_id)
        h1 = normalize_pk_value(long_id, 36)
        h2 = normalize_pk_value(long_id, 36)
        self.assertEqual(len(h1), 36)
        self.assertEqual(h1, h2)

    def test_multirow_insert_rendering(self) -> None:
        cols = [
            {"name": "SiteId", "sql_type": "STRING", "max_length": 512, "is_array": False},
            {"name": "ImpactCount", "sql_type": "INT64", "is_array": False},
        ]
        rows = [
            {"SiteId": "S1", "ImpactCount": "10"},
            {"SiteId": "S2", "ImpactCount": None},
            {"SiteId": "S3", "ImpactCount": "25"},
        ]
        stmts = list(format_multirow_insert_statements("Sites", cols, rows, multi_row_size=2))
        self.assertEqual(len(stmts), 2)
        self.assertEqual(stmts[0], "INSERT INTO Sites (SiteId, ImpactCount) VALUES ('S1', 10), ('S2', NULL);")
        self.assertEqual(stmts[1], "INSERT INTO Sites (SiteId, ImpactCount) VALUES ('S3', 25);")


class TestSparkLoaderValidationAndDDL(unittest.TestCase):
    def test_gcs_and_spanner_uri_validation(self) -> None:
        b, obj = validate_gcs_uri("gs://my-rdf-bucket/telecom_export.nt")
        self.assertEqual(b, "my-rdf-bucket")
        self.assertEqual(obj, "telecom_export.nt")

        with self.assertRaises(ValueError):
            validate_gcs_uri("https://storage.googleapis.com/bucket/file")
        with self.assertRaises(ValueError):
            validate_gcs_uri("gs://my-rdf-bucket/../secret")

        proj, inst, db = parse_spanner_database_uri(
            "projects/my-gcp-project/instances/graph-inst/databases/telecom_graph_db"
        )
        self.assertEqual((proj, inst, db), ("my-gcp-project", "graph-inst", "telecom_graph_db"))
        self.assertEqual(validate_gcp_region("EUROPE-WEST1"), "europe-west1")

    def test_widen_ddl_key_columns_preserves_non_keys(self) -> None:
        sample_ddl = """
CREATE TABLE Sites (
  SiteId STRING(36) NOT NULL,
  SitePostalCode STRING(50),
  SiteName STRING(MAX)
) PRIMARY KEY (SiteId);

CREATE TABLE Cells (
  CellId STRING(36) NOT NULL,
  SiteId STRING(36),
  CellBand STRING(100),
  CONSTRAINT FK_Cells_Site FOREIGN KEY (SiteId) REFERENCES Sites (SiteId)
) PRIMARY KEY (CellId);
"""
        widened = widen_ddl_key_columns(sample_ddl, min_key_length=512)
        parsed = parse_spanner_ddl(widened)
        self.assertEqual(parsed.tables["Sites"].columns["SiteId"].max_length, 512)
        self.assertEqual(parsed.tables["Sites"].columns["SitePostalCode"].max_length, 50)
        self.assertIsNone(parsed.tables["Sites"].columns["SiteName"].max_length)
        self.assertEqual(parsed.tables["Cells"].columns["CellId"].max_length, 512)
        self.assertEqual(parsed.tables["Cells"].columns["SiteId"].max_length, 512)
        self.assertEqual(parsed.tables["Cells"].columns["CellBand"].max_length, 100)

        serialized = serialize_parsed_ddl(parsed)
        self.assertIn("Sites", serialized)
        self.assertEqual(serialized["Cells"]["foreign_keys"][0]["ref_table"], "Sites")

    def test_cli_engine_routing_preserves_local_for_small_files(self) -> None:
        self.assertEqual(
            _resolve_triples_engine("evals/ontologies/01_simple_inheritance_triples.ttl", "auto", is_emu=False),
            "local",
        )
        self.assertEqual(
            _resolve_triples_engine("sample_small_triples.nt", "auto", is_emu=False),
            "local",
        )
        self.assertEqual(
            _resolve_triples_engine("gs://my-rdf-bucket/telecom_export.nt", "auto", is_emu=False),
            "spark",
        )
        self.assertEqual(
            _resolve_triples_engine("sample_small_triples.nt", "auto", is_emu=True),
            "local",
        )

    def test_local_cli_load_triples_regression(self) -> None:
        runner = CliRunner()
        with tempfile.TemporaryDirectory() as tmpdir:
            out_sql = os.path.join(tmpdir, "out_dml.sql")
            result = runner.invoke(
                main,
                [
                    "load-triples",
                    "--triples",
                    "evals/ontologies/07_transitive_and_symmetric_triples.ttl",
                    "--ddl",
                    "evals/ontologies/07_transitive_and_symmetric_schema.sql",
                    "--ontology",
                    "evals/ontologies/07_transitive_and_symmetric.ttl",
                    "--output-dml",
                    out_sql,
                    "--deterministic-only",
                ],
            )
            self.assertEqual(result.exit_code, 0, msg=result.output)
            self.assertTrue(os.path.exists(out_sql))
            with open(out_sql, "r", encoding="utf-8") as f:
                sql_text = f.read()
            # Verify parent table Departments precedes interleaved child table Divisions
            self.assertLess(
                sql_text.index("INSERT INTO Departments"),
                sql_text.index("INSERT INTO Divisions"),
            )

    def test_composite_edge_pk_discriminator_populated(self) -> None:
        from rdf_spanner_translator.triple_loader import build_deterministic_mapping_spec, translate_triples_to_dml

        ont_ttl = """
        @prefix : <http://example.org/net#> .
        @prefix owl: <http://www.w3.org/2002/07/owl#> .
        @prefix rdfs: <http://www.w3.org/2000/01/rdf-schema#> .
        :NE a owl:Class .
        :canFail a owl:ObjectProperty ; rdfs:domain :NE ; rdfs:range :NE .
        """
        ddl = """
        CREATE TABLE Nes (
          NeId STRING(100) NOT NULL
        ) PRIMARY KEY (NeId);

        CREATE TABLE NeDependencies (
          DependentNeId STRING(100) NOT NULL,
          ImpactNeId STRING(100) NOT NULL,
          DependencyType STRING(50) NOT NULL,
          Severity STRING(20) NOT NULL,
          CONSTRAINT FK_Dep FOREIGN KEY (DependentNeId) REFERENCES Nes (NeId),
          CONSTRAINT FK_Imp FOREIGN KEY (ImpactNeId) REFERENCES Nes (NeId)
        ) PRIMARY KEY (DependentNeId, ImpactNeId, DependencyType);

        CREATE PROPERTY GRAPH NetGraph
          NODE TABLES (
            Nes KEY (NeId) LABEL NE PROPERTIES (NeId)
          )
          EDGE TABLES (
            NeDependencies
              KEY (DependentNeId, ImpactNeId, DependencyType)
              SOURCE KEY (DependentNeId) REFERENCES Nes (NeId)
              DESTINATION KEY (ImpactNeId) REFERENCES Nes (NeId)
              LABEL CAN_FAIL PROPERTIES (DependencyType, Severity)
          );
        """
        with tempfile.TemporaryDirectory() as tmpdir:
            nt_path = os.path.join(tmpdir, "deps.nt")
            with open(nt_path, "w", encoding="utf-8") as f:
                f.write('<http://example.org/net#Ne_1> <http://www.w3.org/1999/02/22-rdf-syntax-ns#type> <http://example.org/net#NE> .\n')
                f.write('<http://example.org/net#Ne_2> <http://www.w3.org/1999/02/22-rdf-syntax-ns#type> <http://example.org/net#NE> .\n')
                f.write('<http://example.org/net#Ne_1> <http://example.org/net#canFail> <http://example.org/net#Ne_2> .\n')

            spec = build_deterministic_mapping_spec(ont_ttl, ddl)
            stmts, counts = translate_triples_to_dml(nt_path, ddl, spec)
            self.assertEqual(counts.get("NeDependencies"), 1)
            dep_stmt = next(s for s in stmts if "NeDependencies" in s)
            self.assertIn("'CAN_FAIL'", dep_stmt)
            self.assertNotIn("NULL", dep_stmt)


if __name__ == "__main__":
    unittest.main()
