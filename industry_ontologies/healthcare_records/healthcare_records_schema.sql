-- ============================================================================
-- 1. PHYSICAL RELATIONAL SCHEMA (GoogleSQL / Cloud Spanner)
-- ============================================================================

CREATE TABLE Practitioners (
  PractitionerId STRING(36) NOT NULL,
  Npi STRING(MAX),
  PractitionerSpecialty STRING(MAX),
  ReferredToPractitionerId STRING(36),
  CONSTRAINT FK_Practitioners_ReferredTo FOREIGN KEY (ReferredToPractitionerId) REFERENCES Practitioners (PractitionerId)
) PRIMARY KEY (PractitionerId);

CREATE TABLE Diagnoses (
  DiagnosisId STRING(36) NOT NULL,
  Icd10Code STRING(MAX),
  LeadsToConditionDiagnosisId STRING(36),
  CONSTRAINT FK_Diagnoses_LeadsToCondition FOREIGN KEY (LeadsToConditionDiagnosisId) REFERENCES Diagnoses (DiagnosisId)
) PRIMARY KEY (DiagnosisId);

CREATE TABLE Medications (
  MedicationId STRING(36) NOT NULL,
  RxNormId STRING(MAX)
) PRIMARY KEY (MedicationId);

CREATE TABLE Procedures (
  ProcedureId STRING(36) NOT NULL,
  CptCode STRING(MAX)
) PRIMARY KEY (ProcedureId);

CREATE TABLE Prescriptions (
  PrescriptionId STRING(36) NOT NULL,
  DosageInstruction STRING(MAX),
  HasMedicationId STRING(36),
  CONSTRAINT FK_Prescriptions_HasMedication FOREIGN KEY (HasMedicationId) REFERENCES Medications (MedicationId)
) PRIMARY KEY (PrescriptionId);

CREATE TABLE Encounters (
  EncounterId STRING(36) NOT NULL,
  EncounterTimestamp TIMESTAMP,
  AttendedByPractitionerId STRING(36) NOT NULL,
  EncounterDiagnosisId STRING(36),
  OrderedPrescriptionId STRING(36),
  PerformedProcedureId STRING(36),
  CONSTRAINT FK_Encounters_AttendedBy FOREIGN KEY (AttendedByPractitionerId) REFERENCES Practitioners (PractitionerId),
  CONSTRAINT FK_Encounters_Diagnosis FOREIGN KEY (EncounterDiagnosisId) REFERENCES Diagnoses (DiagnosisId),
  CONSTRAINT FK_Encounters_OrderedPrescription FOREIGN KEY (OrderedPrescriptionId) REFERENCES Prescriptions (PrescriptionId),
  CONSTRAINT FK_Encounters_PerformedProcedure FOREIGN KEY (PerformedProcedureId) REFERENCES Procedures (ProcedureId)
) PRIMARY KEY (EncounterId);

CREATE TABLE Patients (
  PatientId STRING(36) NOT NULL,
  Mrn STRING(MAX) NOT NULL,
  ActiveConditionsCount INT64,
  IsComplexCasePatient BOOL AS (ActiveConditionsCount >= 5) STORED,
  ParticipatedInEncounterId STRING(36),
  CONSTRAINT FK_Patients_ParticipatedIn FOREIGN KEY (ParticipatedInEncounterId) REFERENCES Encounters (EncounterId)
) PRIMARY KEY (PatientId);

-- ============================================================================
-- 2. LOGICAL PROPERTY GRAPH SCHEMA (GoogleSQL / Spanner Graph)
-- ============================================================================

CREATE OR REPLACE PROPERTY GRAPH HealthcareGraph
  NODE TABLES (
    Patients
      DEFAULT LABEL OPTIONS (
        description = "Represents a patient receiving clinical care, including complex case status derived from active conditions count.",
        synonyms = ["patient", "client", "subject", "individual"]
      ) NO PROPERTIES
      LABEL Patient PROPERTIES (PatientId, Mrn, ActiveConditionsCount, IsComplexCasePatient, ParticipatedInEncounterId)
      LABEL Person NO PROPERTIES,

    Practitioners
      DEFAULT LABEL OPTIONS (
        description = "Represents a healthcare practitioner who attends clinical encounters and participates in referral networks.",
        synonyms = ["practitioner", "doctor", "clinician", "physician"]
      ) NO PROPERTIES
      LABEL Practitioner PROPERTIES (PractitionerId, Npi, PractitionerSpecialty, ReferredToPractitionerId)
      LABEL Person NO PROPERTIES,

    Encounters
      DEFAULT LABEL OPTIONS (
        description = "Represents a clinical encounter or visit between a patient and a practitioner.",
        synonyms = ["encounter", "visit", "appointment", "consultation"]
      ) NO PROPERTIES
      LABEL Encounter PROPERTIES (EncounterId, EncounterTimestamp, AttendedByPractitionerId, EncounterDiagnosisId, OrderedPrescriptionId, PerformedProcedureId),

    Diagnoses
      DEFAULT LABEL OPTIONS (
        description = "Represents a clinical diagnosis or medical condition identified during an encounter.",
        synonyms = ["diagnosis", "condition", "disease", "finding"]
      ) NO PROPERTIES
      LABEL Diagnosis PROPERTIES (DiagnosisId, Icd10Code, LeadsToConditionDiagnosisId),

    Medications
      DEFAULT LABEL OPTIONS (
        description = "Represents a pharmaceutical medication identified by RxNorm.",
        synonyms = ["medication", "drug", "medicine", "pharmaceutical"]
      ) NO PROPERTIES
      LABEL Medication PROPERTIES (MedicationId, RxNormId),

    Prescriptions
      DEFAULT LABEL OPTIONS (
        description = "Represents a medication prescription ordered during a clinical encounter.",
        synonyms = ["prescription", "order", "rx", "regimen"]
      ) NO PROPERTIES
      LABEL Prescription PROPERTIES (PrescriptionId, DosageInstruction, HasMedicationId),

    Procedures
      DEFAULT LABEL OPTIONS (
        description = "Represents a clinical procedure performed during an encounter.",
        synonyms = ["procedure", "intervention", "operation", "treatment"]
      ) NO PROPERTIES
      LABEL Procedure PROPERTIES (ProcedureId, CptCode)
  )
  EDGE TABLES (
    Patients AS PatientParticipatedInEncounterEdge
      SOURCE KEY (PatientId) REFERENCES Patients (PatientId)
      DESTINATION KEY (ParticipatedInEncounterId) REFERENCES Encounters (EncounterId)
      DEFAULT LABEL OPTIONS (
        description = "Links a patient to a clinical encounter they participated in.",
        synonyms = ["attended", "visited", "joined", "underwent"]
      ) NO PROPERTIES
      LABEL PARTICIPATED_IN NO PROPERTIES,

    Encounters AS EncounterAttendedByPractitionerEdge
      SOURCE KEY (EncounterId) REFERENCES Encounters (EncounterId)
      DESTINATION KEY (AttendedByPractitionerId) REFERENCES Practitioners (PractitionerId)
      DEFAULT LABEL OPTIONS (
        description = "Links a clinical encounter to the attending practitioner.",
        synonyms = ["treated", "seen", "managed", "conducted"]
      ) NO PROPERTIES
      LABEL ATTENDED_BY NO PROPERTIES,

    Encounters AS EncounterDiagnosisEdge
      SOURCE KEY (EncounterId) REFERENCES Encounters (EncounterId)
      DESTINATION KEY (EncounterDiagnosisId) REFERENCES Diagnoses (DiagnosisId)
      DEFAULT LABEL OPTIONS (
        description = "Links a clinical encounter to a diagnosis recorded during the visit.",
        synonyms = ["diagnosed", "identified", "recorded", "assessed"]
      ) NO PROPERTIES
      LABEL ENCOUNTER_DIAGNOSIS NO PROPERTIES,

    Encounters AS EncounterOrderedPrescriptionEdge
      SOURCE KEY (EncounterId) REFERENCES Encounters (EncounterId)
      DESTINATION KEY (OrderedPrescriptionId) REFERENCES Prescriptions (PrescriptionId)
      DEFAULT LABEL OPTIONS (
        description = "Links a clinical encounter to a prescription ordered during the visit.",
        synonyms = ["ordered", "prescribed", "issued", "authorized"]
      ) NO PROPERTIES
      LABEL ORDERED_PRESCRIPTION NO PROPERTIES,

    Encounters AS EncounterPerformedProcedureEdge
      SOURCE KEY (EncounterId) REFERENCES Encounters (EncounterId)
      DESTINATION KEY (PerformedProcedureId) REFERENCES Procedures (ProcedureId)
      DEFAULT LABEL OPTIONS (
        description = "Links a clinical encounter to a procedure performed during the visit.",
        synonyms = ["performed", "executed", "administered", "completed"]
      ) NO PROPERTIES
      LABEL PERFORMED_PROCEDURE NO PROPERTIES,

    Prescriptions AS PrescriptionHasMedicationEdge
      SOURCE KEY (PrescriptionId) REFERENCES Prescriptions (PrescriptionId)
      DESTINATION KEY (HasMedicationId) REFERENCES Medications (MedicationId)
      DEFAULT LABEL OPTIONS (
        description = "Links a prescription to the prescribed medication.",
        synonyms = ["contains", "specifies", "includes", "prescribes"]
      ) NO PROPERTIES
      LABEL HAS_MEDICATION NO PROPERTIES,

    Prescriptions AS MedicationPrescribedInEdge
      SOURCE KEY (HasMedicationId) REFERENCES Medications (MedicationId)
      DESTINATION KEY (PrescriptionId) REFERENCES Prescriptions (PrescriptionId)
      DEFAULT LABEL OPTIONS (
        description = "Inverse relationship linking a medication to the prescriptions in which it is ordered.",
        synonyms = ["ordered", "referenced", "listed", "dispensed"]
      ) NO PROPERTIES
      LABEL PRESCRIBED_IN NO PROPERTIES,

    Practitioners AS PractitionerReferredToEdge
      SOURCE KEY (PractitionerId) REFERENCES Practitioners (PractitionerId)
      DESTINATION KEY (ReferredToPractitionerId) REFERENCES Practitioners (PractitionerId)
      DEFAULT LABEL OPTIONS (
        description = "Symmetric referral relationship between healthcare practitioners.",
        synonyms = ["referred", "consulted", "directed", "collaborated"]
      ) NO PROPERTIES
      LABEL REFERRED_TO NO PROPERTIES,

    Diagnoses AS DiagnosisLeadsToConditionEdge
      SOURCE KEY (DiagnosisId) REFERENCES Diagnoses (DiagnosisId)
      DESTINATION KEY (LeadsToConditionDiagnosisId) REFERENCES Diagnoses (DiagnosisId)
      DEFAULT LABEL OPTIONS (
        description = "Transitive causal or comorbidity progression from one diagnosis to another.",
        synonyms = ["causes", "triggers", "progresses", "precedes"]
      ) NO PROPERTIES
      LABEL LEADS_TO_CONDITION NO PROPERTIES
  );