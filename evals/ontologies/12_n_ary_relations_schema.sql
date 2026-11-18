-- =============================================================================
-- Google Cloud Spanner Physical Relational Schema
-- Architecture: Table-Per-Concrete-Class Pattern with Flattened Inheritance
-- =============================================================================

CREATE TABLE Persons (
  PersonId STRING(MAX) NOT NULL,
  FullName STRING(MAX) NOT NULL
) PRIMARY KEY (PersonId);

CREATE TABLE Companies (
  CompanyId STRING(MAX) NOT NULL,
  CompanyName STRING(MAX) NOT NULL
) PRIMARY KEY (CompanyId);

CREATE TABLE Employments (
  EmploymentId STRING(MAX) NOT NULL,
  PersonId STRING(MAX) NOT NULL,
  CompanyId STRING(MAX) NOT NULL,
  JobTitle STRING(MAX) NOT NULL,
  SalaryAmount NUMERIC NOT NULL,
  StartDate DATE NOT NULL,
  EndDate DATE,
  IsFullTime BOOL,
  CONSTRAINT FK_Employments_Person FOREIGN KEY (PersonId) REFERENCES Persons (PersonId),
  CONSTRAINT FK_Employments_Company FOREIGN KEY (CompanyId) REFERENCES Companies (CompanyId)
) PRIMARY KEY (EmploymentId);

-- =============================================================================
-- Google Cloud Spanner Logical Property Graph Schema
-- Mapping W3C N-ary Association Class 'Employment' to Attributed Edge Tables
-- =============================================================================

CREATE PROPERTY GRAPH EmploymentGraph
  NODE TABLES (
    Persons
      KEY (PersonId)
      DEFAULT LABEL OPTIONS (
        description = "Represents an individual person who can be an employee.",
        synonyms = ["individual", "worker", "employee", "human", "candidate"]
      ) NO PROPERTIES
      LABEL Person PROPERTIES (PersonId, FullName),

    Companies
      KEY (CompanyId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a corporate entity or organization acting as an employer.",
        synonyms = ["organization", "employer", "enterprise", "business", "firm"]
      ) NO PROPERTIES
      LABEL Company PROPERTIES (CompanyId, CompanyName)
  )
  EDGE TABLES (
    -- Forward Edge: Person -> WORKS_FOR -> Company
    Employments
      KEY (EmploymentId)
      SOURCE KEY (PersonId) REFERENCES Persons (PersonId)
      DESTINATION KEY (CompanyId) REFERENCES Companies (CompanyId)
      DEFAULT LABEL OPTIONS (
        description = "Represents an employment contract linking an employee to their employing organization.",
        synonyms = ["works", "employed", "contracted", "serves"]
      ) NO PROPERTIES
      LABEL WORKS_FOR PROPERTIES (EmploymentId, JobTitle, SalaryAmount, StartDate, EndDate, IsFullTime)
      LABEL Employment PROPERTIES (EmploymentId, JobTitle, SalaryAmount, StartDate, EndDate, IsFullTime),

    -- Inverse Edge: Company -> EMPLOYS -> Person
    Employments AS CompanyEmployees
      KEY (EmploymentId)
      SOURCE KEY (CompanyId) REFERENCES Companies (CompanyId)
      DESTINATION KEY (PersonId) REFERENCES Persons (PersonId)
      DEFAULT LABEL OPTIONS (
        description = "Represents the employer relationship from a company to its hired personnel.",
        synonyms = ["employs", "hires", "staffs", "engages"]
      ) NO PROPERTIES
      LABEL EMPLOYS PROPERTIES (EmploymentId, JobTitle, SalaryAmount, StartDate, EndDate, IsFullTime)
  );