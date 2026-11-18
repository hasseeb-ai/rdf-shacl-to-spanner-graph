-- =============================================================================
-- PHYSICAL RELATIONAL SCHEMA (Google Cloud Spanner GoogleSQL DDL)
-- =============================================================================

CREATE TABLE Procedures (
  ProcedureId STRING(36) NOT NULL,
  CptCode STRING(MAX)
) PRIMARY KEY (ProcedureId);

CREATE TABLE Medications (
  MedicationId STRING(36) NOT NULL,
  RxNormId STRING(MAX)
) PRIMARY KEY (MedicationId);

CREATE TABLE Diagnoses (
  DiagnosisId STRING(36) NOT NULL,
  Icd10Code STRING(MAX),
  LeadsToDiagnosisId STRING(36),
  CONSTRAINT FK_Diagnoses_LeadsTo FOREIGN KEY (LeadsToDiagnosisId) REFERENCES Diagnoses (DiagnosisId)
) PRIMARY KEY (DiagnosisId);

CREATE TABLE Prescriptions (
  PrescriptionId STRING(36) NOT NULL,
  DosageInstruction STRING(MAX),
  MedicationId STRING(36),
  CONSTRAINT FK_Prescriptions_Medication FOREIGN KEY (MedicationId) REFERENCES Medications (MedicationId)
) PRIMARY KEY (PrescriptionId);

CREATE TABLE Practitioners (
  PractitionerId STRING(36) NOT NULL,
  Npi STRING(MAX),
  PractitionerSpecialty STRING(MAX),
  ReferredToPractitionerId STRING(36),
  CONSTRAINT FK_Practitioners_ReferredTo FOREIGN KEY (ReferredToPractitionerId) REFERENCES Practitioners (PractitionerId)
) PRIMARY KEY (PractitionerId);

CREATE TABLE Encounters (
  EncounterId STRING(36) NOT NULL,
  EncounterTimestamp TIMESTAMP,
  AttendedByPractitionerId STRING(36) NOT NULL,
  DiagnosisId STRING(36),
  ProcedureId STRING(36),
  PrescriptionId STRING(36),
  CONSTRAINT FK_Encounters_Practitioner FOREIGN KEY (AttendedByPractitionerId) REFERENCES Practitioners (PractitionerId),
  CONSTRAINT FK_Encounters_Diagnosis FOREIGN KEY (DiagnosisId) REFERENCES Diagnoses (DiagnosisId),
  CONSTRAINT FK_Encounters_Procedure FOREIGN KEY (ProcedureId) REFERENCES Procedures (ProcedureId),
  CONSTRAINT FK_Encounters_Prescription FOREIGN KEY (PrescriptionId) REFERENCES Prescriptions (PrescriptionId)
) PRIMARY KEY (EncounterId);

CREATE TABLE Patients (
  PatientId STRING(36) NOT NULL,
  Mrn STRING(MAX) NOT NULL,
  ActiveConditionsCount INT64,
  IsComplexCase BOOL AS (ActiveConditionsCount >= 5) STORED,
  EncounterId STRING(36),
  CONSTRAINT FK_Patients_Encounter FOREIGN KEY (EncounterId) REFERENCES Encounters (EncounterId)
) PRIMARY KEY (PatientId);

-- =============================================================================
-- PROPERTY GRAPH SCHEMA (Google Cloud Spanner GQL DDL)
-- =============================================================================

CREATE OR REPLACE PROPERTY GRAPH HealthcareGraph
  NODE TABLES (
    Patients
      KEY (PatientId)
      DEFAULT LABEL OPTIONS (
        description = "Represents an individual receiving clinical healthcare services.",
        synonyms = ["patient", "individual", "client", "case"]
      ) NO PROPERTIES
      LABEL Patient PROPERTIES (PatientId, Mrn, ActiveConditionsCount, IsComplexCase)
      LABEL Person NO PROPERTIES,
    Practitioners
      KEY (PractitionerId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a healthcare professional or clinician providing medical care.",
        synonyms = ["clinician", "doctor", "physician", "provider"]
      ) NO PROPERTIES
      LABEL Practitioner PROPERTIES (PractitionerId, Npi, PractitionerSpecialty)
      LABEL Person NO PROPERTIES,
    Encounters
      KEY (EncounterId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a clinical interaction between a patient and healthcare practitioner.",
        synonyms = ["visit", "appointment", "consultation", "session"]
      ) NO PROPERTIES
      LABEL Encounter PROPERTIES (EncounterId, EncounterTimestamp),
    Diagnoses
      KEY (DiagnosisId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a clinical condition, disease, or medical assessment.",
        synonyms = ["condition", "disease", "illness", "disorder"]
      ) NO PROPERTIES
      LABEL Diagnosis PROPERTIES (DiagnosisId, Icd10Code),
    Procedures
      KEY (ProcedureId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a medical or surgical action performed during healthcare delivery.",
        synonyms = ["treatment", "operation", "intervention", "surgery"]
      ) NO PROPERTIES
      LABEL `Procedure` PROPERTIES (ProcedureId, CptCode),
    Medications
      KEY (MedicationId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a pharmaceutical substance or drug product.",
        synonyms = ["drug", "pharmaceutical", "medicine", "substance"]
      ) NO PROPERTIES
      LABEL Medication PROPERTIES (MedicationId, RxNormId),
    Prescriptions
      KEY (PrescriptionId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a healthcare directive ordering specific medication and dosage.",
        synonyms = ["order", "script", "directive", "instruction"]
      ) NO PROPERTIES
      LABEL Prescription PROPERTIES (PrescriptionId, DosageInstruction)
  )
  EDGE TABLES (
    Patients AS PatientParticipatedInEncounter
      KEY (PatientId)
      SOURCE KEY (PatientId) REFERENCES Patients (PatientId)
      DESTINATION KEY (EncounterId) REFERENCES Encounters (EncounterId)
      DEFAULT LABEL OPTIONS (
        description = "Connects a patient to a clinical encounter they participated in.",
        synonyms = ["attends", "visits", "participates"]
      ) NO PROPERTIES
      LABEL PARTICIPATED_IN NO PROPERTIES,
    Encounters AS EncounterAttendedByPractitioner
      KEY (EncounterId)
      SOURCE KEY (EncounterId) REFERENCES Encounters (EncounterId)
      DESTINATION KEY (AttendedByPractitionerId) REFERENCES Practitioners (PractitionerId)
      DEFAULT LABEL OPTIONS (
        description = "Identifies the clinician or healthcare provider attending the encounter.",
        synonyms = ["treated", "managed", "attended"]
      ) NO PROPERTIES
      LABEL ATTENDED_BY NO PROPERTIES,
    Encounters AS EncounterHasDiagnosis
      KEY (EncounterId)
      SOURCE KEY (EncounterId) REFERENCES Encounters (EncounterId)
      DESTINATION KEY (DiagnosisId) REFERENCES Diagnoses (DiagnosisId)
      DEFAULT LABEL OPTIONS (
        description = "Links an encounter to the diagnostic finding or condition established.",
        synonyms = ["diagnosed", "identifies", "assesses"]
      ) NO PROPERTIES
      LABEL ENCOUNTER_DIAGNOSIS NO PROPERTIES,
    Encounters AS EncounterPerformedProcedure
      KEY (EncounterId)
      SOURCE KEY (EncounterId) REFERENCES Encounters (EncounterId)
      DESTINATION KEY (ProcedureId) REFERENCES Procedures (ProcedureId)
      DEFAULT LABEL OPTIONS (
        description = "Associates a clinical procedure performed during the encounter.",
        synonyms = ["performed", "conducted", "executed"]
      ) NO PROPERTIES
      LABEL PERFORMED_PROCEDURE NO PROPERTIES,
    Encounters AS EncounterOrderedPrescription
      KEY (EncounterId)
      SOURCE KEY (EncounterId) REFERENCES Encounters (EncounterId)
      DESTINATION KEY (PrescriptionId) REFERENCES Prescriptions (PrescriptionId)
      DEFAULT LABEL OPTIONS (
        description = "Associates a prescription issued during the encounter.",
        synonyms = ["prescribes", "orders", "authorizes"]
      ) NO PROPERTIES
      LABEL ORDERED_PRESCRIPTION NO PROPERTIES,
    Prescriptions AS PrescriptionHasMedication
      KEY (PrescriptionId)
      SOURCE KEY (PrescriptionId) REFERENCES Prescriptions (PrescriptionId)
      DESTINATION KEY (MedicationId) REFERENCES Medications (MedicationId)
      DEFAULT LABEL OPTIONS (
        description = "Links a prescription to the specific medication entity prescribed.",
        synonyms = ["contains", "dispenses", "specifies"]
      ) NO PROPERTIES
      LABEL HAS_MEDICATION NO PROPERTIES,
    Prescriptions AS MedicationPrescribedIn
      KEY (PrescriptionId)
      SOURCE KEY (MedicationId) REFERENCES Medications (MedicationId)
      DESTINATION KEY (PrescriptionId) REFERENCES Prescriptions (PrescriptionId)
      DEFAULT LABEL OPTIONS (
        description = "Inverse relation linking a medication to its corresponding prescriptions.",
        synonyms = ["itemized", "ordered", "associated"]
      ) NO PROPERTIES
      LABEL PRESCRIBED_IN NO PROPERTIES,
    Practitioners AS PractitionerReferredToPractitioner
      KEY (PractitionerId)
      SOURCE KEY (PractitionerId) REFERENCES Practitioners (PractitionerId)
      DESTINATION KEY (ReferredToPractitionerId) REFERENCES Practitioners (PractitionerId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a referral relationship connecting one practitioner to another.",
        synonyms = ["refers", "consults", "recommends"]
      ) NO PROPERTIES
      LABEL REFERRED_TO NO PROPERTIES,
    Diagnoses AS DiagnosisLeadsToCondition
      KEY (DiagnosisId)
      SOURCE KEY (DiagnosisId) REFERENCES Diagnoses (DiagnosisId)
      DESTINATION KEY (LeadsToDiagnosisId) REFERENCES Diagnoses (DiagnosisId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a causal or progressive disease sequence between diagnoses.",
        synonyms = ["causes", "progresses", "advances"]
      ) NO PROPERTIES
      LABEL LEADS_TO_CONDITION NO PROPERTIES
  );