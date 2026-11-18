-- =============================================================================
-- 1. PHYSICAL RELATIONAL DDL (GOOGLE CLOUD SPANNER)
-- =============================================================================

-- Concrete Table: Managers (Diamond Multiple Inheritance)
CREATE TABLE Managers (
  ManagerId STRING(36) NOT NULL,
  EntityIdentifier STRING(36) NOT NULL,
  LegalName STRING(100) NOT NULL,
  BadgeNumber STRING(20) NOT NULL,
  SpecialtyDomain STRING(MAX) NOT NULL,
  ManagementLevel INT64 NOT NULL
) PRIMARY KEY (ManagerId);

-- Concrete Table: RegularStaffMembers
CREATE TABLE RegularStaffMembers (
  StaffId STRING(36) NOT NULL,
  EntityIdentifier STRING(36) NOT NULL,
  LegalName STRING(MAX) NOT NULL,
  BadgeNumber STRING(MAX) NOT NULL
) PRIMARY KEY (StaffId);

-- Concrete Table: Corporations (Disjoint from NonGovernmentalOrgs)
CREATE TABLE Corporations (
  CorporationId STRING(36) NOT NULL,
  EntityIdentifier STRING(36) NOT NULL,
  LegalName STRING(MAX) NOT NULL
) PRIMARY KEY (CorporationId);

-- Concrete Table: NonGovernmentalOrgs (Disjoint from Corporations)
CREATE TABLE NonGovernmentalOrgs (
  NgoId STRING(36) NOT NULL,
  EntityIdentifier STRING(36) NOT NULL,
  LegalName STRING(MAX) NOT NULL
) PRIMARY KEY (NgoId);

-- Concrete Table: DigitalAssets (with Stored Generated Column for Equivalent Class)
CREATE TABLE DigitalAssets (
  DigitalAssetId STRING(36) NOT NULL,
  AppraisalValue NUMERIC NOT NULL,
  IsHighValue BOOL AS (AppraisalValue > 100000.00) STORED
) PRIMARY KEY (DigitalAssetId);

-- Concrete Table: Departments (Self-Referencing Transitive Hierarchy)
CREATE TABLE Departments (
  DepartmentId STRING(36) NOT NULL,
  DepartmentName STRING(MAX) NOT NULL,
  ParentDepartmentId STRING(36),
  CONSTRAINT FK_Department_Parent FOREIGN KEY (ParentDepartmentId) REFERENCES Departments (DepartmentId)
) PRIMARY KEY (DepartmentId);

-- Relational Edge Table: Corporation to Employees (Managers + Regular Staff)
CREATE TABLE CorporationEmployees (
  CorporationId STRING(36) NOT NULL,
  EmployeeId STRING(36) NOT NULL,
  CONSTRAINT FK_CorpEmp_Corp FOREIGN KEY (CorporationId) REFERENCES Corporations (CorporationId)
) PRIMARY KEY (CorporationId, EmployeeId);

-- Relational Edge Table: NonGovernmentalOrg to Employees (Managers + Regular Staff)
CREATE TABLE NonGovernmentalOrgEmployees (
  NgoId STRING(36) NOT NULL,
  EmployeeId STRING(36) NOT NULL,
  CONSTRAINT FK_NgoEmp_Ngo FOREIGN KEY (NgoId) REFERENCES NonGovernmentalOrgs (NgoId)
) PRIMARY KEY (NgoId, EmployeeId);

-- Relational Edge Table: Manager Supervises Regular Staff (Subproperty of interactsWith)
CREATE TABLE ManagerSupervisesStaff (
  ManagerId STRING(36) NOT NULL,
  StaffId STRING(36) NOT NULL,
  CONSTRAINT FK_Supervise_Manager FOREIGN KEY (ManagerId) REFERENCES Managers (ManagerId),
  CONSTRAINT FK_Supervise_Staff FOREIGN KEY (StaffId) REFERENCES RegularStaffMembers (StaffId)
) PRIMARY KEY (ManagerId, StaffId);

-- Relational Edge Table: Employee Collaborates On Project (Symmetric Subproperty of interactsWith)
CREATE TABLE EmployeeProjectCollaborations (
  SourceEmployeeId STRING(36) NOT NULL,
  TargetEmployeeId STRING(36) NOT NULL
) PRIMARY KEY (SourceEmployeeId, TargetEmployeeId);

-- =============================================================================
-- 2. LOGICAL PROPERTY GRAPH SCHEMA (GQL-COMPLIANT)
-- =============================================================================

CREATE OR REPLACE PROPERTY GRAPH ComprehensiveTestGraph
  NODE TABLES (
    -- Node: Managers
    Managers
      KEY (ManagerId)
      DEFAULT LABEL OPTIONS (
        description = "Diamond multiple inheritance node combining employee and lead specialist roles.",
        synonyms = ["lead", "director", "supervisor", "executive"]
      ) NO PROPERTIES
      LABEL Manager PROPERTIES (ManagerId, EntityIdentifier, LegalName, BadgeNumber, SpecialtyDomain, ManagementLevel)
      LABEL Employee PROPERTIES (ManagerId AS EmployeeId, EntityIdentifier, LegalName, BadgeNumber)
      LABEL LeadSpecialist PROPERTIES (ManagerId AS SpecialistId, SpecialtyDomain)
      LABEL Individual PROPERTIES (ManagerId AS IndividualId, EntityIdentifier, LegalName)
      LABEL LegalEntity PROPERTIES (ManagerId AS LegalEntityId, EntityIdentifier, LegalName),

    -- Node: RegularStaffMembers
    RegularStaffMembers
      KEY (StaffId)
      DEFAULT LABEL OPTIONS (
        description = "Represents individual staff members within an organization.",
        synonyms = ["worker", "staff", "associate", "contributor"]
      ) NO PROPERTIES
      LABEL RegularStaff PROPERTIES (StaffId, EntityIdentifier, LegalName, BadgeNumber)
      LABEL Employee PROPERTIES (StaffId AS EmployeeId, EntityIdentifier, LegalName, BadgeNumber)
      LABEL Individual PROPERTIES (StaffId AS IndividualId, EntityIdentifier, LegalName)
      LABEL LegalEntity PROPERTIES (StaffId AS LegalEntityId, EntityIdentifier, LegalName),

    -- Node: Corporations
    Corporations
      KEY (CorporationId)
      DEFAULT LABEL OPTIONS (
        description = "Represents incorporated commercial business entities.",
        synonyms = ["company", "enterprise", "business", "firm"]
      ) NO PROPERTIES
      LABEL Corporation PROPERTIES (CorporationId, EntityIdentifier, LegalName)
      LABEL Organization PROPERTIES (CorporationId AS OrgId, EntityIdentifier, LegalName)
      LABEL LegalEntity PROPERTIES (CorporationId AS LegalEntityId, EntityIdentifier, LegalName),

    -- Node: NonGovernmentalOrgs
    NonGovernmentalOrgs
      KEY (NgoId)
      DEFAULT LABEL OPTIONS (
        description = "Represents non-profit and non-governmental entities.",
        synonyms = ["nonprofit", "charity", "ngo", "foundation"]
      ) NO PROPERTIES
      LABEL NonGovernmentalOrg PROPERTIES (NgoId, EntityIdentifier, LegalName)
      LABEL Organization PROPERTIES (NgoId AS OrgId, EntityIdentifier, LegalName)
      LABEL LegalEntity PROPERTIES (NgoId AS LegalEntityId, EntityIdentifier, LegalName),

    -- Node: DigitalAssets
    DigitalAssets
      KEY (DigitalAssetId)
      DEFAULT LABEL OPTIONS (
        description = "Represents valuation-tracked digital and intangible assets.",
        synonyms = ["token", "artifact", "resource", "holding"]
      ) NO PROPERTIES
      LABEL DigitalAsset PROPERTIES (DigitalAssetId, AppraisalValue, IsHighValue)
      LABEL Asset PROPERTIES (DigitalAssetId AS AssetId, AppraisalValue),

    -- Node: Departments
    Departments
      KEY (DepartmentId)
      DEFAULT LABEL OPTIONS (
        description = "Represents an organizational department in a hierarchical tree.",
        synonyms = ["division", "unit", "section", "branch"]
      ) NO PROPERTIES
      LABEL Department PROPERTIES (DepartmentId, DepartmentName)
  )
  EDGE TABLES (
    -- Forward Edge: Corporation employs Manager
    CorporationEmployees AS CorporationEmploysManager
      KEY (CorporationId, EmployeeId)
      SOURCE KEY (CorporationId) REFERENCES Corporations (CorporationId)
      DESTINATION KEY (EmployeeId) REFERENCES Managers (ManagerId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates that a corporation employs a manager.",
        synonyms = ["hires", "employs", "staffs", "engages"]
      ) NO PROPERTIES
      LABEL EMPLOYS_WORKER NO PROPERTIES,

    -- Inverse Edge: Manager works for Corporation
    CorporationEmployees AS ManagerWorksForCorporation
      KEY (EmployeeId, CorporationId)
      SOURCE KEY (EmployeeId) REFERENCES Managers (ManagerId)
      DESTINATION KEY (CorporationId) REFERENCES Corporations (CorporationId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates that a manager works for a corporation.",
        synonyms = ["serves", "supports", "assists", "represents"]
      ) NO PROPERTIES
      LABEL WORKS_FOR_ORGANIZATION NO PROPERTIES,

    -- Forward Edge: Corporation employs Regular Staff
    CorporationEmployees AS CorporationEmploysRegularStaff
      KEY (CorporationId, EmployeeId)
      SOURCE KEY (CorporationId) REFERENCES Corporations (CorporationId)
      DESTINATION KEY (EmployeeId) REFERENCES RegularStaffMembers (StaffId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates that a corporation employs a staff member.",
        synonyms = ["hires", "employs", "staffs", "engages"]
      ) NO PROPERTIES
      LABEL EMPLOYS_WORKER NO PROPERTIES,

    -- Inverse Edge: Regular Staff works for Corporation
    CorporationEmployees AS RegularStaffWorksForCorporation
      KEY (EmployeeId, CorporationId)
      SOURCE KEY (EmployeeId) REFERENCES RegularStaffMembers (StaffId)
      DESTINATION KEY (CorporationId) REFERENCES Corporations (CorporationId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates that a staff member works for a corporation.",
        synonyms = ["serves", "supports", "assists", "represents"]
      ) NO PROPERTIES
      LABEL WORKS_FOR_ORGANIZATION NO PROPERTIES,

    -- Forward Edge: NGO employs Manager
    NonGovernmentalOrgEmployees AS NgoEmploysManager
      KEY (NgoId, EmployeeId)
      SOURCE KEY (NgoId) REFERENCES NonGovernmentalOrgs (NgoId)
      DESTINATION KEY (EmployeeId) REFERENCES Managers (ManagerId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates that an NGO employs a manager.",
        synonyms = ["hires", "employs", "staffs", "engages"]
      ) NO PROPERTIES
      LABEL EMPLOYS_WORKER NO PROPERTIES,

    -- Inverse Edge: Manager works for NGO
    NonGovernmentalOrgEmployees AS ManagerWorksForNgo
      KEY (EmployeeId, NgoId)
      SOURCE KEY (EmployeeId) REFERENCES Managers (ManagerId)
      DESTINATION KEY (NgoId) REFERENCES NonGovernmentalOrgs (NgoId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates that a manager works for an NGO.",
        synonyms = ["serves", "supports", "assists", "represents"]
      ) NO PROPERTIES
      LABEL WORKS_FOR_ORGANIZATION NO PROPERTIES,

    -- Forward Edge: NGO employs Regular Staff
    NonGovernmentalOrgEmployees AS NgoEmploysRegularStaff
      KEY (NgoId, EmployeeId)
      SOURCE KEY (NgoId) REFERENCES NonGovernmentalOrgs (NgoId)
      DESTINATION KEY (EmployeeId) REFERENCES RegularStaffMembers (StaffId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates that an NGO employs a regular staff member.",
        synonyms = ["hires", "employs", "staffs", "engages"]
      ) NO PROPERTIES
      LABEL EMPLOYS_WORKER NO PROPERTIES,

    -- Inverse Edge: Regular Staff works for NGO
    NonGovernmentalOrgEmployees AS RegularStaffWorksForNgo
      KEY (EmployeeId, NgoId)
      SOURCE KEY (EmployeeId) REFERENCES RegularStaffMembers (StaffId)
      DESTINATION KEY (NgoId) REFERENCES NonGovernmentalOrgs (NgoId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates that a regular staff member works for an NGO.",
        synonyms = ["serves", "supports", "assists", "represents"]
      ) NO PROPERTIES
      LABEL WORKS_FOR_ORGANIZATION NO PROPERTIES,

    -- Subproperty Edge: Manager Supervises Regular Staff (Subproperty of interactsWith)
    ManagerSupervisesStaff
      KEY (ManagerId, StaffId)
      SOURCE KEY (ManagerId) REFERENCES Managers (ManagerId)
      DESTINATION KEY (StaffId) REFERENCES RegularStaffMembers (StaffId)
      DEFAULT LABEL OPTIONS (
        description = "Specifies a managerial supervision link over regular staff members.",
        synonyms = ["manages", "directs", "oversees", "leads"]
      ) NO PROPERTIES
      LABEL SUPERVISES_STAFF NO PROPERTIES
      LABEL INTERACTS_WITH NO PROPERTIES,

    -- Symmetric Subproperty Edge: Employee Collaborates On Project (Manager -> RegularStaff)
    EmployeeProjectCollaborations AS CollabManagerToStaff
      KEY (SourceEmployeeId, TargetEmployeeId)
      SOURCE KEY (SourceEmployeeId) REFERENCES Managers (ManagerId)
      DESTINATION KEY (TargetEmployeeId) REFERENCES RegularStaffMembers (StaffId)
      DEFAULT LABEL OPTIONS (
        description = "Denotes project collaboration between a manager and a staff member.",
        synonyms = ["partners", "coordinates", "assists", "cooperates"]
      ) NO PROPERTIES
      LABEL COLLABORATES_ON_PROJECT NO PROPERTIES
      LABEL INTERACTS_WITH NO PROPERTIES,

    -- Symmetric Subproperty Edge: Employee Collaborates On Project (RegularStaff -> Manager)
    EmployeeProjectCollaborations AS CollabStaffToManager
      KEY (SourceEmployeeId, TargetEmployeeId)
      SOURCE KEY (SourceEmployeeId) REFERENCES RegularStaffMembers (StaffId)
      DESTINATION KEY (TargetEmployeeId) REFERENCES Managers (ManagerId)
      DEFAULT LABEL OPTIONS (
        description = "Denotes project collaboration between a staff member and a manager.",
        synonyms = ["partners", "coordinates", "assists", "cooperates"]
      ) NO PROPERTIES
      LABEL COLLABORATES_ON_PROJECT NO PROPERTIES
      LABEL INTERACTS_WITH NO PROPERTIES,

    -- Transitive Hierarchy Edge: Department Parent to Sub-Department
    Departments AS DepartmentHierarchy
      KEY (DepartmentId)
      SOURCE KEY (ParentDepartmentId) REFERENCES Departments (DepartmentId)
      DESTINATION KEY (DepartmentId) REFERENCES Departments (DepartmentId)
      DEFAULT LABEL OPTIONS (
        description = "Hierarchical link connecting a parent department to a sub-department.",
        synonyms = ["contains", "includes", "encloses", "branches"]
      ) NO PROPERTIES
      LABEL PARENT_DEPARTMENT_OF NO PROPERTIES
  );