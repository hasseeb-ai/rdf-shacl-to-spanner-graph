-- =============================================================================
-- 1. PHYSICAL RELATIONAL SCHEMA (Table-Per-Concrete-Class)
-- =============================================================================

CREATE TABLE IndividualParties (
  PartyId STRING(MAX) NOT NULL,
  PartyName STRING(MAX) NOT NULL,
  NationalId STRING(MAX)
) PRIMARY KEY (PartyId);

CREATE TABLE OrganizationParties (
  PartyId STRING(MAX) NOT NULL,
  PartyName STRING(MAX) NOT NULL,
  TaxRegistrationNumber STRING(MAX)
) PRIMARY KEY (PartyId);

CREATE TABLE CustomerAccounts (
  AccountId STRING(MAX) NOT NULL,
  AccountStatus STRING(MAX) NOT NULL,
  CreditLimit NUMERIC NOT NULL,
  CONSTRAINT CK_CustomerAccounts_AccountStatus CHECK (AccountStatus IN ('ACTIVE', 'SUSPENDED', 'CLOSED', 'PENDING'))
) PRIMARY KEY (AccountId);

CREATE TABLE ProductOfferings (
  OfferingId STRING(MAX) NOT NULL,
  OfferingName STRING(MAX) NOT NULL,
  MonthlyPrice NUMERIC NOT NULL,
  IsBundle BOOL NOT NULL
) PRIMARY KEY (OfferingId);

CREATE TABLE ProductSpecifications (
  ProductSpecId STRING(MAX) NOT NULL
) PRIMARY KEY (ProductSpecId);

CREATE TABLE ServiceSpecifications (
  ServiceSpecId STRING(MAX) NOT NULL,
  TargetSlaAvailability FLOAT64 NOT NULL
) PRIMARY KEY (ServiceSpecId);

CREATE TABLE ResourceSpecifications (
  ResourceSpecId STRING(MAX) NOT NULL,
  ResourceType STRING(MAX)
) PRIMARY KEY (ResourceSpecId);

CREATE TABLE ProductOrders (
  OrderId STRING(MAX) NOT NULL,
  OrderDate TIMESTAMP NOT NULL
) PRIMARY KEY (OrderId);

-- =============================================================================
-- 2. RELATIONSHIP & HIERARCHY EDGE TABLES
-- =============================================================================

CREATE TABLE IndividualPartyAccounts (
  PartyId STRING(MAX) NOT NULL,
  AccountId STRING(MAX) NOT NULL,
  CONSTRAINT FK_IndividualPartyAccounts_Party FOREIGN KEY (PartyId) REFERENCES IndividualParties (PartyId),
  CONSTRAINT FK_IndividualPartyAccounts_Account FOREIGN KEY (AccountId) REFERENCES CustomerAccounts (AccountId)
) PRIMARY KEY (PartyId, AccountId);

CREATE TABLE OrganizationPartyAccounts (
  PartyId STRING(MAX) NOT NULL,
  AccountId STRING(MAX) NOT NULL,
  CONSTRAINT FK_OrganizationPartyAccounts_Party FOREIGN KEY (PartyId) REFERENCES OrganizationParties (PartyId),
  CONSTRAINT FK_OrganizationPartyAccounts_Account FOREIGN KEY (AccountId) REFERENCES CustomerAccounts (AccountId)
) PRIMARY KEY (PartyId, AccountId);

CREATE TABLE ProductSpecOfferings (
  ProductSpecId STRING(MAX) NOT NULL,
  OfferingId STRING(MAX) NOT NULL,
  CONSTRAINT FK_ProductSpecOfferings_Spec FOREIGN KEY (ProductSpecId) REFERENCES ProductSpecifications (ProductSpecId),
  CONSTRAINT FK_ProductSpecOfferings_Offering FOREIGN KEY (OfferingId) REFERENCES ProductOfferings (OfferingId)
) PRIMARY KEY (ProductSpecId, OfferingId);

CREATE TABLE ProductSpecServiceSpecs (
  ProductSpecId STRING(MAX) NOT NULL,
  ServiceSpecId STRING(MAX) NOT NULL,
  CONSTRAINT FK_ProductSpecServiceSpecs_ProductSpec FOREIGN KEY (ProductSpecId) REFERENCES ProductSpecifications (ProductSpecId),
  CONSTRAINT FK_ProductSpecServiceSpecs_ServiceSpec FOREIGN KEY (ServiceSpecId) REFERENCES ServiceSpecifications (ServiceSpecId)
) PRIMARY KEY (ProductSpecId, ServiceSpecId);

CREATE TABLE ServiceSpecResourceSpecs (
  ServiceSpecId STRING(MAX) NOT NULL,
  ResourceSpecId STRING(MAX) NOT NULL,
  CONSTRAINT FK_ServiceSpecResourceSpecs_ServiceSpec FOREIGN KEY (ServiceSpecId) REFERENCES ServiceSpecifications (ServiceSpecId),
  CONSTRAINT FK_ServiceSpecResourceSpecs_ResourceSpec FOREIGN KEY (ResourceSpecId) REFERENCES ResourceSpecifications (ResourceSpecId)
) PRIMARY KEY (ServiceSpecId, ResourceSpecId);

-- Transitive Product Offering Bundling Hierarchy (Interleaved)
CREATE TABLE ProductOfferingBundles (
  OfferingId STRING(MAX) NOT NULL,
  BundledOfferingId STRING(MAX) NOT NULL,
  CONSTRAINT FK_ProductOfferingBundles_Bundled FOREIGN KEY (BundledOfferingId) REFERENCES ProductOfferings (OfferingId)
) PRIMARY KEY (OfferingId, BundledOfferingId),
  INTERLEAVE IN PARENT ProductOfferings ON DELETE CASCADE;

-- Symmetric Inter-Carrier Roaming & Peering Partnership
CREATE TABLE OrganizationPeeringPartners (
  PartyId STRING(MAX) NOT NULL,
  PartnerPartyId STRING(MAX) NOT NULL,
  CONSTRAINT FK_OrganizationPeeringPartners_Party FOREIGN KEY (PartyId) REFERENCES OrganizationParties (PartyId),
  CONSTRAINT FK_OrganizationPeeringPartners_Partner FOREIGN KEY (PartnerPartyId) REFERENCES OrganizationParties (PartyId)
) PRIMARY KEY (PartyId, PartnerPartyId);

CREATE TABLE ProductOrderOfferings (
  OrderId STRING(MAX) NOT NULL,
  OfferingId STRING(MAX) NOT NULL,
  CONSTRAINT FK_ProductOrderOfferings_Order FOREIGN KEY (OrderId) REFERENCES ProductOrders (OrderId),
  CONSTRAINT FK_ProductOrderOfferings_Offering FOREIGN KEY (OfferingId) REFERENCES ProductOfferings (OfferingId)
) PRIMARY KEY (OrderId, OfferingId);

CREATE TABLE ProductOrderAccounts (
  OrderId STRING(MAX) NOT NULL,
  AccountId STRING(MAX) NOT NULL,
  CONSTRAINT FK_ProductOrderAccounts_Order FOREIGN KEY (OrderId) REFERENCES ProductOrders (OrderId),
  CONSTRAINT FK_ProductOrderAccounts_Account FOREIGN KEY (AccountId) REFERENCES CustomerAccounts (AccountId)
) PRIMARY KEY (OrderId, AccountId);

-- =============================================================================
-- 3. LOGICAL PROPERTY GRAPH SCHEMA
-- =============================================================================

CREATE OR REPLACE PROPERTY GRAPH TmForumOdaGraph
  NODE TABLES (
    IndividualParties
      DEFAULT LABEL OPTIONS (
        description = "Represents an individual person party in the TM Forum ODA model.",
        synonyms = ["person", "individual", "subscriber", "consumer"]
      ) NO PROPERTIES
      LABEL IndividualParty PROPERTIES (PartyId, PartyName, NationalId)
      LABEL Party PROPERTIES (PartyId, PartyName),

    OrganizationParties
      DEFAULT LABEL OPTIONS (
        description = "Represents an organization, enterprise, or carrier party in the TM Forum ODA model.",
        synonyms = ["organization", "company", "enterprise", "carrier"]
      ) NO PROPERTIES
      LABEL OrganizationParty PROPERTIES (PartyId, PartyName, TaxRegistrationNumber)
      LABEL Party PROPERTIES (PartyId, PartyName),

    CustomerAccounts
      DEFAULT LABEL OPTIONS (
        description = "Represents a customer billing account.",
        synonyms = ["account", "billing", "ledger", "profile"]
      ) NO PROPERTIES
      LABEL CustomerAccount PROPERTIES (AccountId, AccountStatus, CreditLimit),

    ProductOfferings
      DEFAULT LABEL OPTIONS (
        description = "Represents a commercial product offering such as a 5G Unlimited Mobile Plan.",
        synonyms = ["offering", "plan", "package", "product"]
      ) NO PROPERTIES
      LABEL ProductOffering PROPERTIES (OfferingId, OfferingName, MonthlyPrice, IsBundle),

    ProductSpecifications
      DEFAULT LABEL OPTIONS (
        description = "Represents a technical product specification.",
        synonyms = ["specification", "blueprint", "template", "definition"]
      ) NO PROPERTIES
      LABEL ProductSpecification PROPERTIES (ProductSpecId),

    ServiceSpecifications
      DEFAULT LABEL OPTIONS (
        description = "Represents a customer-facing or resource-facing service specification.",
        synonyms = ["service", "cfs", "rfs", "sla"]
      ) NO PROPERTIES
      LABEL ServiceSpecification PROPERTIES (ServiceSpecId, TargetSlaAvailability),

    ResourceSpecifications
      DEFAULT LABEL OPTIONS (
        description = "Represents a physical or logical network resource specification.",
        synonyms = ["resource", "infrastructure", "hardware", "network"]
      ) NO PROPERTIES
      LABEL ResourceSpecification PROPERTIES (ResourceSpecId, ResourceType),

    ProductOrders
      DEFAULT LABEL OPTIONS (
        description = "Represents a customer product order.",
        synonyms = ["order", "purchase", "request", "transaction"]
      ) NO PROPERTIES
      LABEL ProductOrder PROPERTIES (OrderId, OrderDate)
  )
  EDGE TABLES (
    IndividualPartyAccounts
      SOURCE KEY (PartyId) REFERENCES IndividualParties (PartyId)
      DESTINATION KEY (AccountId) REFERENCES CustomerAccounts (AccountId)
      DEFAULT LABEL OPTIONS (
        description = "Connects an individual party to a customer billing account they hold.",
        synonyms = ["holds", "owns", "manages"]
      ) NO PROPERTIES
      LABEL HOLDS_ACCOUNT NO PROPERTIES,

    OrganizationPartyAccounts
      SOURCE KEY (PartyId) REFERENCES OrganizationParties (PartyId)
      DESTINATION KEY (AccountId) REFERENCES CustomerAccounts (AccountId)
      DEFAULT LABEL OPTIONS (
        description = "Connects an organization party to a customer billing account it holds.",
        synonyms = ["holds", "owns", "manages"]
      ) NO PROPERTIES
      LABEL HOLDS_ACCOUNT NO PROPERTIES,

    ProductSpecOfferings
      SOURCE KEY (ProductSpecId) REFERENCES ProductSpecifications (ProductSpecId)
      DESTINATION KEY (OfferingId) REFERENCES ProductOfferings (OfferingId)
      DEFAULT LABEL OPTIONS (
        description = "Connects a technical product specification to the commercial product offering it specifies.",
        synonyms = ["specifies", "defines", "backs"]
      ) NO PROPERTIES
      LABEL SPECIFIES_OFFERING NO PROPERTIES,

    ProductSpecServiceSpecs
      SOURCE KEY (ProductSpecId) REFERENCES ProductSpecifications (ProductSpecId)
      DESTINATION KEY (ServiceSpecId) REFERENCES ServiceSpecifications (ServiceSpecId)
      DEFAULT LABEL OPTIONS (
        description = "Connects a product specification to the service specification that realizes it.",
        synonyms = ["realizes", "implements", "delivers"]
      ) NO PROPERTIES
      LABEL REALIZED_BY_SERVICE_SPEC NO PROPERTIES,

    ServiceSpecResourceSpecs
      SOURCE KEY (ServiceSpecId) REFERENCES ServiceSpecifications (ServiceSpecId)
      DESTINATION KEY (ResourceSpecId) REFERENCES ResourceSpecifications (ResourceSpecId)
      DEFAULT LABEL OPTIONS (
        description = "Connects a service specification to the physical or logical resource specification it requires.",
        synonyms = ["requires", "uses", "consumes"]
      ) NO PROPERTIES
      LABEL REQUIRES_RESOURCE_SPEC NO PROPERTIES,

    ProductOfferingBundles
      SOURCE KEY (OfferingId) REFERENCES ProductOfferings (OfferingId)
      DESTINATION KEY (BundledOfferingId) REFERENCES ProductOfferings (OfferingId)
      DEFAULT LABEL OPTIONS (
        description = "Connects a parent product offering to a bundled sub-offering in a transitive package composition.",
        synonyms = ["bundles", "includes", "packages"]
      ) NO PROPERTIES
      LABEL BUNDLES_OFFERING NO PROPERTIES,

    OrganizationPeeringPartners
      SOURCE KEY (PartyId) REFERENCES OrganizationParties (PartyId)
      DESTINATION KEY (PartnerPartyId) REFERENCES OrganizationParties (PartyId)
      DEFAULT LABEL OPTIONS (
        description = "Connects two organization parties in a symmetric inter-carrier roaming or peering partnership.",
        synonyms = ["peers", "roams", "partners"]
      ) NO PROPERTIES
      LABEL PEERING_PARTNER_OF NO PROPERTIES,

    ProductOrderOfferings
      SOURCE KEY (OrderId) REFERENCES ProductOrders (OrderId)
      DESTINATION KEY (OfferingId) REFERENCES ProductOfferings (OfferingId)
      DEFAULT LABEL OPTIONS (
        description = "Connects a product order to the commercial product offering being ordered.",
        synonyms = ["orders", "purchases", "requests"]
      ) NO PROPERTIES
      LABEL ORDERS_OFFERING NO PROPERTIES,

    ProductOrderAccounts
      SOURCE KEY (OrderId) REFERENCES ProductOrders (OrderId)
      DESTINATION KEY (AccountId) REFERENCES CustomerAccounts (AccountId)
      DEFAULT LABEL OPTIONS (
        description = "Connects a product order to the customer billing account it is placed for.",
        synonyms = ["bills", "targets", "charges"]
      ) NO PROPERTIES
      LABEL PLACED_FOR_ACCOUNT NO PROPERTIES
  );