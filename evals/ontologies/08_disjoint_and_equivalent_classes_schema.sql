-- =============================================================================
-- Google Cloud Spanner Physical Relational Schema
-- Architecture Pattern: Table-Per-Concrete-Class with Flattened Inheritance
-- =============================================================================

CREATE TABLE IndividualCustomers (
  CustomerId STRING(36) NOT NULL,
  AccountBalance NUMERIC,
  CustomerSince DATE,
  Ssn STRING(MAX),
  IsHighValue BOOL AS (AccountBalance > 500000.00) STORED
) PRIMARY KEY (CustomerId);

CREATE TABLE CorporateCustomers (
  CustomerId STRING(36) NOT NULL,
  AccountBalance NUMERIC,
  CustomerSince DATE,
  TaxRegistrationNumber STRING(MAX)
) PRIMARY KEY (CustomerId);

-- =============================================================================
-- Google Cloud Spanner Logical Property Graph Schema
-- Compliant with ISO/GQL and Spanner Graph DDL Standards
-- =============================================================================

CREATE PROPERTY GRAPH DisjointAndEquivalentClassesGraph
  NODE TABLES (
    IndividualCustomers
      KEY (CustomerId)
      DEFAULT LABEL OPTIONS (
        description = "Represents an individual person customer entity with personal banking details.",
        synonyms = ["person", "client", "individual", "consumer"]
      ) NO PROPERTIES
      LABEL IndividualCustomer PROPERTIES (CustomerId, AccountBalance, CustomerSince, Ssn, IsHighValue)
      LABEL Customer PROPERTIES (CustomerId, AccountBalance, CustomerSince),

    CorporateCustomers
      KEY (CustomerId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a corporate or business customer entity with tax registration details.",
        synonyms = ["company", "business", "enterprise", "organization"]
      ) NO PROPERTIES
      LABEL CorporateCustomer PROPERTIES (CustomerId, AccountBalance, CustomerSince, TaxRegistrationNumber)
      LABEL Customer PROPERTIES (CustomerId, AccountBalance, CustomerSince)
  );