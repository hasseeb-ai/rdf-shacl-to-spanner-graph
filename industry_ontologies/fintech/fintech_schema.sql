-- ============================================================================
-- 1. Physical Relational Schema (Table-Per-Concrete-Class)
-- ============================================================================

CREATE TABLE People (
  PersonId STRING(36) NOT NULL
) PRIMARY KEY (PersonId);

CREATE TABLE Organizations (
  OrganizationId STRING(36) NOT NULL,
  PartnerOrganizationId STRING(36),
  CONSTRAINT FK_Organization_Partner FOREIGN KEY (PartnerOrganizationId) REFERENCES Organizations (OrganizationId)
) PRIMARY KEY (OrganizationId);

CREATE TABLE PersonalAccounts (
  AccountId STRING(36) NOT NULL,
  AccountBalance NUMERIC,
  IsHighRisk BOOL AS (AccountBalance > 100000.00) STORED,
  OwnerId STRING(36),
  SubAccountOfId STRING(36), -- Polymorphic reference to Account (PersonalAccounts / CorporateAccounts)
  CONSTRAINT FK_PersonalAccount_Owner FOREIGN KEY (OwnerId) REFERENCES People (PersonId)
) PRIMARY KEY (AccountId);

CREATE TABLE CorporateAccounts (
  AccountId STRING(36) NOT NULL,
  AccountBalance NUMERIC,
  IsHighRisk BOOL AS (AccountBalance > 100000.00) STORED,
  OwnerId STRING(36) NOT NULL,
  SubAccountOfId STRING(36), -- Polymorphic reference to Account (PersonalAccounts / CorporateAccounts)
  CONSTRAINT FK_CorporateAccount_Owner FOREIGN KEY (OwnerId) REFERENCES Organizations (OrganizationId)
) PRIMARY KEY (AccountId);

-- Join table for ex:hasSignatory (maxCardinality 3 enforced at application level)
CREATE TABLE PersonalAccountSignatories (
  AccountId STRING(36) NOT NULL,
  PersonId STRING(36) NOT NULL,
  CONSTRAINT FK_Signatory_Account FOREIGN KEY (AccountId) REFERENCES PersonalAccounts (AccountId),
  CONSTRAINT FK_Signatory_Person FOREIGN KEY (PersonId) REFERENCES People (PersonId)
) PRIMARY KEY (AccountId, PersonId);

-- ============================================================================
-- 2. Logical Property Graph Schema
-- ============================================================================

CREATE OR REPLACE PROPERTY GRAPH FintechGraph
  NODE TABLES (
    People
      DEFAULT LABEL OPTIONS (
        description = "An individual person who can own or act as a signatory on accounts.",
        synonyms = ["individual", "customer", "human", "person"]
      ) NO PROPERTIES
      LABEL Person PROPERTIES (PersonId)
      LABEL Party NO PROPERTIES,

    Organizations
      DEFAULT LABEL OPTIONS (
        description = "A corporate entity or organization that can own corporate accounts and partner with other organizations.",
        synonyms = ["company", "business", "corporation", "entity"]
      ) NO PROPERTIES
      LABEL Organization PROPERTIES (OrganizationId)
      LABEL Party NO PROPERTIES,

    PersonalAccounts
      DEFAULT LABEL OPTIONS (
        description = "A financial account owned by an individual person.",
        synonyms = ["individual", "retail", "consumer", "personal"]
      ) NO PROPERTIES
      LABEL PersonalAccount PROPERTIES (AccountId, AccountBalance, IsHighRisk)
      LABEL Account PROPERTIES (AccountId, AccountBalance, IsHighRisk),

    CorporateAccounts
      DEFAULT LABEL OPTIONS (
        description = "A financial account owned by an organization.",
        synonyms = ["business", "commercial", "enterprise", "corporate"]
      ) NO PROPERTIES
      LABEL CorporateAccount PROPERTIES (AccountId, AccountBalance, IsHighRisk)
      LABEL Account PROPERTIES (AccountId, AccountBalance, IsHighRisk)
  )
  EDGE TABLES (
    -- ex:hasOwner (PersonalAccount -> Person)
    PersonalAccounts AS PersonalAccountOwners
      SOURCE KEY (AccountId) REFERENCES PersonalAccounts (AccountId)
      DESTINATION KEY (OwnerId) REFERENCES People (PersonId)
      DEFAULT LABEL OPTIONS (
        description = "Links a personal account to its individual owner.",
        synonyms = ["owned", "belongs", "holder", "owner"]
      ) NO PROPERTIES
      LABEL HAS_OWNER NO PROPERTIES,

    -- ex:ownsAccount (Inverse of ex:hasOwner: Person -> PersonalAccount)
    PersonalAccounts AS PersonOwnedAccounts
      SOURCE KEY (OwnerId) REFERENCES People (PersonId)
      DESTINATION KEY (AccountId) REFERENCES PersonalAccounts (AccountId)
      DEFAULT LABEL OPTIONS (
        description = "Links an individual person to a personal account they own.",
        synonyms = ["owns", "holds", "possesses", "controls"]
      ) NO PROPERTIES
      LABEL OWNS_ACCOUNT NO PROPERTIES,

    -- ex:hasOwner (CorporateAccount -> Organization)
    CorporateAccounts AS CorporateAccountOwners
      SOURCE KEY (AccountId) REFERENCES CorporateAccounts (AccountId)
      DESTINATION KEY (OwnerId) REFERENCES Organizations (OrganizationId)
      DEFAULT LABEL OPTIONS (
        description = "Links a corporate account to its owning organization.",
        synonyms = ["owned", "belongs", "holder", "owner"]
      ) NO PROPERTIES
      LABEL HAS_OWNER NO PROPERTIES,

    -- ex:ownsAccount (Inverse of ex:hasOwner: Organization -> CorporateAccount)
    CorporateAccounts AS OrganizationOwnedAccounts
      SOURCE KEY (OwnerId) REFERENCES Organizations (OrganizationId)
      DESTINATION KEY (AccountId) REFERENCES CorporateAccounts (AccountId)
      DEFAULT LABEL OPTIONS (
        description = "Links an organization to a corporate account it owns.",
        synonyms = ["owns", "holds", "possesses", "controls"]
      ) NO PROPERTIES
      LABEL OWNS_ACCOUNT NO PROPERTIES,

    -- ex:hasSignatory (PersonalAccount -> Person)
    PersonalAccountSignatories
      SOURCE KEY (AccountId) REFERENCES PersonalAccounts (AccountId)
      DESTINATION KEY (PersonId) REFERENCES People (PersonId)
      DEFAULT LABEL OPTIONS (
        description = "Links a personal account to an authorized signatory.",
        synonyms = ["signatory", "signer", "authorized", "delegate"]
      ) NO PROPERTIES
      LABEL HAS_SIGNATORY NO PROPERTIES,

    -- ex:isPartnerOf (SymmetricProperty: Organization -> Organization)
    Organizations AS OrganizationPartners
      SOURCE KEY (OrganizationId) REFERENCES Organizations (OrganizationId)
      DESTINATION KEY (PartnerOrganizationId) REFERENCES Organizations (OrganizationId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a symmetric business partnership between two organizations.",
        synonyms = ["partner", "ally", "associate", "affiliate"]
      ) NO PROPERTIES
      LABEL IS_PARTNER_OF NO PROPERTIES,

    -- ex:subAccountOf (TransitiveProperty: PersonalAccount -> PersonalAccount)
    PersonalAccounts AS PersonalSubAccounts
      SOURCE KEY (AccountId) REFERENCES PersonalAccounts (AccountId)
      DESTINATION KEY (SubAccountOfId) REFERENCES PersonalAccounts (AccountId)
      DEFAULT LABEL OPTIONS (
        description = "Links a personal sub-account to its parent personal account.",
        synonyms = ["child", "subaccount", "nested", "under"]
      ) NO PROPERTIES
      LABEL SUB_ACCOUNT_OF NO PROPERTIES,

    -- ex:subAccountOf (TransitiveProperty: CorporateAccount -> CorporateAccount)
    CorporateAccounts AS CorporateSubAccounts
      SOURCE KEY (AccountId) REFERENCES CorporateAccounts (AccountId)
      DESTINATION KEY (SubAccountOfId) REFERENCES CorporateAccounts (AccountId)
      DEFAULT LABEL OPTIONS (
        description = "Links a corporate sub-account to its parent corporate account.",
        synonyms = ["child", "subaccount", "nested", "under"]
      ) NO PROPERTIES
      LABEL SUB_ACCOUNT_OF NO PROPERTIES
  );