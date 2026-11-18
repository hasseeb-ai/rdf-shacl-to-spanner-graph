-- =============================================================================
-- GOOGLE CLOUD SPANNER PHYSICAL RELATIONAL SCHEMA
-- Architecture: Table-Per-Concrete-Class with Flattened Superclass Properties
-- =============================================================================

-- Concrete Table for ex:Person (Subclass of ex:Party)
CREATE TABLE Persons (
  PersonId STRING(36) NOT NULL,
  CreatedAt TIMESTAMP NOT NULL OPTIONS (allow_commit_timestamp = true)
) PRIMARY KEY (PersonId);

-- Concrete Table for ex:Organization (Subclass of ex:Party)
CREATE TABLE Organizations (
  OrganizationId STRING(36) NOT NULL,
  CreatedAt TIMESTAMP NOT NULL OPTIONS (allow_commit_timestamp = true)
) PRIMARY KEY (OrganizationId);

-- Concrete Table for ex:PersonalAccount (Subclass of ex:Account)
CREATE TABLE PersonalAccounts (
  AccountId STRING(36) NOT NULL,
  AccountBalance NUMERIC,
  -- Dynamic Class Rule: ex:HighRiskAccount (accountBalance > 100000.00)
  IsHighRisk BOOL AS (AccountBalance > 100000.00) STORED,
  -- Restriction: ex:hasOwner allValuesFrom ex:Person
  OwnerPersonId STRING(36),
  -- Self-referencing transitive hierarchy: ex:subAccountOf
  ParentAccountId STRING(36),
  CreatedAt TIMESTAMP NOT NULL OPTIONS (allow_commit_timestamp = true),
  CONSTRAINT FK_PersonalAccount_Owner FOREIGN KEY (OwnerPersonId) REFERENCES Persons (PersonId),
  CONSTRAINT FK_PersonalAccount_Parent FOREIGN KEY (ParentAccountId) REFERENCES PersonalAccounts (AccountId)
) PRIMARY KEY (AccountId);

-- Concrete Table for ex:CorporateAccount (Subclass of ex:Account)
CREATE TABLE CorporateAccounts (
  AccountId STRING(36) NOT NULL,
  AccountBalance NUMERIC,
  -- Dynamic Class Rule: ex:HighRiskAccount (accountBalance > 100000.00)
  IsHighRisk BOOL AS (AccountBalance > 100000.00) STORED,
  -- Restriction: ex:hasOwner allValuesFrom ex:Organization (cardinality 1 / minCount 1)
  OwnerOrganizationId STRING(36) NOT NULL,
  -- Self-referencing transitive hierarchy: ex:subAccountOf
  ParentAccountId STRING(36),
  CreatedAt TIMESTAMP NOT NULL OPTIONS (allow_commit_timestamp = true),
  CONSTRAINT FK_CorporateAccount_Owner FOREIGN KEY (OwnerOrganizationId) REFERENCES Organizations (OrganizationId),
  CONSTRAINT FK_CorporateAccount_Parent FOREIGN KEY (ParentAccountId) REFERENCES CorporateAccounts (AccountId)
) PRIMARY KEY (AccountId);

-- Relational Edge Table for ex:hasSignatory (PersonalAccount -> Person, maxCardinality 3)
CREATE TABLE PersonalAccountSignatories (
  AccountId STRING(36) NOT NULL,
  PersonId STRING(36) NOT NULL,
  CONSTRAINT FK_Signatory_Account FOREIGN KEY (AccountId) REFERENCES PersonalAccounts (AccountId),
  CONSTRAINT FK_Signatory_Person FOREIGN KEY (PersonId) REFERENCES Persons (PersonId)
) PRIMARY KEY (AccountId, PersonId);

-- Relational Edge Table for ex:isPartnerOf (Symmetric relationship between Organizations)
CREATE TABLE OrganizationPartners (
  OrganizationId STRING(36) NOT NULL,
  PartnerOrganizationId STRING(36) NOT NULL,
  CONSTRAINT FK_Partner_Org FOREIGN KEY (OrganizationId) REFERENCES Organizations (OrganizationId),
  CONSTRAINT FK_Partner_PartnerOrg FOREIGN KEY (PartnerOrganizationId) REFERENCES Organizations (OrganizationId)
) PRIMARY KEY (OrganizationId, PartnerOrganizationId);

-- =============================================================================
-- GOOGLE CLOUD SPANNER PROPERTY GRAPH SCHEMA
-- GQL Property Graph definition with Multi-Label Inheritance & Bidirectional Inverses
-- =============================================================================

CREATE OR REPLACE PROPERTY GRAPH FintechGraph
  NODE TABLES (
    Persons
      KEY (PersonId)
      DEFAULT LABEL OPTIONS (
        description = "Represents an individual person who can own personal accounts or act as a signatory.",
        synonyms = ["individual", "human", "customer", "client"]
      ) NO PROPERTIES
      LABEL Person PROPERTIES (PersonId)
      LABEL Party NO PROPERTIES,

    Organizations
      KEY (OrganizationId)
      DEFAULT LABEL OPTIONS (
        description = "Represents an incorporated business or institution that can own corporate accounts and form partnerships.",
        synonyms = ["company", "institution", "enterprise", "firm"]
      ) NO PROPERTIES
      LABEL Organization PROPERTIES (OrganizationId)
      LABEL Party NO PROPERTIES,

    PersonalAccounts
      KEY (AccountId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a retail bank account owned by an individual person.",
        synonyms = ["retail", "individual", "personal"]
      ) NO PROPERTIES
      LABEL PersonalAccount PROPERTIES (AccountId, AccountBalance, IsHighRisk)
      LABEL Account PROPERTIES (AccountId, AccountBalance, IsHighRisk),

    CorporateAccounts
      KEY (AccountId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a commercial bank account owned by an organization or business entity.",
        synonyms = ["business", "corporate", "commercial"]
      ) NO PROPERTIES
      LABEL CorporateAccount PROPERTIES (AccountId, AccountBalance, IsHighRisk)
      LABEL Account PROPERTIES (AccountId, AccountBalance, IsHighRisk)
  )
  EDGE TABLES (
    -- Forward Edge: PersonalAccount -> hasOwner -> Person
    PersonalAccounts AS PersonalAccountOwners
      SOURCE KEY (AccountId) REFERENCES PersonalAccounts (AccountId)
      DESTINATION KEY (OwnerPersonId) REFERENCES Persons (PersonId)
      DEFAULT LABEL OPTIONS (
        description = "Relates a personal account to its individual person owner.",
        synonyms = ["owns", "holder", "master"]
      ) NO PROPERTIES
      LABEL HAS_OWNER NO PROPERTIES,

    -- Inverse Edge (owl:inverseOf): Person -> ownsAccount -> PersonalAccount
    PersonalAccounts AS PersonOwnedPersonalAccounts
      SOURCE KEY (OwnerPersonId) REFERENCES Persons (PersonId)
      DESTINATION KEY (AccountId) REFERENCES PersonalAccounts (AccountId)
      DEFAULT LABEL OPTIONS (
        description = "Relates an individual person to the personal accounts they own.",
        synonyms = ["holds", "possesses", "controls"]
      ) NO PROPERTIES
      LABEL OWNS_ACCOUNT NO PROPERTIES,

    -- Forward Edge: CorporateAccount -> hasOwner -> Organization
    CorporateAccounts AS CorporateAccountOwners
      SOURCE KEY (AccountId) REFERENCES CorporateAccounts (AccountId)
      DESTINATION KEY (OwnerOrganizationId) REFERENCES Organizations (OrganizationId)
      DEFAULT LABEL OPTIONS (
        description = "Relates a corporate account to its owning organization.",
        synonyms = ["owns", "holder", "master"]
      ) NO PROPERTIES
      LABEL HAS_OWNER NO PROPERTIES,

    -- Inverse Edge (owl:inverseOf): Organization -> ownsAccount -> CorporateAccount
    CorporateAccounts AS OrganizationOwnedCorporateAccounts
      SOURCE KEY (OwnerOrganizationId) REFERENCES Organizations (OrganizationId)
      DESTINATION KEY (AccountId) REFERENCES CorporateAccounts (AccountId)
      DEFAULT LABEL OPTIONS (
        description = "Relates an organization to the corporate accounts it owns.",
        synonyms = ["holds", "possesses", "controls"]
      ) NO PROPERTIES
      LABEL OWNS_ACCOUNT NO PROPERTIES,

    -- Relationship: PersonalAccount -> hasSignatory -> Person
    PersonalAccountSignatories
      KEY (AccountId, PersonId)
      SOURCE KEY (AccountId) REFERENCES PersonalAccounts (AccountId)
      DESTINATION KEY (PersonId) REFERENCES Persons (PersonId)
      DEFAULT LABEL OPTIONS (
        description = "Relates a personal account to an authorized individual signatory.",
        synonyms = ["authorizes", "signs", "endorses"]
      ) NO PROPERTIES
      LABEL HAS_SIGNATORY NO PROPERTIES,

    -- Transitive Hierarchy: PersonalAccount -> subAccountOf -> PersonalAccount
    PersonalAccounts AS PersonalSubAccounts
      SOURCE KEY (AccountId) REFERENCES PersonalAccounts (AccountId)
      DESTINATION KEY (ParentAccountId) REFERENCES PersonalAccounts (AccountId)
      DEFAULT LABEL OPTIONS (
        description = "Connects a child personal account to its parent personal account.",
        synonyms = ["branches", "nests", "derives"]
      ) NO PROPERTIES
      LABEL SUB_ACCOUNT_OF NO PROPERTIES,

    -- Transitive Hierarchy: CorporateAccount -> subAccountOf -> CorporateAccount
    CorporateAccounts AS CorporateSubAccounts
      SOURCE KEY (AccountId) REFERENCES CorporateAccounts (AccountId)
      DESTINATION KEY (ParentAccountId) REFERENCES CorporateAccounts (AccountId)
      DEFAULT LABEL OPTIONS (
        description = "Connects a child corporate account to its parent corporate account.",
        synonyms = ["branches", "nests", "derives"]
      ) NO PROPERTIES
      LABEL SUB_ACCOUNT_OF NO PROPERTIES,

    -- Symmetric Relationship: Organization -> isPartnerOf -> Organization
    OrganizationPartners
      KEY (OrganizationId, PartnerOrganizationId)
      SOURCE KEY (OrganizationId) REFERENCES Organizations (OrganizationId)
      DESTINATION KEY (PartnerOrganizationId) REFERENCES Organizations (OrganizationId)
      DEFAULT LABEL OPTIONS (
        description = "Relates an organization symmetrically to its partner organization.",
        synonyms = ["collaborates", "associates", "allies"]
      ) NO PROPERTIES
      LABEL IS_PARTNER_OF NO PROPERTIES
  );