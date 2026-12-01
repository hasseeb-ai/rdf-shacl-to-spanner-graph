---
name: owl-to-spanner-property-graph-translator
description: >-
  Translates OWL Ontologies (Turtle .ttl syntax) and SHACL shapes into Google Cloud Spanner schemas comprising Physical Relational DDL (CREATE TABLE) and Logical Labeled Property Graph DDL (CREATE PROPERTY GRAPH), strictly enforcing OWL inheritance rules, inverse properties, and property domain/range propagation.
---

# OWL to Google Cloud Spanner Schema Translator

Guides the translation of OWL Ontologies (Turtle `.ttl` format) and optional SHACL shapes into a production-grade Google Cloud Spanner schema, including physical relational SQL DDL and a GQL-compliant property graph schema.

## Expected Input

- **OWL Ontology Definition:** An OWL ontology written in Turtle (`.ttl`) syntax containing classes, class hierarchies, restrictions, and properties.
- **SHACL Shapes Definition (Optional):** A companion SHACL file (`shacl.ttl`) defining structural constraints, cardinalities, targets, and property paths.
- **SKOS Taxonomies Definition (Optional):** Companion SKOS vocabulary file(s) (`taxonomies.ttl` or a compact SKOS scheme summary) defining `skos:ConceptScheme`, `skos:Concept`, `skos:broader`, and cross-scheme associations (`skos:related`, `*Match`).

## Expected Output

- **Physical Relational Schema:** Production-grade GoogleSQL `CREATE TABLE` statements implementing a Table-Per-Concrete-Class pattern with flattened inheritance properties.
- **Logical Property Graph Schema:** A GoogleSQL `CREATE PROPERTY GRAPH` statement mapping nodes and edges with multi-label hierarchies and GQL-compliant graph semantics.

---

## Inheritance Validation & Reasoning Matrix

Before generating any DDL, evaluate all OWL class hierarchies, properties, and constraints against the following **OWL-to-Relational Inheritance Rules**:

| Target Construct | Rule Direction | Inheritance & DDL Generation Behavior | Valid? | DDL / Graph Schema Action |
| :--- | :--- | :--- | :---: | :--- |
| **Datatype Property** | **Top-Down** *(Parent -> Subclass)* | Properties defined at a superclass level (`rdfs:domain SuperClass`) automatically propagate to **ALL** concrete subclass tables. | **YES** | Flatten column into all descendant leaf class tables. |
| **Datatype Property** | **Bottom-Up** *(Subclass -> Parent)* | Properties defined on a subclass (`rdfs:domain SubClass`) must **NOT** be elevated or applied to parent or sibling class tables. | **NO** | Keep column strictly inside the target subclass table. |
| **Object Property** | **Top-Down (Domain)** *(Parent -> Subclass)* | Any subclass of a property's domain inherits the relationship. | **YES** | Create foreign keys / edges for all subclass tables of the domain. |
| **Object Property** | **Top-Down (Range)** *(Parent -> Subclass)* | Foreign keys / edges can point to any subclass table of the target range. | **YES** | Allow FK/Edge constraints targeting concrete subclass tables of the range. |
| **Object Property** | **Bottom-Up (Domain)** *(Subclass -> Parent)* | Do **NOT** allow parent classes or sibling classes to inherit sub-domain relationships. | **NO** | Restrict FK columns / Edges strictly to the designated subclass tables. |
| **Object Property** | **Bottom-Up (Range)** *(Subclass -> Parent)* | Do **NOT** expand the target range of a specific relationship to generic parent classes. | **NO** | Enforce FK / Edge target strictness to the specified subclass table(s). |
| **Inverse Property** | **`owl:inverseOf`** | Swaps Domain and Range (`Domain(P1) = Range(P2)`). Reversible semantic link between entities. | **YES** | Store physically in ONE relational table/FK; map bidirectional GQL edge patterns in Property Graph DDL. |
| **Subproperty** | **Narrow -> Broad** | If `P_sub subPropertyOf P_parent`, asserting `P_sub` implies `P_parent`. | **YES** | Map `P_sub` physically. Expose both `LABEL P_sub` and `LABEL P_parent` on the edge in Property Graph DDL. |
| **Subproperty** | **Broad -> Narrow** | Asserting a parent property does **NOT** imply child subproperties. | **NO** | Do NOT attach child subproperty labels to generic parent property edges. |

### Golden Execution Rules for Inheritance

1. **Top-Down Propagation (Crucial for Flattened Table-Per-Concrete-Class):**
   - For every concrete leaf class table, compute the transitive closure of all its superclasses (`rdfs:subClassOf+`).
   - Every `owl:DatatypeProperty` whose `rdfs:domain` matches any superclass in that chain **MUST** be included as a physical column in that subclass table.
   - **Union Domains (`owl:unionOf`):** When `rdfs:domain` is defined as an `owl:unionOf`, apply top-down property propagation to the descendant leaf tables of **every** class member in the union.
2. **Subproperty Label Accumulation (Property Graph):**
   - When an `EDGE TABLE` represents a subproperty (e.g., `ex:ownsHome rdfs:subPropertyOf ex:livesIn`), it **MUST** declare `LABEL` clauses for the subproperty AND all parent properties up the subproperty hierarchy (e.g., `LABEL OWNS_HOME ... LABEL LIVES_IN ... LABEL ASSOCIATED_WITH_BUILDING ...`).
3. **Strict Domain/Range Boundary Validation:**
   - Never place a column in a physical table unless the table's corresponding class is equal to or a subclass of the property's `rdfs:domain`.
4. **Inverse Property Deduplication (`owl:inverseOf`):**
   - When encountering `P1 owl:inverseOf P2`, generate a single physical relational foreign key column or relational edge table for `P1`.
   - In Property Graph DDL, define `P1` with `SOURCE KEY` pointing to `Domain(P1)` and `DESTINATION KEY` pointing to `Range(P1)`. Define a mirrored edge mapping for `P2` using the SAME physical table with inverted `SOURCE KEY` and `DESTINATION KEY` clauses (`PersonHomes AS HomeOccupants`).
5. **Multiple Inheritance Disambiguation:**
   - If a subclass inherits from multiple superclasses that introduce properties with identical local names (e.g., `ex:value`), qualify physical column names using the defining class prefix (e.g., `Asset_Value`, `Assessment_Value`) to prevent column collisions during superclass flattening.
6. **Exclude Deprecated OWL Terms (`owl:deprecated true`):**
   - Any `owl:Class`, `owl:ObjectProperty`, or `owl:DatatypeProperty` annotated with `owl:deprecated true` (or `"true"^^xsd:boolean`) **MUST BE EXCLUDED** from both the physical relational DDL (do **NOT** create tables, columns, foreign keys, or `CHECK` constraints for deprecated terms) AND the logical `CREATE PROPERTY GRAPH` definition (do **NOT** emit `NODE TABLES`, `EDGE TABLES`, or `PROPERTIES (...)` entries for deprecated terms).
   - Materialize **only** the active replacement property or relationship (e.g., `isoAlpha3CountryCode` instead of deprecated `isoCountryCode3`, `organisationName` instead of deprecated `airlineName`/`allianceName`/`partnerName`, `*TimeUtc` + UTC offsets instead of deprecated `*TimeLocal`, and active object-property edges like `ISSUED_BY_COUNTRY` / `AT_OUTLET` instead of deprecated string columns like `issuingCountryCode` / `storeName` / `terminalCode`).
7. **Omit Universal Root `Thing` Label (`owl:Thing` / ontology root `:Thing`):**
   - Do **NOT** emit `LABEL Thing` on `NODE TABLES` for `owl:Thing` or an ontology-wide universal root class named `Thing` (e.g., `ex:Thing`, `core:Thing`).
   - Retain all meaningful domain and mid-tier superclass labels (e.g., `LABEL Organisation`, `LABEL Agent`, `LABEL Event`, `LABEL Place`, `LABEL Document`, `LABEL Entity`), while relying on native GQL unlabeled variables (`MATCH (n)`) for universal node matching — preventing costly full-graph `UNION ALL` scans, text-to-GQL fan-out traps, and hub clutter in graph diagrams.
8. **Zero Orphan Object-Property Reference Columns (100% `EDGE TABLES` Coverage):**
   - Every physical reference column materialized for an active `owl:ObjectProperty` — **including** self-references (e.g., `SubsidiaryOfOrganisationId`) and references to concrete superclasses (e.g., `OwnedByOrganisationId`, `OwnedOrLeasedByOrganisationId`, `AttributedToOrganisationId`) where a SQL `FOREIGN KEY` constraint may be omitted for polymorphism — **MUST** have a corresponding `EDGE TABLE` mapping in `CREATE PROPERTY GRAPH` (targeting at minimum the concrete base table, e.g., `REFERENCES Organisations (OrganisationId)`).
   - Never leave an active `owl:ObjectProperty` column unexposed in `EDGE TABLES`.

---

## Mapping Strategy

1. **Class Taxonomy to Spanner Table Mapping:**
   - **Table-Per-Concrete-Class Design:** Map each concrete leaf `owl:Class` to a dedicated physical Spanner table. Superclass properties (`rdfs:subClassOf`) are flattened directly into child tables as physical columns (per the Top-Down Propagation Rule).
   - **Primary Key Generation Fallback:** If an explicit primary key property is not defined in the ontology or SHACL shape, automatically generate a surrogate primary key column named `<TableName>Id STRING(36) NOT NULL` (UUID format) for every concrete table.
   - **Disjointness (`owl:disjointWith`):** Enforced via physical separation into distinct SQL tables with independent primary key spaces, guaranteeing non-overlap.
   - **Equivalent Classes (`owl:equivalentClass`):** Represent dynamic class rules or threshold expressions as `STORED` Generated Columns in SQL (e.g., `ColumnName AS (Expression) STORED`).
   - **Multi-Label Class Hierarchies:** Model class inheritance in the Property Graph by attaching multiple `LABEL` declarations to a `NODE TABLE` representing the domain class hierarchy chain (e.g., `LABEL SingleFamilyHome LABEL ResidentialBuilding LABEL Building`), excluding universal root `Thing` / `owl:Thing` labels (per Golden Rule 7).

2. **Property Mapping & Hierarchy:**
   - **Localized Property Ranges (`owl:allValuesFrom`):** Enforce range restrictions using explicit foreign key constraints targeting dedicated physical child tables (e.g., `CONSTRAINT FK_Name FOREIGN KEY (...) REFERENCES ChildTable(...)`).
   - **Transitive Properties (`owl:TransitiveProperty`):** Map parent-child hierarchy edges to physical Interleaved Tables (`INTERLEAVE IN PARENT ParentTable ON DELETE CASCADE`). Evaluate paths via GQL variable-length path matching.
   - **Symmetric Properties (`owl:SymmetricProperty`):** Store single directional rows in relational storage; traverse bidirectionally in GQL queries.
   - **Inverse Properties (`owl:inverseOf`):** Store physically in one direction; map both directional edges in `EDGE TABLES` using reversed source/destination key mappings on the same physical table:
     ```sql
     -- Physical Table (Single Storage Direction)
     CREATE TABLE PersonHomes (
       PersonId STRING(36) NOT NULL,
       BuildingId STRING(36) NOT NULL,
       CONSTRAINT FK_Person FOREIGN KEY (PersonId) REFERENCES Persons (PersonId),
       CONSTRAINT FK_Building FOREIGN KEY (BuildingId) REFERENCES SingleFamilyHomes (BuildingId)
     ) PRIMARY KEY (PersonId, BuildingId);

     -- Property Graph (Inverse Edge Declarations)
     EDGE TABLES (
       -- Forward Edge: Person -> livesIn -> SingleFamilyHome
       PersonHomes
         SOURCE KEY (PersonId) REFERENCES Persons (PersonId)
         DESTINATION KEY (BuildingId) REFERENCES SingleFamilyHomes (BuildingId)
         LABEL LIVES_IN,
       -- Inverse Edge: SingleFamilyHome -> isHomeTo -> Person
       PersonHomes AS HomeOccupants
         SOURCE KEY (BuildingId) REFERENCES SingleFamilyHomes (BuildingId)
         DESTINATION KEY (PersonId) REFERENCES Persons (PersonId)
         LABEL IS_HOME_TO
     )
     ```

---

## Critical Spanner Graph DDL Rules

To avoid Spanner DDL parser failures, observe the following rules:

1. **Rule 1: Individual Label Binding (Multi-Label Rule):**
   Google Cloud Spanner's DDL parser evaluates property scope clauses strictly per label declaration. A `PROPERTIES (...)` block binds **EXCLUSIVELY** to the single `LABEL` statement immediately preceding it. Unattached preceding labels silently default to `PROPERTIES ALL COLUMNS`, leading to signature mismatch errors.

   - **Incorrect:**
     ```sql
     LABEL HAS_LEGAL_OWNER 
     LABEL HAS_OWNER 
     LABEL HAS_ASSOCIATED_PARTY PROPERTIES (AccountId, PartyId)
     ```
   - **Correct:**
     ```sql
     LABEL HAS_LEGAL_OWNER PROPERTIES (AccountId, Balance, OwnerId) 
     LABEL HAS_OWNER PROPERTIES (AccountId, Balance, OwnerId) 
     LABEL HAS_ASSOCIATED_PARTY PROPERTIES (AccountId, PartyId)
     ```

2. **Rule 2: Shared Label Uniformity Across Tables (Uniform Signature Rule):**
   If a `LABEL` name is declared across multiple edge or node tables, **EVERY** instance of that label MUST expose an identical property signature (identical property names and compatible types).
   - **Abstract Classes & Relationships with No Properties (`NO PROPERTIES`):** If an abstract class (e.g. `SpatialEntity`) or generic parent relationship (e.g. `contains`) has no datatype attributes, declare `NO PROPERTIES` for that label on every table. This guarantees a uniform empty signature `{}`.
   - **Reserved GoogleSQL Keywords in Labels (Backtick Escaping):** If an OWL class or relationship name is a GoogleSQL reserved keyword (e.g. `CONTAINS`, `GROUP`, `ORDER`, `FILTER`, `RANGE`, `PATH`), you **MUST enclose the label in backticks** (e.g. ``LABEL `CONTAINS` NO PROPERTIES``).
   - **Property Name Alignment via `AS`:** When different tables possess actual attributes that should be unified under a shared label with different underlying column names, use `PROPERTIES (column AS property_name)` to align them into an identical property name.

   - **Correct (Abstract Classes & Subproperties with `NO PROPERTIES` and Backticks):**
     ```sql
     -- Node Tables
     Buildings LABEL Building PROPERTIES (BuildingId, BuildingName) LABEL SpatialEntity NO PROPERTIES,
     Apartments LABEL Apartment PROPERTIES (ApartmentId, ApartmentNumber, LocatedOnFloor) LABEL SpatialEntity NO PROPERTIES

     -- Edge Tables (with backtick escaped reserved keyword `CONTAINS`)
     BuildingApartments LABEL BUILDING_CONTAINS_APARTMENT NO PROPERTIES LABEL `CONTAINS` NO PROPERTIES,
     StateCities LABEL STATE_CONTAINS_CITY NO PROPERTIES LABEL `CONTAINS` NO PROPERTIES
     ```

   - **Correct (Concrete Attribute Alignment via `AS`):**
     ```sql
     -- Table A (Person)
     LABEL Customer PROPERTIES (CONCAT(City, ", ", Country) AS Address)
     LABEL Entity PROPERTIES (PersonId AS Id, FullName AS Name)

     -- Table B (Account)
     LABEL Account PROPERTIES (AccountId AS Id, CreateTime)
     LABEL Entity PROPERTIES (AccountId AS Id, NickName AS Name)
     ```

3. **Rule 3: Primary Key Alignment in Interleaved Tables:**
   The primary key of an interleaved child table MUST begin with the exact column name(s) of the parent table's primary key.

   - **Incorrect:** Parent PK is `EntityId`, Child PK is `(ParentEntityId, ChildEntityId)`.
   - **Correct:** Parent PK is `EntityId`, Child PK is `(EntityId, ChildEntityId)`.

4. **Rule 4: Google Cloud Spanner Property Graph Syntax:**
   Google Cloud Spanner Property Graph DDL uses standard SQL/PGQ graph definition syntax:
   - Node tables inside `NODE TABLES` use: `TableName [KEY (KeyCols)] LABEL ... [PROPERTIES ... | NO PROPERTIES]`.
   - Edge tables inside `EDGE TABLES` use: `TableName [KEY (KeyCols)] SOURCE KEY (SrcCols) REFERENCES NodeTable [(NodeKeyCols)] DESTINATION KEY (DstCols) REFERENCES NodeTable [(NodeKeyCols)] LABEL ... [PROPERTIES ... | NO PROPERTIES]`.
   - Do NOT use non-standard clauses like `FROM ... TO ...`.

   - **Incorrect (Non-standard syntax):**
     ```sql
     EDGE TABLES (
       PersonalAccountOwners
         FROM PersonalAccounts KEY (AccountId)
         TO People KEY (PersonId)
         LABEL HAS_OWNER
     );
     ```
   - **Correct (Spanner Graph syntax):**
     ```sql
     EDGE TABLES (
       PersonalAccountOwners
         SOURCE KEY (AccountId) REFERENCES PersonalAccounts (AccountId)
         DESTINATION KEY (PersonId) REFERENCES People (PersonId)
         LABEL HAS_OWNER
     );
     ```
   - **Correct:**
     ```sql
     CREATE PROPERTY GRAPH FintechGraph
       NODE TABLES (
         People
           LABEL Person PROPERTIES (PersonId, Name)
       )
       EDGE TABLES (
         PersonalAccountOwners
           SOURCE KEY (AccountId) REFERENCES PersonalAccounts (AccountId)
           DESTINATION KEY (PersonId) REFERENCES People (PersonId)
           LABEL HAS_OWNER
       );
     ```

5. **Rule 5: Edge Table Name Uniqueness (Aliasing):**
   If a physical relational table is used to define multiple edge tables in `EDGE TABLES` block of a `CREATE PROPERTY GRAPH` statement, each mapping must be named uniquely. Use the `AS` keyword to alias them uniquely.

   - **Incorrect:**
     ```sql
     EDGE TABLES (
       PersonalAccountOwners
         SOURCE KEY (AccountId) REFERENCES PersonalAccounts (AccountId)
         DESTINATION KEY (PersonId) REFERENCES People (PersonId)
         LABEL HAS_OWNER,
       PersonalAccountOwners
         SOURCE KEY (AccountId) REFERENCES PersonalAccounts (AccountId)
         DESTINATION KEY (SignatoryId) REFERENCES People (PersonId)
         LABEL HAS_SIGNATORY
     )
     ```
   - **Correct:**
     ```sql
     EDGE TABLES (
       PersonalAccountOwners
         SOURCE KEY (AccountId) REFERENCES PersonalAccounts (AccountId)
         DESTINATION KEY (PersonId) REFERENCES People (PersonId)
         LABEL HAS_OWNER,
       PersonalAccountOwners AS PersonalAccountSignatories
         SOURCE KEY (AccountId) REFERENCES PersonalAccounts (AccountId)
         DESTINATION KEY (SignatoryId) REFERENCES People (PersonId)
         LABEL HAS_SIGNATORY
     )
     ```

6. **Rule 6: Strict Name Resolution in SQL Views:**
   Google Cloud Spanner uses a strict name resolution mode. When referencing columns inside a SQL view's `SELECT`, `JOIN`, or `WHERE` clauses, always qualify the columns with their table name or table alias. Do not reference bare select-list aliases inside a `WHERE` clause of the same query block.

   - **Incorrect:**
     ```sql
     CREATE VIEW HighValueLoans SQL SECURITY INVOKER AS
     SELECT 
       LoanId,
       loanAmount AS amount,
       interestRate
     FROM Loans
     WHERE amount > 1000000;
     ```
   - **Correct:**
     ```sql
     CREATE VIEW HighValueLoans SQL SECURITY INVOKER AS
     SELECT 
       l.LoanId,
       l.loanAmount AS amount,
       l.interestRate
     FROM Loans l
     WHERE l.loanAmount > 1000000;
     ```

7. **Rule 7: Spanner Generated Column Syntax:**
   Always declare Spanner generated columns using the syntax: `<ColumnName> <DataType> AS (<Expression>) STORED`. Do NOT use standard SQL's `GENERATED ALWAYS AS` syntax, which is not supported in GoogleSQL.

   - **Incorrect:**
     ```sql
     CREATE TABLE Loans (
       LoanId STRING(36) NOT NULL,
       LoanAmount NUMERIC,
       IsSignificant BOOL GENERATED ALWAYS AS (LoanAmount > 10000000) STORED
     ) PRIMARY KEY (LoanId);
     ```
   - **Correct:**
     ```sql
     CREATE TABLE Loans (
       LoanId STRING(36) NOT NULL,
       LoanAmount NUMERIC,
       IsSignificant BOOL AS (LoanAmount > 10000000) STORED
     ) PRIMARY KEY (LoanId);
     ```

8. **Rule 8: Table-Per-Concrete-Class Pattern (Flattening Superclasses):**
   Do not generate physical relational tables for abstract or non-leaf superclasses. All inherited properties must be flattened directly as physical columns into the concrete leaf class tables. This ensures every node table maps directly to a physical table with a native `PRIMARY KEY`, avoiding complex SQL `JOIN` views.

   - **Incorrect (Normalized / Parent-Child tables):**
     ```sql
     CREATE TABLE Users (
       UserId STRING(36) NOT NULL,
       UserName STRING(MAX)
     ) PRIMARY KEY (UserId);

     CREATE TABLE Customers (
       UserId STRING(36) NOT NULL, -- Superclass property 'UserName' is missing!
     ) PRIMARY KEY (UserId),
       INTERLEAVE IN PARENT Users ON DELETE CASCADE;
     ```
   - **Correct (Flattened Concrete class):**
     ```sql
     CREATE TABLE Customers (
       UserId STRING(36) NOT NULL,
       UserName STRING(MAX) -- Flattened directly into the concrete subclass table
     ) PRIMARY KEY (UserId);
     ```

9. **Rule 9: View-Based Node Table Keys:**
   If a node table is mapped to a SQL View rather than a physical table, you **must** explicitly specify the `KEY (<column>)` clause. To ensure Spanner can verify key uniqueness:
   1. Avoid complex `JOIN` operations on the key column inside the view.
   2. Ensure the key column corresponds directly to the `PRIMARY KEY` of a single underlying physical table.

   - **Incorrect:**
     ```sql
     NODE TABLES (
       v_Facilities -- Error: views do not have primary keys in database schema
         LABEL Facility PROPERTIES (LocationId, FacilityName)
     )
     ```
   - **Correct:**
     ```sql
     NODE TABLES (
       v_Facilities KEY (LocationId) -- Declares the verifiable unique key column
         LABEL Facility PROPERTIES (LocationId, FacilityName)
     )
     ```

10. **Rule 10: Property Graph Table and Label Separation:**
    In `NODE TABLES` and `EDGE TABLES` blocks:
    1. Separate different table mappings using commas.
    2. Do **not** use commas to separate multiple `LABEL` declarations within the exact same table mapping.

    - **Incorrect:**
      ```sql
      Customers
        LABEL Customer PROPERTIES (UserId), -- Error: Comma here is invalid
        LABEL User PROPERTIES (UserId),
      Merchants
        ...
      ```
    - **Correct:**
      ```sql
      Customers
        LABEL Customer PROPERTIES (UserId)  -- No comma here
        LABEL User PROPERTIES (UserId),     -- Comma separates different tables (Customers -> Merchants)
      Merchants
        ...
      ```

11. **Rule 11: GoogleSQL Reserved Keywords & Mandatory Backtick Escaping:**
    GoogleSQL keywords cannot be used as identifiers unless enclosed by backtick (`) characters. If any table name, column name, property graph name, node label, edge table alias, or property name matches any of the following reserved keywords (case-insensitively), it **MUST** be enclosed in backticks (e.g. ``LABEL `CONTAINS` NO PROPERTIES``, `` `GROUP` ``, `` `ORDER` ``, `` `RANGE` ``):

    **Comprehensive GoogleSQL Reserved Keywords Table:**
    | | | | |
    | :--- | :--- | :--- | :--- |
    | `ALL` | `ENUM` | `IS` | `RECURSIVE` |
    | `AND` | `ESCAPE` | `JOIN` | `RESPECT` |
    | `ANY` | `EXCEPT` | `LATERAL` | `RIGHT` |
    | `ARRAY` | `EXCLUDE` | `LEFT` | `ROLLUP` |
    | `AS` | `EXISTS` | `LIKE` | `ROWS` |
    | `ASC` | `EXTRACT` | `LIMIT` | `SELECT` |
    | `ASSERT_ROWS_MODIFIED` | `FALSE` | `LOOKUP` | `SET` |
    | `AT` | `FETCH` | `MERGE` | `SOME` |
    | `BETWEEN` | `FOLLOWING` | `NATURAL` | `STRUCT` |
    | `BY` | `FOR` | `NEW` | `TABLESAMPLE` |
    | `CASE` | `FROM` | `NO` | `THEN` |
    | `CAST` | `FULL` | `NOT` | `TO` |
    | `COLLATE` | `GRAPH_TABLE` | `NULL` | `TREAT` |
    | `CONTAINS` | `GROUP` | `NULLS` | `TRUE` |
    | `CREATE` | `GROUPING` | `OF` | `UNBOUNDED` |
    | `CROSS` | `GROUPS` | `ON` | `UNION` |
    | `CUBE` | `HASH` | `OR` | `UNNEST` |
    | `CURRENT` | `HAVING` | `ORDER` | `USING` |
    | `DEFAULT` | `IF` | `OUTER` | `WHEN` |
    | `DEFINE` | `IGNORE` | `OVER` | `WHERE` |
    | `DESC` | `IN` | `PARTITION` | `WINDOW` |
    | `DISTINCT` | `INNER` | `PRECEDING` | `WITH` |
    | `ELSE` | `INTERSECT` | `PROTO` | `WITHIN` |
    | `END` | `INTERVAL` | `RANGE` | |
    | | `INTO` | | |

    - **Incorrect (Unquoted reserved keyword causes parser syntax error):**
      ```sql
      EDGE TABLES (
        BuildingApartments
          SOURCE KEY (BuildingId) REFERENCES Buildings (BuildingId)
          DESTINATION KEY (ApartmentId) REFERENCES Apartments (ApartmentId)
          LABEL CONTAINS NO PROPERTIES -- Error: CONTAINS is a reserved keyword!
      )
      ```
    - **Correct (Enclosed in backticks):**
      ```sql
      EDGE TABLES (
        BuildingApartments
          SOURCE KEY (BuildingId) REFERENCES Buildings (BuildingId)
          DESTINATION KEY (ApartmentId) REFERENCES Apartments (ApartmentId)
          LABEL `CONTAINS` NO PROPERTIES -- Correct: escaped with backticks
      )
      ```

12. **Semantic Metadata Enrichment (`DEFAULT LABEL OPTIONS` with `description` & `synonyms`):**
    - Cloud Spanner Graph DDL natively supports `DEFAULT LABEL OPTIONS (description = "...", synonyms = ["...", ...])` on element definitions in **both `NODE TABLES` and `EDGE TABLES`**. These fields are consumed by AI agents (NL2GQL) to resolve natural-language domain queries to graph elements.
    - **Ontology & SHACL Annotation Extraction:**
      - **`description` (STRING literal):** Extract from `rdfs:comment`, `skos:definition`, `dcterms:description`, or `sh:description` on the primary OWL Class (for `NODE TABLES`) or ObjectProperty (for `EDGE TABLES`). Write a clean, natural-language description without raw ontology QNames (do not include `ref:...`, `te:...`, `th:...` prefixes). Escape any double quotes (`\"`) or newlines so it forms a valid single-line SQL string literal.
      - **`synonyms` (ARRAY<STRING> literal of single-word strings):**
        - **Single-Word Rule:** Every entry in `synonyms` **MUST be a single word** (no spaces or multi-word phrases like `"Node has endpoint"` or `"Link connects endpoint"`).
        - **No Ontology Prefixes / QNames:** **NEVER** include ontology namespace prefixes, QNames, or URIs (e.g., never include `"te:nodeHasEndpoint"`, `"ref:DWDMTrail"`, `"th:Link"`).
        - **Semantically Similar Domain Terms:** Synthesize 3–5 concise, lowercase single-word synonyms that represent semantically equivalent natural-language terms derived from `rdfs:label`, `skos:altLabel`, `rdfs:comment`, and domain context—using single-word nouns for `NODE TABLES` (e.g., `["router", "switch", "device", "element"]` for `Nes`; `["port", "interface", "connector"]` for `PhysicalPorts`; `["circuit", "wavelength", "channel", "path"]` for `DWDMTrails`; `["span", "fiber", "segment"]` for `DWDMSections`) and single-word verbs/relationship terms for `EDGE TABLES` (e.g., `["hosts", "contains", "owns"]` for `NodeHasPhysicalPorts`; `["carries", "transports", "supports"]` for `DWDMTrailCarriedByDWDMSections`; `["connects", "links", "terminates"]` for `DWDMSectionConnectsPhysicalPorts`). Deduplicate all entries.
    - **Strict Clean Binding Rule (`DEFAULT LABEL OPTIONS (...) NO PROPERTIES`):**
      - Attach `DEFAULT LABEL OPTIONS (...) NO PROPERTIES` as the **first** label declaration on the `NODE TABLES` or `EDGE TABLES` entry, followed by the explicit `LABEL <LabelName> PROPERTIES (...)` (or `NO PROPERTIES`) declarations.
      - **NEVER** omit `NO PROPERTIES` after `DEFAULT LABEL OPTIONS (...)`. Because explicit `LABEL` declarations specify their own `PROPERTIES (...)`, omitting `NO PROPERTIES` on `DEFAULT LABEL` causes `DEFAULT LABEL` to implicitly default to `PROPERTIES ALL COLUMNS`, violating Rule 6 (Uniform Property Declarations).
      - **NEVER** embed `OPTIONS (...)` inside `PROPERTIES (...)`. Keep `PROPERTIES (...)` purely for column projection.
    - **Edge Table Alias Disambiguation (Embedded 1:N Foreign Keys):**
      - Because `DEFAULT LABEL` takes its label name from `element_table_alias` (or `element_name` if no alias is given), any `EDGE TABLES` entry that reuses a physical `NODE TABLES` table (e.g., an embedded 1:N foreign key on `LogicalLink`) **MUST** specify a unique `AS <EdgeTableAlias>` (such as `LogicalLink AS LogicalLink_HasEndpoint_Edge` or `LogicalLink AS LogicalLinkHasEndpoint`) so its `DEFAULT LABEL` does not collide with the node table's `DEFAULT LABEL`.
    - **Correct Example (Both `NODE TABLES` and `EDGE TABLES`):**
      ```sql
      CREATE OR REPLACE PROPERTY GRAPH TransportGraph
        NODE TABLES (
          DWDMTrail
            KEY (DWDMTrailId)
            DEFAULT LABEL OPTIONS (
              description = "Represents a high-capacity logical DWDM transport trail between optical nodes.",
              synonyms = ["circuit", "wavelength", "channel", "path"]
            ) NO PROPERTIES
            LABEL DWDMTrail PROPERTIES (DWDMTrailId, Uri, LinkName, Bandwidth)
            LABEL LogicalLink PROPERTIES (DWDMTrailId, Uri, LinkName, Bandwidth)
            LABEL Link PROPERTIES (DWDMTrailId, Uri, LinkName, Bandwidth)
        )
        EDGE TABLES (
          DWDMTrailHasEndpoint
            KEY (DWDMTrailId, EndpointId)
            SOURCE KEY (DWDMTrailId) REFERENCES DWDMTrail (DWDMTrailId)
            DESTINATION KEY (EndpointId) REFERENCES PhysicalPort (PhysicalPortId)
            DEFAULT LABEL OPTIONS (
              description = "Connects a transport link to its termination point or port.",
              synonyms = ["connects", "terminates", "links", "attaches"]
            ) NO PROPERTIES
            LABEL HAS_ENDPOINT NO PROPERTIES
        );
      ```

13. **Rule 13: Table Name vs. Class Label Disambiguation (Prevent Duplicate Label Error):**
    - **Cloud Spanner Engine Invariant:** When an element table inside `NODE TABLES` or `EDGE TABLES` includes `DEFAULT LABEL OPTIONS (...)`, Spanner automatically creates a graph label whose name is **identical to the physical table name** (or element alias).
    - If the same element table also explicitly declares `LABEL <LabelName>` where `<LabelName>` equals the table name (e.g., table name `Equipment` with explicit `LABEL Equipment`), Spanner's DDL compiler aborts with:
      ```
      Cloud Spanner DDL error: Error analyzing the definition of graph `<GraphName>`: Duplicate label name '<Name>' in the same element table '<Name>'
      ```
    - **Mandatory Naming & Pluralization Rules:**
      1. **Strict Plural Table Naming:** Physical relational tables mapping concrete classes **MUST** be named as plural nouns (e.g., `Sites`, `Cells`, `Cars`, `Flights`, `Cabins`, `Organisations`, `Equipments`, `AircraftTails`). Domain class labels **MUST** remain the singular OWL class name (e.g., `LABEL Site`, `LABEL Cell`, `LABEL Car`, `LABEL Flight`, `LABEL Equipment`).
      2. **Uncountable, Mass, and Irregular Nouns:** For English uncountable, mass, or irregular nouns (e.g. `Equipment`, `Aircraft`, `Software`, `Hardware`, `Information`, `Luggage`), **NEVER** name the physical table identical to the singular OWL class. You MUST either pluralize (e.g. `Equipments`, `Aircrafts`) or use a qualified plural name (e.g. `EquipmentItems`, `AircraftUnits`, `SoftwarePackages`, `HardwareAssets`) so that `TableName != ClassLabel`.
      3. **Edge Table Aliases:** When aliasing an edge table (`AS <Alias>`), ensure `<Alias>` does not duplicate any explicit `LABEL` declared on that edge.

    - **Incorrect (Causes duplicate label error on element table 'Equipment'):**
      ```sql
      CREATE TABLE Equipment (
        EquipmentCode STRING(100) NOT NULL,
        ...
      ) PRIMARY KEY (EquipmentCode);

      CREATE PROPERTY GRAPH FleetGraph
        NODE TABLES (
          Equipment
            DEFAULT LABEL OPTIONS (...) NO PROPERTIES -- Spanner creates label 'Equipment'
            LABEL Equipment PROPERTIES (...)          -- Error: Duplicate label 'Equipment'!
        );
      ```

    - **Correct (Plural table 'Equipments' ensures TableName != ClassLabel):**
      ```sql
      CREATE TABLE Equipments (
        EquipmentCode STRING(100) NOT NULL,
        ...
      ) PRIMARY KEY (EquipmentCode);

      CREATE PROPERTY GRAPH FleetGraph
        NODE TABLES (
          Equipments
            DEFAULT LABEL OPTIONS (...) NO PROPERTIES -- Spanner creates label 'Equipments'
            LABEL Equipment PROPERTIES (...)          -- Cleanly maps singular class label 'Equipment'
        );
      ```
---

## SHACL Shapes DDL Translation Rules (Optional Input)

When an optional SHACL shapes file (`shacl.ttl`) is provided alongside the OWL ontology, use the SHACL shapes as structural constraints to refine the physical relational columns, datatypes, and database validations:

1. **Table Names & Node Labels (`sh:targetClass` / `sh:targetSubjectsOf`):**
   - `sh:targetClass <ClassURI>`: Maps directly to the physical relational table and property graph node representing that concrete class.
   - `sh:targetSubjectsOf <PropertyURI>`: Maps to the physical table corresponding to the domain class of `<PropertyURI>`.

2. **Column Names & Mappings (`sh:path`):**
   - Property shapes inside `sh:property` define attributes (`sh:path <PropertyURI>`). Map `<PropertyURI>` to the column name of the target table.

3. **Data Type & Length Mapping (`sh:datatype` / `sh:maxLength`):**
   - `xsd:string` -> `STRING(MAX)` (or `STRING(N)` if `sh:maxLength N` is specified).
   - `xsd:integer` / `xsd:int` -> `INT64`
   - `xsd:decimal` -> `NUMERIC`
   - `xsd:double` / `xsd:float` -> `FLOAT64`
   - `xsd:boolean` -> `BOOL`
   - `xsd:dateTime` -> `TIMESTAMP`
   - `xsd:date` -> `DATE`

4. **Nullability / Required Columns (`sh:minCount`):**
   - If `sh:minCount` >= 1, mark the physical column as `NOT NULL`.
   - *Example:*
     ```ttl
     [ sh:path ex:name ; sh:datatype xsd:string ; sh:minCount 1 ]
     ```
     translates to:
     ```sql
     Name STRING(MAX) NOT NULL
     ```

5. **Column Cardinality (`sh:maxCount`):**
   - If `sh:maxCount 1`, render a scalar column in the table.
   - If `sh:maxCount` > 1 or omitted for a datatype property, implement as an array column (`ARRAY<T>`) or an interleaved child table.

6. **Relational Constraints & Polymorphic Foreign Keys (`sh:class`):**
   - **Single Concrete Target:** Map as a standard `FOREIGN KEY` constraint referencing the primary key of the concrete target table.
   - **Polymorphic / Abstract Target:** If `<TargetClass>` is an abstract superclass with multiple concrete leaf tables, **OMIT** the physical SQL `FOREIGN KEY` constraint (Spanner cannot reference multiple tables in one FK). Instead, enforce target integrity by declaring multiple `EDGE TABLES` mappings in the Property Graph (one per concrete target subclass).
   - *Example:*
     ```ttl
     [ sh:path ex:hasOwner ; sh:class ex:Person ]
     ```
     translates to:
     ```sql
     OwnerId STRING(36) NOT NULL,
     CONSTRAINT FK_Owner FOREIGN KEY (OwnerId) REFERENCES People (PersonId)
     ```

7. **Domain Check Constraints (`sh:in` / `sh:hasValue`):**
   - `sh:in (... list ...)` -> `CONSTRAINT CK_Name CHECK (Column IN ('val1', 'val2'))`
   - `sh:hasValue "val"` -> `DEFAULT 'val'` or `CONSTRAINT CK_Name CHECK (Column = 'val')`
   - *Example:*
     ```ttl
     [ sh:path ex:accountStatus ; sh:in ( "Active" "Suspended" "Closed" ) ]
     ```
     translates to:
     ```sql
     AccountStatus STRING(50) NOT NULL,
     CONSTRAINT CK_AccountStatus CHECK (AccountStatus IN ('Active', 'Suspended', 'Closed'))
     ```

8. **Nested Shapes (`sh:node`):**
   - When `sh:node` references a nested shape without a distinct target class, flatten the nested shape's properties as embedded columns with prefixed names (e.g., `Address_Street`, `Address_ZipCode`) or map them as a GoogleSQL `JSON` column in the parent table.

9. **Regex Pattern Check Constraints (`sh:pattern`):**
   - Map `sh:pattern "..."` on scalar string columns to a GoogleSQL `CHECK` constraint using `REGEXP_CONTAINS`:
     `CONSTRAINT CK_<Table>_<Column>_Pattern CHECK (<Column> IS NULL OR REGEXP_CONTAINS(<Column>, r'<regex>'))` (omit `<Column> IS NULL OR` if the column is `NOT NULL`).
   - *Example:*
     ```ttl
     [ sh:path qrcore:iataAirportCode ; sh:datatype xsd:string ; sh:minCount 1 ; sh:pattern "^[A-Z]{3}$" ]
     ```
     translates to:
     ```sql
     IataAirportCode STRING(10) NOT NULL,
     CONSTRAINT CK_Airport_IataCode_Pattern CHECK (REGEXP_CONTAINS(IataAirportCode, r'^[A-Z]{3}$'))
     ```

10. **Numeric & Date Range Check Constraints (`sh:minInclusive`, `sh:maxInclusive`, `sh:minExclusive`, `sh:maxExclusive`):**
    - Map single-column lower/upper bounds to GoogleSQL `CHECK` constraints (guarding with `<Column> IS NULL OR` when nullable).
    - *Example:*
      ```ttl
      [ sh:path qrops:delayMinutes ; sh:datatype xsd:integer ; sh:minInclusive 0 ]
      ```
      translates to:
      ```sql
      DelayMinutes INT64,
      CONSTRAINT CK_Delay_Minutes_Range CHECK (DelayMinutes IS NULL OR DelayMinutes >= 0)
      ```

11. **Same-Row Property Comparison Constraints (`sh:lessThan`, `sh:lessThanOrEquals`, `sh:equals`):**
    - When both `sh:path` and the referenced property live in the same physical table, enforce the comparison with a GoogleSQL `CHECK` constraint (guarding NULLs when either column is nullable).
    - *Example:*
      ```ttl
      [ sh:path qrres:effectiveFrom ; sh:datatype xsd:date ; sh:lessThanOrEquals qrres:effectiveTo ]
      ```
      translates to:
      ```sql
      CONSTRAINT CK_Allowance_EffectiveDates CHECK (EffectiveFrom IS NULL OR EffectiveTo IS NULL OR EffectiveFrom <= EffectiveTo)
      ```

12. **Ignore SHACL Constraints on Deprecated OWL Properties (`owl:deprecated true`):**
    - Companion SHACL files often retain legacy `sh:property` shapes (with `sh:pattern`, `sh:maxLength`, or `sh:datatype`) on properties annotated `owl:deprecated true` in the source OWL ontology.
    - **DO NOT** materialize columns or `CHECK` constraints for any `sh:path` whose property is marked `owl:deprecated true` in the OWL ontology. Skipping both the column and its SHACL constraint prevents deprecated columns from leaking AND avoids orphaned `CHECK` constraints referencing non-existent columns.

---

## SKOS Taxonomies & Controlled Vocabularies (Optional Input — Unified SKOS 4-Table Pattern)

When a companion **SKOS Taxonomy** file (`--taxonomy`) or inline `skos:ConceptScheme` definitions are supplied alongside OWL properties whose `rdfs:range` is `skos:Concept` (validated in SHACL via `skos:inScheme`), **DO NOT** flatten those relationships into unconstrained `STRING(MAX)` columns. Instead, apply the **Unified SKOS 4-Table Pattern**:

1. **Emit the 4 Canonical SKOS Physical Tables First (Section 0 — Before Domain Tables):**
   Declaring these tables at the top of the DDL guarantees topological FK ordering for all domain tables that reference `Concepts`:
   ```sql
   CREATE TABLE ConceptSchemes (
     SchemeCode STRING(64) NOT NULL,
     SchemeIri STRING(MAX) NOT NULL,
     PrefLabel STRING(MAX) NOT NULL,
     Definition STRING(MAX),
     Creator STRING(MAX),
     ScopeNote STRING(MAX),
     VersionInfo STRING(32)
   ) PRIMARY KEY (SchemeCode);

   CREATE TABLE Concepts (
     SchemeCode STRING(64) NOT NULL,
     ConceptCode STRING(64) NOT NULL,
     ConceptIri STRING(MAX) NOT NULL,
     PrefLabel STRING(MAX) NOT NULL,
     Notations ARRAY<STRING(64)>,
     Definition STRING(MAX),
     ScopeNote STRING(MAX),
     IsTopConcept BOOL NOT NULL,
     IsAssignable BOOL NOT NULL,
     ExtraAttributes JSON,
     CONSTRAINT FK_Concepts_Scheme FOREIGN KEY (SchemeCode) REFERENCES ConceptSchemes (SchemeCode)
   ) PRIMARY KEY (SchemeCode, ConceptCode);

   CREATE TABLE ConceptBroaderEdges (
     SchemeCode STRING(64) NOT NULL,
     ConceptCode STRING(64) NOT NULL,
     BroaderConceptCode STRING(64) NOT NULL,
     CONSTRAINT FK_ConceptBroader_Child FOREIGN KEY (SchemeCode, ConceptCode) REFERENCES Concepts (SchemeCode, ConceptCode),
     CONSTRAINT FK_ConceptBroader_Parent FOREIGN KEY (SchemeCode, BroaderConceptCode) REFERENCES Concepts (SchemeCode, ConceptCode),
     CONSTRAINT CK_ConceptBroader_NoSelfLoop CHECK (ConceptCode != BroaderConceptCode)
   ) PRIMARY KEY (SchemeCode, ConceptCode, BroaderConceptCode);

   CREATE TABLE ConceptRelatedEdges (
     FromSchemeCode STRING(64) NOT NULL,
     FromConceptCode STRING(64) NOT NULL,
     ToSchemeCode STRING(64) NOT NULL,
     ToConceptCode STRING(64) NOT NULL,
     RelationType STRING(32) NOT NULL,
     CONSTRAINT FK_ConceptRelated_From FOREIGN KEY (FromSchemeCode, FromConceptCode) REFERENCES Concepts (SchemeCode, ConceptCode),
     CONSTRAINT FK_ConceptRelated_To FOREIGN KEY (ToSchemeCode, ToConceptCode) REFERENCES Concepts (SchemeCode, ConceptCode),
     CONSTRAINT CK_ConceptRelated_Type CHECK (RelationType IN ('RELATED', 'BROAD_MATCH', 'NARROW_MATCH', 'CLOSE_MATCH', 'EXACT_MATCH', 'RELATED_MATCH'))
   ) PRIMARY KEY (FromSchemeCode, FromConceptCode, ToSchemeCode, ToConceptCode, RelationType);
   ```

2. **Scheme-Pinned Composite Foreign Keys on Domain Tables (`STORED` Generated Columns):**
   - For every domain `owl:ObjectProperty` targeting `skos:Concept` constrained to `<scheme-code>` in SHACL (`skos:inScheme`):
     - Declare the business code column as `STRING(64)` (matching `Concepts.ConceptCode STRING(64)` **exactly** — Cloud Spanner requires identical `STRING(N)` lengths in `FOREIGN KEY` constraints).
     - Declare a companion `STORED` generated column `<Col>Scheme STRING(64) AS (IF(<Col> IS NOT NULL, '<scheme-code>', NULL)) STORED`. (Using `IF(<Col> IS NOT NULL, ..., NULL)` cleanly supports both `NOT NULL` and nullable concept columns.)
     - Attach a composite `FOREIGN KEY (<Col>Scheme, <Col>) REFERENCES Concepts (SchemeCode, ConceptCode)`.
   - **Leaf-Only / Non-Group Assignability Enforcement (`IsAssignable`):**
     - When SHACL restricts a property to leaf/non-group concepts (e.g., `sh:path skos:broader ; sh:minCount 1` or SPARQL rejecting `skos:topConceptOf` group concepts), also add `<Col>Assignable BOOL AS (IF(<Col> IS NOT NULL, TRUE, NULL)) STORED` and use a 3-column composite FK:
       `FOREIGN KEY (<Col>Scheme, <Col>, <Col>Assignable) REFERENCES Concepts (SchemeCode, ConceptCode, IsAssignable)`.
       Cloud Spanner automatically creates and manages the backing `UNIQUE NULL_FILTERED INDEX` on `Concepts (SchemeCode, ConceptCode, IsAssignable)`.
   - **Preserve Same-Row Concept `CHECK` Constraints:**
     - If SHACL defines cross-column rules referencing specific concept codes (e.g., `TransportMode = 'AIR'` requiring `BookingClass` / `FlightSegment`, or `SsrCode = SsrType` unless `SsrType = 'OTHER'`), emit those GoogleSQL `CHECK` constraints directly on the domain table alongside the FK.

3. **Property Graph Mapping (`CREATE PROPERTY GRAPH`):**
   - **Node Tables & Collision Guard:**
     - Expose `ConceptSchemes` with `LABEL ConceptScheme PROPERTIES (...)`.
     - Expose `Concepts` with **`LABEL SkosConcept PROPERTIES (SchemeCode, ConceptCode, ConceptIri, PrefLabel, Notations, Definition, ScopeNote, IsTopConcept, IsAssignable, ExtraAttributes)`**. **NEVER** use bare `LABEL Concept` on `Concepts` if the domain ontology defines its own `Concept` class, to guarantee zero shared-label signature collisions.
     - **Helper Column Hygiene:** **NEVER** expose synthetic `*Scheme` or `*Assignable` generated columns inside domain node `LABEL <Class> PROPERTIES (...)` lists. Keep only the business code column (e.g. `Polarity`, `SsrType`, `DelayCode`).
   - **Edge Tables:**
     - Emit the 4 core SKOS edges:
       - `Concepts AS ConceptInSchemeEdge` (`LABEL IN_SCHEME NO PROPERTIES`)
       - `ConceptBroaderEdges AS ConceptBroaderEdge` (`LABEL BROADER NO PROPERTIES`)
       - `ConceptBroaderEdges AS ConceptNarrowerEdge` (inverted `SOURCE`/`DESTINATION`, `LABEL NARROWER NO PROPERTIES`)
       - `ConceptRelatedEdges AS ConceptRelatedEdge` (`LABEL RELATED PROPERTIES (RelationType)`)
     - For every domain property targeting `skos:Concept`, emit an `EDGE TABLE` alias on the domain table with composite `DESTINATION KEY (<Col>Scheme, <Col>) REFERENCES Concepts (SchemeCode, ConceptCode)` and the property's `rdfs:label` (e.g. `LABEL HAS_POLARITY NO PROPERTIES`, `LABEL HAS_SSR_TYPE NO PROPERTIES`).

4. **Strict Opt-In Rule (Backward Compatibility):**
   - **ONLY** emit the 4 Unified SKOS tables when SKOS taxonomy input (`--taxonomy` or `skos:ConceptScheme` summary) is actually provided. Do **NOT** add empty SKOS tables to ontologies that do not use SKOS taxonomies.

---

## Non-Translatable OWL Capabilities (System Gaps)

Flag the following constructs as requiring application logic, database triggers, or query-time execution:
- **Cardinality Constraints (`owl:maxCardinality`, `owl:cardinality`):** Cannot be enforced natively in Spanner DDL; requires application-level validation or triggers.
- **Disjoint Properties (`owl:propertyDisjointWith`):** Spanner cannot natively prevent identical entity pairs from existing across two edge tables simultaneously.
- **Property Chain Axioms (`owl:propertyChainAxiom`):** Multi-hop inferences are not automatically materialized; evaluate dynamically via GQL path pattern matching.
- **Property Characteristics (`owl:IrreflexiveProperty`, `owl:AsymmetricProperty`):** Must be enforced via SQL `CHECK` constraints or query-time filters.