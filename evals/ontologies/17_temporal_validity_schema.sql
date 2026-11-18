-- =============================================================================
-- Google Cloud Spanner Physical Relational Schema
-- =============================================================================

CREATE TABLE Patients (
  PatientId STRING(100) NOT NULL,
  PatientName STRING(MAX)
) PRIMARY KEY (PatientId);

CREATE TABLE Medications (
  MedicationId STRING(100) NOT NULL,
  MedicationName STRING(MAX)
) PRIMARY KEY (MedicationId);

CREATE TABLE Prescriptions (
  PrescriptionId STRING(100) NOT NULL,
  PatientId STRING(100) NOT NULL,
  MedicationId STRING(100) NOT NULL,
  DosageMg NUMERIC NOT NULL,
  ValidFrom TIMESTAMP NOT NULL,
  ValidTo TIMESTAMP,
  IsActive BOOL,
  CONSTRAINT CK_Prescription_TimeInterval CHECK (ValidTo IS NULL OR ValidTo >= ValidFrom),
  CONSTRAINT FK_Prescriptions_Patient FOREIGN KEY (PatientId) REFERENCES Patients (PatientId),
  CONSTRAINT FK_Prescriptions_Medication FOREIGN KEY (MedicationId) REFERENCES Medications (MedicationId)
) PRIMARY KEY (PrescriptionId);

-- =============================================================================
-- Google Cloud Spanner Logical Property Graph Schema
-- =============================================================================

CREATE PROPERTY GRAPH PrescriptionTemporalGraph
  NODE TABLES (
    Patients
      KEY (PatientId)
      DEFAULT LABEL OPTIONS (
        description = "Represents an individual receiving healthcare services and medical prescriptions.",
        synonyms = ["patient", "individual", "person", "client"]
      ) NO PROPERTIES
      LABEL Patient PROPERTIES (PatientId, PatientName),

    Medications
      KEY (MedicationId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a pharmaceutical drug or substance prescribed for treatment.",
        synonyms = ["medication", "drug", "medicine", "pharmaceutical"]
      ) NO PROPERTIES
      LABEL Medication PROPERTIES (MedicationId, MedicationName),

    Prescriptions
      KEY (PrescriptionId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a formal prescription order with defined dosage and temporal validity intervals.",
        synonyms = ["prescription", "order", "script", "treatment"]
      ) NO PROPERTIES
      LABEL Prescription PROPERTIES (PrescriptionId, DosageMg, ValidFrom, ValidTo, IsActive)
  )
  EDGE TABLES (
    Prescriptions AS PrescriptionForPatient
      KEY (PrescriptionId)
      SOURCE KEY (PrescriptionId) REFERENCES Prescriptions (PrescriptionId)
      DESTINATION KEY (PatientId) REFERENCES Patients (PatientId)
      DEFAULT LABEL OPTIONS (
        description = "Associates a prescription order with the receiving patient.",
        synonyms = ["targets", "treats", "assigned", "for"]
      ) NO PROPERTIES
      LABEL PRESCRIBED_FOR NO PROPERTIES,

    Prescriptions AS PrescriptionDispensesMedication
      KEY (PrescriptionId)
      SOURCE KEY (PrescriptionId) REFERENCES Prescriptions (PrescriptionId)
      DESTINATION KEY (MedicationId) REFERENCES Medications (MedicationId)
      DEFAULT LABEL OPTIONS (
        description = "Associates a prescription order with the pharmaceutical drug to be dispensed.",
        synonyms = ["dispenses", "contains", "provides", "specifies"]
      ) NO PROPERTIES
      LABEL DISPENSES_MEDICATION NO PROPERTIES
  );