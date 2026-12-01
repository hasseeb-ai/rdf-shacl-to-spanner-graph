-- ============================================================================
-- 1. PHYSICAL RELATIONAL SCHEMA (Table-Per-Concrete-Class)
-- ============================================================================

CREATE TABLE ContractualParties (
  ContractualPartyId STRING(36) NOT NULL
) PRIMARY KEY (ContractualPartyId);

CREATE TABLE Corporations (
  CorporationId STRING(36) NOT NULL,
  LeiCode STRING(MAX) NOT NULL,
  LegalName STRING(MAX),
  SharesGuarantorRiskWithId STRING(36),
  ControlledById STRING(36)
) PRIMARY KEY (CorporationId);

CREATE TABLE Partnerships (
  PartnershipId STRING(36) NOT NULL,
  LeiCode STRING(MAX) NOT NULL,
  LegalName STRING(MAX),
  SharesGuarantorRiskWithId STRING(36),
  ControlledById STRING(36)
) PRIMARY KEY (PartnershipId);

CREATE TABLE Shares (
  ShareId STRING(36) NOT NULL,
  IsinCode STRING(MAX),
  SharesOutstanding INT64,
  IssuedById STRING(36),
  OwnedById STRING(36)
) PRIMARY KEY (ShareId);

CREATE TABLE DebtInstruments (
  DebtInstrumentId STRING(36) NOT NULL,
  IsinCode STRING(MAX),
  IssuedById STRING(36)
) PRIMARY KEY (DebtInstrumentId);

CREATE TABLE Loans (
  LoanId STRING(36) NOT NULL,
  LoanAmount NUMERIC,
  InterestRate NUMERIC,
  IsSignificantCorporateLoan BOOL AS (LoanAmount > 10000000.00) STORED,
  LenderId STRING(36) NOT NULL,
  BorrowerId STRING(36),
  GuaranteedById STRING(36),
  CONSTRAINT FK_Loans_Lender FOREIGN KEY (LenderId) REFERENCES ContractualParties (ContractualPartyId),
  CONSTRAINT FK_Loans_Borrower FOREIGN KEY (BorrowerId) REFERENCES ContractualParties (ContractualPartyId)
) PRIMARY KEY (LoanId);

-- ============================================================================
-- 2. LOGICAL PROPERTY GRAPH SCHEMA (GoogleSQL / GQL)
-- ============================================================================

CREATE OR REPLACE PROPERTY GRAPH FiboFinancialGraph
  NODE TABLES (
    ContractualParties
      KEY (ContractualPartyId)
      DEFAULT LABEL OPTIONS (
        description = "An autonomous agent acting as a party to a financial contract.",
        synonyms = ["party", "counterparty", "signatory", "participant"]
      ) NO PROPERTIES
      LABEL ContractualParty PROPERTIES (ContractualPartyId)
      LABEL AutonomousAgent NO PROPERTIES,

    Corporations
      KEY (CorporationId)
      DEFAULT LABEL OPTIONS (
        description = "A legal entity incorporated as a corporate body.",
        synonyms = ["corporation", "company", "enterprise", "firm"]
      ) NO PROPERTIES
      LABEL Corporation PROPERTIES (CorporationId, LeiCode, LegalName)
      LABEL LegalEntity PROPERTIES (CorporationId AS EntityId, LeiCode, LegalName)
      LABEL AutonomousAgent NO PROPERTIES,

    Partnerships
      KEY (PartnershipId)
      DEFAULT LABEL OPTIONS (
        description = "A legal entity formed as a business partnership.",
        synonyms = ["partnership", "firm", "association", "venture"]
      ) NO PROPERTIES
      LABEL Partnership PROPERTIES (PartnershipId, LeiCode, LegalName)
      LABEL LegalEntity PROPERTIES (PartnershipId AS EntityId, LeiCode, LegalName)
      LABEL AutonomousAgent NO PROPERTIES,

    Shares
      KEY (ShareId)
      DEFAULT LABEL OPTIONS (
        description = "An equity security representing ownership in a legal entity.",
        synonyms = ["share", "stock", "equity", "holding"]
      ) NO PROPERTIES
      LABEL Share PROPERTIES (ShareId, IsinCode, SharesOutstanding)
      LABEL Security PROPERTIES (ShareId AS SecurityId, IsinCode)
      LABEL FinancialInstrument NO PROPERTIES,

    DebtInstruments
      KEY (DebtInstrumentId)
      DEFAULT LABEL OPTIONS (
        description = "A fixed-income security representing a debt obligation.",
        synonyms = ["bond", "note", "debenture", "debt"]
      ) NO PROPERTIES
      LABEL DebtInstrument PROPERTIES (DebtInstrumentId, IsinCode)
      LABEL Security PROPERTIES (DebtInstrumentId AS SecurityId, IsinCode)
      LABEL FinancialInstrument NO PROPERTIES,

    Loans
      KEY (LoanId)
      DEFAULT LABEL OPTIONS (
        description = "A financial instrument representing a lending agreement between parties.",
        synonyms = ["loan", "credit", "facility", "advance"]
      ) NO PROPERTIES
      LABEL Loan PROPERTIES (LoanId, LoanAmount, InterestRate, IsSignificantCorporateLoan)
      LABEL FinancialInstrument NO PROPERTIES
  )
  EDGE TABLES (
    -- Loan -> ContractualParty (hasLender)
    Loans AS LoanHasLenderEdge
      SOURCE KEY (LoanId) REFERENCES Loans (LoanId)
      DESTINATION KEY (LenderId) REFERENCES ContractualParties (ContractualPartyId)
      DEFAULT LABEL OPTIONS (
        description = "Links a loan to the contractual party acting as the lender.",
        synonyms = ["lender", "creditor", "financier", "funded"]
      ) NO PROPERTIES
      LABEL HAS_LENDER NO PROPERTIES,

    -- Loan -> ContractualParty (hasBorrower)
    Loans AS LoanHasBorrowerEdge
      SOURCE KEY (LoanId) REFERENCES Loans (LoanId)
      DESTINATION KEY (BorrowerId) REFERENCES ContractualParties (ContractualPartyId)
      DEFAULT LABEL OPTIONS (
        description = "Links a loan to the contractual party acting as the borrower.",
        synonyms = ["borrower", "debtor", "obligor", "recipient"]
      ) NO PROPERTIES
      LABEL HAS_BORROWER NO PROPERTIES,

    -- Loan -> LegalEntity (guaranteedBy)
    Loans AS LoanGuaranteedByCorporationEdge
      SOURCE KEY (LoanId) REFERENCES Loans (LoanId)
      DESTINATION KEY (GuaranteedById) REFERENCES Corporations (CorporationId)
      DEFAULT LABEL OPTIONS (
        description = "Links a loan to a corporate guarantor.",
        synonyms = ["guaranteed", "backed", "secured", "underwritten"]
      ) NO PROPERTIES
      LABEL GUARANTEED_BY NO PROPERTIES,

    Loans AS LoanGuaranteedByPartnershipEdge
      SOURCE KEY (LoanId) REFERENCES Loans (LoanId)
      DESTINATION KEY (GuaranteedById) REFERENCES Partnerships (PartnershipId)
      DEFAULT LABEL OPTIONS (
        description = "Links a loan to a partnership guarantor.",
        synonyms = ["guaranteed", "backed", "secured", "underwritten"]
      ) NO PROPERTIES
      LABEL GUARANTEED_BY NO PROPERTIES,

    -- Security -> LegalEntity (issuedBy) & Inverse (isIssuerOf)
    Shares AS ShareIssuedByCorporationEdge
      SOURCE KEY (ShareId) REFERENCES Shares (ShareId)
      DESTINATION KEY (IssuedById) REFERENCES Corporations (CorporationId)
      DEFAULT LABEL OPTIONS (
        description = "Links a share to the issuing corporation.",
        synonyms = ["issued", "originated", "created", "floated"]
      ) NO PROPERTIES
      LABEL ISSUED_BY NO PROPERTIES,

    Shares AS CorporationIsIssuerOfShareEdge
      SOURCE KEY (IssuedById) REFERENCES Corporations (CorporationId)
      DESTINATION KEY (ShareId) REFERENCES Shares (ShareId)
      DEFAULT LABEL OPTIONS (
        description = "Links a corporation to the shares it has issued.",
        synonyms = ["issues", "originates", "floats", "offers"]
      ) NO PROPERTIES
      LABEL IS_ISSUER_OF NO PROPERTIES,

    Shares AS ShareIssuedByPartnershipEdge
      SOURCE KEY (ShareId) REFERENCES Shares (ShareId)
      DESTINATION KEY (IssuedById) REFERENCES Partnerships (PartnershipId)
      DEFAULT LABEL OPTIONS (
        description = "Links a share to the issuing partnership.",
        synonyms = ["issued", "originated", "created", "floated"]
      ) NO PROPERTIES
      LABEL ISSUED_BY NO PROPERTIES,

    Shares AS PartnershipIsIssuerOfShareEdge
      SOURCE KEY (IssuedById) REFERENCES Partnerships (PartnershipId)
      DESTINATION KEY (ShareId) REFERENCES Shares (ShareId)
      DEFAULT LABEL OPTIONS (
        description = "Links a partnership to the shares it has issued.",
        synonyms = ["issues", "originates", "floats", "offers"]
      ) NO PROPERTIES
      LABEL IS_ISSUER_OF NO PROPERTIES,

    DebtInstruments AS DebtIssuedByCorporationEdge
      SOURCE KEY (DebtInstrumentId) REFERENCES DebtInstruments (DebtInstrumentId)
      DESTINATION KEY (IssuedById) REFERENCES Corporations (CorporationId)
      DEFAULT LABEL OPTIONS (
        description = "Links a debt instrument to the issuing corporation.",
        synonyms = ["issued", "originated", "created", "floated"]
      ) NO PROPERTIES
      LABEL ISSUED_BY NO PROPERTIES,

    DebtInstruments AS CorporationIsIssuerOfDebtEdge
      SOURCE KEY (IssuedById) REFERENCES Corporations (CorporationId)
      DESTINATION KEY (DebtInstrumentId) REFERENCES DebtInstruments (DebtInstrumentId)
      DEFAULT LABEL OPTIONS (
        description = "Links a corporation to the debt instruments it has issued.",
        synonyms = ["issues", "originates", "floats", "offers"]
      ) NO PROPERTIES
      LABEL IS_ISSUER_OF NO PROPERTIES,

    DebtInstruments AS DebtIssuedByPartnershipEdge
      SOURCE KEY (DebtInstrumentId) REFERENCES DebtInstruments (DebtInstrumentId)
      DESTINATION KEY (IssuedById) REFERENCES Partnerships (PartnershipId)
      DEFAULT LABEL OPTIONS (
        description = "Links a debt instrument to the issuing partnership.",
        synonyms = ["issued", "originated", "created", "floated"]
      ) NO PROPERTIES
      LABEL ISSUED_BY NO PROPERTIES,

    DebtInstruments AS PartnershipIsIssuerOfDebtEdge
      SOURCE KEY (IssuedById) REFERENCES Partnerships (PartnershipId)
      DESTINATION KEY (DebtInstrumentId) REFERENCES DebtInstruments (DebtInstrumentId)
      DEFAULT LABEL OPTIONS (
        description = "Links a partnership to the debt instruments it has issued.",
        synonyms = ["issues", "originates", "floats", "offers"]
      ) NO PROPERTIES
      LABEL IS_ISSUER_OF NO PROPERTIES,

    -- Share -> LegalEntity (ownedBy)
    Shares AS ShareOwnedByCorporationEdge
      SOURCE KEY (ShareId) REFERENCES Shares (ShareId)
      DESTINATION KEY (OwnedById) REFERENCES Corporations (CorporationId)
      DEFAULT LABEL OPTIONS (
        description = "Links a share to the corporation that owns it.",
        synonyms = ["owned", "held", "possessed", "retained"]
      ) NO PROPERTIES
      LABEL OWNED_BY NO PROPERTIES,

    Shares AS ShareOwnedByPartnershipEdge
      SOURCE KEY (ShareId) REFERENCES Shares (ShareId)
      DESTINATION KEY (OwnedById) REFERENCES Partnerships (PartnershipId)
      DEFAULT LABEL OPTIONS (
        description = "Links a share to the partnership that owns it.",
        synonyms = ["owned", "held", "possessed", "retained"]
      ) NO PROPERTIES
      LABEL OWNED_BY NO PROPERTIES,

    -- LegalEntity -> LegalEntity (sharesGuarantorRiskWith - Symmetric)
    Corporations AS CorpSharesRiskWithCorpEdge
      SOURCE KEY (CorporationId) REFERENCES Corporations (CorporationId)
      DESTINATION KEY (SharesGuarantorRiskWithId) REFERENCES Corporations (CorporationId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a co-guarantor risk-sharing relationship between corporations.",
        synonyms = ["coguarantor", "alliance", "partner", "shares"]
      ) NO PROPERTIES
      LABEL SHARES_GUARANTOR_RISK_WITH NO PROPERTIES,

    Corporations AS CorpSharesRiskWithPartnershipEdge
      SOURCE KEY (CorporationId) REFERENCES Corporations (CorporationId)
      DESTINATION KEY (SharesGuarantorRiskWithId) REFERENCES Partnerships (PartnershipId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a co-guarantor risk-sharing relationship between a corporation and a partnership.",
        synonyms = ["coguarantor", "alliance", "partner", "shares"]
      ) NO PROPERTIES
      LABEL SHARES_GUARANTOR_RISK_WITH NO PROPERTIES,

    Partnerships AS PartnershipSharesRiskWithCorpEdge
      SOURCE KEY (PartnershipId) REFERENCES Partnerships (PartnershipId)
      DESTINATION KEY (SharesGuarantorRiskWithId) REFERENCES Corporations (CorporationId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a co-guarantor risk-sharing relationship between a partnership and a corporation.",
        synonyms = ["coguarantor", "alliance", "partner", "shares"]
      ) NO PROPERTIES
      LABEL SHARES_GUARANTOR_RISK_WITH NO PROPERTIES,

    Partnerships AS PartnershipSharesRiskWithPartnershipEdge
      SOURCE KEY (PartnershipId) REFERENCES Partnerships (PartnershipId)
      DESTINATION KEY (SharesGuarantorRiskWithId) REFERENCES Partnerships (PartnershipId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a co-guarantor risk-sharing relationship between partnerships.",
        synonyms = ["coguarantor", "alliance", "partner", "shares"]
      ) NO PROPERTIES
      LABEL SHARES_GUARANTOR_RISK_WITH NO PROPERTIES,

    -- LegalEntity -> LegalEntity (controlledBy - Transitive) & Inverse (controlsLegalEntity)
    Corporations AS CorpControlledByCorpEdge
      SOURCE KEY (CorporationId) REFERENCES Corporations (CorporationId)
      DESTINATION KEY (ControlledById) REFERENCES Corporations (CorporationId)
      DEFAULT LABEL OPTIONS (
        description = "Links a subsidiary corporation to its controlling parent corporation.",
        synonyms = ["subsidiary", "controlled", "owned", "governed"]
      ) NO PROPERTIES
      LABEL CONTROLLED_BY NO PROPERTIES,

    Corporations AS CorpControlsCorpEdge
      SOURCE KEY (ControlledById) REFERENCES Corporations (CorporationId)
      DESTINATION KEY (CorporationId) REFERENCES Corporations (CorporationId)
      DEFAULT LABEL OPTIONS (
        description = "Links a parent corporation to a subsidiary corporation it controls.",
        synonyms = ["controls", "governs", "parent", "directs"]
      ) NO PROPERTIES
      LABEL CONTROLS_LEGAL_ENTITY NO PROPERTIES,

    Corporations AS CorpControlledByPartnershipEdge
      SOURCE KEY (CorporationId) REFERENCES Corporations (CorporationId)
      DESTINATION KEY (ControlledById) REFERENCES Partnerships (PartnershipId)
      DEFAULT LABEL OPTIONS (
        description = "Links a subsidiary corporation to its controlling parent partnership.",
        synonyms = ["subsidiary", "controlled", "owned", "governed"]
      ) NO PROPERTIES
      LABEL CONTROLLED_BY NO PROPERTIES,

    Corporations AS PartnershipControlsCorpEdge
      SOURCE KEY (ControlledById) REFERENCES Partnerships (PartnershipId)
      DESTINATION KEY (CorporationId) REFERENCES Corporations (CorporationId)
      DEFAULT LABEL OPTIONS (
        description = "Links a parent partnership to a subsidiary corporation it controls.",
        synonyms = ["controls", "governs", "parent", "directs"]
      ) NO PROPERTIES
      LABEL CONTROLS_LEGAL_ENTITY NO PROPERTIES,

    Partnerships AS PartnershipControlledByCorpEdge
      SOURCE KEY (PartnershipId) REFERENCES Partnerships (PartnershipId)
      DESTINATION KEY (ControlledById) REFERENCES Corporations (CorporationId)
      DEFAULT LABEL OPTIONS (
        description = "Links a subsidiary partnership to its controlling parent corporation.",
        synonyms = ["subsidiary", "controlled", "owned", "governed"]
      ) NO PROPERTIES
      LABEL CONTROLLED_BY NO PROPERTIES,

    Partnerships AS CorpControlsPartnershipEdge
      SOURCE KEY (ControlledById) REFERENCES Corporations (CorporationId)
      DESTINATION KEY (PartnershipId) REFERENCES Partnerships (PartnershipId)
      DEFAULT LABEL OPTIONS (
        description = "Links a parent corporation to a subsidiary partnership it controls.",
        synonyms = ["controls", "governs", "parent", "directs"]
      ) NO PROPERTIES
      LABEL CONTROLS_LEGAL_ENTITY NO PROPERTIES,

    Partnerships AS PartnershipControlledByPartnershipEdge
      SOURCE KEY (PartnershipId) REFERENCES Partnerships (PartnershipId)
      DESTINATION KEY (ControlledById) REFERENCES Partnerships (PartnershipId)
      DEFAULT LABEL OPTIONS (
        description = "Links a subsidiary partnership to its controlling parent partnership.",
        synonyms = ["subsidiary", "controlled", "owned", "governed"]
      ) NO PROPERTIES
      LABEL CONTROLLED_BY NO PROPERTIES,

    Partnerships AS PartnershipControlsPartnershipEdge
      SOURCE KEY (ControlledById) REFERENCES Partnerships (PartnershipId)
      DESTINATION KEY (PartnershipId) REFERENCES Partnerships (PartnershipId)
      DEFAULT LABEL OPTIONS (
        description = "Links a parent partnership to a subsidiary partnership it controls.",
        synonyms = ["controls", "governs", "parent", "directs"]
      ) NO PROPERTIES
      LABEL CONTROLS_LEGAL_ENTITY NO PROPERTIES
  );