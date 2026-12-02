# rdf-shacl-to-spanner-graph

Translate **RDF/OWL ontologies** (`.ttl`), **SHACL shapes**, and optional **SKOS taxonomies** into **Google Cloud Spanner Property Graph schemas**, generate interactive **HTML semantic validation reports**, ingest **RDF instance triples** (from small local `.ttl`/`.nt` files up to multi-GB `gs://` exports on **Dataproc Serverless Spark**), and verify live **GQL queries**.

```text
1. Schema Translation & Audit               2. Data Ingestion (Local or Spark)       3. Live Graph Verification
OWL / SHACL / SKOS ──► Spanner DDL + HTML   SKOS Seed + RDF Triples ──► Spanner      Spanner Graph ──► GQL Queries
```

Works both as a standalone CLI (`rdf-spanner-translator`) and as an **Antigravity (`agy`) plugin**.

---

## 1. Installation & Setup

```bash
git clone https://github.com/hasseeb-ai/rdf-shacl-to-spanner-graph.git
cd rdf-shacl-to-spanner-graph

python3 -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt
pip install -e . --no-build-isolation
```

*(Optional)* Install the bundled skills and MCP tools into **Antigravity CLI**:
```bash
agy plugin install .
```

### Authentication & Target Environment

- **Google Cloud (Spanner + Vertex AI Gemini in one step):**
  ```bash
  gcloud auth application-default login
  export SPANNER_DATABASE="projects/<PROJECT>/instances/<INSTANCE>/databases/<DATABASE>"
  ```
  *(Optional: set `export GEMINI_API_KEY="your-api-key"` to use Google AI Studio instead of Vertex AI ADC).*

- **Local Spanner Emulator (No GCP project needed):**
  ```bash
  docker run -d -p 9010:9010 -p 9020:9020 gcr.io/cloud-spanner-emulator/emulator
  export SPANNER_EMULATOR_HOST="http://localhost:9020"
  export GEMINI_API_KEY="your-api-key"
  ```

---

## 2. Quickstart (One-Command End-to-End Pipeline)

Translate an ontology, compile & self-correct the DDL on Spanner, generate the HTML semantic report, load RDF triples, and run live GQL verification queries:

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
*(Pass `--emulator` instead of `--database $SPANNER_DATABASE` to run against the local Spanner Emulator. Pass `--taxonomy <skos.ttl>` (repeatable `-x`) to opt into the Unified SKOS 4-table taxonomy pattern.)*

> [!TIP]
> Open generated `.html` validation reports in a browser (e.g., `open output/fintech_report.html` on macOS) to inspect interactive graph diagrams, node/edge mapping tables, and GQL cheatsheets.

---

## 3. Core 3-Step Workflow

### Step 1: Translate & Validate Schema
```bash
# Offline DDL translation only (add --taxonomy/-x to include Unified SKOS tables + deterministic seed SQL):
rdf-spanner-translator translate \
  --input industry_ontologies/fintech/fintech.ttl \
  --shacl industry_ontologies/fintech/shacl.ttl \
  --output output/fintech_schema.sql

# Compile DDL against Spanner (--syntax-only) or generate HTML audit report (--semantic-only):
rdf-spanner-translator validate \
  --input industry_ontologies/fintech/fintech.ttl \
  --ddl output/fintech_schema.sql \
  --database $SPANNER_DATABASE \
  --output output/fintech_report.html
```

#### Optional: SKOS Taxonomies & Controlled Vocabularies (`--taxonomy` / `-x`)
Passing one or more SKOS `.ttl` files via `--taxonomy` (`-x`) activates the **Unified SKOS 4-Table Pattern** (`ConceptSchemes`, `Concepts`, `ConceptBroaderEdges`, `ConceptRelatedEdges`) with scheme-pinned `STORED` generated columns, composite `FOREIGN KEY` constraints (including 3-column `IsAssignable` leaf-only enforcement derived from SHACL), and `SkosConcept` / `BROADER` / `NARROWER` / `RELATED` graph elements:

```bash
# 1. Translate OWL + SHACL + SKOS -> emits DDL + deterministic *_taxonomy_seed.sql (zero LLM calls for seed rows)
rdf-spanner-translator translate \
  --input ontology.ttl --shacl shapes.ttl --taxonomy taxonomies.ttl \
  --output output/domain_schema.sql

# 2. Validate syntax + SKOS invariants + Dimension 8 semantic audit + 5th SKOS roll-up GQL query
rdf-spanner-translator validate \
  --input ontology.ttl --shacl shapes.ttl --taxonomy taxonomies.ttl \
  --ddl output/domain_schema.sql --database $SPANNER_DATABASE

# 3. Seed taxonomy tables deterministically via streaming loader (or pass --taxonomy to load-triples)
rdf-spanner-translator load-sql --sql output/domain_taxonomy_seed.sql --database $SPANNER_DATABASE
```

### Step 2: Load RDF Instance Triples (`load-triples`)
Emits topologically sorted GoogleSQL `INSERT` statements satisfying Cloud Spanner `INTERLEAVE IN PARENT`, cross-table `FOREIGN KEY`, and self-referential hierarchy constraints.

**Local files (`.ttl`, `.nt`, `.rdf`, `.jsonld`):**
```bash
rdf-spanner-translator load-triples \
  --triples industry_ontologies/fintech/triples.ttl \
  --ddl output/fintech_schema.sql \
  --ontology industry_ontologies/fintech/fintech.ttl \
  --shacl industry_ontologies/fintech/shacl.ttl \
  --output-dml output/fintech_dml.sql \
  --database $SPANNER_DATABASE
```
*(Omit `--database` to generate the sorted `.sql` DML file offline. Pass `--taxonomy <skos.ttl>` to deterministically prepend Unified SKOS seed rows ahead of ABox inserts.)*

**Cloud-scale multi-GB N-Triples (`gs://` via Dataproc Serverless Spark):**
When `--triples` is a `gs://` `.nt` URI, the CLI automatically submits a distributed PySpark batch on Dataproc Serverless to compose a single globally sorted `.sql` file in GCS and/or bulk-load directly into Cloud Spanner:
```bash
rdf-spanner-translator load-triples \
  --triples gs://my-rdf-bucket/telco_inventory_export.nt \
  --ddl industry_ontologies/telco_3gpp_nrm/telco_3gpp_nrm_schema.sql \
  --ontology industry_ontologies/telco_3gpp_nrm/telco_3gpp_nrm.ttl \
  --output-dml gs://my-rdf-bucket/output/telco_sorted_dml.sql \
  --database $SPANNER_DATABASE \
  --region europe-west1 \
  --staging-bucket gs://my-rdf-bucket \
  --key-width 512
```

### Step 3: Verify Live GQL Queries
```bash
rdf-spanner-translator validate \
  --input industry_ontologies/fintech/fintech.ttl \
  --ddl output/fintech_schema.sql \
  --database $SPANNER_DATABASE \
  --output output/fintech_queries.md \
  --queries-only
```

### Step 4: Generate & Load Synthetic Graph Data at Scale (`generate-data`)
Given **any** Cloud Spanner Graph DDL file (no OWL/SHACL required), `generate-data` synthesizes a reusable **Domain Generation Blueprint JSON** in 1 Gemini call (or zero LLM calls with `--no-llm` / `--blueprint`), self-heals on Wave #1 against Spanner constraints, and streams zero-orphan connected subgraphs via single-RPC atomic `singleUseTransaction` mutations (`--workers N`, `--target-rows`, `--continuous`, `--output-sql`, and `--export-script` for standalone zero-Gemini customer handoff):
```bash
# 1-shot LLM Blueprint -> parallel zero-orphan Cloud Spanner load + verify + standalone script export
rdf-spanner-translator generate-data \
  --ddl industry_ontologies/aviation_enterprise/aviation_enterprise_schema.sql \
  --database $SPANNER_DATABASE \
  --waves 10 --waves-per-tx 2 --workers 4 \
  --save-blueprint output/aviation_blueprint.json \
  --export-script output/aviation_standalone_loader.py \
  --verify

# Zero-LLM scale-up reusing the cached Blueprint JSON (or run the exported standalone .py directly)
rdf-spanner-translator generate-data \
  --ddl industry_ontologies/aviation_enterprise/aviation_enterprise_schema.sql \
  --blueprint output/aviation_blueprint.json \
  --database $SPANNER_DATABASE \
  --target-rows 100000 --waves-per-tx 5 --workers 8
```

---

## 4. Reference

### CLI Commands

| Command | Purpose |
| :--- | :--- |
| `translate` | Offline translation of OWL `.ttl` + optional SHACL shapes & SKOS taxonomies (`--taxonomy`) into Spanner DDL (+ deterministic `*_taxonomy_seed.sql`). |
| `validate` | Syntax & SKOS invariant check (`--syntax-only`), HTML semantic report (`--semantic-only`), GQL verification (`--queries-only`), or `--mode all`. |
| `load-triples` | Maps RDF triples (+ optional `--taxonomy` seed) to sorted GoogleSQL DML (`--output-dml`) and/or loads into Spanner (`local` or `spark` engine). |
| `load-sql` | Streams and compacts pre-generated `.sql` DML files (including `*_taxonomy_seed.sql`) into Cloud Spanner or Emulator in $O(1)$ memory. |
| `generate-data` | Synthesizes a 1-shot LLM (or `--no-llm`) Domain Blueprint from any Spanner DDL and streams zero-orphan atomic synthetic graph waves (`--workers`, `--continuous`, `--output-sql`, `--export-script`, `--verify`). |
| `pipeline` | Automated end-to-end workflow (`translate` $\rightarrow$ self-correcting `validate` $\rightarrow$ `load-triples` $\rightarrow$ GQL queries) with optional `--taxonomy`. Pass `--no-cleanup` to keep temporary `rdf2lpg_*` DBs. |
| `cleanup-databases` | Deletes temporary `rdf2lpg_*` test databases from `$SPANNER_INSTANCE` or `--emulator`. |

*(Run `rdf-spanner-translator <command> --help` for full flag details.)*

### Environment Variables

| Variable | Description |
| :--- | :--- |
| `SPANNER_DATABASE` | Persistent database path (`projects/<P>/instances/<I>/databases/<D>`). Never auto-deleted. |
| `SPANNER_INSTANCE` | Instance path (`projects/<P>/instances/<I>`) used to provision auto-deleted ephemeral test DBs. |
| `GEMINI_API_KEY` | Optional Google AI Studio key (if unset, falls back to Vertex AI via Google Cloud ADC). |
| `GOOGLE_CLOUD_REGION` | Default GCP region for Dataproc Serverless Spark jobs (e.g., `europe-west1`). |
| `SPANNER_EMULATOR_HOST` | Local Spanner Emulator REST endpoint (e.g., `http://localhost:9020`). |

---

## 5. Repository Examples, Benchmarks & Antigravity Skills

- [`industry_ontologies/`](industry_ontologies/) — 15 domain ontologies (Aviation Enterprise with 12 SKOS taxonomies, FinTech, FIBO, Telco 3GPP/TMForum, Healthcare, Supply Chain, DCSA Shipping, Cybersecurity, etc.) with SHACL shapes, RDF triples, verified Spanner schemas, and HTML reports.
- [`evals/ontologies/`](evals/ontologies/) — 23 OWL/SHACL/SKOS feature test suites (inheritance, inverse/symmetric/transitive properties, SHACL `CHECK` constraints, `owl:deprecated` exclusion, Unified SKOS taxonomies, blank nodes, reification).
- [`skills/`](skills/) — Antigravity (`agy`) skills registered by `agy plugin install .`:
  - [`owl-to-spanner-property-graph-translator`](skills/owl-to-spanner-property-graph-translator/SKILL.md) · [`spanner-graph-semantic-validator`](skills/spanner-graph-semantic-validator/SKILL.md) · [`rdf-triples-to-spanner-loader`](skills/rdf-triples-to-spanner-loader/SKILL.md) · [`spanner-graph-query-verifier`](skills/spanner-graph-query-verifier/SKILL.md)

**Running the repository benchmark suites:**
```bash
export SPANNER_INSTANCE="projects/<PROJECT>/instances/<INSTANCE>"
rdf-spanner-translator pipeline --input evals/ontologies/ --instance $SPANNER_INSTANCE
rdf-spanner-translator pipeline --input industry_ontologies/ --instance $SPANNER_INSTANCE --load-companion-triples
```