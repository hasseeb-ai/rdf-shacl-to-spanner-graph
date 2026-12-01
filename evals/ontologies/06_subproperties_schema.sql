-- =============================================================================
-- 1. Physical Relational Schema (Table-Per-Concrete-Class)
-- =============================================================================

CREATE TABLE SoftwareEngineers (
  SoftwareEngineerId STRING(36) NOT NULL,
  ProfessionalName STRING(MAX),
  GitHandle STRING(MAX)
) PRIMARY KEY (SoftwareEngineerId);

CREATE TABLE TechnicalProjects (
  TechnicalProjectId STRING(36) NOT NULL,
  InitiativeTitle STRING(MAX)
) PRIMARY KEY (TechnicalProjectId);

CREATE TABLE ProfessionalInitiativeAssociations (
  SoftwareEngineerId STRING(36) NOT NULL,
  TechnicalProjectId STRING(36) NOT NULL,
  CONSTRAINT FK_Assoc_Engineer FOREIGN KEY (SoftwareEngineerId) REFERENCES SoftwareEngineers (SoftwareEngineerId),
  CONSTRAINT FK_Assoc_Project FOREIGN KEY (TechnicalProjectId) REFERENCES TechnicalProjects (TechnicalProjectId)
) PRIMARY KEY (SoftwareEngineerId, TechnicalProjectId);

CREATE TABLE ProfessionalInitiativeContributions (
  SoftwareEngineerId STRING(36) NOT NULL,
  TechnicalProjectId STRING(36) NOT NULL,
  CONSTRAINT FK_Contrib_Engineer FOREIGN KEY (SoftwareEngineerId) REFERENCES SoftwareEngineers (SoftwareEngineerId),
  CONSTRAINT FK_Contrib_Project FOREIGN KEY (TechnicalProjectId) REFERENCES TechnicalProjects (TechnicalProjectId)
) PRIMARY KEY (SoftwareEngineerId, TechnicalProjectId);

CREATE TABLE SoftwareEngineerProjectCodeContributions (
  SoftwareEngineerId STRING(36) NOT NULL,
  TechnicalProjectId STRING(36) NOT NULL,
  CONSTRAINT FK_Code_Engineer FOREIGN KEY (SoftwareEngineerId) REFERENCES SoftwareEngineers (SoftwareEngineerId),
  CONSTRAINT FK_Code_Project FOREIGN KEY (TechnicalProjectId) REFERENCES TechnicalProjects (TechnicalProjectId)
) PRIMARY KEY (SoftwareEngineerId, TechnicalProjectId);

CREATE TABLE SoftwareEngineerProjectArchitectures (
  SoftwareEngineerId STRING(36) NOT NULL,
  TechnicalProjectId STRING(36) NOT NULL,
  CONSTRAINT FK_Arch_Engineer FOREIGN KEY (SoftwareEngineerId) REFERENCES SoftwareEngineers (SoftwareEngineerId),
  CONSTRAINT FK_Arch_Project FOREIGN KEY (TechnicalProjectId) REFERENCES TechnicalProjects (TechnicalProjectId)
) PRIMARY KEY (SoftwareEngineerId, TechnicalProjectId);

-- =============================================================================
-- 2. Logical Property Graph Schema
-- =============================================================================

CREATE PROPERTY GRAPH SubpropertiesGraph
  NODE TABLES (
    SoftwareEngineers
      DEFAULT LABEL OPTIONS (
        description = "A software engineer who designs, develops, or contributes to technical projects.",
        synonyms = ["engineer", "developer", "programmer", "coder"]
      ) NO PROPERTIES
      LABEL SoftwareEngineer PROPERTIES (SoftwareEngineerId, ProfessionalName, GitHandle)
      LABEL Professional PROPERTIES (ProfessionalName),

    TechnicalProjects
      DEFAULT LABEL OPTIONS (
        description = "A technical project or engineering initiative.",
        synonyms = ["project", "initiative", "effort", "program"]
      ) NO PROPERTIES
      LABEL TechnicalProject PROPERTIES (TechnicalProjectId, InitiativeTitle)
      LABEL Initiative PROPERTIES (InitiativeTitle)
  )
  EDGE TABLES (
    ProfessionalInitiativeAssociations
      SOURCE KEY (SoftwareEngineerId) REFERENCES SoftwareEngineers (SoftwareEngineerId)
      DESTINATION KEY (TechnicalProjectId) REFERENCES TechnicalProjects (TechnicalProjectId)
      DEFAULT LABEL OPTIONS (
        description = "Broadest association between a professional and an initiative.",
        synonyms = ["associated", "linked", "involved", "related"]
      ) NO PROPERTIES
      LABEL ASSOCIATED_WITH_INITIATIVE NO PROPERTIES,

    ProfessionalInitiativeContributions
      SOURCE KEY (SoftwareEngineerId) REFERENCES SoftwareEngineers (SoftwareEngineerId)
      DESTINATION KEY (TechnicalProjectId) REFERENCES TechnicalProjects (TechnicalProjectId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates that a professional actively contributes to an initiative.",
        synonyms = ["contributes", "supports", "assists", "participates"]
      ) NO PROPERTIES
      LABEL CONTRIBUTES_TO_INITIATIVE NO PROPERTIES
      LABEL ASSOCIATED_WITH_INITIATIVE NO PROPERTIES,

    SoftwareEngineerProjectCodeContributions
      SOURCE KEY (SoftwareEngineerId) REFERENCES SoftwareEngineers (SoftwareEngineerId)
      DESTINATION KEY (TechnicalProjectId) REFERENCES TechnicalProjects (TechnicalProjectId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates that a software engineer writes code for a technical project.",
        synonyms = ["codes", "develops", "implements", "programs"]
      ) NO PROPERTIES
      LABEL WRITES_CODE_FOR NO PROPERTIES
      LABEL CONTRIBUTES_TO_INITIATIVE NO PROPERTIES
      LABEL ASSOCIATED_WITH_INITIATIVE NO PROPERTIES,

    SoftwareEngineerProjectArchitectures
      SOURCE KEY (SoftwareEngineerId) REFERENCES SoftwareEngineers (SoftwareEngineerId)
      DESTINATION KEY (TechnicalProjectId) REFERENCES TechnicalProjects (TechnicalProjectId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates that a software engineer serves as an architect for a technical project.",
        synonyms = ["architects", "designs", "leads", "structures"]
      ) NO PROPERTIES
      LABEL ARCHITECT_FOR NO PROPERTIES
      LABEL CONTRIBUTES_TO_INITIATIVE NO PROPERTIES
      LABEL ASSOCIATED_WITH_INITIATIVE NO PROPERTIES
  );