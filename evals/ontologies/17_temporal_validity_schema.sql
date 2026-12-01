-- ============================================================================
-- Physical Relational Schema (GoogleSQL)
-- ============================================================================

CREATE TABLE Patients (
  PatientId STRING(36) NOT NULL,
  PatientName STRING(MAX)
) PRIMARY KEY (PatientId);

CREATE TABLE Medications (
  MedicationId STRING(36) NOT NULL,
  MedicationName STRING(MAX)
) PRIMARY KEY (MedicationId);

CREATE TABLE Prescriptions (
  PrescriptionId STRING(36) NOT NULL,
  PatientId STRING(36) NOT NULL,
  MedicationId STRING(36) NOT NULL,
  DosageMg NUMERIC NOT NULL,
  ValidFrom TIMESTAMP NOT NULL,
  ValidTo TIMESTAMP,
  IsActive BOOL,
  CONSTRAINT FK_Prescriptions_Patient FOREIGN KEY (PatientId) REFERENCES Patients (PatientId),
  CONSTRAINT FK_Prescriptions_Medication FOREIGN KEY (MedicationId) REFERENCES Medications (MedicationId)
) PRIMARY KEY (PrescriptionId);

-- ============================================================================
-- Logical Property Graph Schema (Spanner Graph)
-- ============================================================================

CREATE OR REPLACE PROPERTY GRAPH TemporalGraph
  NODE TABLES (
    Patients
      KEY (PatientId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a patient receiving medical prescriptions.",
        synonyms = ["patient", "individual", "recipient", "person"]
      ) NO PROPERTIES
      LABEL Patient PROPERTIES (PatientId, PatientName),
    Medications
      KEY (MedicationId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a medication or drug that can be dispensed.",
        synonyms = ["medication", "drug", "medicine", "pharmaceutical"]
      ) NO PROPERTIES
      LABEL Medication PROPERTIES (MedicationId, MedicationName),
    Prescriptions
      KEY (PrescriptionId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a prescription order with temporal validity intervals and dosage.",
        synonyms = ["prescription", "order", "rx", "script"]
      ) NO PROPERTIES
      LABEL Prescription PROPERTIES (PrescriptionId, PatientId, MedicationId, DosageMg, ValidFrom, ValidTo, IsActive)
  )
  EDGE TABLES (
    Prescriptions AS PrescriptionPrescribedForEdge
      SOURCE KEY (PrescriptionId) REFERENCES Prescriptions (PrescriptionId)
      DESTINATION KEY (PatientId) REFERENCES Patients (PatientId)
      DEFAULT LABEL OPTIONS (
        description = "Links a prescription order to the patient it is prescribed for.",
        synonyms = ["for", "targets", "treats", "assigned"]
      ) NO PROPERTIES
      LABEL PRESCRIBED_FOR NO PROPERTIES,
    Prescriptions AS PrescriptionDispensesMedicationEdge
      SOURCE KEY (PrescriptionId) REFERENCES Prescriptions (PrescriptionId)
      DESTINATION KEY (MedicationId) REFERENCES Medications (MedicationId)
      DEFAULT LABEL OPTIONS (
        description = "Links a prescription order to the medication it dispenses.",
        synonyms = ["dispenses", "prescribes", "includes", "specifies"]
      ) NO PROPERTIES
      LABEL DISPENSES_MEDICATION NO PROPERTIES
  );