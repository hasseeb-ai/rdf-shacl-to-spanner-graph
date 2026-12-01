-- =============================================================================
-- Physical Relational Schema (Table-Per-Concrete-Class)
-- =============================================================================

CREATE TABLE NaturalPersons (
  NaturalPersonsId STRING(36) NOT NULL,
  TaxIdentifier STRING(MAX),
  ContactEmail STRING(MAX),
  BirthDate DATE
) PRIMARY KEY (NaturalPersonsId);

CREATE TABLE Corporations (
  CorporationsId STRING(36) NOT NULL,
  TaxIdentifier STRING(MAX),
  ContactEmail STRING(MAX),
  IncorporationNumber STRING(MAX)
) PRIMARY KEY (CorporationsId);

CREATE TABLE NonProfits (
  NonProfitsId STRING(36) NOT NULL,
  TaxIdentifier STRING(MAX),
  CharityRegistrationId STRING(MAX)
) PRIMARY KEY (NonProfitsId);

-- =============================================================================
-- Logical Property Graph Schema
-- =============================================================================

CREATE OR REPLACE PROPERTY GRAPH UnionDomainsGraph
  NODE TABLES (
    NaturalPersons
      KEY (NaturalPersonsId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a natural person who is an individual legal subject.",
        synonyms = ["person", "individual", "human", "citizen"]
      ) NO PROPERTIES
      LABEL NaturalPerson PROPERTIES (NaturalPersonsId, TaxIdentifier, ContactEmail, BirthDate)
      LABEL Individual PROPERTIES (TaxIdentifier)
      LABEL LegalSubject NO PROPERTIES,
    Corporations
      KEY (CorporationsId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a corporate organization that is a legal subject.",
        synonyms = ["corporation", "company", "enterprise", "business"]
      ) NO PROPERTIES
      LABEL Corporation PROPERTIES (CorporationsId, TaxIdentifier, ContactEmail, IncorporationNumber)
      LABEL Organization PROPERTIES (TaxIdentifier)
      LABEL LegalSubject NO PROPERTIES,
    NonProfits
      KEY (NonProfitsId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a non-profit organization that is a legal subject.",
        synonyms = ["nonprofit", "charity", "foundation", "association"]
      ) NO PROPERTIES
      LABEL NonProfit PROPERTIES (NonProfitsId, TaxIdentifier, CharityRegistrationId)
      LABEL Organization PROPERTIES (TaxIdentifier)
      LABEL LegalSubject NO PROPERTIES
  );