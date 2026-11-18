-- =============================================================================
-- Google Cloud Spanner Relational & Property Graph Schema DDL
-- Generated from OWL Ontology: Inverse Properties & Edge Aliasing Test Ontology
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Physical Relational Schema (Table-Per-Concrete-Class Pattern)
-- -----------------------------------------------------------------------------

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

-- Physical Edge Table for Inverse Pair: ex:contractsWith / ex:contractedBy
CREATE TABLE EnterpriseContractors (
  EnterpriseId STRING(36) NOT NULL,
  ContractorId STRING(36) NOT NULL,
  CONSTRAINT FK_EnterpriseContractors_Enterprise FOREIGN KEY (EnterpriseId) REFERENCES Enterprises (EnterpriseId),
  CONSTRAINT FK_EnterpriseContractors_Contractor FOREIGN KEY (ContractorId) REFERENCES Contractors (ContractorId)
) PRIMARY KEY (EnterpriseId, ContractorId);

-- Physical Edge Table for Inverse Pair: ex:assignedToProject / ex:hasAssignedContractor
CREATE TABLE ContractorProjects (
  ContractorId STRING(36) NOT NULL,
  ProjectId STRING(36) NOT NULL,
  CONSTRAINT FK_ContractorProjects_Contractor FOREIGN KEY (ContractorId) REFERENCES Contractors (ContractorId),
  CONSTRAINT FK_ContractorProjects_Project FOREIGN KEY (ProjectId) REFERENCES Projects (ProjectId)
) PRIMARY KEY (ContractorId, ProjectId);

-- -----------------------------------------------------------------------------
-- 2. Logical Property Graph Schema (GQL-Compliant Property Graph)
-- -----------------------------------------------------------------------------

CREATE OR REPLACE PROPERTY GRAPH EnterpriseManagementGraph
  NODE TABLES (
    Enterprises
      KEY (EnterpriseId)
      DEFAULT LABEL OPTIONS (
        description = "Represents an enterprise organization or corporate entity.",
        synonyms = ["company", "corporation", "firm", "business", "organization"]
      ) NO PROPERTIES
      LABEL Enterprise PROPERTIES (EnterpriseId, EnterpriseName),

    Contractors
      KEY (ContractorId)
      DEFAULT LABEL OPTIONS (
        description = "Represents an independent contractor or vendor providing professional services.",
        synonyms = ["contractor", "freelancer", "vendor", "consultant", "worker"]
      ) NO PROPERTIES
      LABEL Contractor PROPERTIES (ContractorId, ContractorName, HourlyRate),

    Projects
      KEY (ProjectId)
      DEFAULT LABEL OPTIONS (
        description = "Represents an initiative, project, or defined engagement.",
        synonyms = ["project", "initiative", "engagement", "assignment", "task"]
      ) NO PROPERTIES
      LABEL Project PROPERTIES (ProjectId, ProjectName)
  )
  EDGE TABLES (
    -- Forward Edge: Enterprise -> contractsWith -> Contractor
    EnterpriseContractors
      KEY (EnterpriseId, ContractorId)
      SOURCE KEY (EnterpriseId) REFERENCES Enterprises (EnterpriseId)
      DESTINATION KEY (ContractorId) REFERENCES Contractors (ContractorId)
      DEFAULT LABEL OPTIONS (
        description = "Links an enterprise to a contractor it has engaged or contracted with.",
        synonyms = ["contracts", "employs", "engages", "hires"]
      ) NO PROPERTIES
      LABEL CONTRACTS_WITH NO PROPERTIES,

    -- Inverse Edge: Contractor -> contractedBy -> Enterprise
    EnterpriseContractors AS EnterpriseContractorsContractedBy
      KEY (ContractorId, EnterpriseId)
      SOURCE KEY (ContractorId) REFERENCES Contractors (ContractorId)
      DESTINATION KEY (EnterpriseId) REFERENCES Enterprises (EnterpriseId)
      DEFAULT LABEL OPTIONS (
        description = "Inverse link connecting a contractor back to the engaging enterprise.",
        synonyms = ["serves", "supports", "works"]
      ) NO PROPERTIES
      LABEL CONTRACTED_BY NO PROPERTIES,

    -- Forward Edge: Contractor -> assignedToProject -> Project
    ContractorProjects
      KEY (ContractorId, ProjectId)
      SOURCE KEY (ContractorId) REFERENCES Contractors (ContractorId)
      DESTINATION KEY (ProjectId) REFERENCES Projects (ProjectId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates that a contractor is assigned to work on a specific project.",
        synonyms = ["assigned", "works", "contributes", "allocates"]
      ) NO PROPERTIES
      LABEL ASSIGNED_TO_PROJECT NO PROPERTIES,

    -- Inverse Edge: Project -> hasAssignedContractor -> Contractor
    ContractorProjects AS ProjectAssignedContractors
      KEY (ProjectId, ContractorId)
      SOURCE KEY (ProjectId) REFERENCES Projects (ProjectId)
      DESTINATION KEY (ContractorId) REFERENCES Contractors (ContractorId)
      DEFAULT LABEL OPTIONS (
        description = "Inverse link connecting a project to its assigned contractors.",
        synonyms = ["utilizes", "staffs", "engages", "includes"]
      ) NO PROPERTIES
      LABEL HAS_ASSIGNED_CONTRACTOR NO PROPERTIES
  );