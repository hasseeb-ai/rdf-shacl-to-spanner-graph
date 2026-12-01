-- ============================================================================
-- Physical Relational Schema (Google Cloud Spanner)
-- ============================================================================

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
  EmployeeId STRING(MAX) NOT NULL,
  EmployerId STRING(MAX) NOT NULL,
  JobTitle STRING(MAX) NOT NULL,
  SalaryAmount NUMERIC NOT NULL,
  StartDate DATE NOT NULL,
  EndDate DATE,
  IsFullTime BOOL,
  CONSTRAINT FK_Employments_Employee FOREIGN KEY (EmployeeId) REFERENCES Persons (PersonId),
  CONSTRAINT FK_Employments_Employer FOREIGN KEY (EmployerId) REFERENCES Companies (CompanyId)
) PRIMARY KEY (EmploymentId);

-- ============================================================================
-- Logical Property Graph Schema (Google Cloud Spanner Graph)
-- ============================================================================

CREATE OR REPLACE PROPERTY GRAPH NaryGraph
  NODE TABLES (
    Persons
      DEFAULT LABEL OPTIONS (
        description = "Represents a person.",
        synonyms = ["individual", "employee", "worker", "human"]
      ) NO PROPERTIES
      LABEL Person PROPERTIES (PersonId, FullName),
    Companies
      DEFAULT LABEL OPTIONS (
        description = "Represents a company or organization.",
        synonyms = ["organization", "employer", "firm", "business"]
      ) NO PROPERTIES
      LABEL Company PROPERTIES (CompanyId, CompanyName)
  )
  EDGE TABLES (
    Employments
      KEY (EmploymentId)
      SOURCE KEY (EmployeeId) REFERENCES Persons (PersonId)
      DESTINATION KEY (EmployerId) REFERENCES Companies (CompanyId)
      DEFAULT LABEL OPTIONS (
        description = "Represents an employment relationship between a person and a company.",
        synonyms = ["employed", "works", "employment", "hired"]
      ) NO PROPERTIES
      LABEL EMPLOYMENT PROPERTIES (EmploymentId, JobTitle, SalaryAmount, StartDate, EndDate, IsFullTime)
  );