-- =============================================================================
-- Google Cloud Spanner Schema Definition
-- FIBO-Aligned Financial Instrument & Business Entity Ontology
-- Table-Per-Concrete-Class Pattern with Multi-Label Property Graph Semantics
-- =============================================================================

-- =============================================================================
-- 1. PHYSICAL RELATIONAL TABLES (DDL)
-- =============================================================================

-- -----------------------------------------------------------------------------
-- Autonomous Agent Hierarchy: Legal Entities
-- -----------------------------------------------------------------------------

CREATE TABLE Corporations (
  CorporationId STRING(36) NOT NULL,
  LeiCode STRING(20) NOT NULL,
  LegalName STRING(500),
  JurisdictionCountry STRING(3),
  RegistrationDate DATE
) PRIMARY KEY (CorporationId);

CREATE TABLE Partnerships (
  PartnershipId STRING(36) NOT NULL,
  LeiCode STRING(20) NOT NULL,
  LegalName STRING(500),
  GeneralPartnerName STRING(500),
  FormedDate DATE
) PRIMARY KEY (PartnershipId);

-- -----------------------------------------------------------------------------
-- Autonomous Agent Hierarchy: Contractual Roles
-- -----------------------------------------------------------------------------

CREATE TABLE ContractualParties (
  PartyId STRING(36) NOT NULL,
  PartyName STRING(500) NOT NULL,
  PartyRole STRING(100)
) PRIMARY KEY (PartyId);

-- -----------------------------------------------------------------------------
-- Financial Instrument Hierarchy: Securities & Debt
-- -----------------------------------------------------------------------------

CREATE TABLE Shares (
  ShareId STRING(36) NOT NULL,
  IsinCode STRING(12),
  SharesOutstanding INT64,
  ParValue NUMERIC,
  IssuerCorporationId STRING(36),
  OwnerCorporationId STRING(36),
  OwnerPartnershipId STRING(36),
  CONSTRAINT FK_Shares_IssuerCorporation FOREIGN KEY (IssuerCorporationId) 
    REFERENCES Corporations (CorporationId),
  CONSTRAINT FK_Shares_OwnerCorporation FOREIGN KEY (OwnerCorporationId) 
    REFERENCES Corporations (CorporationId),
  CONSTRAINT FK_Shares_OwnerPartnership FOREIGN KEY (OwnerPartnershipId) 
    REFERENCES Partnerships (PartnershipId)
) PRIMARY KEY (ShareId);

CREATE TABLE DebtInstruments (
  DebtInstrumentId STRING(36) NOT NULL,
  IsinCode STRING(12),
  MaturityDate DATE,
  PrincipalAmount NUMERIC,
  IssuerCorporationId STRING(36),
  IssuerPartnershipId STRING(36),
  CONSTRAINT FK_DebtInstruments_IssuerCorporation FOREIGN KEY (IssuerCorporationId) 
    REFERENCES Corporations (CorporationId),
  CONSTRAINT FK_DebtInstruments_IssuerPartnership FOREIGN KEY (IssuerPartnershipId) 
    REFERENCES Partnerships (PartnershipId)
) PRIMARY KEY (DebtInstrumentId);

-- -----------------------------------------------------------------------------
-- Financial Instrument Hierarchy: Loans
-- Includes equivalent class `SignificantCorporateLoan` as a STORED Generated Column
-- -----------------------------------------------------------------------------

CREATE TABLE Loans (
  LoanId STRING(36) NOT NULL,
  LoanAmount NUMERIC NOT NULL,
  InterestRate NUMERIC,
  LenderPartyId STRING(36) NOT NULL,
  BorrowerPartyId STRING(36),
  GuarantorCorporationId STRING(36),
  GuarantorPartnershipId STRING(36),
  IsSignificantCorporateLoan BOOL AS (LoanAmount > 10000000.00) STORED,
  CONSTRAINT FK_Loans_LenderParty FOREIGN KEY (LenderPartyId) 
    REFERENCES ContractualParties (PartyId),
  CONSTRAINT FK_Loans_BorrowerParty FOREIGN KEY (BorrowerPartyId) 
    REFERENCES ContractualParties (PartyId),
  CONSTRAINT FK_Loans_GuarantorCorporation FOREIGN KEY (GuarantorCorporationId) 
    REFERENCES Corporations (CorporationId),
  CONSTRAINT FK_Loans_GuarantorPartnership FOREIGN KEY (GuarantorPartnershipId) 
    REFERENCES Partnerships (PartnershipId)
) PRIMARY KEY (LoanId);

-- -----------------------------------------------------------------------------
-- Relationship Tables for N:M / Transitive / Symmetric Object Properties
-- -----------------------------------------------------------------------------

-- Transitive Property: Corporate Control Chains (fibo:controlledBy / fibo:controlsLegalEntity)
CREATE TABLE LegalEntityControlStructures (
  ParentEntityId STRING(36) NOT NULL,
  ChildEntityId STRING(36) NOT NULL,
  OwnershipPercentage NUMERIC,
  EffectiveDate DATE
) PRIMARY KEY (ParentEntityId, ChildEntityId);

-- Symmetric Property: Co-Guarantor Alliances (fibo:sharesGuarantorRiskWith)
CREATE TABLE CoGuarantorAlliances (
  EntityId1 STRING(36) NOT NULL,
  EntityId2 STRING(36) NOT NULL,
  AgreementId STRING(36),
  SharedRiskPercentage NUMERIC
) PRIMARY KEY (EntityId1, EntityId2);


-- =============================================================================
-- 2. LOGICAL PROPERTY GRAPH SCHEMA (DDL)
-- =============================================================================

CREATE OR REPLACE PROPERTY GRAPH FinancialOntologyGraph
  NODE TABLES (
    -- Concrete Class: Corporation
    Corporations
      KEY (CorporationId)
      DEFAULT LABEL OPTIONS (
        description = "A legal entity that is separate and distinct from its owners, authorized to act as a single entity.",
        synonyms = ["corporation", "company", "enterprise", "firm"]
      ) NO PROPERTIES
      LABEL Corporation PROPERTIES (CorporationId, LeiCode, LegalName)
      LABEL LegalEntity PROPERTIES (LeiCode, LegalName)
      LABEL AutonomousAgent NO PROPERTIES,

    -- Concrete Class: Partnership
    Partnerships
      KEY (PartnershipId)
      DEFAULT LABEL OPTIONS (
        description = "A formal arrangement by two or more parties to manage and operate a business and share its profits.",
        synonyms = ["partnership", "firm", "association", "venture"]
      ) NO PROPERTIES
      LABEL Partnership PROPERTIES (PartnershipId, LeiCode, LegalName)
      LABEL LegalEntity PROPERTIES (LeiCode, LegalName)
      LABEL AutonomousAgent NO PROPERTIES,

    -- Concrete Class: ContractualParty
    ContractualParties
      KEY (PartyId)
      DEFAULT LABEL OPTIONS (
        description = "An autonomous agent acting in a specific contractual role such as lender, borrower, or signatory.",
        synonyms = ["party", "participant", "signatory", "agent"]
      ) NO PROPERTIES
      LABEL ContractualParty PROPERTIES (PartyId, PartyName, PartyRole)
      LABEL AutonomousAgent NO PROPERTIES,

    -- Concrete Class: Share
    Shares
      KEY (ShareId)
      DEFAULT LABEL OPTIONS (
        description = "A unit of equity ownership in a corporation or financial asset.",
        synonyms = ["share", "equity", "stock", "holding"]
      ) NO PROPERTIES
      LABEL Share PROPERTIES (ShareId, IsinCode, SharesOutstanding)
      LABEL Security PROPERTIES (IsinCode)
      LABEL FinancialInstrument NO PROPERTIES,

    -- Concrete Class: DebtInstrument
    DebtInstruments
      KEY (DebtInstrumentId)
      DEFAULT LABEL OPTIONS (
        description = "A paper or electronic obligation that enables the issuing party to raise funds with a promise to repay.",
        synonyms = ["bond", "debenture", "note", "obligation"]
      ) NO PROPERTIES
      LABEL DebtInstrument PROPERTIES (DebtInstrumentId, IsinCode, PrincipalAmount, MaturityDate)
      LABEL Security PROPERTIES (IsinCode)
      LABEL FinancialInstrument NO PROPERTIES,

    -- Concrete Class: Loan (Includes equivalent class SignificantCorporateLoan)
    Loans
      KEY (LoanId)
      DEFAULT LABEL OPTIONS (
        description = "A debt provided by an entity or individual to another entity or individual at an interest rate.",
        synonyms = ["loan", "credit", "borrowing", "facility"]
      ) NO PROPERTIES
      LABEL Loan PROPERTIES (LoanId, LoanAmount, InterestRate, IsSignificantCorporateLoan)
      LABEL SignificantCorporateLoan PROPERTIES (LoanId, LoanAmount, InterestRate, IsSignificantCorporateLoan)
      LABEL FinancialInstrument NO PROPERTIES
  )

  EDGE TABLES (
    -- -------------------------------------------------------------------------
    -- Loan Contractual Roles (hasLender / hasBorrower)
    -- -------------------------------------------------------------------------
    Loans AS LoanLenders
      KEY (LoanId, LenderPartyId)
      SOURCE KEY (LoanId) REFERENCES Loans (LoanId)
      DESTINATION KEY (LenderPartyId) REFERENCES ContractualParties (PartyId)
      DEFAULT LABEL OPTIONS (
        description = "Relates a loan to the contractual party extending the credit facility.",
        synonyms = ["finances", "funds", "lends", "underwrites"]
      ) NO PROPERTIES
      LABEL HAS_LENDER NO PROPERTIES,

    Loans AS LoanBorrowers
      KEY (LoanId, BorrowerPartyId)
      SOURCE KEY (LoanId) REFERENCES Loans (LoanId)
      DESTINATION KEY (BorrowerPartyId) REFERENCES ContractualParties (PartyId)
      DEFAULT LABEL OPTIONS (
        description = "Relates a loan to the contractual party receiving the funds.",
        synonyms = ["borrows", "receives", "draws"]
      ) NO PROPERTIES
      LABEL HAS_BORROWER NO PROPERTIES,

    -- -------------------------------------------------------------------------
    -- Loan Guarantees (guaranteedBy)
    -- -------------------------------------------------------------------------
    Loans AS LoanGuaranteedByCorporation
      KEY (LoanId, GuarantorCorporationId)
      SOURCE KEY (LoanId) REFERENCES Loans (LoanId)
      DESTINATION KEY (GuarantorCorporationId) REFERENCES Corporations (CorporationId)
      DEFAULT LABEL OPTIONS (
        description = "Relates a loan facility to a corporate guarantor providing credit support.",
        synonyms = ["guarantees", "backs", "secures", "underwrites"]
      ) NO PROPERTIES
      LABEL GUARANTEED_BY NO PROPERTIES,

    Loans AS LoanGuaranteedByPartnership
      KEY (LoanId, GuarantorPartnershipId)
      SOURCE KEY (LoanId) REFERENCES Loans (LoanId)
      DESTINATION KEY (GuarantorPartnershipId) REFERENCES Partnerships (PartnershipId)
      DEFAULT LABEL OPTIONS (
        description = "Relates a loan facility to a partnership entity providing credit support.",
        synonyms = ["guarantees", "backs", "secures", "underwrites"]
      ) NO PROPERTIES
      LABEL GUARANTEED_BY NO PROPERTIES,

    -- -------------------------------------------------------------------------
    -- Security Issuance & Inverse (issuedBy / isIssuerOf)
    -- -------------------------------------------------------------------------
    Shares AS ShareIssuedByCorporation
      KEY (ShareId, IssuerCorporationId)
      SOURCE KEY (ShareId) REFERENCES Shares (ShareId)
      DESTINATION KEY (IssuerCorporationId) REFERENCES Corporations (CorporationId)
      DEFAULT LABEL OPTIONS (
        description = "Connects an equity share to the issuing corporation.",
        synonyms = ["originates", "issues", "floats"]
      ) NO PROPERTIES
      LABEL ISSUED_BY NO PROPERTIES,

    Shares AS CorporationIsIssuerOfShare
      KEY (IssuerCorporationId, ShareId)
      SOURCE KEY (IssuerCorporationId) REFERENCES Corporations (CorporationId)
      DESTINATION KEY (ShareId) REFERENCES Shares (ShareId)
      DEFAULT LABEL OPTIONS (
        description = "Connects an issuing corporation to its circulating equity shares.",
        synonyms = ["emits", "issues", "distributes"]
      ) NO PROPERTIES
      LABEL IS_ISSUER_OF NO PROPERTIES,

    DebtInstruments AS DebtIssuedByCorporation
      KEY (DebtInstrumentId, IssuerCorporationId)
      SOURCE KEY (DebtInstrumentId) REFERENCES DebtInstruments (DebtInstrumentId)
      DESTINATION KEY (IssuerCorporationId) REFERENCES Corporations (CorporationId)
      DEFAULT LABEL OPTIONS (
        description = "Connects a debt instrument to the issuing corporation.",
        synonyms = ["issues", "offers", "underwrites"]
      ) NO PROPERTIES
      LABEL ISSUED_BY NO PROPERTIES,

    DebtInstruments AS DebtIssuedByPartnership
      KEY (DebtInstrumentId, IssuerPartnershipId)
      SOURCE KEY (DebtInstrumentId) REFERENCES DebtInstruments (DebtInstrumentId)
      DESTINATION KEY (IssuerPartnershipId) REFERENCES Partnerships (PartnershipId)
      DEFAULT LABEL OPTIONS (
        description = "Connects a debt instrument to the issuing partnership.",
        synonyms = ["issues", "offers", "underwrites"]
      ) NO PROPERTIES
      LABEL ISSUED_BY NO PROPERTIES,

    -- -------------------------------------------------------------------------
    -- Equity Ownership (ownedBy)
    -- -------------------------------------------------------------------------
    Shares AS ShareOwnedByCorporation
      KEY (ShareId, OwnerCorporationId)
      SOURCE KEY (ShareId) REFERENCES Shares (ShareId)
      DESTINATION KEY (OwnerCorporationId) REFERENCES Corporations (CorporationId)
      DEFAULT LABEL OPTIONS (
        description = "Identifies the corporate owner holding an equity share.",
        synonyms = ["owns", "holds", "possesses"]
      ) NO PROPERTIES
      LABEL OWNED_BY NO PROPERTIES,

    Shares AS ShareOwnedByPartnership
      KEY (ShareId, OwnerPartnershipId)
      SOURCE KEY (ShareId) REFERENCES Shares (ShareId)
      DESTINATION KEY (OwnerPartnershipId) REFERENCES Partnerships (PartnershipId)
      DEFAULT LABEL OPTIONS (
        description = "Identifies the partnership holding an equity share.",
        synonyms = ["owns", "holds", "possesses"]
      ) NO PROPERTIES
      LABEL OWNED_BY NO PROPERTIES,

    -- -------------------------------------------------------------------------
    -- Transitive Control Chains (controlledBy / controlsLegalEntity)
    -- -------------------------------------------------------------------------
    LegalEntityControlStructures AS CorporationControlsCorporation
      KEY (ParentEntityId, ChildEntityId)
      SOURCE KEY (ChildEntityId) REFERENCES Corporations (CorporationId)
      DESTINATION KEY (ParentEntityId) REFERENCES Corporations (CorporationId)
      DEFAULT LABEL OPTIONS (
        description = "Represents corporate parent-subsidiary governance and control chains.",
        synonyms = ["governs", "controls", "directs", "manages"]
      ) NO PROPERTIES
      LABEL CONTROLLED_BY PROPERTIES (OwnershipPercentage),

    LegalEntityControlStructures AS CorporationControlsCorporationInverse
      KEY (ParentEntityId, ChildEntityId)
      SOURCE KEY (ParentEntityId) REFERENCES Corporations (CorporationId)
      DESTINATION KEY (ChildEntityId) REFERENCES Corporations (CorporationId)
      DEFAULT LABEL OPTIONS (
        description = "Inverse corporate control mapping from parent entity to subsidiary.",
        synonyms = ["rules", "controls", "owns", "operates"]
      ) NO PROPERTIES
      LABEL CONTROLS_LEGAL_ENTITY PROPERTIES (OwnershipPercentage),

    -- -------------------------------------------------------------------------
    -- Symmetric Alliances (sharesGuarantorRiskWith)
    -- -------------------------------------------------------------------------
    CoGuarantorAlliances AS CorporateGuarantorAlliance
      KEY (EntityId1, EntityId2)
      SOURCE KEY (EntityId1) REFERENCES Corporations (CorporationId)
      DESTINATION KEY (EntityId2) REFERENCES Corporations (CorporationId)
      DEFAULT LABEL OPTIONS (
        description = "Symmetric risk sharing agreement between co-guarantor legal entities.",
        synonyms = ["partners", "allies", "shares", "collaborates"]
      ) NO PROPERTIES
      LABEL SHARES_GUARANTOR_RISK_WITH PROPERTIES (SharedRiskPercentage)
  );