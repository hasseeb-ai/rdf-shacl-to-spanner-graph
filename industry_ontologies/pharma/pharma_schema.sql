-- ============================================================================
-- Google Cloud Spanner Schema: Pharma Drug Discovery
-- Generated from OWL Ontology and SHACL Shapes
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1. Relational Tables (Table-Per-Concrete-Class Pattern)
-- ----------------------------------------------------------------------------

CREATE TABLE Diseases (
  DiseaseId STRING(36) NOT NULL,
  DiseaseName STRING(MAX)
) PRIMARY KEY (DiseaseId);

CREATE TABLE Targets (
  TargetId STRING(36) NOT NULL,
  TargetName STRING(MAX),
  AssociatedDiseaseId STRING(36),
  CONSTRAINT FK_Targets_AssociatedDisease FOREIGN KEY (AssociatedDiseaseId) REFERENCES Diseases (DiseaseId)
) PRIMARY KEY (TargetId);

CREATE TABLE Compounds (
  CompoundId STRING(36) NOT NULL,
  MolecularWeight FLOAT64,
  ChemicalFormula STRING(MAX)
) PRIMARY KEY (CompoundId);

CREATE TABLE Drugs (
  DrugId STRING(36) NOT NULL,
  -- Inherited Datatype Properties from Compound (Flattened)
  MolecularWeight FLOAT64,
  ChemicalFormula STRING(MAX),
  -- Drug-specific Properties
  ApprovalYear INT64,
  IndicatedDiseaseId STRING(36) NOT NULL,
  CONSTRAINT FK_Drugs_IndicatedDisease FOREIGN KEY (IndicatedDiseaseId) REFERENCES Diseases (DiseaseId)
) PRIMARY KEY (DrugId);

-- Association table for bindsTo relationship with affinityKi datatype property
CREATE TABLE CompoundTargetBindings (
  CompoundId STRING(36) NOT NULL,
  TargetId STRING(36) NOT NULL,
  AffinityKi FLOAT64,
  CONSTRAINT FK_CompoundTargetBindings_Compound FOREIGN KEY (CompoundId) REFERENCES Compounds (CompoundId),
  CONSTRAINT FK_CompoundTargetBindings_Target FOREIGN KEY (TargetId) REFERENCES Targets (TargetId)
) PRIMARY KEY (CompoundId, TargetId);

CREATE TABLE DrugTargetBindings (
  DrugId STRING(36) NOT NULL,
  TargetId STRING(36) NOT NULL,
  AffinityKi FLOAT64,
  CONSTRAINT FK_DrugTargetBindings_Drug FOREIGN KEY (DrugId) REFERENCES Drugs (DrugId),
  CONSTRAINT FK_DrugTargetBindings_Target FOREIGN KEY (TargetId) REFERENCES Targets (TargetId)
) PRIMARY KEY (DrugId, TargetId);

-- ----------------------------------------------------------------------------
-- 2. Property Graph Schema (GQL / Spanner Graph)
-- ----------------------------------------------------------------------------

CREATE OR REPLACE PROPERTY GRAPH PharmaGraph
  NODE TABLES (
    Diseases
      KEY (DiseaseId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a pathological condition or disease entity.",
        synonyms = ["disease", "condition", "disorder", "pathology", "illness"]
      ) NO PROPERTIES
      LABEL Disease PROPERTIES (DiseaseId, DiseaseName),

    Targets
      KEY (TargetId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a biological macromolecule or target involved in disease pathology.",
        synonyms = ["target", "protein", "receptor", "enzyme", "biomarker"]
      ) NO PROPERTIES
      LABEL Target PROPERTIES (TargetId, TargetName, AssociatedDiseaseId),

    Compounds
      KEY (CompoundId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a chemical entity or compound under investigation.",
        synonyms = ["compound", "molecule", "chemical", "ligand", "substance"]
      ) NO PROPERTIES
      LABEL Compound PROPERTIES (CompoundId, MolecularWeight, ChemicalFormula),

    Drugs
      KEY (DrugId)
      DEFAULT LABEL OPTIONS (
        description = "Represents an approved or investigational medicinal drug entity.",
        synonyms = ["drug", "medication", "medicine", "pharmaceutical", "therapeutic"]
      ) NO PROPERTIES
      LABEL Drug PROPERTIES (DrugId, MolecularWeight, ChemicalFormula, ApprovalYear, IndicatedDiseaseId)
      LABEL Compound PROPERTIES (DrugId AS CompoundId, MolecularWeight, ChemicalFormula)
  )
  EDGE TABLES (
    -- Compound bindsTo Target
    CompoundTargetBindings
      KEY (CompoundId, TargetId)
      SOURCE KEY (CompoundId) REFERENCES Compounds (CompoundId)
      DESTINATION KEY (TargetId) REFERENCES Targets (TargetId)
      DEFAULT LABEL OPTIONS (
        description = "Connects a chemical compound to its biological target with binding affinity.",
        synonyms = ["binds", "interacts", "inhibits", "modulates", "targets"]
      ) NO PROPERTIES
      LABEL BINDS_TO PROPERTIES (AffinityKi),

    -- Drug bindsTo Target (inheriting bindsTo relationship)
    DrugTargetBindings
      KEY (DrugId, TargetId)
      SOURCE KEY (DrugId) REFERENCES Drugs (DrugId)
      DESTINATION KEY (TargetId) REFERENCES Targets (TargetId)
      DEFAULT LABEL OPTIONS (
        description = "Connects a drug entity to its biological target with binding affinity.",
        synonyms = ["binds", "interacts", "inhibits", "modulates", "engages"]
      ) NO PROPERTIES
      LABEL BINDS_TO PROPERTIES (AffinityKi),

    -- Drug indicatedFor Disease
    Drugs AS DrugIndications
      KEY (DrugId)
      SOURCE KEY (DrugId) REFERENCES Drugs (DrugId)
      DESTINATION KEY (IndicatedDiseaseId) REFERENCES Diseases (DiseaseId)
      DEFAULT LABEL OPTIONS (
        description = "Relates a drug to the disease or medical condition for which it is indicated.",
        synonyms = ["treats", "indicated", "cures", "alleviates", "prescribed"]
      ) NO PROPERTIES
      LABEL INDICATED_FOR NO PROPERTIES,

    -- Target associatedWith Disease
    Targets AS TargetDiseaseAssociations
      KEY (TargetId)
      SOURCE KEY (TargetId) REFERENCES Targets (TargetId)
      DESTINATION KEY (AssociatedDiseaseId) REFERENCES Diseases (DiseaseId)
      DEFAULT LABEL OPTIONS (
        description = "Relates a biological target to a disease condition it is involved in.",
        synonyms = ["associated", "linked", "implicated", "involved", "related"]
      ) NO PROPERTIES
      LABEL ASSOCIATED_WITH NO PROPERTIES
  );