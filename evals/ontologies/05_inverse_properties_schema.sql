-- =============================================================================
-- 1. Physical Relational Schema (Table-Per-Concrete-Class)
-- =============================================================================

CREATE TABLE Enterprises (
  EnterpriseId STRING(36) NOT NULL,
  EnterpriseName STRING(MAX)
) PRIMARY KEY (EnterpriseId);

CREATE TABLE Contractors (
  ContractorId STRING(36) NOT NULL,
  ContractorName STRING(MAX),
  HourlyRate NUMERIC
) PRIMARY KEY (ContractorId);

CREATE TABLE Projects (
  ProjectId STRING(36) NOT NULL,
  ProjectName STRING(MAX)
) PRIMARY KEY (ProjectId);

-- Deduplicated junction tables for owl:inverseOf object properties
CREATE TABLE EnterpriseContractors (
  EnterpriseId STRING(36) NOT NULL,
  ContractorId STRING(36) NOT NULL,
  CONSTRAINT FK_EnterpriseContractors_Enterprise FOREIGN KEY (EnterpriseId) REFERENCES Enterprises (EnterpriseId),
  CONSTRAINT FK_EnterpriseContractors_Contractor FOREIGN KEY (ContractorId) REFERENCES Contractors (ContractorId)
) PRIMARY KEY (EnterpriseId, ContractorId);

CREATE TABLE ContractorProjects (
  ContractorId STRING(36) NOT NULL,
  ProjectId STRING(36) NOT NULL,
  CONSTRAINT FK_ContractorProjects_Contractor FOREIGN KEY (ContractorId) REFERENCES Contractors (ContractorId),
  CONSTRAINT FK_ContractorProjects_Project FOREIGN KEY (ProjectId) REFERENCES Projects (ProjectId)
) PRIMARY KEY (ContractorId, ProjectId);

-- =============================================================================
-- 2. Logical Property Graph Schema
-- =============================================================================

CREATE PROPERTY GRAPH InversePropertiesGraph
  NODE TABLES (
    Enterprises
      DEFAULT LABEL OPTIONS (
        description = "Concrete leaf class representing an enterprise.",
        synonyms = ["company", "organization", "firm", "business"]
      ) NO PROPERTIES
      LABEL Enterprise PROPERTIES (EnterpriseId, EnterpriseName),
    Contractors
      DEFAULT LABEL OPTIONS (
        description = "Concrete leaf class representing a contractor.",
        synonyms = ["vendor", "consultant", "freelancer", "supplier"]
      ) NO PROPERTIES
      LABEL Contractor PROPERTIES (ContractorId, ContractorName, HourlyRate),
    Projects
      DEFAULT LABEL OPTIONS (
        description = "Concrete leaf class representing a project.",
        synonyms = ["initiative", "engagement", "program", "workstream"]
      ) NO PROPERTIES
      LABEL Project PROPERTIES (ProjectId, ProjectName)
  )
  EDGE TABLES (
    EnterpriseContractors
      SOURCE KEY (EnterpriseId) REFERENCES Enterprises (EnterpriseId)
      DESTINATION KEY (ContractorId) REFERENCES Contractors (ContractorId)
      DEFAULT LABEL OPTIONS (
        description = "Forward edge indicating an enterprise contracts with a contractor.",
        synonyms = ["hires", "engages", "retains", "employs"]
      ) NO PROPERTIES
      LABEL CONTRACTS_WITH NO PROPERTIES,
    EnterpriseContractors AS ContractorEnterprises
      SOURCE KEY (ContractorId) REFERENCES Contractors (ContractorId)
      DESTINATION KEY (EnterpriseId) REFERENCES Enterprises (EnterpriseId)
      DEFAULT LABEL OPTIONS (
        description = "Inverse edge indicating a contractor is contracted by an enterprise.",
        synonyms = ["serves", "supports", "works", "supplies"]
      ) NO PROPERTIES
      LABEL CONTRACTED_BY NO PROPERTIES,
    ContractorProjects
      SOURCE KEY (ContractorId) REFERENCES Contractors (ContractorId)
      DESTINATION KEY (ProjectId) REFERENCES Projects (ProjectId)
      DEFAULT LABEL OPTIONS (
        description = "Forward edge indicating a contractor is assigned to a project.",
        synonyms = ["assigned", "allocated", "staffed", "dedicated"]
      ) NO PROPERTIES
      LABEL ASSIGNED_TO_PROJECT NO PROPERTIES,
    ContractorProjects AS ProjectContractors
      SOURCE KEY (ProjectId) REFERENCES Projects (ProjectId)
      DESTINATION KEY (ContractorId) REFERENCES Contractors (ContractorId)
      DEFAULT LABEL OPTIONS (
        description = "Inverse edge indicating a project has an assigned contractor.",
        synonyms = ["includes", "uses", "retains", "engages"]
      ) NO PROPERTIES
      LABEL HAS_ASSIGNED_CONTRACTOR NO PROPERTIES
  );