# rdf-shacl-to-spanner-graph

Translate **RDF/OWL ontologies** (`.ttl`) and **SHACL shapes** into **Google Cloud Spanner Property Graph schemas**, validate semantics, load **RDF instance triples** (`.ttl`, `.nt`, `.rdf`, `.jsonld`), and verify live **GQL queries**. Works both as a standalone CLI (`rdf-spanner-translator`) and as an **Antigravity (`agy`) plugin**.

```text
OWL / SHACL (.ttl) ──► Spanner DDL (.sql) ──► HTML Validation Report ──► Load RDF Triples ──► Live GQL Queries
     translate              validate                 validate              load-triples          validate
```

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

*(Optional)* To also install the skills and MCP tools into **Antigravity CLI**:
```bash
agy plugin install .
```

### Authentication
Set your Gemini API key (or rely on Vertex AI via Google Cloud ADC):
```bash
export GEMINI_API_KEY="your-api-key"
```

Choose **one** Spanner target:
- **Google Cloud Spanner:** Authenticate once with `gcloud auth application-default login`, then set either:
  ```bash
  export SPANNER_DATABASE="projects/<PROJECT>/instances/<INSTANCE>/databases/<DATABASE>"  # Existing database
  export SPANNER_INSTANCE="projects/<PROJECT>/instances/<INSTANCE>"                       # Ephemeral test DBs
  ```
- **Local Spanner Emulator (No GCP project needed):**
  ```bash
  docker run -d -p 9010:9010 -p 9020:9020 gcr.io/cloud-spanner-emulator/emulator
  export SPANNER_EMULATOR_HOST="http://localhost:9020"
  ```

---

## 2. Quickstart (End-to-End Pipeline)

Run translation, DDL compilation, HTML semantic audit, RDF triple loading, and live GQL query verification in a single command:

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
*(Pass `--emulator` instead of `--database $SPANNER_DATABASE` to run entirely against the local Spanner Emulator.)*

> [!TIP]
> Open generated `.html` validation reports locally in your browser (e.g., `open output/fintech_report.html` on macOS) to view interactive Mermaid topology diagrams, mapping matrices, and GQL cheatsheets.

---

## 3. Step-by-Step Workflows

### Step 1: Translate Ontology to Spanner Graph DDL
Generates relational `CREATE TABLE` statements and logical `CREATE PROPERTY GRAPH` DDL offline.
```bash
rdf-spanner-translator translate \
  --input industry_ontologies/fintech/fintech.ttl \
  --shacl industry_ontologies/fintech/shacl.ttl \
  --output output/fintech_schema.sql
```

### Step 2: Validate Schema (Syntax, Semantics, or Live GQL)
Run all checks together (`--mode all`, the default) or run individual stages:
```bash
# 1. Compile DDL against Spanner or Emulator only:
rdf-spanner-translator validate \
  --ddl output/fintech_schema.sql \
  --database $SPANNER_DATABASE \
  --syntax-only

# 2. Generate the standalone HTML semantic audit & developer guide offline:
rdf-spanner-translator validate \
  --input industry_ontologies/fintech/fintech.ttl \
  --ddl output/fintech_schema.sql \
  --output output/fintech_report.html \
  --semantic-only

# 3. Execute 4 semantic GQL query archetypes against loaded data:
rdf-spanner-translator validate \
  --input industry_ontologies/fintech/fintech.ttl \
  --ddl output/fintech_schema.sql \
  --database $SPANNER_DATABASE \
  --output output/fintech_queries.md \
  --queries-only
```

### Step 3: Load RDF Instance Triples (`load-triples`)
Maps RDF triples (`.ttl`, `.nt`, `.rdf`, `.jsonld`) to physical node/edge tables and emits topologically sorted GoogleSQL `INSERT` statements that satisfy Cloud Spanner `INTERLEAVE IN PARENT` and `FOREIGN KEY` constraints.

**Local files (Small / Medium datasets):**
```bash
rdf-spanner-translator load-triples \
  --triples industry_ontologies/fintech/triples.ttl \
  --ddl output/fintech_schema.sql \
  --ontology industry_ontologies/fintech/fintech.ttl \
  --shacl industry_ontologies/fintech/shacl.ttl \
  --output-dml output/fintech_dml.sql \
  --database $SPANNER_DATABASE
```
*(Omit `--database` to generate the sorted `.sql` DML file offline without connecting to Spanner.)*

**Cloud-scale multi-GB N-Triples (`gs://` via Dataproc Serverless Spark):**
When given a `gs://` `.nt` URI (or `--engine spark`), the CLI automatically runs a distributed PySpark job on Google Cloud Dataproc Serverless to produce a globally sorted GoogleSQL `.sql` file on GCS and/or bulk-load into Cloud Spanner:
```bash
rdf-spanner-translator load-triples \
  --triples gs://my-rdf-bucket/telecom_inventory_export.nt \
  --ddl industry_ontologies/telecom/telecom_schema.sql \
  --ontology industry_ontologies/telecom/telecom.ttl \
  --output-dml gs://my-rdf-bucket/output/telecom_sorted_dml.sql \
  --database $SPANNER_DATABASE \
  --region europe-west1
```

### Step 4: Batch Evaluation & Cleanup
```bash
# Run end-to-end across a folder of ontologies using auto-deleted ephemeral DBs:
rdf-spanner-translator pipeline \
  --input industry_ontologies/ \
  --instance $SPANNER_INSTANCE \
  --load-companion-triples \
  --verify-queries

# Prune any leftover temporary test databases (rdf2lpg_*) on an instance:
rdf-spanner-translator cleanup-databases --instance $SPANNER_INSTANCE
```

---

## 4. Reference

### CLI Commands

| Command | Purpose |
| :--- | :--- |
| `translate` | Offline translation of OWL `.ttl` + optional SHACL shapes into Spanner SQL & Property Graph DDL. |
| `validate` | Syntax compilation (`--syntax-only`), HTML semantic report (`--semantic-only`), GQL verification (`--queries-only`), or `--mode all`. |
| `load-triples` | Converts RDF triples into constraint-ordered GoogleSQL DML (`--output-dml`) and/or loads into Spanner (`local` or `spark` engine). |
| `pipeline` | Automated end-to-end workflow (`translate` $\rightarrow$ `validate` $\rightarrow$ `load-triples` $\rightarrow$ GQL queries) for a file or directory. |
| `cleanup-databases` | Deletes temporary `rdf2lpg_*` test databases from `$SPANNER_INSTANCE` or `--emulator`. |

*(Run `rdf-spanner-translator <command> --help` for full flag details.)*

### Environment Variables

| Variable | Description |
| :--- | :--- |
| `GEMINI_API_KEY` | Google AI Studio API key (falls back to Vertex AI via ADC if unset). |
| `SPANNER_DATABASE` | Persistent database path (`projects/<P>/instances/<I>/databases/<D>`). Never auto-deleted. |
| `SPANNER_INSTANCE` | Spanner instance path (`projects/<P>/instances/<I>`) for automated ephemeral test databases. |
| `SPANNER_EMULATOR_HOST` | Local Spanner Emulator REST endpoint (e.g., `http://localhost:9020`). |

---

## 5. Repository Structure & Antigravity Skills

- [`industry_ontologies/`](industry_ontologies/) — 14 end-to-end domain ontologies (FinTech, Telecom, Healthcare, Supply Chain, Cybersecurity, etc.) with SHACL shapes, sample RDF triples, generated schemas, and HTML reports.
- [`evals/ontologies/`](evals/ontologies/) — 19 targeted OWL/SHACL feature test cases (inheritance, inverse properties, blank nodes, reification, symmetric/transitive edges).
- [`skills/`](skills/) — Specialized Antigravity (`agy`) agent skills registered by `agy plugin install .`:
  - [`owl-to-spanner-property-graph-translator`](skills/owl-to-spanner-property-graph-translator/SKILL.md) — OWL/SHACL to Spanner DDL translation rules.
  - [`spanner-graph-semantic-validator`](skills/spanner-graph-semantic-validator/SKILL.md) — 7-dimension semantic audit and HTML guide generator.
  - [`rdf-triples-to-spanner-loader`](skills/rdf-triples-to-spanner-loader/SKILL.md) — ABox RDF triples to Spanner relational/graph loader.
  - [`spanner-graph-query-verifier`](skills/spanner-graph-query-verifier/SKILL.md) — GQL query synthesis and live execution verifier.