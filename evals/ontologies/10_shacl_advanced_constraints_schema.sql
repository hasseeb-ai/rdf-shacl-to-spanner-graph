CREATE TABLE IndividualParties (
  IndividualPartyId STRING(36) NOT NULL
) PRIMARY KEY (IndividualPartyId);

CREATE TABLE CorporateParties (
  CorporatePartyId STRING(36) NOT NULL
) PRIMARY KEY (CorporatePartyId);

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

CREATE PROPERTY GRAPH ShaclAdvancedConstraintsGraph
  NODE TABLES (
    IndividualParties
      KEY (IndividualPartyId)
      DEFAULT LABEL OPTIONS (
        description = "Represents an individual party.",
        synonyms = ["individual", "person", "customer", "party"]
      ) NO PROPERTIES
      LABEL IndividualParty PROPERTIES (IndividualPartyId)
      LABEL Party NO PROPERTIES,
    CorporateParties
      KEY (CorporatePartyId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a corporate party.",
        synonyms = ["corporation", "company", "business", "party"]
      ) NO PROPERTIES
      LABEL CorporateParty PROPERTIES (CorporatePartyId)
      LABEL Party NO PROPERTIES,
    PaymentAccounts
      KEY (PaymentAccountId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a payment account with status, tier level, billing address, and owner party.",
        synonyms = ["account", "wallet", "ledger"]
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
      )
  )
  EDGE TABLES (
    PaymentAccounts AS PaymentAccountHasIndividualOwner
      KEY (PaymentAccountId, OwnerPartyId)
      SOURCE KEY (PaymentAccountId) REFERENCES PaymentAccounts (PaymentAccountId)
      DESTINATION KEY (OwnerPartyId) REFERENCES IndividualParties (IndividualPartyId)
      DEFAULT LABEL OPTIONS (
        description = "Connects a payment account to its individual owner party.",
        synonyms = ["owned", "belongs", "holder"]
      ) NO PROPERTIES
      LABEL HAS_OWNER_PARTY NO PROPERTIES,
    PaymentAccounts AS PaymentAccountHasCorporateOwner
      KEY (PaymentAccountId, OwnerPartyId)
      SOURCE KEY (PaymentAccountId) REFERENCES PaymentAccounts (PaymentAccountId)
      DESTINATION KEY (OwnerPartyId) REFERENCES CorporateParties (CorporatePartyId)
      DEFAULT LABEL OPTIONS (
        description = "Connects a payment account to its corporate owner party.",
        synonyms = ["owned", "belongs", "holder"]
      ) NO PROPERTIES
      LABEL HAS_OWNER_PARTY NO PROPERTIES
  );