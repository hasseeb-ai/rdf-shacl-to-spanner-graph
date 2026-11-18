-- =============================================================================
-- PHYSICAL RELATIONAL SCHEMA (Google Cloud Spanner SQL)
-- Pattern: Table-Per-Concrete-Class with Flattened Top-Down Superclass Properties
-- =============================================================================

-- Concrete Subclass: Supplier (Inherits from Organization)
CREATE TABLE Suppliers (
  SupplierId STRING(36) NOT NULL,
  OrgName STRING(MAX)
) PRIMARY KEY (SupplierId);

-- Concrete Subclass: Distributor (Inherits from Organization)
CREATE TABLE Distributors (
  DistributorId STRING(36) NOT NULL,
  OrgName STRING(MAX)
) PRIMARY KEY (DistributorId);

-- Concrete Subclass: Warehouse (Inherits from Facility)
CREATE TABLE Warehouses (
  WarehouseId STRING(36) NOT NULL,
  FacilityCode STRING(MAX)
) PRIMARY KEY (WarehouseId);

-- Concrete Subclass: RetailHub (Inherits from Facility)
CREATE TABLE RetailHubs (
  RetailHubId STRING(36) NOT NULL,
  FacilityCode STRING(MAX)
) PRIMARY KEY (RetailHubId);

-- Concrete Subclass: PerishableCargo (Inherits from Cargo)
CREATE TABLE PerishableCargos (
  PerishableCargoId STRING(36) NOT NULL,
  CargoDescription STRING(MAX)
) PRIMARY KEY (PerishableCargoId);

-- Concrete Subclass: DryCargo (Inherits from Cargo)
CREATE TABLE DryCargos (
  DryCargoId STRING(36) NOT NULL,
  CargoDescription STRING(MAX)
) PRIMARY KEY (DryCargoId);

-- =============================================================================
-- RELATIONSHIP & INTERSECTION TABLES
-- =============================================================================

-- Localized Range Restriction: Supplier operatesAt ONLY Warehouse (owl:allValuesFrom ex:Warehouse)
CREATE TABLE SupplierWarehouses (
  SupplierId STRING(36) NOT NULL,
  WarehouseId STRING(36) NOT NULL,
  CONSTRAINT FK_SupplierWarehouses_Supplier FOREIGN KEY (SupplierId) REFERENCES Suppliers (SupplierId),
  CONSTRAINT FK_SupplierWarehouses_Warehouse FOREIGN KEY (WarehouseId) REFERENCES Warehouses (WarehouseId)
) PRIMARY KEY (SupplierId, WarehouseId);

-- Localized Range Restriction: Distributor operatesAt ONLY RetailHub (owl:allValuesFrom ex:RetailHub)
CREATE TABLE DistributorRetailHubs (
  DistributorId STRING(36) NOT NULL,
  RetailHubId STRING(36) NOT NULL,
  CONSTRAINT FK_DistributorRetailHubs_Distributor FOREIGN KEY (DistributorId) REFERENCES Distributors (DistributorId),
  CONSTRAINT FK_DistributorRetailHubs_RetailHub FOREIGN KEY (RetailHubId) REFERENCES RetailHubs (RetailHubId)
) PRIMARY KEY (DistributorId, RetailHubId);

-- Bottom-Up Object Property: suppliesTo (Domain: Supplier, Range: Distributor)
CREATE TABLE SupplierDistributors (
  SupplierId STRING(36) NOT NULL,
  DistributorId STRING(36) NOT NULL,
  CONSTRAINT FK_SupplierDistributors_Supplier FOREIGN KEY (SupplierId) REFERENCES Suppliers (SupplierId),
  CONSTRAINT FK_SupplierDistributors_Distributor FOREIGN KEY (DistributorId) REFERENCES Distributors (DistributorId)
) PRIMARY KEY (SupplierId, DistributorId);

-- Object Property: storesCargo (Domain: Facility -> Warehouses, Range: Cargo -> PerishableCargo)
CREATE TABLE WarehousePerishableCargos (
  WarehouseId STRING(36) NOT NULL,
  CargoId STRING(36) NOT NULL,
  CONSTRAINT FK_WhPerishable_Warehouse FOREIGN KEY (WarehouseId) REFERENCES Warehouses (WarehouseId),
  CONSTRAINT FK_WhPerishable_Cargo FOREIGN KEY (CargoId) REFERENCES PerishableCargos (PerishableCargoId)
) PRIMARY KEY (WarehouseId, CargoId);

-- Object Property: storesCargo (Domain: Facility -> Warehouses, Range: Cargo -> DryCargo)
CREATE TABLE WarehouseDryCargos (
  WarehouseId STRING(36) NOT NULL,
  CargoId STRING(36) NOT NULL,
  CONSTRAINT FK_WhDry_Warehouse FOREIGN KEY (WarehouseId) REFERENCES Warehouses (WarehouseId),
  CONSTRAINT FK_WhDry_Cargo FOREIGN KEY (CargoId) REFERENCES DryCargos (DryCargoId)
) PRIMARY KEY (WarehouseId, CargoId);

-- Object Property: storesCargo (Domain: Facility -> RetailHubs, Range: Cargo -> PerishableCargo)
CREATE TABLE RetailHubPerishableCargos (
  RetailHubId STRING(36) NOT NULL,
  CargoId STRING(36) NOT NULL,
  CONSTRAINT FK_RhPerishable_RetailHub FOREIGN KEY (RetailHubId) REFERENCES RetailHubs (RetailHubId),
  CONSTRAINT FK_RhPerishable_Cargo FOREIGN KEY (CargoId) REFERENCES PerishableCargos (PerishableCargoId)
) PRIMARY KEY (RetailHubId, CargoId);

-- Object Property: storesCargo (Domain: Facility -> RetailHubs, Range: Cargo -> DryCargo)
CREATE TABLE RetailHubDryCargos (
  RetailHubId STRING(36) NOT NULL,
  CargoId STRING(36) NOT NULL,
  CONSTRAINT FK_RhDry_RetailHub FOREIGN KEY (RetailHubId) REFERENCES RetailHubs (RetailHubId),
  CONSTRAINT FK_RhDry_Cargo FOREIGN KEY (CargoId) REFERENCES DryCargos (DryCargoId)
) PRIMARY KEY (RetailHubId, CargoId);

-- =============================================================================
-- LOGICAL PROPERTY GRAPH SCHEMA
-- =============================================================================

CREATE OR REPLACE PROPERTY GRAPH SupplyChainGraph
  NODE TABLES (
    Suppliers
      KEY (SupplierId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a goods or materials supplier organization.",
        synonyms = ["supplier", "vendor", "provider"]
      ) NO PROPERTIES
      LABEL Supplier PROPERTIES (SupplierId, OrgName)
      LABEL Organization PROPERTIES (SupplierId AS OrgId, OrgName),

    Distributors
      KEY (DistributorId)
      DEFAULT LABEL OPTIONS (
        description = "Represents an intermediary distributor organization in the supply network.",
        synonyms = ["distributor", "wholesaler", "dealer"]
      ) NO PROPERTIES
      LABEL Distributor PROPERTIES (DistributorId, OrgName)
      LABEL Organization PROPERTIES (DistributorId AS OrgId, OrgName),

    Warehouses
      KEY (WarehouseId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a storage and logistics warehouse facility.",
        synonyms = ["warehouse", "depot", "storage"]
      ) NO PROPERTIES
      LABEL Warehouse PROPERTIES (WarehouseId, FacilityCode)
      LABEL Facility PROPERTIES (WarehouseId AS FacilityId, FacilityCode),

    RetailHubs
      KEY (RetailHubId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a retail fulfillment center or store facility.",
        synonyms = ["retailhub", "store", "outlet"]
      ) NO PROPERTIES
      LABEL RetailHub PROPERTIES (RetailHubId, FacilityCode)
      LABEL Facility PROPERTIES (RetailHubId AS FacilityId, FacilityCode),

    PerishableCargos
      KEY (PerishableCargoId)
      DEFAULT LABEL OPTIONS (
        description = "Represents time-sensitive and temperature-controlled freight items.",
        synonyms = ["perishable", "produce", "food"]
      ) NO PROPERTIES
      LABEL PerishableCargo PROPERTIES (PerishableCargoId, CargoDescription)
      LABEL Cargo PROPERTIES (PerishableCargoId AS CargoId, CargoDescription),

    DryCargos
      KEY (DryCargoId)
      DEFAULT LABEL OPTIONS (
        description = "Represents non-perishable freight and bulk dry goods.",
        synonyms = ["drycargo", "freight", "goods"]
      ) NO PROPERTIES
      LABEL DryCargo PROPERTIES (DryCargoId, CargoDescription)
      LABEL Cargo PROPERTIES (DryCargoId AS CargoId, CargoDescription)
  )
  EDGE TABLES (
    -- Supplier operatesAt Warehouse (owl:allValuesFrom restriction)
    SupplierWarehouses
      KEY (SupplierId, WarehouseId)
      SOURCE KEY (SupplierId) REFERENCES Suppliers (SupplierId)
      DESTINATION KEY (WarehouseId) REFERENCES Warehouses (WarehouseId)
      DEFAULT LABEL OPTIONS (
        description = "Links a supplier organization to the warehouse facility it operates at.",
        synonyms = ["operates", "manages", "serves"]
      ) NO PROPERTIES
      LABEL OPERATES_AT NO PROPERTIES,

    -- Distributor operatesAt RetailHub (owl:allValuesFrom restriction)
    DistributorRetailHubs
      KEY (DistributorId, RetailHubId)
      SOURCE KEY (DistributorId) REFERENCES Distributors (DistributorId)
      DESTINATION KEY (RetailHubId) REFERENCES RetailHubs (RetailHubId)
      DEFAULT LABEL OPTIONS (
        description = "Links a distributor organization to the retail hub facility it operates at.",
        synonyms = ["operates", "manages", "serves"]
      ) NO PROPERTIES
      LABEL OPERATES_AT NO PROPERTIES,

    -- Supplier suppliesTo Distributor (Bottom-up object property)
    SupplierDistributors
      KEY (SupplierId, DistributorId)
      SOURCE KEY (SupplierId) REFERENCES Suppliers (SupplierId)
      DESTINATION KEY (DistributorId) REFERENCES Distributors (DistributorId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates that a supplier delivers goods or products to a distributor.",
        synonyms = ["supplies", "delivers", "provisions"]
      ) NO PROPERTIES
      LABEL SUPPLIES_TO NO PROPERTIES,

    -- storesCargo edges across concrete Facility and Cargo subclasses
    WarehousePerishableCargos
      KEY (WarehouseId, CargoId)
      SOURCE KEY (WarehouseId) REFERENCES Warehouses (WarehouseId)
      DESTINATION KEY (CargoId) REFERENCES PerishableCargos (PerishableCargoId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates perishable cargo held in warehouse inventory.",
        synonyms = ["stores", "holds", "stocks"]
      ) NO PROPERTIES
      LABEL STORES_CARGO NO PROPERTIES,

    WarehouseDryCargos
      KEY (WarehouseId, CargoId)
      SOURCE KEY (WarehouseId) REFERENCES Warehouses (WarehouseId)
      DESTINATION KEY (CargoId) REFERENCES DryCargos (DryCargoId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates dry cargo held in warehouse inventory.",
        synonyms = ["stores", "holds", "stocks"]
      ) NO PROPERTIES
      LABEL STORES_CARGO NO PROPERTIES,

    RetailHubPerishableCargos
      KEY (RetailHubId, CargoId)
      SOURCE KEY (RetailHubId) REFERENCES RetailHubs (RetailHubId)
      DESTINATION KEY (CargoId) REFERENCES PerishableCargos (PerishableCargoId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates perishable cargo stocked at a retail hub.",
        synonyms = ["stores", "holds", "stocks"]
      ) NO PROPERTIES
      LABEL STORES_CARGO NO PROPERTIES,

    RetailHubDryCargos
      KEY (RetailHubId, CargoId)
      SOURCE KEY (RetailHubId) REFERENCES RetailHubs (RetailHubId)
      DESTINATION KEY (CargoId) REFERENCES DryCargos (DryCargoId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates dry cargo stocked at a retail hub.",
        synonyms = ["stores", "holds", "stocks"]
      ) NO PROPERTIES
      LABEL STORES_CARGO NO PROPERTIES
  );