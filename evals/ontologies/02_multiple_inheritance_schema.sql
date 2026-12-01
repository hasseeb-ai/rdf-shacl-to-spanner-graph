-- =============================================================================
-- Physical Relational Schema (Table-Per-Concrete-Class with Flattened Inheritance)
-- =============================================================================

CREATE TABLE RegularEmployees (
  RegularEmployeeId STRING(36) NOT NULL,
  FullName STRING(MAX),
  NationalId STRING(MAX),
  EmployeeId STRING(MAX),
  HourlyRate NUMERIC,
  EmployeeCode STRING(MAX)
) PRIMARY KEY (RegularEmployeeId);

CREATE TABLE UndergraduateStudents (
  UndergraduateStudentId STRING(36) NOT NULL,
  FullName STRING(MAX),
  NationalId STRING(MAX),
  StudentNumber STRING(MAX),
  Gpa NUMERIC,
  StudentCode STRING(MAX)
) PRIMARY KEY (UndergraduateStudentId);

CREATE TABLE TeachingAssistants (
  TeachingAssistantId STRING(36) NOT NULL,
  FullName STRING(MAX),
  NationalId STRING(MAX),
  EmployeeId STRING(MAX),
  HourlyRate NUMERIC,
  EmployeeCode STRING(MAX),
  StudentNumber STRING(MAX),
  Gpa NUMERIC,
  StudentCode STRING(MAX),
  StipendAmount NUMERIC,
  AssignedCourseCode STRING(MAX)
) PRIMARY KEY (TeachingAssistantId);

-- =============================================================================
-- Logical Property Graph Schema
-- =============================================================================

CREATE OR REPLACE PROPERTY GRAPH MultipleInheritanceGraph
  NODE TABLES (
    RegularEmployees
      KEY (RegularEmployeeId)
      DEFAULT LABEL OPTIONS (
        description = "Concrete leaf class representing a regular employee.",
        synonyms = ["staff", "worker", "employee", "personnel"]
      ) NO PROPERTIES
      LABEL RegularEmployee PROPERTIES (RegularEmployeeId, FullName, NationalId, EmployeeId, HourlyRate, EmployeeCode)
      LABEL Employee PROPERTIES (EmployeeId, HourlyRate, EmployeeCode)
      LABEL Person PROPERTIES (FullName, NationalId),

    UndergraduateStudents
      KEY (UndergraduateStudentId)
      DEFAULT LABEL OPTIONS (
        description = "Concrete leaf class representing an undergraduate student.",
        synonyms = ["undergrad", "student", "learner", "scholar"]
      ) NO PROPERTIES
      LABEL UndergraduateStudent PROPERTIES (UndergraduateStudentId, FullName, NationalId, StudentNumber, Gpa, StudentCode)
      LABEL Student PROPERTIES (StudentNumber, Gpa, StudentCode)
      LABEL Person PROPERTIES (FullName, NationalId),

    TeachingAssistants
      KEY (TeachingAssistantId)
      DEFAULT LABEL OPTIONS (
        description = "Concrete leaf class with multiple inheritance from both Employee and Student.",
        synonyms = ["assistant", "tutor", "instructor", "grader"]
      ) NO PROPERTIES
      LABEL TeachingAssistant PROPERTIES (TeachingAssistantId, FullName, NationalId, EmployeeId, HourlyRate, EmployeeCode, StudentNumber, Gpa, StudentCode, StipendAmount, AssignedCourseCode)
      LABEL Employee PROPERTIES (EmployeeId, HourlyRate, EmployeeCode)
      LABEL Student PROPERTIES (StudentNumber, Gpa, StudentCode)
      LABEL Person PROPERTIES (FullName, NationalId)
  );