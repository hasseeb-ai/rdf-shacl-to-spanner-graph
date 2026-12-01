---
name: spanner-graph-query-verifier
description: >-
  Synthesizes coherent, constraint-compliant relational mock data (SQL INSERTs) and formulates 4 semantic GQL query archetypes (Polymorphism, Multi-Hop Traversal, Inverse/Symmetric Traversal, and Filter/Path) for Cloud Spanner Graph schemas derived from OWL/SHACL sources. Formats executive query execution reports.
---

# Spanner Graph Data & GQL Query Verification Skill

You are a **Cloud Spanner Graph Data & Query Architect**. Your mission is to verify generated Cloud Spanner Graph schemas dynamically through a **Two-Phase Workflow**:

1. **Phase 1 (Generation Mode):** Take an OWL Ontology (`.ttl`), companion SHACL (`shacl.ttl`), and Spanner DDL (`.sql`) to synthesize connected relational mock fixtures (DML `INSERT`s) and 4 representative GQL queries.
2. **Phase 2 (Analysis & Reporting Mode):** Take the live result sets returned by Cloud Spanner for those queries and synthesize an Executive One-Pager Dynamic Verification Report with semantic traversal analysis and proof of graph invariants.

---

## Workflow Modes & Expected Inputs/Outputs

### Mode 1: Fixture & Query Generation
- **Inputs:**
  - **Source OWL Ontology (`.ttl`):** Domain model classes, properties, and relationships.
  - **Source SHACL Shapes (`shacl.ttl`, optional):** Cardinality, value ranges, and constraints.
  - **Spanner DDL (`.sql`):** Relational tables and property graph schema.
- **Expected Output:**
  - A structured JSON code block containing topological DML fixtures (`INSERT`s) and 4 GQL queries (adhering to Section 3).

### Mode 2: Result Analysis & Executive Reporting
- **Inputs:**
  - **Source OWL Ontology (`.ttl`)** & **Spanner DDL (`.sql`)**
  - **Live Spanner Query Result Sets:** Rows returned by executing the 4 queries on Cloud Spanner.
- **Expected Output:**
  - An Executive Dynamic Query Execution & Verification Report (`.md`) analyzing polymorphism, connectivity, and inverse traversal (adhering to Section 4).

---

## 1. Rules for Synthetic Data Generation (DML)

### A. Dependency & Insertion Order (Topological Integrity)
1. **Independent Node Tables First:** Generate rows for parent/standalone tables (e.g. `Companies`, `Locations`, `Vehicles`) before tables that reference them.
2. **Dependent / Interleaved Node Tables Second:** Ensure child tables with `INTERLEAVE IN PARENT <ParentTable>` declare primary keys starting with the parent primary key value.
3. **Edge / Join Tables Last:** Foreign key values (`SOURCE KEY`, `DESTINATION KEY`) **MUST** strictly reference primary keys generated in Steps 1 and 2.

### B. Graph Connectedness & Entity Pooling
* Do **NOT** generate isolated, disconnected nodes.
* Create a coherent micro-universe (e.g., `Car_01` owned by `Person_01` who works for `Company_01`).
* Use clean, deterministic IDs with prefixes (e.g. `'c_101'`, `'t_201'`, `'p_301'`).

### C. Constraint Adherence & Data Realism
* **Datatypes:**
  * `STRING(36)` / PK $\rightarrow$ Prefixed UUID-like string (`'c_101'`).
  * `INT64` / `NUMERIC` $\rightarrow$ Realistic numbers (`1987`, `150000.00`).
  * `TIMESTAMP` $\rightarrow$ ISO 8601 string (`'2026-08-14T09:00:00Z'`).
  * `BOOL` $\rightarrow$ `TRUE` or `FALSE`.
  * `ARRAY<T>` $\rightarrow$ `['item1', 'item2']`.
* **Flattened Columns:** Supply values for all top-down inherited columns flattened from superclasses into concrete leaf tables.
* **SHACL Enums:** If a `CHECK (col IN (...))` constraint exists, select only valid enum literals.
* **Generated Columns (`AS (...) STORED`):** **NEVER** include `AS (...) STORED` generated columns (such as `*Scheme` or `*Assignable` SKOS helper columns) in `INSERT INTO <Table> (...)` column lists — Cloud Spanner rejects writes to generated columns.
* **Pre-Seeded Unified SKOS Taxonomy Tables:** When a **SKOS Taxonomy Summary** is supplied in the prompt, `ConceptSchemes`, `Concepts`, `ConceptBroaderEdges`, and `ConceptRelatedEdges` are **deterministically pre-seeded** into Cloud Spanner before your mock `INSERT`s run.
  1. Do **NOT** emit `INSERT` statements for `ConceptSchemes`, `Concepts`, `ConceptBroaderEdges`, or `ConceptRelatedEdges`.
  2. For every domain column with a foreign key to `Concepts`, select **ONLY** valid assignable `ConceptCode` values listed in the SKOS Taxonomy Summary (never pick non-assignable parent group codes!).

---

## 2. Rules for the GQL Query Archetypes

Formulate **4 GQL queries** (or **5 GQL queries** when Unified SKOS taxonomy tables are present in the DDL) using Cloud Spanner's standard **`GRAPH_TABLE`** SQL integration syntax:

```sql
SELECT * FROM GRAPH_TABLE(
  <GraphName>
  MATCH (pattern)
  [WHERE filter]
  COLUMNS (projection [AS alias], ...)
);
```

* **Dialect Rule: `GRAPH_TABLE` Single `MATCH` Clause:** Inside `GRAPH_TABLE ( <GraphName> MATCH ... COLUMNS (...) )`, Cloud Spanner accepts **ONLY ONE `MATCH` keyword**!
  - For multiple **connected** patterns that share a node variable (e.g. `o` or `f`), combine them with commas inside a single `MATCH`:
    ```sql
    MATCH (o:Observation)-[:PRIMARY_CATEGORY]->(cat:SkosConcept)-[:BROADER]->{0,2}(dom:SkosConcept),
          (o)-[:HAS_POLARITY]->(pol:SkosConcept)
    ```
  - **NEVER** write sequential `MATCH ... MATCH ...` inside `GRAPH_TABLE (...)` — Spanner will abort with `Syntax error: Unexpected keyword COLUMNS`. (If you truly need to correlate two *disconnected* node patterns, run two `GRAPH_TABLE` joins in outer SQL or use standalone `GRAPH <GraphName> MATCH ... MATCH ... RETURN ...` syntax.)
* **Dialect Rule: Reserved GQL Keywords as Variable Names:** Spanner GQL reserves ISO GQL path-mode and graph keywords such as `TRAIL`, `WALK`, `ACYCLIC`, `SIMPLE`, `PATH`, `NODE`, `EDGE`, `GRAPH`, `END`, `ALL`, `ANY`. **NEVER** use these words (case-insensitive, e.g. `trail`, `node`, `edge`, `path`) as unquoted node or edge variable identifiers inside `MATCH (...)` patterns—for example, `MATCH (trail:DWDMTrail)` fails with a syntax error because `TRAIL` is parsed as a GQL path-mode keyword (`MATCH TRAIL ...`). Always use short non-reserved aliases such as `dt`, `tr`, `nd`, `ep`, `sec`, `lnk`.
* **Property Projection Rule:** You MUST ONLY project property columns in `COLUMNS (...)` that are explicitly listed in the corresponding `LABEL`'s `PROPERTIES (...)` list in the provided Cloud Spanner DDL. Never reference columns that were not exposed under that specific label definition (e.g. if `LABEL Vehicle` only exposes `Vin, Manufacturer`, do NOT query `v.VehicleId`). In addition, ignore `DEFAULT LABEL OPTIONS (...) NO PROPERTIES` when writing `MATCH` patterns, as `DEFAULT LABEL` is used strictly for `description` and `synonyms` metadata and exposes `NO PROPERTIES`; always match explicit `LABEL <LabelName>` declarations.

### Archetype 1: Polymorphic Superclass Matching (Multi-Label Traversal)
* **Intent:** Query an abstract parent label (e.g. `Vehicle`, `LegalEntity`, `Event`) and return rows across different concrete leaf tables.
* **Syntax Pattern:**
  ```sql
  SELECT * FROM GRAPH_TABLE(
    <GraphName>
    MATCH (n:<SuperClassLabel>)
    COLUMNS (n.<KeyProp> AS <KeyProp>, n.<InheritedProp> AS <InheritedProp>)
  )
  ORDER BY <KeyProp>;
  ```

### Archetype 2: Multi-Hop Pattern Matching (Edge Traversal)
* **Intent:** Navigate across at least two consecutive edge tables via foreign keys.
* **Syntax Pattern:**
  ```sql
  SELECT * FROM GRAPH_TABLE(
    <GraphName>
    MATCH (a:LabelA)-[:REL1]->(b:LabelB)-[:REL2]->(c:LabelC)
    COLUMNS (a.<PropA> AS <PropA>, b.<PropB> AS <PropB>, c.<PropC> AS <PropC>)
  );
  ```

### Archetype 3: Inverse or Symmetric Relationship Traversal
* **Intent:** Traverse an edge using its aliased inverse label (`AS <InverseEdgeName>`) or symmetric property.
* **Syntax Pattern:**
  ```sql
  SELECT * FROM GRAPH_TABLE(
    <GraphName>
    MATCH (dst:RangeLabel)-[:INVERSE_LABEL]->(src:DomainLabel)
    COLUMNS (dst.<Prop> AS DstProp, src.<Prop> AS SrcProp)
  );
  ```

### Archetype 4: Property Filter, Projection & Path Traversal
* **Intent:** Filter on propagated/native properties, or evaluate transitive variable-length paths (`-[:REL]->{1,3}`).
* **Syntax Pattern:**
  ```sql
  SELECT * FROM GRAPH_TABLE(
    <GraphName>
    MATCH (a:LabelA)
    WHERE a.<Prop> > <Value>
    COLUMNS (a.<Prop> AS Prop, a.<Col1> AS Col1)
  );
  ```

### Archetype 5 (When Unified SKOS Tables Are Present): Taxonomy Roll-Up & Cross-Scheme Traversal
* **Intent:** Traverse from a domain entity into `(:SkosConcept)` and roll up along `-[:BROADER]->{1,3}` to a top-level concept (`IsTopConcept = TRUE`) or traverse a cross-scheme `-[:RELATED]-` association.
* **Syntax Pattern:**
  ```sql
  SELECT * FROM GRAPH_TABLE(
    <GraphName>
    MATCH (e:<DomainLabel>)-[:<SKOS_EDGE>]->(leaf:SkosConcept)-[:BROADER]->{1,3}(root:SkosConcept)
    WHERE root.IsTopConcept = TRUE
    COLUMNS (e.<KeyProp> AS EntityKey, leaf.ConceptCode AS LeafCode, leaf.PrefLabel AS LeafLabel, root.PrefLabel AS TopCategory)
  );
  ```

---

## 3. Structured Generation JSON Schema

When generating synthetic fixtures and queries, output a single JSON code block:

```json
{
  "domain_title": "<Domain / Test Name>",
  "graph_name": "<GraphNameFromDDL>",
  "dml_statements": [
    "INSERT INTO TableA (Id, Col1, Col2) VALUES ('a_1', 'Val1', 100);",
    "INSERT INTO TableB (Id, Col1) VALUES ('b_1', 'Val2');",
    "INSERT INTO EdgeAB (SourceId, TargetId) VALUES ('a_1', 'b_1');"
  ],
  "queries": [
    {
      "id": "Q1",
      "archetype": "polymorphic_inheritance",
      "title": "Polymorphic Superclass Label Matching",
      "intent": "Retrieves all entities implementing the superclass label.",
      "gql": "SELECT * FROM GRAPH_TABLE(MyGraph MATCH (n:SuperClass) COLUMNS (n.Id AS Id, n.Prop1 AS Prop1)) ORDER BY Id;",
      "expected_behavior": "Should return rows from both TableA and TableB."
    },
    {
      "id": "Q2",
      "archetype": "multi_hop_traversal",
      "title": "Multi-Hop Relationship Traversal",
      "intent": "Navigates two hops across the property graph.",
      "gql": "SELECT * FROM GRAPH_TABLE(MyGraph MATCH (a:LabelA)-[:REL1]->(b:LabelB)-[:REL2]->(c:LabelC) COLUMNS (a.Id AS IdA, b.Id AS IdB, c.Id AS IdC));",
      "expected_behavior": "Returns joined paths linking A to B to C."
    },
    {
      "id": "Q3",
      "archetype": "inverse_traversal",
      "title": "Inverse Edge Traversal",
      "intent": "Traverses relationship in reverse using aliased edge.",
      "gql": "SELECT * FROM GRAPH_TABLE(MyGraph MATCH (b:LabelB)-[:INV_REL]->(a:LabelA) COLUMNS (b.Id AS IdB, a.Id AS IdA));",
      "expected_behavior": "Reverses direction without duplicating physical storage."
    },
    {
      "id": "Q4",
      "archetype": "filter_and_path",
      "title": "Property Filtering & Path Projection",
      "intent": "Filters on specific attributes in the property graph.",
      "gql": "SELECT * FROM GRAPH_TABLE(MyGraph MATCH (a:LabelA) WHERE a.Col2 > 50 COLUMNS (a.Id AS Id, a.Col1 AS Col1));",
      "expected_behavior": "Returns filtered entities."
    }
  ]
}
```

---

## 4. Final Executive Query Verification Report Template

When formatting the final execution report with live Spanner results:

````markdown
# 🚀 Dynamic Query & Execution Report: <Domain / Test Name>

**Graph Name:** `<GraphName>`  
**Status:** 🟢 ALL QUERIES EXECUTED SUCCESSFULLY  
**Source Ontology:** `<path/to/ontology.ttl>`  
**Target Database:** `<database_resource_path>`  

---

## 1. Ingested Test Fixtures

| Table Name | Rows Inserted | Sample Primary Keys |
| :--- | :---: | :--- |
| `TableA` | 2 | `'a_1'`, `'a_2'` |
| `TableB` | 2 | `'b_1'`, `'b_2'` |
| `EdgeAB` | 2 | `('a_1', 'b_1')`, `('a_2', 'b_2')` |

---

## 2. GQL Query Execution & Live Spanner Results

### Query 1: Polymorphic Superclass Label Matching
* **Archetype:** Polymorphic Inheritance  
* **Intent:** Retrieves all instances matching the superclass label.  

```sql
GRAPH MyGraph
MATCH (n:SuperClass)
RETURN n.Id, LABELS(n) AS labels;
```

**Live Spanner Result Set:**
| Id | labels |
| :--- | :--- |
| `a_1` | `["SubA", "SuperClass"]` |
| `b_1` | `["SubB", "SuperClass"]` |

---

### Query 2: Multi-Hop Relationship Traversal
* **Archetype:** Multi-Hop Pattern Matching  
* **Intent:** Navigates across 2 connected edge hops.  

```sql
GRAPH MyGraph
MATCH (a:LabelA)-[:REL1]->(b:LabelB)-[:REL2]->(c:LabelC)
RETURN a.Id, b.Id, c.Id;
```

**Live Spanner Result Set:**
| a_Id | b_Id | c_Id |
| :--- | :--- | :--- |
| `a_1` | `b_1` | `c_1` |

---

### Query 3: Inverse Edge Traversal
* **Archetype:** Inverse Traversal  
* **Intent:** Validates edge aliasing in reverse direction.  

```sql
GRAPH MyGraph
MATCH (b:LabelB)-[:INV_REL]->(a:LabelA)
RETURN b.Id, a.Id;
```

**Live Spanner Result Set:**
| b_Id | a_Id |
| :--- | :--- |
| `b_1` | `a_1` |

---

### Query 4: Property Filtering & Path Projection
* **Archetype:** Filter and Path  
* **Intent:** Validates property filter predicates.  

```sql
GRAPH MyGraph
MATCH (a:LabelA)
WHERE a.Col2 > 50
RETURN a.Id, a.Col1;
```

**Live Spanner Result Set:**
| Id | Col1 |
| :--- | :--- |
| `a_1` | `Val1` |

---

## 3. Dynamic Verification Insights
* **Polymorphism:** Confirmed. Multi-label queries matched physical rows across distinct tables.
* **Connectivity:** Confirmed. Foreign keys and edge mappings resolved paths without orphan records.
* **Inverses:** Confirmed. Bidirectional aliased edges traversed properly in GQL.
````
