-- ============================================================================
-- 1. PHYSICAL RELATIONAL SCHEMA (GoogleSQL / Cloud Spanner)
--    Pattern: Table-Per-Concrete-Class with Flattened Inheritance
-- ============================================================================

-- Concrete Location Subclasses
CREATE TABLE Warehouses (
  WarehouseId STRING(36) NOT NULL,
  LocationCode STRING(MAX) NOT NULL,
  ConnectedToLocationId STRING(36)
) PRIMARY KEY (WarehouseId);

CREATE TABLE ManufacturingPlants (
  ManufacturingPlantId STRING(36) NOT NULL,
  LocationCode STRING(MAX),
  ConnectedToLocationId STRING(36)
) PRIMARY KEY (ManufacturingPlantId);

CREATE TABLE SupplierFacilities (
  SupplierFacilityId STRING(36) NOT NULL,
  LocationCode STRING(MAX),
  ConnectedToLocationId STRING(36)
) PRIMARY KEY (SupplierFacilityId);

-- Concrete Item Subclasses
CREATE TABLE RawMaterials (
  RawMaterialId STRING(36) NOT NULL,
  UnitCost NUMERIC,
  QuantityInStock INT64,
  IsHighValueItem BOOL AS (UnitCost > 5000.00) STORED,
  StoredInWarehouseId STRING(36),
  PartOfItemId STRING(36),
  SuppliedBySupplierFacilityId STRING(36),
  CONSTRAINT FK_RawMaterials_Warehouse FOREIGN KEY (StoredInWarehouseId) REFERENCES Warehouses (WarehouseId),
  CONSTRAINT FK_RawMaterials_Supplier FOREIGN KEY (SuppliedBySupplierFacilityId) REFERENCES SupplierFacilities (SupplierFacilityId)
) PRIMARY KEY (RawMaterialId);

CREATE TABLE SubAssemblies (
  SubAssemblyId STRING(36) NOT NULL,
  UnitCost NUMERIC,
  QuantityInStock INT64,
  IsHighValueItem BOOL AS (UnitCost > 5000.00) STORED,
  StoredInWarehouseId STRING(36),
  PartOfItemId STRING(36),
  CONSTRAINT FK_SubAssemblies_Warehouse FOREIGN KEY (StoredInWarehouseId) REFERENCES Warehouses (WarehouseId)
) PRIMARY KEY (SubAssemblyId);

CREATE TABLE FinishedProducts (
  FinishedProductId STRING(36) NOT NULL,
  UnitCost NUMERIC,
  QuantityInStock INT64,
  IsHighValueItem BOOL AS (UnitCost > 5000.00) STORED,
  StoredInWarehouseId STRING(36),
  PartOfItemId STRING(36),
  ManufacturedAtPlantId STRING(36) NOT NULL,
  CONSTRAINT FK_FinishedProducts_Warehouse FOREIGN KEY (StoredInWarehouseId) REFERENCES Warehouses (WarehouseId),
  CONSTRAINT FK_FinishedProducts_Plant FOREIGN KEY (ManufacturedAtPlantId) REFERENCES ManufacturingPlants (ManufacturingPlantId)
) PRIMARY KEY (FinishedProductId);

-- Logistics Entities
CREATE TABLE Carriers (
  CarrierId STRING(36) NOT NULL,
  CarrierName STRING(MAX)
) PRIMARY KEY (CarrierId);

CREATE TABLE Shipments (
  ShipmentId STRING(36) NOT NULL,
  ShipmentTrackingNumber STRING(MAX),
  ShipmentDate TIMESTAMP,
  ShippedViaCarrierId STRING(36),
  OriginLocationId STRING(36),
  DestinationLocationId STRING(36),
  CONSTRAINT FK_Shipments_Carrier FOREIGN KEY (ShippedViaCarrierId) REFERENCES Carriers (CarrierId)
) PRIMARY KEY (ShipmentId);

-- ============================================================================
-- 2. LOGICAL PROPERTY GRAPH SCHEMA (GQL-Compliant)
-- ============================================================================

CREATE OR REPLACE PROPERTY GRAPH SupplyChainGraph
  NODE TABLES (
    Warehouses
      DEFAULT LABEL OPTIONS (
        description = "A storage warehouse facility in the supply chain network.",
        synonyms = ["warehouse", "depot", "storage", "hub"]
      ) NO PROPERTIES
      LABEL Warehouse PROPERTIES (WarehouseId, LocationCode)
      LABEL Location PROPERTIES (LocationCode)
      LABEL Asset NO PROPERTIES,

    ManufacturingPlants
      DEFAULT LABEL OPTIONS (
        description = "A manufacturing plant where finished products are produced.",
        synonyms = ["plant", "factory", "facility", "mill"]
      ) NO PROPERTIES
      LABEL ManufacturingPlant PROPERTIES (ManufacturingPlantId, LocationCode)
      LABEL Location PROPERTIES (LocationCode)
      LABEL Asset NO PROPERTIES,

    SupplierFacilities
      DEFAULT LABEL OPTIONS (
        description = "A supplier facility that provides raw materials.",
        synonyms = ["supplier", "vendor", "provider", "source"]
      ) NO PROPERTIES
      LABEL SupplierFacility PROPERTIES (SupplierFacilityId, LocationCode)
      LABEL Location PROPERTIES (LocationCode)
      LABEL Asset NO PROPERTIES,

    RawMaterials
      DEFAULT LABEL OPTIONS (
        description = "A raw material item used in manufacturing.",
        synonyms = ["material", "commodity", "input", "resource"]
      ) NO PROPERTIES
      LABEL RawMaterial PROPERTIES (RawMaterialId, UnitCost, QuantityInStock, IsHighValueItem)
      LABEL Item PROPERTIES (UnitCost, QuantityInStock, IsHighValueItem)
      LABEL Asset NO PROPERTIES,

    SubAssemblies
      DEFAULT LABEL OPTIONS (
        description = "An intermediate sub-assembly item composed of parts.",
        synonyms = ["subassembly", "component", "module", "part"]
      ) NO PROPERTIES
      LABEL SubAssembly PROPERTIES (SubAssemblyId, UnitCost, QuantityInStock, IsHighValueItem)
      LABEL Item PROPERTIES (UnitCost, QuantityInStock, IsHighValueItem)
      LABEL Asset NO PROPERTIES,

    FinishedProducts
      DEFAULT LABEL OPTIONS (
        description = "A finished product item ready for distribution.",
        synonyms = ["product", "goods", "merchandise", "output"]
      ) NO PROPERTIES
      LABEL FinishedProduct PROPERTIES (FinishedProductId, UnitCost, QuantityInStock, IsHighValueItem)
      LABEL Item PROPERTIES (UnitCost, QuantityInStock, IsHighValueItem)
      LABEL Asset NO PROPERTIES,

    Carriers
      DEFAULT LABEL OPTIONS (
        description = "A logistics carrier responsible for transporting shipments.",
        synonyms = ["carrier", "transporter", "shipper", "freight"]
      ) NO PROPERTIES
      LABEL Carrier PROPERTIES (CarrierId, CarrierName),

    Shipments
      DEFAULT LABEL OPTIONS (
        description = "A logistics shipment moving goods between locations via a carrier.",
        synonyms = ["shipment", "delivery", "consignment", "cargo"]
      ) NO PROPERTIES
      LABEL Shipment PROPERTIES (ShipmentId, ShipmentTrackingNumber, ShipmentDate)
  )
  EDGE TABLES (
    -- ex:storedIn (Item -> Warehouse)
    RawMaterials AS RawMaterialStoredInWarehouse
      SOURCE KEY (RawMaterialId) REFERENCES RawMaterials (RawMaterialId)
      DESTINATION KEY (StoredInWarehouseId) REFERENCES Warehouses (WarehouseId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates the warehouse where a raw material is stored.",
        synonyms = ["stored", "housed", "stocked", "kept"]
      ) NO PROPERTIES
      LABEL STORED_IN NO PROPERTIES,

    SubAssemblies AS SubAssemblyStoredInWarehouse
      SOURCE KEY (SubAssemblyId) REFERENCES SubAssemblies (SubAssemblyId)
      DESTINATION KEY (StoredInWarehouseId) REFERENCES Warehouses (WarehouseId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates the warehouse where a sub-assembly is stored.",
        synonyms = ["stored", "housed", "stocked", "kept"]
      ) NO PROPERTIES
      LABEL STORED_IN NO PROPERTIES,

    FinishedProducts AS FinishedProductStoredInWarehouse
      SOURCE KEY (FinishedProductId) REFERENCES FinishedProducts (FinishedProductId)
      DESTINATION KEY (StoredInWarehouseId) REFERENCES Warehouses (WarehouseId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates the warehouse where a finished product is stored.",
        synonyms = ["stored", "housed", "stocked", "kept"]
      ) NO PROPERTIES
      LABEL STORED_IN NO PROPERTIES,

    -- ex:suppliedBy (RawMaterial -> SupplierFacility)
    RawMaterials AS RawMaterialSuppliedByFacility
      SOURCE KEY (RawMaterialId) REFERENCES RawMaterials (RawMaterialId)
      DESTINATION KEY (SuppliedBySupplierFacilityId) REFERENCES SupplierFacilities (SupplierFacilityId)
      DEFAULT LABEL OPTIONS (
        description = "Links a raw material to the supplier facility that provides it.",
        synonyms = ["supplied", "sourced", "provided", "delivered"]
      ) NO PROPERTIES
      LABEL SUPPLIED_BY NO PROPERTIES,

    -- ex:manufacturedAt (FinishedProduct -> ManufacturingPlant)
    FinishedProducts AS FinishedProductManufacturedAtPlant
      SOURCE KEY (FinishedProductId) REFERENCES FinishedProducts (FinishedProductId)
      DESTINATION KEY (ManufacturedAtPlantId) REFERENCES ManufacturingPlants (ManufacturingPlantId)
      DEFAULT LABEL OPTIONS (
        description = "Links a finished product to the manufacturing plant where it is produced.",
        synonyms = ["manufactured", "produced", "built", "assembled"]
      ) NO PROPERTIES
      LABEL MANUFACTURED_AT NO PROPERTIES,

    -- ex:shippedVia (Shipment -> Carrier)
    Shipments AS ShipmentShippedViaCarrier
      SOURCE KEY (ShipmentId) REFERENCES Shipments (ShipmentId)
      DESTINATION KEY (ShippedViaCarrierId) REFERENCES Carriers (CarrierId)
      DEFAULT LABEL OPTIONS (
        description = "Links a shipment to the carrier transporting it.",
        synonyms = ["carried", "transported", "shipped", "moved"]
      ) NO PROPERTIES
      LABEL SHIPPED_VIA NO PROPERTIES,

    -- ex:origin (Shipment -> Location)
    Shipments AS ShipmentOriginWarehouse
      SOURCE KEY (ShipmentId) REFERENCES Shipments (ShipmentId)
      DESTINATION KEY (OriginLocationId) REFERENCES Warehouses (WarehouseId)
      DEFAULT LABEL OPTIONS (
        description = "Specifies a warehouse as the origin location of a shipment.",
        synonyms = ["originates", "departs", "starts", "from"]
      ) NO PROPERTIES
      LABEL ORIGIN NO PROPERTIES,

    Shipments AS ShipmentOriginPlant
      SOURCE KEY (ShipmentId) REFERENCES Shipments (ShipmentId)
      DESTINATION KEY (OriginLocationId) REFERENCES ManufacturingPlants (ManufacturingPlantId)
      DEFAULT LABEL OPTIONS (
        description = "Specifies a manufacturing plant as the origin location of a shipment.",
        synonyms = ["originates", "departs", "starts", "from"]
      ) NO PROPERTIES
      LABEL ORIGIN NO PROPERTIES,

    Shipments AS ShipmentOriginSupplier
      SOURCE KEY (ShipmentId) REFERENCES Shipments (ShipmentId)
      DESTINATION KEY (OriginLocationId) REFERENCES SupplierFacilities (SupplierFacilityId)
      DEFAULT LABEL OPTIONS (
        description = "Specifies a supplier facility as the origin location of a shipment.",
        synonyms = ["originates", "departs", "starts", "from"]
      ) NO PROPERTIES
      LABEL ORIGIN NO PROPERTIES,

    -- ex:destination (Shipment -> Location)
    Shipments AS ShipmentDestinationWarehouse
      SOURCE KEY (ShipmentId) REFERENCES Shipments (ShipmentId)
      DESTINATION KEY (DestinationLocationId) REFERENCES Warehouses (WarehouseId)
      DEFAULT LABEL OPTIONS (
        description = "Specifies a warehouse as the destination location of a shipment.",
        synonyms = ["arrives", "targets", "ends", "to"]
      ) NO PROPERTIES
      LABEL DESTINATION NO PROPERTIES,

    Shipments AS ShipmentDestinationPlant
      SOURCE KEY (ShipmentId) REFERENCES Shipments (ShipmentId)
      DESTINATION KEY (DestinationLocationId) REFERENCES ManufacturingPlants (ManufacturingPlantId)
      DEFAULT LABEL OPTIONS (
        description = "Specifies a manufacturing plant as the destination location of a shipment.",
        synonyms = ["arrives", "targets", "ends", "to"]
      ) NO PROPERTIES
      LABEL DESTINATION NO PROPERTIES,

    Shipments AS ShipmentDestinationSupplier
      SOURCE KEY (ShipmentId) REFERENCES Shipments (ShipmentId)
      DESTINATION KEY (DestinationLocationId) REFERENCES SupplierFacilities (SupplierFacilityId)
      DEFAULT LABEL OPTIONS (
        description = "Specifies a supplier facility as the destination location of a shipment.",
        synonyms = ["arrives", "targets", "ends", "to"]
      ) NO PROPERTIES
      LABEL DESTINATION NO PROPERTIES,

    -- ex:partOf (Item -> Item) & Inverse ex:hasPart (Item -> Item)
    RawMaterials AS RawMaterialPartOfSubAssembly
      SOURCE KEY (RawMaterialId) REFERENCES RawMaterials (RawMaterialId)
      DESTINATION KEY (PartOfItemId) REFERENCES SubAssemblies (SubAssemblyId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates that a raw material is a component part of a sub-assembly.",
        synonyms = ["component", "belongs", "inside", "part"]
      ) NO PROPERTIES
      LABEL PART_OF NO PROPERTIES,

    RawMaterials AS SubAssemblyHasPartRawMaterial
      SOURCE KEY (PartOfItemId) REFERENCES SubAssemblies (SubAssemblyId)
      DESTINATION KEY (RawMaterialId) REFERENCES RawMaterials (RawMaterialId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates that a sub-assembly contains a raw material as a part.",
        synonyms = ["contains", "includes", "comprises", "has"]
      ) NO PROPERTIES
      LABEL HAS_PART NO PROPERTIES,

    RawMaterials AS RawMaterialPartOfFinishedProduct
      SOURCE KEY (RawMaterialId) REFERENCES RawMaterials (RawMaterialId)
      DESTINATION KEY (PartOfItemId) REFERENCES FinishedProducts (FinishedProductId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates that a raw material is a component part of a finished product.",
        synonyms = ["component", "belongs", "inside", "part"]
      ) NO PROPERTIES
      LABEL PART_OF NO PROPERTIES,

    RawMaterials AS FinishedProductHasPartRawMaterial
      SOURCE KEY (PartOfItemId) REFERENCES FinishedProducts (FinishedProductId)
      DESTINATION KEY (RawMaterialId) REFERENCES RawMaterials (RawMaterialId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates that a finished product contains a raw material as a part.",
        synonyms = ["contains", "includes", "comprises", "has"]
      ) NO PROPERTIES
      LABEL HAS_PART NO PROPERTIES,

    SubAssemblies AS SubAssemblyPartOfSubAssembly
      SOURCE KEY (SubAssemblyId) REFERENCES SubAssemblies (SubAssemblyId)
      DESTINATION KEY (PartOfItemId) REFERENCES SubAssemblies (SubAssemblyId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates that a sub-assembly is a component part of another sub-assembly.",
        synonyms = ["component", "belongs", "inside", "part"]
      ) NO PROPERTIES
      LABEL PART_OF NO PROPERTIES,

    SubAssemblies AS SubAssemblyHasPartSubAssembly
      SOURCE KEY (PartOfItemId) REFERENCES SubAssemblies (SubAssemblyId)
      DESTINATION KEY (SubAssemblyId) REFERENCES SubAssemblies (SubAssemblyId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates that a sub-assembly contains another sub-assembly as a part.",
        synonyms = ["contains", "includes", "comprises", "has"]
      ) NO PROPERTIES
      LABEL HAS_PART NO PROPERTIES,

    SubAssemblies AS SubAssemblyPartOfFinishedProduct
      SOURCE KEY (SubAssemblyId) REFERENCES SubAssemblies (SubAssemblyId)
      DESTINATION KEY (PartOfItemId) REFERENCES FinishedProducts (FinishedProductId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates that a sub-assembly is a component part of a finished product.",
        synonyms = ["component", "belongs", "inside", "part"]
      ) NO PROPERTIES
      LABEL PART_OF NO PROPERTIES,

    SubAssemblies AS FinishedProductHasPartSubAssembly
      SOURCE KEY (PartOfItemId) REFERENCES FinishedProducts (FinishedProductId)
      DESTINATION KEY (SubAssemblyId) REFERENCES SubAssemblies (SubAssemblyId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates that a finished product contains a sub-assembly as a part.",
        synonyms = ["contains", "includes", "comprises", "has"]
      ) NO PROPERTIES
      LABEL HAS_PART NO PROPERTIES,

    -- ex:connectedTo (Symmetric: Location -> Location)
    Warehouses AS WarehouseConnectedToWarehouse
      SOURCE KEY (WarehouseId) REFERENCES Warehouses (WarehouseId)
      DESTINATION KEY (ConnectedToLocationId) REFERENCES Warehouses (WarehouseId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a route connection between two warehouses.",
        synonyms = ["connected", "linked", "routed", "adjacent"]
      ) NO PROPERTIES
      LABEL CONNECTED_TO NO PROPERTIES,

    Warehouses AS WarehouseConnectedToPlant
      SOURCE KEY (WarehouseId) REFERENCES Warehouses (WarehouseId)
      DESTINATION KEY (ConnectedToLocationId) REFERENCES ManufacturingPlants (ManufacturingPlantId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a route connection from a warehouse to a manufacturing plant.",
        synonyms = ["connected", "linked", "routed", "adjacent"]
      ) NO PROPERTIES
      LABEL CONNECTED_TO NO PROPERTIES,

    Warehouses AS WarehouseConnectedToSupplier
      SOURCE KEY (WarehouseId) REFERENCES Warehouses (WarehouseId)
      DESTINATION KEY (ConnectedToLocationId) REFERENCES SupplierFacilities (SupplierFacilityId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a route connection from a warehouse to a supplier facility.",
        synonyms = ["connected", "linked", "routed", "adjacent"]
      ) NO PROPERTIES
      LABEL CONNECTED_TO NO PROPERTIES,

    ManufacturingPlants AS PlantConnectedToWarehouse
      SOURCE KEY (ManufacturingPlantId) REFERENCES ManufacturingPlants (ManufacturingPlantId)
      DESTINATION KEY (ConnectedToLocationId) REFERENCES Warehouses (WarehouseId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a route connection from a manufacturing plant to a warehouse.",
        synonyms = ["connected", "linked", "routed", "adjacent"]
      ) NO PROPERTIES
      LABEL CONNECTED_TO NO PROPERTIES,

    ManufacturingPlants AS PlantConnectedToPlant
      SOURCE KEY (ManufacturingPlantId) REFERENCES ManufacturingPlants (ManufacturingPlantId)
      DESTINATION KEY (ConnectedToLocationId) REFERENCES ManufacturingPlants (ManufacturingPlantId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a route connection between two manufacturing plants.",
        synonyms = ["connected", "linked", "routed", "adjacent"]
      ) NO PROPERTIES
      LABEL CONNECTED_TO NO PROPERTIES,

    ManufacturingPlants AS PlantConnectedToSupplier
      SOURCE KEY (ManufacturingPlantId) REFERENCES ManufacturingPlants (ManufacturingPlantId)
      DESTINATION KEY (ConnectedToLocationId) REFERENCES SupplierFacilities (SupplierFacilityId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a route connection from a manufacturing plant to a supplier facility.",
        synonyms = ["connected", "linked", "routed", "adjacent"]
      ) NO PROPERTIES
      LABEL CONNECTED_TO NO PROPERTIES,

    SupplierFacilities AS SupplierConnectedToWarehouse
      SOURCE KEY (SupplierFacilityId) REFERENCES SupplierFacilities (SupplierFacilityId)
      DESTINATION KEY (ConnectedToLocationId) REFERENCES Warehouses (WarehouseId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a route connection from a supplier facility to a warehouse.",
        synonyms = ["connected", "linked", "routed", "adjacent"]
      ) NO PROPERTIES
      LABEL CONNECTED_TO NO PROPERTIES,

    SupplierFacilities AS SupplierConnectedToPlant
      SOURCE KEY (SupplierFacilityId) REFERENCES SupplierFacilities (SupplierFacilityId)
      DESTINATION KEY (ConnectedToLocationId) REFERENCES ManufacturingPlants (ManufacturingPlantId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a route connection from a supplier facility to a manufacturing plant.",
        synonyms = ["connected", "linked", "routed", "adjacent"]
      ) NO PROPERTIES
      LABEL CONNECTED_TO NO PROPERTIES,

    SupplierFacilities AS SupplierConnectedToSupplier
      SOURCE KEY (SupplierFacilityId) REFERENCES SupplierFacilities (SupplierFacilityId)
      DESTINATION KEY (ConnectedToLocationId) REFERENCES SupplierFacilities (SupplierFacilityId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a route connection between two supplier facilities.",
        synonyms = ["connected", "linked", "routed", "adjacent"]
      ) NO PROPERTIES
      LABEL CONNECTED_TO NO PROPERTIES
  );