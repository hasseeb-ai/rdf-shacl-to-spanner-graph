-- =============================================================================
-- Google Cloud Spanner Physical Relational Schema
-- TM Forum Open Digital Architecture (ODA) & SID Information Framework
-- Pattern: Table-Per-Concrete-Class with Flattened Superclass Properties
-- =============================================================================

-- 1. Individual Party Table (Concrete leaf class of tm:Party)
CREATE TABLE IndividualParties (
  PartyId STRING(36) NOT NULL,
  PartyName STRING(MAX) NOT NULL,
  NationalId STRING(MAX),
) PRIMARY KEY (PartyId);

-- 2. Organization Party Table (Concrete leaf class of tm:Party)
CREATE TABLE OrganizationParties (
  PartyId STRING(36) NOT NULL,
  PartyName STRING(MAX) NOT NULL,
  TaxRegistrationNumber STRING(MAX),
) PRIMARY KEY (PartyId);

-- 3. Customer Billing Account Table
CREATE TABLE CustomerAccounts (
  AccountId STRING(36) NOT NULL,
  AccountStatus STRING(50) NOT NULL,
  CreditLimit NUMERIC NOT NULL,
  CONSTRAINT CK_CustomerAccounts_AccountStatus CHECK (AccountStatus IN ('ACTIVE', 'SUSPENDED', 'CLOSED', 'PENDING')),
) PRIMARY KEY (AccountId);

-- 4. Commercial Product Offering Table
CREATE TABLE ProductOfferings (
  OfferingId STRING(36) NOT NULL,
  OfferingName STRING(MAX) NOT NULL,
  MonthlyPrice NUMERIC NOT NULL,
  IsBundle BOOL NOT NULL,
) PRIMARY KEY (OfferingId);

-- 5. Technical Product Specification Table
CREATE TABLE ProductSpecifications (
  ProductSpecId STRING(36) NOT NULL,
) PRIMARY KEY (ProductSpecId);

-- 6. Customer & Resource Facing Service Specification Table
CREATE TABLE ServiceSpecifications (
  ServiceSpecId STRING(36) NOT NULL,
  TargetSlaAvailability FLOAT64 NOT NULL,
) PRIMARY KEY (ServiceSpecId);

-- 7. Physical & Logical Network Resource Specification Table
CREATE TABLE ResourceSpecifications (
  ResourceSpecId STRING(36) NOT NULL,
  ResourceType STRING(50),
) PRIMARY KEY (ResourceSpecId);

-- 8. Customer Product Order Table
CREATE TABLE ProductOrders (
  OrderId STRING(36) NOT NULL,
  OrderDate TIMESTAMP NOT NULL,
  AccountId STRING(36) NOT NULL,
  CONSTRAINT FK_ProductOrders_CustomerAccount FOREIGN KEY (AccountId) REFERENCES CustomerAccounts (AccountId),
) PRIMARY KEY (OrderId);

-- =============================================================================
-- Relational Edge / Link Tables for Domain Relationships
-- =============================================================================

-- Relationship: IndividualParty -> holdsAccount -> CustomerAccount
CREATE TABLE IndividualPartyAccounts (
  PartyId STRING(36) NOT NULL,
  AccountId STRING(36) NOT NULL,
  CONSTRAINT FK_IndividualPartyAccounts_Party FOREIGN KEY (PartyId) REFERENCES IndividualParties (PartyId),
  CONSTRAINT FK_IndividualPartyAccounts_Account FOREIGN KEY (AccountId) REFERENCES CustomerAccounts (AccountId),
) PRIMARY KEY (PartyId, AccountId);

-- Relationship: OrganizationParty -> holdsAccount -> CustomerAccount
CREATE TABLE OrganizationPartyAccounts (
  PartyId STRING(36) NOT NULL,
  AccountId STRING(36) NOT NULL,
  CONSTRAINT FK_OrganizationPartyAccounts_Party FOREIGN KEY (PartyId) REFERENCES OrganizationParties (PartyId),
  CONSTRAINT FK_OrganizationPartyAccounts_Account FOREIGN KEY (AccountId) REFERENCES CustomerAccounts (AccountId),
) PRIMARY KEY (PartyId, AccountId);

-- Relationship: ProductSpecification -> specifiesOffering -> ProductOffering
CREATE TABLE ProductSpecOfferings (
  ProductSpecId STRING(36) NOT NULL,
  OfferingId STRING(36) NOT NULL,
  CONSTRAINT FK_ProductSpecOfferings_Spec FOREIGN KEY (ProductSpecId) REFERENCES ProductSpecifications (ProductSpecId),
  CONSTRAINT FK_ProductSpecOfferings_Offering FOREIGN KEY (OfferingId) REFERENCES ProductOfferings (OfferingId),
) PRIMARY KEY (ProductSpecId, OfferingId);

-- Relationship: ProductSpecification -> realizedByServiceSpec -> ServiceSpecification
CREATE TABLE ProductSpecServiceSpecs (
  ProductSpecId STRING(36) NOT NULL,
  ServiceSpecId STRING(36) NOT NULL,
  CONSTRAINT FK_ProductSpecServiceSpecs_ProductSpec FOREIGN KEY (ProductSpecId) REFERENCES ProductSpecifications (ProductSpecId),
  CONSTRAINT FK_ProductSpecServiceSpecs_ServiceSpec FOREIGN KEY (ServiceSpecId) REFERENCES ServiceSpecifications (ServiceSpecId),
) PRIMARY KEY (ProductSpecId, ServiceSpecId);

-- Relationship: ServiceSpecification -> requiresResourceSpec -> ResourceSpecification
CREATE TABLE ServiceSpecResourceSpecs (
  ServiceSpecId STRING(36) NOT NULL,
  ResourceSpecId STRING(36) NOT NULL,
  CONSTRAINT FK_ServiceSpecResourceSpecs_ServiceSpec FOREIGN KEY (ServiceSpecId) REFERENCES ServiceSpecifications (ServiceSpecId),
  CONSTRAINT FK_ServiceSpecResourceSpecs_ResourceSpec FOREIGN KEY (ResourceSpecId) REFERENCES ResourceSpecifications (ResourceSpecId),
) PRIMARY KEY (ServiceSpecId, ResourceSpecId);

-- Transitive Hierarchy: ProductOffering -> bundlesOffering -> ProductOffering
CREATE TABLE ProductOfferingBundles (
  ParentOfferingId STRING(36) NOT NULL,
  ChildOfferingId STRING(36) NOT NULL,
  CONSTRAINT FK_ProductOfferingBundles_Parent FOREIGN KEY (ParentOfferingId) REFERENCES ProductOfferings (OfferingId),
  CONSTRAINT FK_ProductOfferingBundles_Child FOREIGN KEY (ChildOfferingId) REFERENCES ProductOfferings (OfferingId),
) PRIMARY KEY (ParentOfferingId, ChildOfferingId);

-- Symmetric Relationship: OrganizationParty -> peeringPartnerOf -> OrganizationParty
CREATE TABLE OrganizationPeeringPartners (
  OrgPartyId STRING(36) NOT NULL,
  PartnerOrgPartyId STRING(36) NOT NULL,
  CONSTRAINT FK_OrgPeeringPartners_Org FOREIGN KEY (OrgPartyId) REFERENCES OrganizationParties (PartyId),
  CONSTRAINT FK_OrgPeeringPartners_Partner FOREIGN KEY (PartnerOrgPartyId) REFERENCES OrganizationParties (PartyId),
) PRIMARY KEY (OrgPartyId, PartnerOrgPartyId);

-- Relationship: ProductOrder -> ordersOffering -> ProductOffering
CREATE TABLE ProductOrderOfferings (
  OrderId STRING(36) NOT NULL,
  OfferingId STRING(36) NOT NULL,
  CONSTRAINT FK_ProductOrderOfferings_Order FOREIGN KEY (OrderId) REFERENCES ProductOrders (OrderId),
  CONSTRAINT FK_ProductOrderOfferings_Offering FOREIGN KEY (OfferingId) REFERENCES ProductOfferings (OfferingId),
) PRIMARY KEY (OrderId, OfferingId);

-- =============================================================================
-- Google Cloud Spanner Property Graph Schema
-- =============================================================================

CREATE OR REPLACE PROPERTY GRAPH ODAInformationGraph
  NODE TABLES (
    IndividualParties
      KEY (PartyId)
      DEFAULT LABEL OPTIONS (
        description = "Represents an individual customer, consumer, or contact person within the ODA framework.",
        synonyms = ["individual", "person", "subscriber", "customer"]
      ) NO PROPERTIES
      LABEL IndividualParty PROPERTIES (PartyId, PartyName, NationalId)
      LABEL Party PROPERTIES (PartyId, PartyName),

    OrganizationParties
      KEY (PartyId)
      DEFAULT LABEL OPTIONS (
        description = "Represents an enterprise, corporate entity, partner, or carrier organization.",
        synonyms = ["organization", "enterprise", "company", "carrier"]
      ) NO PROPERTIES
      LABEL OrganizationParty PROPERTIES (PartyId, PartyName, TaxRegistrationNumber)
      LABEL Party PROPERTIES (PartyId, PartyName),

    CustomerAccounts
      KEY (AccountId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a customer billing account tracking credit limits, financial interactions, and lifecycle status.",
        synonyms = ["account", "billing", "subscription", "profile"]
      ) NO PROPERTIES
      LABEL CustomerAccount PROPERTIES (AccountId, AccountStatus, CreditLimit),

    ProductOfferings
      KEY (OfferingId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a commercial product offering made available to market segments and customers.",
        synonyms = ["offering", "package", "plan", "product", "bundle"]
      ) NO PROPERTIES
      LABEL ProductOffering PROPERTIES (OfferingId, OfferingName, MonthlyPrice, IsBundle),

    ProductSpecifications
      KEY (ProductSpecId)
      DEFAULT LABEL OPTIONS (
        description = "Represents an invariant technical product specification detailing characteristics and catalog templates.",
        synonyms = ["specification", "catalog", "template", "blueprint"]
      ) NO PROPERTIES
      LABEL ProductSpecification PROPERTIES (ProductSpecId),

    ServiceSpecifications
      KEY (ServiceSpecId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a customer-facing or resource-facing service specification with target SLA parameters.",
        synonyms = ["service", "cfs", "rfs", "connectivity"]
      ) NO PROPERTIES
      LABEL ServiceSpecification PROPERTIES (ServiceSpecId, TargetSlaAvailability),

    ResourceSpecifications
      KEY (ResourceSpecId)
      DEFAULT LABEL OPTIONS (
        description = "Represents physical, logical, or cloud-native network resource specifications.",
        synonyms = ["resource", "hardware", "device", "infrastructure"]
      ) NO PROPERTIES
      LABEL ResourceSpecification PROPERTIES (ResourceSpecId, ResourceType),

    ProductOrders
      KEY (OrderId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a customer order requesting provisioning or change of product offerings.",
        synonyms = ["order", "purchase", "request", "transaction"]
      ) NO PROPERTIES
      LABEL ProductOrder PROPERTIES (OrderId, OrderDate)
  )
  EDGE TABLES (
    IndividualPartyAccounts
      KEY (PartyId, AccountId)
      SOURCE KEY (PartyId) REFERENCES IndividualParties (PartyId)
      DESTINATION KEY (AccountId) REFERENCES CustomerAccounts (AccountId)
      DEFAULT LABEL OPTIONS (
        description = "Associates an individual party with their held billing account.",
        synonyms = ["holds", "owns", "bills", "subscribes"]
      ) NO PROPERTIES
      LABEL HOLDS_ACCOUNT NO PROPERTIES,

    OrganizationPartyAccounts
      KEY (PartyId, AccountId)
      SOURCE KEY (PartyId) REFERENCES OrganizationParties (PartyId)
      DESTINATION KEY (AccountId) REFERENCES CustomerAccounts (AccountId)
      DEFAULT LABEL OPTIONS (
        description = "Associates an enterprise organization with its corporate billing account.",
        synonyms = ["holds", "owns", "bills", "contracts"]
      ) NO PROPERTIES
      LABEL HOLDS_ACCOUNT NO PROPERTIES,

    ProductSpecOfferings
      KEY (ProductSpecId, OfferingId)
      SOURCE KEY (ProductSpecId) REFERENCES ProductSpecifications (ProductSpecId)
      DESTINATION KEY (OfferingId) REFERENCES ProductOfferings (OfferingId)
      DEFAULT LABEL OPTIONS (
        description = "Maps a technical product specification to its commercial product offering.",
        synonyms = ["specifies", "defines", "configures", "describes"]
      ) NO PROPERTIES
      LABEL SPECIFIES_OFFERING NO PROPERTIES,

    ProductSpecServiceSpecs
      KEY (ProductSpecId, ServiceSpecId)
      SOURCE KEY (ProductSpecId) REFERENCES ProductSpecifications (ProductSpecId)
      DESTINATION KEY (ServiceSpecId) REFERENCES ServiceSpecifications (ServiceSpecId)
      DEFAULT LABEL OPTIONS (
        description = "Links a product specification to the realizing service specifications (CFS/RFS).",
        synonyms = ["realizes", "implements", "requires", "fulfills"]
      ) NO PROPERTIES
      LABEL REALIZED_BY_SERVICE_SPEC NO PROPERTIES,

    ServiceSpecResourceSpecs
      KEY (ServiceSpecId, ResourceSpecId)
      SOURCE KEY (ServiceSpecId) REFERENCES ServiceSpecifications (ServiceSpecId)
      DESTINATION KEY (ResourceSpecId) REFERENCES ResourceSpecifications (ResourceSpecId)
      DEFAULT LABEL OPTIONS (
        description = "Defines the physical or logical resource specifications required by a service specification.",
        synonyms = ["requires", "allocates", "provisions", "needs"]
      ) NO PROPERTIES
      LABEL REQUIRES_RESOURCE_SPEC NO PROPERTIES,

    ProductOfferingBundles
      KEY (ParentOfferingId, ChildOfferingId)
      SOURCE KEY (ParentOfferingId) REFERENCES ProductOfferings (OfferingId)
      DESTINATION KEY (ChildOfferingId) REFERENCES ProductOfferings (OfferingId)
      DEFAULT LABEL OPTIONS (
        description = "Represents hierarchical product bundling and package compositions.",
        synonyms = ["bundles", "contains", "composes", "includes"]
      ) NO PROPERTIES
      LABEL BUNDLES_OFFERING NO PROPERTIES,

    OrganizationPeeringPartners
      KEY (OrgPartyId, PartnerOrgPartyId)
      SOURCE KEY (OrgPartyId) REFERENCES OrganizationParties (PartyId)
      DESTINATION KEY (PartnerOrgPartyId) REFERENCES OrganizationParties (PartyId)
      DEFAULT LABEL OPTIONS (
        description = "Represents symmetric inter-carrier roaming and peering partnerships between organizations.",
        synonyms = ["peers", "roams", "partners", "interconnects"]
      ) NO PROPERTIES
      LABEL PEERING_PARTNER_OF NO PROPERTIES,

    ProductOrderOfferings
      KEY (OrderId, OfferingId)
      SOURCE KEY (OrderId) REFERENCES ProductOrders (OrderId)
      DESTINATION KEY (OfferingId) REFERENCES ProductOfferings (OfferingId)
      DEFAULT LABEL OPTIONS (
        description = "Identifies the commercial product offerings included within a product order.",
        synonyms = ["orders", "purchases", "includes", "selects"]
      ) NO PROPERTIES
      LABEL ORDERS_OFFERING NO PROPERTIES,

    ProductOrders AS OrderPlacedForAccount
      KEY (OrderId)
      SOURCE KEY (OrderId) REFERENCES ProductOrders (OrderId)
      DESTINATION KEY (AccountId) REFERENCES CustomerAccounts (AccountId)
      DEFAULT LABEL OPTIONS (
        description = "Links a product order to the customer account responsible for billing and settlement.",
        synonyms = ["placed", "associated", "billed", "targets"]
      ) NO PROPERTIES
      LABEL PLACED_FOR_ACCOUNT NO PROPERTIES
  );