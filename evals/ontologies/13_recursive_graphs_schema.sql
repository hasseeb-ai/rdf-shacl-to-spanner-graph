-- ============================================================================
-- Physical Relational Schema (GoogleSQL)
-- ============================================================================

CREATE TABLE Employees (
  EmployeeId STRING(36) NOT NULL,
  EmployeeName STRING(MAX),
  JobTitle STRING(MAX),
  ManagerId STRING(36),
  CONSTRAINT FK_Employees_ReportsTo FOREIGN KEY (ManagerId) REFERENCES Employees (EmployeeId)
) PRIMARY KEY (EmployeeId);

CREATE TABLE Components (
  ComponentId STRING(36) NOT NULL,
  ComponentName STRING(MAX),
  SemanticVersion STRING(MAX)
) PRIMARY KEY (ComponentId);

CREATE TABLE ComponentDependencies (
  ComponentId STRING(36) NOT NULL,
  DependsOnComponentId STRING(36) NOT NULL,
  CONSTRAINT FK_ComponentDependencies_Source FOREIGN KEY (ComponentId) REFERENCES Components (ComponentId),
  CONSTRAINT FK_ComponentDependencies_Target FOREIGN KEY (DependsOnComponentId) REFERENCES Components (ComponentId)
) PRIMARY KEY (ComponentId, DependsOnComponentId);

-- ============================================================================
-- Logical Property Graph Schema (Spanner Graph DDL)
-- ============================================================================

CREATE PROPERTY GRAPH RecursiveGraph
  NODE TABLES (
    Employees
      KEY (EmployeeId)
      DEFAULT LABEL OPTIONS (
        description = "Represents an employee in the organization.",
        synonyms = ["staff", "worker", "personnel", "member"]
      ) NO PROPERTIES
      LABEL Employee PROPERTIES (EmployeeId, EmployeeName, JobTitle),
    Components
      KEY (ComponentId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a software component in a dependency tree.",
        synonyms = ["module", "package", "library", "artifact"]
      ) NO PROPERTIES
      LABEL Component PROPERTIES (ComponentId, ComponentName, SemanticVersion)
  )
  EDGE TABLES (
    Employees AS EmployeeReportsTo
      KEY (EmployeeId)
      SOURCE KEY (EmployeeId) REFERENCES Employees (EmployeeId)
      DESTINATION KEY (ManagerId) REFERENCES Employees (EmployeeId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates that an employee reports to a manager.",
        synonyms = ["reports", "answers", "subordinate"]
      ) NO PROPERTIES
      LABEL REPORTS_TO NO PROPERTIES,
    ComponentDependencies
      KEY (ComponentId, DependsOnComponentId)
      SOURCE KEY (ComponentId) REFERENCES Components (ComponentId)
      DESTINATION KEY (DependsOnComponentId) REFERENCES Components (ComponentId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates that a software component depends on another component.",
        synonyms = ["requires", "imports", "uses", "needs"]
      ) NO PROPERTIES
      LABEL DEPENDS_ON NO PROPERTIES
  );