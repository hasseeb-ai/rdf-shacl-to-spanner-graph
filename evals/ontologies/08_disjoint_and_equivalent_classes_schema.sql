-- =============================================================================
-- Physical Relational Schema (Table-Per-Concrete-Class)
-- =============================================================================

CREATE TABLE IndividualCustomers (
  IndividualCustomerId STRING(36) NOT NULL,
  AccountBalance NUMERIC,
  CustomerSince DATE,
  Ssn STRING(MAX),
  IsHighValueAccount BOOL AS (AccountBalance > 500000.00) STORED
) PRIMARY KEY (IndividualCustomerId);

CREATE TABLE CorporateCustomers (
  CorporateCustomerId STRING(36) NOT NULL,
  AccountBalance NUMERIC,
  CustomerSince DATE,
  TaxRegistrationNumber STRING(MAX)
) PRIMARY KEY (CorporateCustomerId);

-- =============================================================================
-- Logical Property Graph Schema
-- =============================================================================

CREATE PROPERTY GRAPH DisjointAndEquivalentClassesGraph
  NODE TABLES (
    IndividualCustomers
      DEFAULT LABEL OPTIONS (
        description = "Represents an individual retail customer, disjoint from corporate customers.",
        synonyms = ["individual", "person", "client", "consumer"]
      ) NO PROPERTIES
      LABEL IndividualCustomer PROPERTIES (IndividualCustomerId, AccountBalance, CustomerSince, Ssn, IsHighValueAccount)
      LABEL Customer PROPERTIES (IndividualCustomerId AS CustomerId, AccountBalance, CustomerSince),
    CorporateCustomers
      DEFAULT LABEL OPTIONS (
        description = "Represents a corporate or business customer, disjoint from individual customers.",
        synonyms = ["corporate", "business", "enterprise", "company"]
      ) NO PROPERTIES
      LABEL CorporateCustomer PROPERTIES (CorporateCustomerId, AccountBalance, CustomerSince, TaxRegistrationNumber)
      LABEL Customer PROPERTIES (CorporateCustomerId AS CustomerId, AccountBalance, CustomerSince)
  );