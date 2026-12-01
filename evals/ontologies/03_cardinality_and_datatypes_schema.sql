-- =============================================================================
-- Physical Relational Schema (GoogleSQL)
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
-- Logical Property Graph Schema (Spanner Graph)
-- =============================================================================

CREATE OR REPLACE PROPERTY GRAPH CardinalityAndDatatypesGraph
  NODE TABLES (
    FinancialTransactions
      KEY (TransactionId)
      DEFAULT LABEL OPTIONS (
        description = "Entity demonstrating various scalar and array attributes with strict datatypes.",
        synonyms = ["transaction", "payment", "transfer", "ledger"]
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
      KEY (UserProfileId)
      DEFAULT LABEL OPTIONS (
        description = "Entity testing strings, dates, booleans, and multi-valued tags.",
        synonyms = ["user", "profile", "account", "member"]
      ) NO PROPERTIES
      LABEL UserProfile PROPERTIES (
        UserProfileId,
        EmailAddress,
        IsActive,
        VerificationCodes
      )
  );