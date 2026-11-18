-- =============================================================================
-- Google Cloud Spanner Physical Relational Schema
-- =============================================================================

CREATE TABLE Departments (
  DepartmentId STRING(36) NOT NULL,
  DepartmentName STRING(MAX),
  BudgetCode STRING(MAX)
) PRIMARY KEY (DepartmentId);

CREATE TABLE Divisions (
  DepartmentId STRING(36) NOT NULL,
  DivisionId STRING(36) NOT NULL,
  DepartmentName STRING(MAX),
  BudgetCode STRING(MAX)
) PRIMARY KEY (DepartmentId, DivisionId),
  INTERLEAVE IN PARENT Departments ON DELETE CASCADE;

CREATE TABLE Researchers (
  ResearcherId STRING(36) NOT NULL,
  ResearcherName STRING(MAX),
  OrcidId STRING(MAX)
) PRIMARY KEY (ResearcherId);

CREATE TABLE DepartmentSubDepartments (
  ChildDepartmentId STRING(36) NOT NULL,
  ParentDepartmentId STRING(36) NOT NULL,
  CONSTRAINT FK_DepartmentSub_Child FOREIGN KEY (ChildDepartmentId) REFERENCES Departments (DepartmentId),
  CONSTRAINT FK_DepartmentSub_Parent FOREIGN KEY (ParentDepartmentId) REFERENCES Departments (DepartmentId)
) PRIMARY KEY (ChildDepartmentId, ParentDepartmentId);

CREATE TABLE ResearcherCollaborations (
  ResearcherId STRING(36) NOT NULL,
  CollaboratorId STRING(36) NOT NULL,
  CONSTRAINT FK_Collab_Researcher FOREIGN KEY (ResearcherId) REFERENCES Researchers (ResearcherId),
  CONSTRAINT FK_Collab_Collaborator FOREIGN KEY (CollaboratorId) REFERENCES Researchers (ResearcherId)
) PRIMARY KEY (ResearcherId, CollaboratorId);

CREATE TABLE ResearcherDepartmentMemberships (
  ResearcherId STRING(36) NOT NULL,
  DepartmentId STRING(36) NOT NULL,
  CONSTRAINT FK_Member_Researcher FOREIGN KEY (ResearcherId) REFERENCES Researchers (ResearcherId),
  CONSTRAINT FK_Member_Department FOREIGN KEY (DepartmentId) REFERENCES Departments (DepartmentId)
) PRIMARY KEY (ResearcherId, DepartmentId);

-- =============================================================================
-- Google Cloud Spanner Property Graph Schema
-- =============================================================================

CREATE OR REPLACE PROPERTY GRAPH TransitiveAndSymmetricGraph
  NODE TABLES (
    Departments
      KEY (DepartmentId)
      DEFAULT LABEL OPTIONS (
        description = "Represents hierarchical departmental structure.",
        synonyms = ["department", "unit", "faculty", "division"]
      ) NO PROPERTIES
      LABEL Department PROPERTIES (DepartmentId, DepartmentName, BudgetCode),

    Divisions
      KEY (DepartmentId, DivisionId)
      DEFAULT LABEL OPTIONS (
        description = "Interleaved child entity of Department.",
        synonyms = ["division", "subdivision", "section", "branch"]
      ) NO PROPERTIES
      LABEL Division PROPERTIES (DepartmentId, DivisionId, DepartmentName, BudgetCode),

    Researchers
      KEY (ResearcherId)
      DEFAULT LABEL OPTIONS (
        description = "Entity participating in symmetric collaboration networks.",
        synonyms = ["researcher", "scholar", "scientist", "investigator", "academic"]
      ) NO PROPERTIES
      LABEL Researcher PROPERTIES (ResearcherId, ResearcherName, OrcidId)
  )
  EDGE TABLES (
    DepartmentSubDepartments
      KEY (ChildDepartmentId, ParentDepartmentId)
      SOURCE KEY (ChildDepartmentId) REFERENCES Departments (DepartmentId)
      DESTINATION KEY (ParentDepartmentId) REFERENCES Departments (DepartmentId)
      DEFAULT LABEL OPTIONS (
        description = "Transitive parent-child link between departments.",
        synonyms = ["parent", "subdepartment", "hierarchy", "branch"]
      ) NO PROPERTIES
      LABEL SUB_DEPARTMENT_OF NO PROPERTIES,

    ResearcherCollaborations
      KEY (ResearcherId, CollaboratorId)
      SOURCE KEY (ResearcherId) REFERENCES Researchers (ResearcherId)
      DESTINATION KEY (CollaboratorId) REFERENCES Researchers (ResearcherId)
      DEFAULT LABEL OPTIONS (
        description = "Symmetric collaboration link between researchers.",
        synonyms = ["collaborates", "partners", "coauthors", "works"]
      ) NO PROPERTIES
      LABEL COLLABORATES_WITH NO PROPERTIES,

    ResearcherDepartmentMemberships
      KEY (ResearcherId, DepartmentId)
      SOURCE KEY (ResearcherId) REFERENCES Researchers (ResearcherId)
      DESTINATION KEY (DepartmentId) REFERENCES Departments (DepartmentId)
      DEFAULT LABEL OPTIONS (
        description = "Associates a researcher with their parent department.",
        synonyms = ["member", "affiliated", "belongs", "joins"]
      ) NO PROPERTIES
      LABEL MEMBER_OF_DEPARTMENT NO PROPERTIES
  );