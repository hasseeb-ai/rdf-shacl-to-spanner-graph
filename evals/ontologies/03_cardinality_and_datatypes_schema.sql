-- =============================================================================
-- Google Cloud Spanner Relational Schema DDL
-- Generated from: Cardinality & Datatypes Test Ontology + SHACL Shapes
-- Pattern: Table-Per-Concrete-Class (with Flattened Datatypes and Arrays)
-- =============================================================================

CREATE TABLE FinancialTransactions (
  TransactionId STRING(36) NOT NULL,
  Amount NUMERIC NOT NULL,
  ExchangeRate FLOAT64,
  IsSettled BOOL NOT NULL,
  TransactionTimestamp TIMESTAMP NOT NULL,
  SettlementDate DATE,
  RetryCount INT64 NOT NULL,
  RiskScore FLOAT64,
  AuditTags ARRAY<STRING(MAX)>
) PRIMARY KEY (TransactionId);

CREATE TABLE UserProfiles (
  UserProfileId STRING(36) NOT NULL,
  EmailAddress STRING(255) NOT NULL,
  IsActive BOOL NOT NULL,
  VerificationCodes ARRAY<STRING(MAX)>
) PRIMARY KEY (UserProfileId);

-- =============================================================================
-- Google Cloud Spanner Logical Property Graph Schema DDL
-- =============================================================================

CREATE PROPERTY GRAPH CardinalityAndDatatypesGraph
  NODE TABLES (
    FinancialTransactions
      DEFAULT LABEL OPTIONS (
        description = "Entity demonstrating various scalar and array attributes with strict datatypes.",
        synonyms = ["transaction", "payment", "transfer", "record"]
      ) NO PROPERTIES
      LABEL FinancialTransaction PROPERTIES (
        TransactionId,
        Amount,
        ExchangeRate,
        IsSettled,
        TransactionTimestamp,
        SettlementDate,
        RetryCount,
        RiskScore,
        AuditTags
      ),
    UserProfiles
      DEFAULT LABEL OPTIONS (
        description = "Entity testing strings, dates, booleans, and multi-valued tags.",
        synonyms = ["profile", "user", "account", "member"]
      ) NO PROPERTIES
      LABEL UserProfile PROPERTIES (
        UserProfileId,
        EmailAddress,
        IsActive,
        VerificationCodes
      )
  );