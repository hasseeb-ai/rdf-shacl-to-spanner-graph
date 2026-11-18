-- =============================================================================
-- Google Cloud Spanner Physical Relational Schema
-- Architecture: Table-Per-Concrete-Class with Flattened Superclass Properties
-- =============================================================================

-- Concrete Node Table: SoftwareEngineers (inherits from Professional)
CREATE TABLE SoftwareEngineers (
  SoftwareEngineerId STRING(36) NOT NULL,
  ProfessionalName STRING(MAX),
  GitHandle STRING(MAX)
) PRIMARY KEY (SoftwareEngineerId);

-- Concrete Node Table: TechnicalProjects (inherits from Initiative)
CREATE TABLE TechnicalProjects (
  TechnicalProjectId STRING(36) NOT NULL,
  InitiativeTitle STRING(MAX)
) PRIMARY KEY (TechnicalProjectId);

-- Edge Table: EngineerWritesCodeForProjects (ex:writesCodeFor subproperty)
CREATE TABLE EngineerWritesCodeForProjects (
  SoftwareEngineerId STRING(36) NOT NULL,
  TechnicalProjectId STRING(36) NOT NULL,
  CONSTRAINT FK_WritesCode_Engineer FOREIGN KEY (SoftwareEngineerId) REFERENCES SoftwareEngineers (SoftwareEngineerId),
  CONSTRAINT FK_WritesCode_Project FOREIGN KEY (TechnicalProjectId) REFERENCES TechnicalProjects (TechnicalProjectId)
) PRIMARY KEY (SoftwareEngineerId, TechnicalProjectId);

-- Edge Table: EngineerArchitectsForProjects (ex:architectFor subproperty)
CREATE TABLE EngineerArchitectsForProjects (
  SoftwareEngineerId STRING(36) NOT NULL,
  TechnicalProjectId STRING(36) NOT NULL,
  CONSTRAINT FK_Architect_Engineer FOREIGN KEY (SoftwareEngineerId) REFERENCES SoftwareEngineers (SoftwareEngineerId),
  CONSTRAINT FK_Architect_Project FOREIGN KEY (TechnicalProjectId) REFERENCES TechnicalProjects (TechnicalProjectId)
) PRIMARY KEY (SoftwareEngineerId, TechnicalProjectId);

-- =============================================================================
-- Google Cloud Spanner Property Graph Schema
-- Property Graph with Multi-Label Inheritance & Subproperty Label Accumulation
-- =============================================================================

CREATE PROPERTY GRAPH SubpropertiesGraph
  NODE TABLES (
    -- Software Engineers: maps leaf class and superclass labels
    SoftwareEngineers
      KEY (SoftwareEngineerId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a software engineer professional who writes code or architects technical projects.",
        synonyms = ["engineer", "developer", "programmer", "coder"]
      ) NO PROPERTIES
      LABEL SoftwareEngineer PROPERTIES (SoftwareEngineerId, ProfessionalName, GitHandle)
      LABEL Professional PROPERTIES (SoftwareEngineerId, ProfessionalName),

    -- Technical Projects: maps leaf class and superclass labels
    TechnicalProjects
      KEY (TechnicalProjectId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a technical project or strategic initiative.",
        synonyms = ["project", "initiative", "endeavor", "program"]
      ) NO PROPERTIES
      LABEL TechnicalProject PROPERTIES (TechnicalProjectId, InitiativeTitle)
      LABEL Initiative PROPERTIES (TechnicalProjectId, InitiativeTitle)
  )
  EDGE TABLES (
    -- Leaf Subproperty: writesCodeFor -> contributesToInitiative -> associatedWithInitiative
    EngineerWritesCodeForProjects
      KEY (SoftwareEngineerId, TechnicalProjectId)
      SOURCE KEY (SoftwareEngineerId) REFERENCES SoftwareEngineers (SoftwareEngineerId)
      DESTINATION KEY (TechnicalProjectId) REFERENCES TechnicalProjects (TechnicalProjectId)
      DEFAULT LABEL OPTIONS (
        description = "Relates a software engineer to a technical project for which they develop and write code.",
        synonyms = ["codes", "programs", "develops", "implements"]
      ) NO PROPERTIES
      LABEL WRITES_CODE_FOR NO PROPERTIES
      LABEL CONTRIBUTES_TO_INITIATIVE NO PROPERTIES
      LABEL ASSOCIATED_WITH_INITIATIVE NO PROPERTIES,

    -- Leaf Subproperty: architectFor -> contributesToInitiative -> associatedWithInitiative
    EngineerArchitectsForProjects
      KEY (SoftwareEngineerId, TechnicalProjectId)
      SOURCE KEY (SoftwareEngineerId) REFERENCES SoftwareEngineers (SoftwareEngineerId)
      DESTINATION KEY (TechnicalProjectId) REFERENCES TechnicalProjects (TechnicalProjectId)
      DEFAULT LABEL OPTIONS (
        description = "Relates a software engineer acting as an architect to a technical project.",
        synonyms = ["architects", "designs", "structures", "leads"]
      ) NO PROPERTIES
      LABEL ARCHITECT_FOR NO PROPERTIES
      LABEL CONTRIBUTES_TO_INITIATIVE NO PROPERTIES
      LABEL ASSOCIATED_WITH_INITIATIVE NO PROPERTIES
  );