-- =============================================================================
-- Google Cloud Spanner Relational DDL & Property Graph Definition
-- Generated from: Recursive Self-Referencing Graph Ontology
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Physical Relational Tables
-- -----------------------------------------------------------------------------

-- Concrete leaf class table for ex:Employee
CREATE TABLE Employees (
  EmployeeId STRING(100) NOT NULL,
  EmployeeName STRING(MAX),
  JobTitle STRING(MAX),
  ReportsToEmployeeId STRING(100),
  CONSTRAINT FK_Employees_ReportsTo FOREIGN KEY (ReportsToEmployeeId) REFERENCES Employees (EmployeeId)
) PRIMARY KEY (EmployeeId);

-- Concrete leaf class table for ex:Component
CREATE TABLE Components (
  ComponentId STRING(100) NOT NULL,
  ComponentName STRING(MAX),
  SemanticVersion STRING(MAX)
) PRIMARY KEY (ComponentId);

-- Adjacency list table for N:M relationship ex:dependsOn
CREATE TABLE ComponentDependencies (
  ComponentId STRING(100) NOT NULL,
  DependsOnComponentId STRING(100) NOT NULL,
  CONSTRAINT FK_ComponentDependencies_Component FOREIGN KEY (ComponentId) REFERENCES Components (ComponentId),
  CONSTRAINT FK_ComponentDependencies_DependsOn FOREIGN KEY (DependsOnComponentId) REFERENCES Components (ComponentId)
) PRIMARY KEY (ComponentId, DependsOnComponentId);

-- -----------------------------------------------------------------------------
-- 2. Logical Property Graph Schema
-- -----------------------------------------------------------------------------

CREATE OR REPLACE PROPERTY GRAPH RecursiveGraph
  NODE TABLES (
    Employees
      DEFAULT LABEL OPTIONS (
        description = "Represents an individual employee within the organizational hierarchy.",
        synonyms = ["worker", "staff", "person", "member"]
      ) NO PROPERTIES
      LABEL Employee PROPERTIES (EmployeeId, EmployeeName, JobTitle),
    Components
      DEFAULT LABEL OPTIONS (
        description = "Represents a software component or module in the dependency graph.",
        synonyms = ["module", "package", "library", "service"]
      ) NO PROPERTIES
      LABEL Component PROPERTIES (ComponentId, ComponentName, SemanticVersion)
  )
  EDGE TABLES (
    -- Direct self-referencing hierarchy edge for ex:reportsTo
    Employees AS EmployeeReportsTo
      SOURCE KEY (EmployeeId) REFERENCES Employees (EmployeeId)
      DESTINATION KEY (ReportsToEmployeeId) REFERENCES Employees (EmployeeId)
      DEFAULT LABEL OPTIONS (
        description = "Specifies the manager or supervisor to whom the employee reports.",
        synonyms = ["manages", "supervises", "leads"]
      ) NO PROPERTIES
      LABEL REPORTS_TO NO PROPERTIES,
    -- Direct self-referencing dependency edge for ex:dependsOn
    ComponentDependencies
      SOURCE KEY (ComponentId) REFERENCES Components (ComponentId)
      DESTINATION KEY (DependsOnComponentId) REFERENCES Components (ComponentId)
      DEFAULT LABEL OPTIONS (
        description = "Specifies a required prerequisite or upstream software component dependency.",
        synonyms = ["requires", "uses", "needs", "imports"]
      ) NO PROPERTIES
      LABEL DEPENDS_ON NO PROPERTIES
  );