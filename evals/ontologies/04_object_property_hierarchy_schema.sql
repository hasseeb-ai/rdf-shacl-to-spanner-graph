-- =============================================================================
-- 1. Physical Relational Schema (Table-Per-Concrete-Class)
-- =============================================================================

CREATE TABLE Suppliers (
  SupplierId STRING(36) NOT NULL,
  OrgName STRING(MAX)
) PRIMARY KEY (SupplierId);

CREATE TABLE Distributors (
  DistributorId STRING(36) NOT NULL,
  OrgName STRING(MAX)
) PRIMARY KEY (DistributorId);

CREATE TABLE Warehouses (
  WarehouseId STRING(36) NOT NULL,
  FacilityCode STRING(MAX)
) PRIMARY KEY (WarehouseId);

CREATE TABLE RetailHubs (
  RetailHubId STRING(36) NOT NULL,
  FacilityCode STRING(MAX)
) PRIMARY KEY (RetailHubId);

CREATE TABLE PerishableCargos (
  PerishableCargoId STRING(36) NOT NULL,
  CargoDescription STRING(MAX)
) PRIMARY KEY (PerishableCargoId);

CREATE TABLE DryCargos (
  DryCargoId STRING(36) NOT NULL,
  CargoDescription STRING(MAX)
) PRIMARY KEY (DryCargoId);

-- =============================================================================
-- 2. Relationship / Edge Tables
-- =============================================================================

-- Localized Range Restriction: Supplier operatesAt Warehouse
CREATE TABLE SupplierOperatesAtWarehouses (
  SupplierId STRING(36) NOT NULL,
  WarehouseId STRING(36) NOT NULL,
  CONSTRAINT FK_SupplierOperatesAt_Supplier FOREIGN KEY (SupplierId) REFERENCES Suppliers (SupplierId),
  CONSTRAINT FK_SupplierOperatesAt_Warehouse FOREIGN KEY (WarehouseId) REFERENCES Warehouses (WarehouseId)
) PRIMARY KEY (SupplierId, WarehouseId);

-- Localized Range Restriction: Distributor operatesAt RetailHub
CREATE TABLE DistributorOperatesAtRetailHubs (
  DistributorId STRING(36) NOT NULL,
  RetailHubId STRING(36) NOT NULL,
  CONSTRAINT FK_DistributorOperatesAt_Distributor FOREIGN KEY (DistributorId) REFERENCES Distributors (DistributorId),
  CONSTRAINT FK_DistributorOperatesAt_RetailHub FOREIGN KEY (RetailHubId) REFERENCES RetailHubs (RetailHubId)
) PRIMARY KEY (DistributorId, RetailHubId);

-- Bottom-Up Domain & Range: Supplier suppliesTo Distributor
CREATE TABLE SupplierSuppliesToDistributors (
  SupplierId STRING(36) NOT NULL,
  DistributorId STRING(36) NOT NULL,
  CONSTRAINT FK_SupplierSuppliesTo_Supplier FOREIGN KEY (SupplierId) REFERENCES Suppliers (SupplierId),
  CONSTRAINT FK_SupplierSuppliesTo_Distributor FOREIGN KEY (DistributorId) REFERENCES Distributors (DistributorId)
) PRIMARY KEY (SupplierId, DistributorId);

-- Top-Down Domain & Range: Facility storesCargo Cargo
CREATE TABLE WarehouseStoresPerishableCargos (
  WarehouseId STRING(36) NOT NULL,
  PerishableCargoId STRING(36) NOT NULL,
  CONSTRAINT FK_WarehouseStoresPerishable_Warehouse FOREIGN KEY (WarehouseId) REFERENCES Warehouses (WarehouseId),
  CONSTRAINT FK_WarehouseStoresPerishable_Cargo FOREIGN KEY (PerishableCargoId) REFERENCES PerishableCargos (PerishableCargoId)
) PRIMARY KEY (WarehouseId, PerishableCargoId);

CREATE TABLE WarehouseStoresDryCargos (
  WarehouseId STRING(36) NOT NULL,
  DryCargoId STRING(36) NOT NULL,
  CONSTRAINT FK_WarehouseStoresDry_Warehouse FOREIGN KEY (WarehouseId) REFERENCES Warehouses (WarehouseId),
  CONSTRAINT FK_WarehouseStoresDry_Cargo FOREIGN KEY (DryCargoId) REFERENCES DryCargos (DryCargoId)
) PRIMARY KEY (WarehouseId, DryCargoId);

CREATE TABLE RetailHubStoresPerishableCargos (
  RetailHubId STRING(36) NOT NULL,
  PerishableCargoId STRING(36) NOT NULL,
  CONSTRAINT FK_RetailHubStoresPerishable_RetailHub FOREIGN KEY (RetailHubId) REFERENCES RetailHubs (RetailHubId),
  CONSTRAINT FK_RetailHubStoresPerishable_Cargo FOREIGN KEY (PerishableCargoId) REFERENCES PerishableCargos (PerishableCargoId)
) PRIMARY KEY (RetailHubId, PerishableCargoId);

CREATE TABLE RetailHubStoresDryCargos (
  RetailHubId STRING(36) NOT NULL,
  DryCargoId STRING(36) NOT NULL,
  CONSTRAINT FK_RetailHubStoresDry_RetailHub FOREIGN KEY (RetailHubId) REFERENCES RetailHubs (RetailHubId),
  CONSTRAINT FK_RetailHubStoresDry_Cargo FOREIGN KEY (DryCargoId) REFERENCES DryCargos (DryCargoId)
) PRIMARY KEY (RetailHubId, DryCargoId);

-- =============================================================================
-- 3. Logical Property Graph Schema
-- =============================================================================

CREATE OR REPLACE PROPERTY GRAPH SupplyChainGraph
  NODE TABLES (
    Suppliers
      DEFAULT LABEL OPTIONS (
        description = "A supplier organization that provides goods and operates at warehouses.",
        synonyms = ["vendor", "provider", "manufacturer", "producer"]
      ) NO PROPERTIES
      LABEL Supplier PROPERTIES (SupplierId, OrgName)
      LABEL Organization PROPERTIES (SupplierId AS OrganizationId, OrgName),
    Distributors
      DEFAULT LABEL OPTIONS (
        description = "A distributor organization that receives supplies and operates at retail hubs.",
        synonyms = ["wholesaler", "reseller", "dealer", "shipper"]
      ) NO PROPERTIES
      LABEL Distributor PROPERTIES (DistributorId, OrgName)
      LABEL Organization PROPERTIES (DistributorId AS OrganizationId, OrgName),
    Warehouses
      DEFAULT LABEL OPTIONS (
        description = "A warehouse facility used for storing cargo and supporting supplier operations.",
        synonyms = ["depot", "storehouse", "storage", "repository"]
      ) NO PROPERTIES
      LABEL Warehouse PROPERTIES (WarehouseId, FacilityCode)
      LABEL Facility PROPERTIES (WarehouseId AS FacilityId, FacilityCode),
    RetailHubs
      DEFAULT LABEL OPTIONS (
        description = "A retail hub facility where distributors operate and store cargo.",
        synonyms = ["hub", "outlet", "center", "store"]
      ) NO PROPERTIES
      LABEL RetailHub PROPERTIES (RetailHubId, FacilityCode)
      LABEL Facility PROPERTIES (RetailHubId AS FacilityId, FacilityCode),
    PerishableCargos
      DEFAULT LABEL OPTIONS (
        description = "Cargo consisting of perishable goods requiring controlled storage.",
        synonyms = ["perishables", "produce", "fresh", "freight"]
      ) NO PROPERTIES
      LABEL PerishableCargo PROPERTIES (PerishableCargoId, CargoDescription)
      LABEL Cargo PROPERTIES (PerishableCargoId AS CargoId, CargoDescription),
    DryCargos
      DEFAULT LABEL OPTIONS (
        description = "Cargo consisting of non-perishable dry goods.",
        synonyms = ["drygoods", "bulk", "merchandise", "freight"]
      ) NO PROPERTIES
      LABEL DryCargo PROPERTIES (DryCargoId, CargoDescription)
      LABEL Cargo PROPERTIES (DryCargoId AS CargoId, CargoDescription)
  )
  EDGE TABLES (
    SupplierOperatesAtWarehouses
      SOURCE KEY (SupplierId) REFERENCES Suppliers (SupplierId)
      DESTINATION KEY (WarehouseId) REFERENCES Warehouses (WarehouseId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates that a supplier operates at a specific warehouse.",
        synonyms = ["operates", "uses", "occupies", "ships"]
      ) NO PROPERTIES
      LABEL OPERATES_AT NO PROPERTIES,
    DistributorOperatesAtRetailHubs
      SOURCE KEY (DistributorId) REFERENCES Distributors (DistributorId)
      DESTINATION KEY (RetailHubId) REFERENCES RetailHubs (RetailHubId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates that a distributor operates at a specific retail hub.",
        synonyms = ["operates", "uses", "occupies", "ships"]
      ) NO PROPERTIES
      LABEL OPERATES_AT NO PROPERTIES,
    SupplierSuppliesToDistributors
      SOURCE KEY (SupplierId) REFERENCES Suppliers (SupplierId)
      DESTINATION KEY (DistributorId) REFERENCES Distributors (DistributorId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates that a supplier provides goods to a distributor.",
        synonyms = ["supplies", "delivers", "sells", "provides"]
      ) NO PROPERTIES
      LABEL SUPPLIES_TO NO PROPERTIES,
    WarehouseStoresPerishableCargos
      SOURCE KEY (WarehouseId) REFERENCES Warehouses (WarehouseId)
      DESTINATION KEY (PerishableCargoId) REFERENCES PerishableCargos (PerishableCargoId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates that a warehouse stores perishable cargo.",
        synonyms = ["stores", "holds", "houses", "keeps"]
      ) NO PROPERTIES
      LABEL STORES_CARGO NO PROPERTIES,
    WarehouseStoresDryCargos
      SOURCE KEY (WarehouseId) REFERENCES Warehouses (WarehouseId)
      DESTINATION KEY (DryCargoId) REFERENCES DryCargos (DryCargoId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates that a warehouse stores dry cargo.",
        synonyms = ["stores", "holds", "houses", "keeps"]
      ) NO PROPERTIES
      LABEL STORES_CARGO NO PROPERTIES,
    RetailHubStoresPerishableCargos
      SOURCE KEY (RetailHubId) REFERENCES RetailHubs (RetailHubId)
      DESTINATION KEY (PerishableCargoId) REFERENCES PerishableCargos (PerishableCargoId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates that a retail hub stores perishable cargo.",
        synonyms = ["stores", "holds", "houses", "keeps"]
      ) NO PROPERTIES
      LABEL STORES_CARGO NO PROPERTIES,
    RetailHubStoresDryCargos
      SOURCE KEY (RetailHubId) REFERENCES RetailHubs (RetailHubId)
      DESTINATION KEY (DryCargoId) REFERENCES DryCargos (DryCargoId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates that a retail hub stores dry cargo.",
        synonyms = ["stores", "holds", "houses", "keeps"]
      ) NO PROPERTIES
      LABEL STORES_CARGO NO PROPERTIES
  );