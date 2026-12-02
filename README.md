# rdf-shacl-to-spanner-graph

Translate **RDF/OWL ontologies** (`.ttl`), **SHACL shapes**, and **SKOS taxonomies** into **Google Cloud Spanner Property Graph** schemas, generate interactive **HTML semantic validation reports**, load **RDF instance triples** (`load-triples` / `load-sql`), or synthesize **zero-orphan graph data at scale** (`generate-data`), and verify live **GQL queries**.

```text
1. Translate & Validate         2a. Load Real Data (Local / Spark)       3. Verify Graph
OWL / SHACL / SKOS ──► DDL      RDF Triples / SQL ──► Spanner        ──► GQL Queries
                                2b. Generate Synthetic Data
                                DDL (+ SHACL / Seed) ──► Spanner
```

Works both as a standalone CLI (`rdf-spanner-translator`) and as an **Antigravity (`agy`) plugin**.

---

## 1. Installation & Auth

```bash
git clone https://github.com/hasseeb-ai/rdf-shacl-to-spanner-graph.git
cd rdf-shacl-to-spanner-graph
python3 -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt && pip install -e . --no-build-isolation
```

*(Optional)* Install bundled skills & MCP tools into Antigravity CLI: `agy plugin install .`

- **Google Cloud (Spanner + Vertex AI Gemini):**
  ```bash
  gcloud auth application-default login
  export SPANNER_DATABASE="projects/<PROJECT>/instances/<INSTANCE>/databases/<DATABASE>"
  ```
  *(Optional: `export GEMINI_API_KEY="..."` to use Google AI Studio instead of Vertex AI ADC.)*
- **Local Spanner Emulator:**
  ```bash
  docker run -d -p 9010:9010 -p 9020:9020 gcr.io/cloud-spanner-emulator/emulator
  export SPANNER_EMULATOR_HOST="http://localhost:9020"
  ```

---

## 2. Quickstart (End-to-End Pipeline)

Translate an ontology, compile & self-correct DDL on Spanner, generate the HTML report, load triples, and verify GQL queries in one command:

```bash
rdf-spanner-translator pipeline \
  --input industry_ontologies/fintech/fintech.ttl \
  --shacl industry_ontologies/fintech/shacl.ttl \
  --triples industry_ontologies/fintech/triples.ttl \
  --output output/fintech_schema.sql \
  --report output/fintech_report.html \
  --database $SPANNER_DATABASE \
  --verify-queries
```
*(Use `--emulator` instead of `--database $SPANNER_DATABASE` for local testing. Add `--taxonomy <skos.ttl>` / `-x` to include Unified SKOS taxonomy tables.)*

---

## 3. Core Workflows

### A. Schema Translation & Validation (`translate`, `validate`)
```bash
# Translate OWL + SHACL (+ optional SKOS --taxonomy/-x) -> Spanner DDL (+ *_taxonomy_seed.sql)
rdf-spanner-translator translate \
  --input industry_ontologies/fintech/fintech.ttl \
  --shacl industry_ontologies/fintech/shacl.ttl \
  --output output/fintech_schema.sql

# Compile DDL on Spanner, audit semantics, generate HTML report, and verify GQL
rdf-spanner-translator validate \
  --input industry_ontologies/fintech/fintech.ttl \
  --ddl output/fintech_schema.sql \
  --database $SPANNER_DATABASE \
  --output output/fintech_report.html
```
Passing `--taxonomy <skos.ttl>` (`-x`) enables the **Unified SKOS 4-Table Pattern** (`ConceptSchemes`, `Concepts`, `ConceptBroaderEdges`, `ConceptRelatedEdges`) with deterministic seed SQL (`*_taxonomy_seed.sql`) and SHACL leaf-only FK enforcement.

### B. Data Loader (`load-triples`, `load-sql`)
Maps RDF instance triples to topologically sorted GoogleSQL DML (honoring `INTERLEAVE IN PARENT`, foreign keys, and self-referential edges) and streams compacted batches into Cloud Spanner with automatic session renewal, token refresh, and exponential-backoff retries.

```bash
# Load local RDF triples (.ttl, .nt, .rdf, .jsonld) — omit --database for offline SQL only
rdf-spanner-translator load-triples \
  --triples industry_ontologies/fintech/triples.ttl \
  --ddl output/fintech_schema.sql \
  --ontology industry_ontologies/fintech/fintech.ttl \
  --shacl industry_ontologies/fintech/shacl.ttl \
  --output-dml output/fintech_dml.sql \
  --database $SPANNER_DATABASE

# Stream any pre-generated .sql DML file (including *_taxonomy_seed.sql) in O(1) memory
rdf-spanner-translator load-sql --sql output/fintech_dml.sql --database $SPANNER_DATABASE
```

**Cloud-scale multi-GB `.nt` (`gs://` via Dataproc Serverless Spark):**
```bash
rdf-spanner-translator load-triples \
  --triples gs://my-rdf-bucket/telco_inventory_export.nt \
  --ddl industry_ontologies/telco_3gpp_nrm/telco_3gpp_nrm_schema.sql \
  --ontology industry_ontologies/telco_3gpp_nrm/telco_3gpp_nrm.ttl \
  --output-dml gs://my-rdf-bucket/output/telco_sorted_dml.sql \
  --database $SPANNER_DATABASE \
  --region europe-west1 --staging-bucket gs://my-rdf-bucket
```

### C. Synthetic Graph Data Generator (`generate-data`)
Synthesizes a reusable **Domain Generation Blueprint JSON** from any Spanner Graph DDL (1 Gemini call, or zero-LLM with `--no-llm` / `--blueprint`), optionally ingests `--shacl` cross-table invariants (`fk_ref.where`, `fk_attr`, `{prev.<Col>}`, `distinct_pair.chain_cols`, `post_aggregates`) and `--seed-sql` lookup tables, self-heals on Wave #1, and streams zero-orphan connected subgraphs via parallel atomic `singleUseTransaction` mutations with live progress reporting:

```bash
# 1-shot Blueprint (+ optional --shacl) -> parallel Spanner load + verify + standalone script export
rdf-spanner-translator generate-data \
  --ddl industry_ontologies/aviation_enterprise/aviation_enterprise_schema.sql \
  --database $SPANNER_DATABASE \
  --waves 10 --waves-per-tx 2 --workers 4 \
  --save-blueprint output/aviation_blueprint.json \
  --export-script output/aviation_standalone_loader.py \
  --verify

# Zero-LLM scale-up reusing cached Blueprint JSON (supports --target-rows or --continuous)
rdf-spanner-translator generate-data \
  --ddl industry_ontologies/aviation_enterprise/aviation_enterprise_schema.sql \
  --blueprint output/aviation_blueprint.json \
  --database $SPANNER_DATABASE \
  --target-rows 100000 --waves-per-tx 5 --workers 8
```

---

## 4. Reference

| Command | Purpose |
| :--- | :--- |
| `translate` | Translate OWL `.ttl` (+ optional `--shacl`, `--taxonomy`) into Spanner DDL and deterministic taxonomy seed SQL. |
| `validate` | Syntax/SKOS check (`--syntax-only`), HTML audit report (`--semantic-only`), live GQL check (`--queries-only`), or `--mode all`. |
| `load-triples` | Map RDF triples (+ optional `--taxonomy`) to sorted GoogleSQL DML and/or load into Spanner (`local` or `spark`). |
| `load-sql` | Stream and compact `.sql` DML files into Cloud Spanner or Emulator in $O(1)$ memory. |
| `generate-data` | Synthesize a Blueprint from any DDL (+ optional `--shacl`, `--seed-sql`) and stream zero-orphan synthetic graph waves. |
| `pipeline` | Full workflow (`translate` -> self-correcting `validate` -> `load-triples` -> GQL verification). |
| `cleanup-databases` | Delete temporary `rdf2lpg_*` test databases from `$SPANNER_INSTANCE` or `--emulator`. |

| Environment Variable | Description |
| :--- | :--- |
| `SPANNER_DATABASE` | Persistent database path (`projects/<P>/instances/<I>/databases/<D>`). Never auto-deleted. |
| `SPANNER_INSTANCE` | Instance path (`projects/<P>/instances/<I>`) for auto-deleted ephemeral test DBs (`--instance`). |
| `GEMINI_API_KEY` | Optional Google AI Studio key (falls back to Vertex AI ADC when unset). |
| `GOOGLE_CLOUD_REGION` | Default GCP region for Dataproc Serverless Spark jobs (e.g., `europe-west1`). |
| `SPANNER_EMULATOR_HOST` | Local Spanner Emulator REST endpoint (e.g., `http://localhost:9020`). |

---

## 5. Examples, Benchmarks & Skills

- [`industry_ontologies/`](industry_ontologies/) — 15 domain ontologies with SHACL shapes, triples, Spanner DDLs, and HTML reports.
- [`evals/ontologies/`](evals/ontologies/) — 23 OWL/SHACL/SKOS feature test suites.
- [`skills/`](skills/) — Antigravity skills: [`owl-to-spanner-property-graph-translator`](skills/owl-to-spanner-property-graph-translator/SKILL.md) · [`spanner-graph-semantic-validator`](skills/spanner-graph-semantic-validator/SKILL.md) · [`rdf-triples-to-spanner-loader`](skills/rdf-triples-to-spanner-loader/SKILL.md) · [`spanner-graph-query-verifier`](skills/spanner-graph-query-verifier/SKILL.md) · [`spanner-graph-data-generator`](skills/spanner-graph-data-generator/SKILL.md)

```bash
export SPANNER_INSTANCE="projects/<PROJECT>/instances/<INSTANCE>"
rdf-spanner-translator pipeline --input evals/ontologies/ --instance $SPANNER_INSTANCE
rdf-spanner-translator pipeline --input industry_ontologies/ --instance $SPANNER_INSTANCE --load-companion-triples
```