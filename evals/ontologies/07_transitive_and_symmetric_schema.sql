-- =============================================================================
-- Physical Relational Schema (Table-Per-Concrete-Class)
-- =============================================================================

CREATE TABLE Divisions (
  DivisionId STRING(36) NOT NULL,
  DepartmentName STRING(MAX),
  BudgetCode STRING(MAX)
) PRIMARY KEY (DivisionId);

CREATE TABLE DivisionSubDepartments (
  DivisionId STRING(36) NOT NULL,
  ParentDivisionId STRING(36) NOT NULL,
  CONSTRAINT FK_SubDepartment_Parent FOREIGN KEY (ParentDivisionId) REFERENCES Divisions (DivisionId)
) PRIMARY KEY (DivisionId, ParentDivisionId),
  INTERLEAVE IN PARENT Divisions ON DELETE CASCADE;

CREATE TABLE Researchers (
  ResearcherId STRING(36) NOT NULL,
  ResearcherName STRING(MAX),
  OrcidId STRING(MAX)
) PRIMARY KEY (ResearcherId);

CREATE TABLE ResearcherCollaborations (
  ResearcherId STRING(36) NOT NULL,
  CollaboratorId STRING(36) NOT NULL,
  CONSTRAINT FK_Collab_Researcher FOREIGN KEY (ResearcherId) REFERENCES Researchers (ResearcherId),
  CONSTRAINT FK_Collab_Collaborator FOREIGN KEY (CollaboratorId) REFERENCES Researchers (ResearcherId)
) PRIMARY KEY (ResearcherId, CollaboratorId);

CREATE TABLE ResearcherDepartments (
  ResearcherId STRING(36) NOT NULL,
  DivisionId STRING(36) NOT NULL,
  CONSTRAINT FK_Member_Researcher FOREIGN KEY (ResearcherId) REFERENCES Researchers (ResearcherId),
  CONSTRAINT FK_Member_Division FOREIGN KEY (DivisionId) REFERENCES Divisions (DivisionId)
) PRIMARY KEY (ResearcherId, DivisionId);

-- =============================================================================
-- Logical Property Graph Schema
-- =============================================================================

CREATE OR REPLACE PROPERTY GRAPH TransitiveAndSymmetricGraph
  NODE TABLES (
    Divisions
      DEFAULT LABEL OPTIONS (
        description = "Interleaved child entity of Department representing hierarchical departmental structure.",
        synonyms = ["division", "department", "unit", "branch"]
      ) NO PROPERTIES
      LABEL Division PROPERTIES (DivisionId, DepartmentName, BudgetCode)
      LABEL Department PROPERTIES (DivisionId, DepartmentName, BudgetCode),
    Researchers
      DEFAULT LABEL OPTIONS (
        description = "Entity participating in symmetric collaboration networks.",
        synonyms = ["researcher", "scientist", "scholar", "investigator"]
      ) NO PROPERTIES
      LABEL Researcher PROPERTIES (ResearcherId, ResearcherName, OrcidId)
  )
  EDGE TABLES (
    DivisionSubDepartments
      SOURCE KEY (DivisionId) REFERENCES Divisions (DivisionId)
      DESTINATION KEY (ParentDivisionId) REFERENCES Divisions (DivisionId)
      DEFAULT LABEL OPTIONS (
        description = "Transitive parent-child link between departments.",
        synonyms = ["parent", "reports", "belongs", "under"]
      ) NO PROPERTIES
      LABEL SUB_DEPARTMENT_OF NO PROPERTIES,
    ResearcherCollaborations
      SOURCE KEY (ResearcherId) REFERENCES Researchers (ResearcherId)
      DESTINATION KEY (CollaboratorId) REFERENCES Researchers (ResearcherId)
      DEFAULT LABEL OPTIONS (
        description = "Symmetric collaboration relationship between researchers.",
        synonyms = ["collaborates", "partners", "coauthors", "works"]
      ) NO PROPERTIES
      LABEL COLLABORATES_WITH NO PROPERTIES,
    ResearcherDepartments
      SOURCE KEY (ResearcherId) REFERENCES Researchers (ResearcherId)
      DESTINATION KEY (DivisionId) REFERENCES Divisions (DivisionId)
      DEFAULT LABEL OPTIONS (
        description = "Links a researcher to the department they belong to.",
        synonyms = ["member", "belongs", "affiliated", "works"]
      ) NO PROPERTIES
      LABEL MEMBER_OF_DEPARTMENT NO PROPERTIES
  );