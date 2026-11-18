-- =============================================================================
-- Google Cloud Spanner Physical Relational Schema
-- Architecture Pattern: Table-Per-Concrete-Class with Flattened Top-Down Inheritance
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
-- Google Cloud Spanner Logical Property Graph Schema
-- Multi-Label diamond inheritance hierarchy with uniform label signatures
-- =============================================================================

CREATE PROPERTY GRAPH MultipleInheritanceGraph
  NODE TABLES (
    RegularEmployees
      KEY (RegularEmployeeId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a regular employed staff member in the institution.",
        synonyms = ["employee", "staff", "worker"]
      ) NO PROPERTIES
      LABEL RegularEmployee PROPERTIES (RegularEmployeeId, FullName, NationalId, EmployeeId, HourlyRate, EmployeeCode)
      LABEL Employee PROPERTIES (EmployeeId, HourlyRate, EmployeeCode)
      LABEL Person PROPERTIES (FullName, NationalId),
    UndergraduateStudents
      KEY (UndergraduateStudentId)
      DEFAULT LABEL OPTIONS (
        description = "Represents an enrolled undergraduate student.",
        synonyms = ["undergrad", "student", "scholar", "pupil"]
      ) NO PROPERTIES
      LABEL UndergraduateStudent PROPERTIES (UndergraduateStudentId, FullName, NationalId, StudentNumber, Gpa, StudentCode)
      LABEL Student PROPERTIES (StudentNumber, Gpa, StudentCode)
      LABEL Person PROPERTIES (FullName, NationalId),
    TeachingAssistants
      KEY (TeachingAssistantId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a teaching assistant holding both student and employee roles.",
        synonyms = ["assistant", "instructor", "tutor", "grader"]
      ) NO PROPERTIES
      LABEL TeachingAssistant PROPERTIES (TeachingAssistantId, FullName, NationalId, EmployeeId, HourlyRate, EmployeeCode, StudentNumber, Gpa, StudentCode, StipendAmount, AssignedCourseCode)
      LABEL Employee PROPERTIES (EmployeeId, HourlyRate, EmployeeCode)
      LABEL Student PROPERTIES (StudentNumber, Gpa, StudentCode)
      LABEL Person PROPERTIES (FullName, NationalId)
  );