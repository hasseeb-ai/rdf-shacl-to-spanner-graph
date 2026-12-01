-- =============================================================================
-- 1. Physical Relational Schema (Table-Per-Concrete-Class)
-- =============================================================================

CREATE TABLE Managers (
  EntityIdentifier STRING(36) NOT NULL,
  LegalName STRING(100) NOT NULL,
  BadgeNumber STRING(20) NOT NULL,
  SpecialtyDomain STRING(MAX) NOT NULL,
  ManagementLevel INT64 NOT NULL
) PRIMARY KEY (EntityIdentifier);

CREATE TABLE RegularStaffs (
  EntityIdentifier STRING(36) NOT NULL,
  LegalName STRING(MAX),
  BadgeNumber STRING(MAX)
) PRIMARY KEY (EntityIdentifier);

CREATE TABLE Corporations (
  EntityIdentifier STRING(36) NOT NULL,
  LegalName STRING(MAX) NOT NULL
) PRIMARY KEY (EntityIdentifier);

CREATE TABLE NonGovernmentalOrgs (
  EntityIdentifier STRING(36) NOT NULL,
  LegalName STRING(MAX)
) PRIMARY KEY (EntityIdentifier);

CREATE TABLE DigitalAssets (
  DigitalAssetId STRING(36) NOT NULL,
  AppraisalValue NUMERIC NOT NULL,
  IsHighValue BOOL AS (AppraisalValue > 100000.00) STORED
) PRIMARY KEY (DigitalAssetId);

CREATE TABLE Departments (
  DepartmentId STRING(36) NOT NULL,
  DepartmentName STRING(MAX)
) PRIMARY KEY (DepartmentId);

-- =============================================================================
-- 2. Relationship / Edge Tables
-- =============================================================================

-- Inverse Properties: employsWorker <-> worksForOrganization
CREATE TABLE CorporationManagers (
  OrganizationId STRING(36) NOT NULL,
  EmployeeId STRING(36) NOT NULL,
  CONSTRAINT FK_CorpMgr_Org FOREIGN KEY (OrganizationId) REFERENCES Corporations (EntityIdentifier),
  CONSTRAINT FK_CorpMgr_Emp FOREIGN KEY (EmployeeId) REFERENCES Managers (EntityIdentifier)
) PRIMARY KEY (OrganizationId, EmployeeId);

CREATE TABLE CorporationRegularStaffs (
  OrganizationId STRING(36) NOT NULL,
  EmployeeId STRING(36) NOT NULL,
  CONSTRAINT FK_CorpStaff_Org FOREIGN KEY (OrganizationId) REFERENCES Corporations (EntityIdentifier),
  CONSTRAINT FK_CorpStaff_Emp FOREIGN KEY (EmployeeId) REFERENCES RegularStaffs (EntityIdentifier)
) PRIMARY KEY (OrganizationId, EmployeeId);

CREATE TABLE NgoManagers (
  OrganizationId STRING(36) NOT NULL,
  EmployeeId STRING(36) NOT NULL,
  CONSTRAINT FK_NgoMgr_Org FOREIGN KEY (OrganizationId) REFERENCES NonGovernmentalOrgs (EntityIdentifier),
  CONSTRAINT FK_NgoMgr_Emp FOREIGN KEY (EmployeeId) REFERENCES Managers (EntityIdentifier)
) PRIMARY KEY (OrganizationId, EmployeeId);

CREATE TABLE NgoRegularStaffs (
  OrganizationId STRING(36) NOT NULL,
  EmployeeId STRING(36) NOT NULL,
  CONSTRAINT FK_NgoStaff_Org FOREIGN KEY (OrganizationId) REFERENCES NonGovernmentalOrgs (EntityIdentifier),
  CONSTRAINT FK_NgoStaff_Emp FOREIGN KEY (EmployeeId) REFERENCES RegularStaffs (EntityIdentifier)
) PRIMARY KEY (OrganizationId, EmployeeId);

-- Subproperty: collaboratesOnProject (Symmetric, subPropertyOf interactsWith)
CREATE TABLE ManagerCollaborations (
  EmployeeAId STRING(36) NOT NULL,
  EmployeeBId STRING(36) NOT NULL,
  CONSTRAINT FK_MgrCollab_A FOREIGN KEY (EmployeeAId) REFERENCES Managers (EntityIdentifier),
  CONSTRAINT FK_MgrCollab_B FOREIGN KEY (EmployeeBId) REFERENCES Managers (EntityIdentifier)
) PRIMARY KEY (EmployeeAId, EmployeeBId);

CREATE TABLE RegularStaffCollaborations (
  EmployeeAId STRING(36) NOT NULL,
  EmployeeBId STRING(36) NOT NULL,
  CONSTRAINT FK_StaffCollab_A FOREIGN KEY (EmployeeAId) REFERENCES RegularStaffs (EntityIdentifier),
  CONSTRAINT FK_StaffCollab_B FOREIGN KEY (EmployeeBId) REFERENCES RegularStaffs (EntityIdentifier)
) PRIMARY KEY (EmployeeAId, EmployeeBId);

CREATE TABLE ManagerRegularStaffCollaborations (
  ManagerId STRING(36) NOT NULL,
  RegularStaffId STRING(36) NOT NULL,
  CONSTRAINT FK_MgrStaffCollab_Mgr FOREIGN KEY (ManagerId) REFERENCES Managers (EntityIdentifier),
  CONSTRAINT FK_MgrStaffCollab_Staff FOREIGN KEY (RegularStaffId) REFERENCES RegularStaffs (EntityIdentifier)
) PRIMARY KEY (ManagerId, RegularStaffId);

-- Subproperty: supervisesStaff (subPropertyOf interactsWith)
CREATE TABLE ManagerSupervisesStaff (
  ManagerId STRING(36) NOT NULL,
  RegularStaffId STRING(36) NOT NULL,
  CONSTRAINT FK_Supervises_Mgr FOREIGN KEY (ManagerId) REFERENCES Managers (EntityIdentifier),
  CONSTRAINT FK_Supervises_Staff FOREIGN KEY (RegularStaffId) REFERENCES RegularStaffs (EntityIdentifier)
) PRIMARY KEY (ManagerId, RegularStaffId);

-- Transitive Self-Referencing Property: parentDepartmentOf
CREATE TABLE DepartmentHierarchies (
  ParentDepartmentId STRING(36) NOT NULL,
  ChildDepartmentId STRING(36) NOT NULL,
  CONSTRAINT FK_Dept_Parent FOREIGN KEY (ParentDepartmentId) REFERENCES Departments (DepartmentId),
  CONSTRAINT FK_Dept_Child FOREIGN KEY (ChildDepartmentId) REFERENCES Departments (DepartmentId)
) PRIMARY KEY (ParentDepartmentId, ChildDepartmentId);

-- =============================================================================
-- 3. Property Graph Schema
-- =============================================================================

CREATE OR REPLACE PROPERTY GRAPH ComprehensiveTestGraph
  NODE TABLES (
    Managers
      KEY (EntityIdentifier)
      DEFAULT LABEL OPTIONS (
        description = "Diamond multiple inheritance concrete class representing a manager who is both an employee and a lead specialist.",
        synonyms = ["manager", "supervisor", "director", "lead"]
      ) NO PROPERTIES
      LABEL Manager PROPERTIES (EntityIdentifier, LegalName, BadgeNumber, SpecialtyDomain, ManagementLevel)
      LABEL Employee PROPERTIES (EntityIdentifier, LegalName, BadgeNumber)
      LABEL LeadSpecialist PROPERTIES (EntityIdentifier, LegalName, SpecialtyDomain)
      LABEL Individual PROPERTIES (EntityIdentifier, LegalName)
      LABEL LegalEntity PROPERTIES (EntityIdentifier, LegalName),

    RegularStaffs
      KEY (EntityIdentifier)
      DEFAULT LABEL OPTIONS (
        description = "Concrete leaf class representing regular staff employees.",
        synonyms = ["staff", "worker", "personnel", "employee"]
      ) NO PROPERTIES
      LABEL RegularStaff PROPERTIES (EntityIdentifier, LegalName, BadgeNumber)
      LABEL Employee PROPERTIES (EntityIdentifier, LegalName, BadgeNumber)
      LABEL Individual PROPERTIES (EntityIdentifier, LegalName)
      LABEL LegalEntity PROPERTIES (EntityIdentifier, LegalName),

    Corporations
      KEY (EntityIdentifier)
      DEFAULT LABEL OPTIONS (
        description = "Concrete leaf class representing a corporate legal entity, disjoint from non-governmental organizations.",
        synonyms = ["corporation", "company", "enterprise", "firm"]
      ) NO PROPERTIES
      LABEL Corporation PROPERTIES (EntityIdentifier, LegalName)
      LABEL Organization PROPERTIES (EntityIdentifier, LegalName)
      LABEL LegalEntity PROPERTIES (EntityIdentifier, LegalName),

    NonGovernmentalOrgs
      KEY (EntityIdentifier)
      DEFAULT LABEL OPTIONS (
        description = "Concrete leaf class representing a non-governmental organization.",
        synonyms = ["ngo", "nonprofit", "charity", "organization"]
      ) NO PROPERTIES
      LABEL NonGovernmentalOrg PROPERTIES (EntityIdentifier, LegalName)
      LABEL Organization PROPERTIES (EntityIdentifier, LegalName)
      LABEL LegalEntity PROPERTIES (EntityIdentifier, LegalName),

    DigitalAssets
      KEY (DigitalAssetId)
      DEFAULT LABEL OPTIONS (
        description = "Concrete leaf class representing a digital asset with an appraisal value and high-value classification.",
        synonyms = ["asset", "digital", "property", "holding"]
      ) NO PROPERTIES
      LABEL DigitalAsset PROPERTIES (DigitalAssetId, AppraisalValue, IsHighValue)
      LABEL Asset NO PROPERTIES,

    Departments
      KEY (DepartmentId)
      DEFAULT LABEL OPTIONS (
        description = "Organizational department participating in a self-referencing transitive hierarchy.",
        synonyms = ["department", "division", "unit", "team"]
      ) NO PROPERTIES
      LABEL Department PROPERTIES (DepartmentId, DepartmentName)
  )
  EDGE TABLES (
    -- Forward Edges: employsWorker (Organization -> Employee)
    CorporationManagers
      SOURCE KEY (OrganizationId) REFERENCES Corporations (EntityIdentifier)
      DESTINATION KEY (EmployeeId) REFERENCES Managers (EntityIdentifier)
      DEFAULT LABEL OPTIONS (
        description = "Links a corporation to a manager it employs.",
        synonyms = ["employs", "hires", "retains", "engages"]
      ) NO PROPERTIES
      LABEL EMPLOYS_WORKER NO PROPERTIES,

    CorporationRegularStaffs
      SOURCE KEY (OrganizationId) REFERENCES Corporations (EntityIdentifier)
      DESTINATION KEY (EmployeeId) REFERENCES RegularStaffs (EntityIdentifier)
      DEFAULT LABEL OPTIONS (
        description = "Links a corporation to regular staff it employs.",
        synonyms = ["employs", "hires", "retains", "engages"]
      ) NO PROPERTIES
      LABEL EMPLOYS_WORKER NO PROPERTIES,

    NgoManagers
      SOURCE KEY (OrganizationId) REFERENCES NonGovernmentalOrgs (EntityIdentifier)
      DESTINATION KEY (EmployeeId) REFERENCES Managers (EntityIdentifier)
      DEFAULT LABEL OPTIONS (
        description = "Links a non-governmental organization to a manager it employs.",
        synonyms = ["employs", "hires", "retains", "engages"]
      ) NO PROPERTIES
      LABEL EMPLOYS_WORKER NO PROPERTIES,

    NgoRegularStaffs
      SOURCE KEY (OrganizationId) REFERENCES NonGovernmentalOrgs (EntityIdentifier)
      DESTINATION KEY (EmployeeId) REFERENCES RegularStaffs (EntityIdentifier)
      DEFAULT LABEL OPTIONS (
        description = "Links a non-governmental organization to regular staff it employs.",
        synonyms = ["employs", "hires", "retains", "engages"]
      ) NO PROPERTIES
      LABEL EMPLOYS_WORKER NO PROPERTIES,

    -- Inverse Edges: worksForOrganization (Employee -> Organization)
    CorporationManagers AS ManagerWorksForCorporation
      SOURCE KEY (EmployeeId) REFERENCES Managers (EntityIdentifier)
      DESTINATION KEY (OrganizationId) REFERENCES Corporations (EntityIdentifier)
      DEFAULT LABEL OPTIONS (
        description = "Links a manager to the corporation they work for.",
        synonyms = ["works", "serves", "belongs", "reports"]
      ) NO PROPERTIES
      LABEL WORKS_FOR_ORGANIZATION NO PROPERTIES,

    CorporationRegularStaffs AS StaffWorksForCorporation
      SOURCE KEY (EmployeeId) REFERENCES RegularStaffs (EntityIdentifier)
      DESTINATION KEY (OrganizationId) REFERENCES Corporations (EntityIdentifier)
      DEFAULT LABEL OPTIONS (
        description = "Links regular staff to the corporation they work for.",
        synonyms = ["works", "serves", "belongs", "reports"]
      ) NO PROPERTIES
      LABEL WORKS_FOR_ORGANIZATION NO PROPERTIES,

    NgoManagers AS ManagerWorksForNgo
      SOURCE KEY (EmployeeId) REFERENCES Managers (EntityIdentifier)
      DESTINATION KEY (OrganizationId) REFERENCES NonGovernmentalOrgs (EntityIdentifier)
      DEFAULT LABEL OPTIONS (
        description = "Links a manager to the non-governmental organization they work for.",
        synonyms = ["works", "serves", "belongs", "reports"]
      ) NO PROPERTIES
      LABEL WORKS_FOR_ORGANIZATION NO PROPERTIES,

    NgoRegularStaffs AS StaffWorksForNgo
      SOURCE KEY (EmployeeId) REFERENCES RegularStaffs (EntityIdentifier)
      DESTINATION KEY (OrganizationId) REFERENCES NonGovernmentalOrgs (EntityIdentifier)
      DEFAULT LABEL OPTIONS (
        description = "Links regular staff to the non-governmental organization they work for.",
        synonyms = ["works", "serves", "belongs", "reports"]
      ) NO PROPERTIES
      LABEL WORKS_FOR_ORGANIZATION NO PROPERTIES,

    -- Subproperty Edges: collaboratesOnProject (subPropertyOf interactsWith)
    ManagerCollaborations
      SOURCE KEY (EmployeeAId) REFERENCES Managers (EntityIdentifier)
      DESTINATION KEY (EmployeeBId) REFERENCES Managers (EntityIdentifier)
      DEFAULT LABEL OPTIONS (
        description = "Symmetric collaboration relationship between managers on a project.",
        synonyms = ["collaborates", "partners", "cooperates", "interacts"]
      ) NO PROPERTIES
      LABEL COLLABORATES_ON_PROJECT NO PROPERTIES
      LABEL INTERACTS_WITH NO PROPERTIES,

    RegularStaffCollaborations
      SOURCE KEY (EmployeeAId) REFERENCES RegularStaffs (EntityIdentifier)
      DESTINATION KEY (EmployeeBId) REFERENCES RegularStaffs (EntityIdentifier)
      DEFAULT LABEL OPTIONS (
        description = "Symmetric collaboration relationship between regular staff on a project.",
        synonyms = ["collaborates", "partners", "cooperates", "interacts"]
      ) NO PROPERTIES
      LABEL COLLABORATES_ON_PROJECT NO PROPERTIES
      LABEL INTERACTS_WITH NO PROPERTIES,

    ManagerRegularStaffCollaborations
      SOURCE KEY (ManagerId) REFERENCES Managers (EntityIdentifier)
      DESTINATION KEY (RegularStaffId) REFERENCES RegularStaffs (EntityIdentifier)
      DEFAULT LABEL OPTIONS (
        description = "Symmetric collaboration relationship between a manager and regular staff on a project.",
        synonyms = ["collaborates", "partners", "cooperates", "interacts"]
      ) NO PROPERTIES
      LABEL COLLABORATES_ON_PROJECT NO PROPERTIES
      LABEL INTERACTS_WITH NO PROPERTIES,

    -- Subproperty Edge: supervisesStaff (subPropertyOf interactsWith)
    ManagerSupervisesStaff
      SOURCE KEY (ManagerId) REFERENCES Managers (EntityIdentifier)
      DESTINATION KEY (RegularStaffId) REFERENCES RegularStaffs (EntityIdentifier)
      DEFAULT LABEL OPTIONS (
        description = "Links a manager to the regular staff they supervise.",
        synonyms = ["supervises", "manages", "oversees", "directs"]
      ) NO PROPERTIES
      LABEL SUPERVISES_STAFF NO PROPERTIES
      LABEL INTERACTS_WITH NO PROPERTIES,

    -- Transitive Edge: parentDepartmentOf
    DepartmentHierarchies
      SOURCE KEY (ParentDepartmentId) REFERENCES Departments (DepartmentId)
      DESTINATION KEY (ChildDepartmentId) REFERENCES Departments (DepartmentId)
      DEFAULT LABEL OPTIONS (
        description = "Transitive hierarchical relationship from a parent department to a child department.",
        synonyms = ["contains", "oversees", "parents", "groups"]
      ) NO PROPERTIES
      LABEL PARENT_DEPARTMENT_OF NO PROPERTIES
  );