-- =============================================================================
-- Google Cloud Spanner Physical Relational Schema
-- =============================================================================

CREATE TABLE IndividualParties (
  PartyId STRING(36) NOT NULL
) PRIMARY KEY (PartyId);

CREATE TABLE CorporateParties (
  PartyId STRING(36) NOT NULL
) PRIMARY KEY (PartyId);

CREATE TABLE PaymentAccounts (
  PaymentAccountId STRING(36) NOT NULL,
  AccountNumber STRING(34) NOT NULL,
  AccountStatus STRING(MAX) NOT NULL,
  TierLevel STRING(MAX) NOT NULL DEFAULT ('STANDARD'),
  BillingAddress_StreetLine STRING(120),
  BillingAddress_CityName STRING(80),
  BillingAddress_PostalCode STRING(20),
  BillingAddress_CountryIso STRING(2),
  OwnerPartyId STRING(36) NOT NULL,
  CONSTRAINT CK_PaymentAccounts_AccountStatus CHECK (AccountStatus IN ('ACTIVE', 'SUSPENDED', 'CLOSED')),
  CONSTRAINT CK_PaymentAccounts_TierLevel CHECK (TierLevel = 'STANDARD')
) PRIMARY KEY (PaymentAccountId);

-- =============================================================================
-- Google Cloud Spanner Property Graph Schema
-- =============================================================================

CREATE PROPERTY GRAPH FinancialAccountGraph
  NODE TABLES (
    PaymentAccounts
      KEY (PaymentAccountId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a customer payment account record with status, tier, and billing details.",
        synonyms = ["account", "ledger", "deposit"]
      ) NO PROPERTIES
      LABEL PaymentAccount PROPERTIES (
        PaymentAccountId,
        AccountNumber,
        AccountStatus,
        TierLevel,
        BillingAddress_StreetLine,
        BillingAddress_CityName,
        BillingAddress_PostalCode,
        BillingAddress_CountryIso,
        OwnerPartyId
      ),
    IndividualParties
      KEY (PartyId)
      DEFAULT LABEL OPTIONS (
        description = "Represents an individual person participating as an account owner.",
        synonyms = ["individual", "person", "client", "member"]
      ) NO PROPERTIES
      LABEL IndividualParty PROPERTIES (PartyId)
      LABEL Party PROPERTIES (PartyId),
    CorporateParties
      KEY (PartyId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a corporate organization participating as an account owner.",
        synonyms = ["corporation", "company", "enterprise", "business"]
      ) NO PROPERTIES
      LABEL CorporateParty PROPERTIES (PartyId)
      LABEL Party PROPERTIES (PartyId)
  )
  EDGE TABLES (
    PaymentAccounts AS PaymentAccountOwnedByIndividual
      KEY (PaymentAccountId)
      SOURCE KEY (PaymentAccountId) REFERENCES PaymentAccounts (PaymentAccountId)
      DESTINATION KEY (OwnerPartyId) REFERENCES IndividualParties (PartyId)
      DEFAULT LABEL OPTIONS (
        description = "Connects a payment account to its individual owner party.",
        synonyms = ["owns", "holds", "belongs"]
      ) NO PROPERTIES
      LABEL HAS_OWNER_PARTY NO PROPERTIES,
    PaymentAccounts AS PaymentAccountOwnedByCorporate
      KEY (PaymentAccountId)
      SOURCE KEY (PaymentAccountId) REFERENCES PaymentAccounts (PaymentAccountId)
      DESTINATION KEY (OwnerPartyId) REFERENCES CorporateParties (PartyId)
      DEFAULT LABEL OPTIONS (
        description = "Connects a payment account to its corporate owner party.",
        synonyms = ["owns", "holds", "belongs"]
      ) NO PROPERTIES
      LABEL HAS_OWNER_PARTY NO PROPERTIES
  );