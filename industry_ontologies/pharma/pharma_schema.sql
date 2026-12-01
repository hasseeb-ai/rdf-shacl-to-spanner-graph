-- =============================================================================
-- Physical Relational Schema (Google Cloud Spanner GoogleSQL)
-- =============================================================================

CREATE TABLE Diseases (
  DiseaseId STRING(36) NOT NULL
) PRIMARY KEY (DiseaseId);

CREATE TABLE Targets (
  TargetId STRING(36) NOT NULL,
  AssociatedWithDiseaseId STRING(36),
  CONSTRAINT FK_Targets_AssociatedWith FOREIGN KEY (AssociatedWithDiseaseId) REFERENCES Diseases (DiseaseId)
) PRIMARY KEY (TargetId);

CREATE TABLE Compounds (
  CompoundId STRING(36) NOT NULL,
  MolecularWeight FLOAT64,
  ChemicalFormula STRING(MAX),
  BindsToTargetId STRING(36),
  AffinityKi FLOAT64,
  CONSTRAINT FK_Compounds_BindsTo FOREIGN KEY (BindsToTargetId) REFERENCES Targets (TargetId)
) PRIMARY KEY (CompoundId);

CREATE TABLE Drugs (
  DrugId STRING(36) NOT NULL,
  MolecularWeight FLOAT64,
  ChemicalFormula STRING(MAX),
  BindsToTargetId STRING(36),
  AffinityKi FLOAT64,
  ApprovalYear INT64,
  IndicatedForDiseaseId STRING(36) NOT NULL,
  CONSTRAINT FK_Drugs_BindsTo FOREIGN KEY (BindsToTargetId) REFERENCES Targets (TargetId),
  CONSTRAINT FK_Drugs_IndicatedFor FOREIGN KEY (IndicatedForDiseaseId) REFERENCES Diseases (DiseaseId)
) PRIMARY KEY (DrugId);

-- =============================================================================
-- Logical Property Graph Schema (Spanner Graph)
-- =============================================================================

CREATE OR REPLACE PROPERTY GRAPH PharmaGraph
  NODE TABLES (
    Diseases
      KEY (DiseaseId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a disease or medical condition targeted by drugs or associated with biological targets.",
        synonyms = ["illness", "condition", "disorder", "pathology"]
      ) NO PROPERTIES
      LABEL Disease PROPERTIES (DiseaseId),
    Targets
      KEY (TargetId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a biological target such as a protein or receptor that compounds bind to.",
        synonyms = ["receptor", "protein", "biomarker", "enzyme"]
      ) NO PROPERTIES
      LABEL Target PROPERTIES (TargetId),
    Compounds
      KEY (CompoundId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a chemical compound with molecular properties and target binding affinity.",
        synonyms = ["molecule", "substance", "chemical", "agent"]
      ) NO PROPERTIES
      LABEL Compound PROPERTIES (CompoundId AS Id, MolecularWeight, ChemicalFormula),
    Drugs
      KEY (DrugId)
      DEFAULT LABEL OPTIONS (
        description = "Represents an approved or investigational drug compound indicated for a specific disease.",
        synonyms = ["medication", "pharmaceutical", "therapy", "medicine"]
      ) NO PROPERTIES
      LABEL Drug PROPERTIES (DrugId, MolecularWeight, ChemicalFormula, ApprovalYear)
      LABEL Compound PROPERTIES (DrugId AS Id, MolecularWeight, ChemicalFormula)
  )
  EDGE TABLES (
    Compounds AS CompoundBindsTo
      KEY (CompoundId)
      SOURCE KEY (CompoundId) REFERENCES Compounds (CompoundId)
      DESTINATION KEY (BindsToTargetId) REFERENCES Targets (TargetId)
      DEFAULT LABEL OPTIONS (
        description = "Links a chemical compound to a biological target it binds to, with optional binding affinity Ki.",
        synonyms = ["binds", "interacts", "targets", "attaches"]
      ) NO PROPERTIES
      LABEL BINDS_TO PROPERTIES (AffinityKi),
    Drugs AS DrugBindsTo
      KEY (DrugId)
      SOURCE KEY (DrugId) REFERENCES Drugs (DrugId)
      DESTINATION KEY (BindsToTargetId) REFERENCES Targets (TargetId)
      DEFAULT LABEL OPTIONS (
        description = "Links a drug to a biological target it binds to, with optional binding affinity Ki.",
        synonyms = ["binds", "interacts", "targets", "attaches"]
      ) NO PROPERTIES
      LABEL BINDS_TO PROPERTIES (AffinityKi),
    Drugs AS DrugIndicatedFor
      KEY (DrugId)
      SOURCE KEY (DrugId) REFERENCES Drugs (DrugId)
      DESTINATION KEY (IndicatedForDiseaseId) REFERENCES Diseases (DiseaseId)
      DEFAULT LABEL OPTIONS (
        description = "Links a drug to the disease it is indicated to treat.",
        synonyms = ["treats", "cures", "prescribed", "indicated"]
      ) NO PROPERTIES
      LABEL INDICATED_FOR NO PROPERTIES,
    Targets AS TargetAssociatedWith
      KEY (TargetId)
      SOURCE KEY (TargetId) REFERENCES Targets (TargetId)
      DESTINATION KEY (AssociatedWithDiseaseId) REFERENCES Diseases (DiseaseId)
      DEFAULT LABEL OPTIONS (
        description = "Links a biological target to a disease it is associated with.",
        synonyms = ["linked", "implicated", "related", "connected"]
      ) NO PROPERTIES
      LABEL ASSOCIATED_WITH NO PROPERTIES
  );