-- =============================================================================
-- Google Cloud Spanner Physical Relational Schema
-- Table-Per-Concrete-Class Pattern with Flattened Inheritance & Union Domains
-- =============================================================================

CREATE TABLE NaturalPersons (
  NaturalPersonId STRING(36) NOT NULL,
  TaxIdentifier STRING(MAX),
  ContactEmail STRING(MAX),
  BirthDate DATE
) PRIMARY KEY (NaturalPersonId);

CREATE TABLE Corporations (
  CorporationId STRING(36) NOT NULL,
  TaxIdentifier STRING(MAX),
  ContactEmail STRING(MAX),
  IncorporationNumber STRING(MAX)
) PRIMARY KEY (CorporationId);

CREATE TABLE NonProfits (
  NonProfitId STRING(36) NOT NULL,
  TaxIdentifier STRING(MAX),
  CharityRegistrationId STRING(MAX)
) PRIMARY KEY (NonProfitId);

-- =============================================================================
-- Logical Property Graph Schema
-- Property Graph with Multi-Label Inheritance & Uniform Superclass Signatures
-- =============================================================================

CREATE OR REPLACE PROPERTY GRAPH UnionDomainsGraph
  NODE TABLES (
    NaturalPersons
      KEY (NaturalPersonId)
      DEFAULT LABEL OPTIONS (
        description = "Represents an individual human being acting as a legal subject.",
        synonyms = ["person", "individual", "human", "citizen"]
      ) NO PROPERTIES
      LABEL NaturalPerson PROPERTIES (NaturalPersonId, TaxIdentifier, ContactEmail, BirthDate)
      LABEL Individual NO PROPERTIES
      LABEL LegalSubject NO PROPERTIES,

    Corporations
      KEY (CorporationId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a legally incorporated business entity or company.",
        synonyms = ["corporation", "company", "firm", "enterprise"]
      ) NO PROPERTIES
      LABEL Corporation PROPERTIES (CorporationId, TaxIdentifier, ContactEmail, IncorporationNumber)
      LABEL Organization NO PROPERTIES
      LABEL LegalSubject NO PROPERTIES,

    NonProfits
      KEY (NonProfitId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a non-profit organization or charitable institution.",
        synonyms = ["charity", "nonprofit", "foundation", "institution"]
      ) NO PROPERTIES
      LABEL NonProfit PROPERTIES (NonProfitId, TaxIdentifier, CharityRegistrationId)
      LABEL Organization NO PROPERTIES
      LABEL LegalSubject NO PROPERTIES
  );