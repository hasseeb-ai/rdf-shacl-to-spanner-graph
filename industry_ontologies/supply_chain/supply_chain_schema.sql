-- =============================================================================
-- GOOGLE CLOUD SPANNER RELATIONAL DDL SCHEMA
-- Table-Per-Concrete-Class Pattern with Flattened Inheritance
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Location Taxonomy Tables (Concrete subclasses of ex:Location / ex:Asset)
-- -----------------------------------------------------------------------------

CREATE TABLE Warehouses (
  WarehouseId STRING(36) NOT NULL,
  LocationCode STRING(MAX) NOT NULL,
) PRIMARY KEY (WarehouseId);

CREATE TABLE ManufacturingPlants (
  PlantId STRING(36) NOT NULL,
  LocationCode STRING(MAX),
) PRIMARY KEY (PlantId);

CREATE TABLE SupplierFacilities (
  FacilityId STRING(36) NOT NULL,
  LocationCode STRING(MAX),
) PRIMARY KEY (FacilityId);

-- Many-to-many symmetric connections between locations (ex:connectedTo)
CREATE TABLE LocationConnections (
  LocationId STRING(36) NOT NULL,
  ConnectedLocationId STRING(36) NOT NULL,
) PRIMARY KEY (LocationId, ConnectedLocationId);

-- -----------------------------------------------------------------------------
-- 2. Item Taxonomy Tables (Concrete subclasses of ex:Item / ex:Asset)
-- -----------------------------------------------------------------------------

CREATE TABLE RawMaterials (
  ItemId STRING(36) NOT NULL,
  UnitCost NUMERIC,
  QuantityInStock INT64,
  IsHighValueItem BOOL AS (UnitCost > 5000.00) STORED,
  StoredInWarehouseId STRING(36),
  SuppliedByFacilityId STRING(36),
  CONSTRAINT FK_RawMaterials_Warehouse FOREIGN KEY (StoredInWarehouseId) REFERENCES Warehouses (WarehouseId),
  CONSTRAINT FK_RawMaterials_Supplier FOREIGN KEY (SuppliedByFacilityId) REFERENCES SupplierFacilities (FacilityId)
) PRIMARY KEY (ItemId);

CREATE TABLE SubAssemblies (
  ItemId STRING(36) NOT NULL,
  UnitCost NUMERIC,
  QuantityInStock INT64,
  IsHighValueItem BOOL AS (UnitCost > 5000.00) STORED,
  StoredInWarehouseId STRING(36),
  CONSTRAINT FK_SubAssemblies_Warehouse FOREIGN KEY (StoredInWarehouseId) REFERENCES Warehouses (WarehouseId)
) PRIMARY KEY (ItemId);

CREATE TABLE FinishedProducts (
  ItemId STRING(36) NOT NULL,
  UnitCost NUMERIC,
  QuantityInStock INT64,
  IsHighValueItem BOOL AS (UnitCost > 5000.00) STORED,
  StoredInWarehouseId STRING(36),
  ManufacturedAtPlantId STRING(36) NOT NULL,
  CONSTRAINT FK_FinishedProducts_Warehouse FOREIGN KEY (StoredInWarehouseId) REFERENCES Warehouses (WarehouseId),
  CONSTRAINT FK_FinishedProducts_Plant FOREIGN KEY (ManufacturedAtPlantId) REFERENCES ManufacturingPlants (PlantId)
) PRIMARY KEY (ItemId);

-- Transitive parts hierarchy mapping (ex:partOf / ex:hasPart)
CREATE TABLE ItemParts (
  ChildItemId STRING(36) NOT NULL,
  ParentItemId STRING(36) NOT NULL,
) PRIMARY KEY (ChildItemId, ParentItemId);

-- -----------------------------------------------------------------------------
-- 3. Logistics & Carrier Tables
-- -----------------------------------------------------------------------------

CREATE TABLE Carriers (
  CarrierId STRING(36) NOT NULL,
  CarrierName STRING(MAX),
) PRIMARY KEY (CarrierId);

CREATE TABLE Shipments (
  ShipmentId STRING(36) NOT NULL,
  ShipmentTrackingNumber STRING(MAX),
  ShipmentDate TIMESTAMP,
  CarrierId STRING(36),
  OriginLocationId STRING(36),
  DestinationLocationId STRING(36),
  CONSTRAINT FK_Shipments_Carrier FOREIGN KEY (CarrierId) REFERENCES Carriers (CarrierId)
) PRIMARY KEY (ShipmentId);

-- Shipment Items Link
CREATE TABLE ShipmentItems (
  ShipmentId STRING(36) NOT NULL,
  ItemId STRING(36) NOT NULL,
  Quantity INT64,
  CONSTRAINT FK_ShipmentItems_Shipment FOREIGN KEY (ShipmentId) REFERENCES Shipments (ShipmentId)
) PRIMARY KEY (ShipmentId, ItemId);

-- =============================================================================
-- GOOGLE CLOUD SPANNER PROPERTY GRAPH DDL SCHEMA
-- =============================================================================

CREATE OR REPLACE PROPERTY GRAPH SupplyChainGraph
  NODE TABLES (
    -- Location Taxonomy Nodes
    Warehouses
      KEY (WarehouseId)
      DEFAULT LABEL OPTIONS (
        description = "A storage location used for warehousing and inventory staging.",
        synonyms = ["warehouse", "depot", "storage", "hub"]
      ) NO PROPERTIES
      LABEL Warehouse PROPERTIES (WarehouseId, LocationCode)
      LABEL Location PROPERTIES (WarehouseId AS LocationId, LocationCode)
      LABEL Asset PROPERTIES (WarehouseId AS AssetId),

    ManufacturingPlants
      KEY (PlantId)
      DEFAULT LABEL OPTIONS (
        description = "An industrial site where finished products and assemblies are manufactured.",
        synonyms = ["plant", "factory", "mill", "facility"]
      ) NO PROPERTIES
      LABEL ManufacturingPlant PROPERTIES (PlantId, LocationCode)
      LABEL Location PROPERTIES (PlantId AS LocationId, LocationCode)
      LABEL Asset PROPERTIES (PlantId AS AssetId),

    SupplierFacilities
      KEY (FacilityId)
      DEFAULT LABEL OPTIONS (
        description = "A facility operated by an external supplier providing raw materials.",
        synonyms = ["supplier", "vendor", "facility", "provider"]
      ) NO PROPERTIES
      LABEL SupplierFacility PROPERTIES (FacilityId, LocationCode)
      LABEL Location PROPERTIES (FacilityId AS LocationId, LocationCode)
      LABEL Asset PROPERTIES (FacilityId AS AssetId),

    -- Item Taxonomy Nodes
    RawMaterials
      KEY (ItemId)
      DEFAULT LABEL OPTIONS (
        description = "Unprocessed materials sourced from external suppliers for production.",
        synonyms = ["material", "input", "resource", "stock"]
      ) NO PROPERTIES
      LABEL RawMaterial PROPERTIES (ItemId, UnitCost, QuantityInStock, IsHighValueItem)
      LABEL Item PROPERTIES (ItemId, UnitCost, QuantityInStock, IsHighValueItem)
      LABEL Asset PROPERTIES (ItemId AS AssetId),

    SubAssemblies
      KEY (ItemId)
      DEFAULT LABEL OPTIONS (
        description = "Intermediate assembled components that form part of a finished product.",
        synonyms = ["subassembly", "component", "assembly", "module"]
      ) NO PROPERTIES
      LABEL SubAssembly PROPERTIES (ItemId, UnitCost, QuantityInStock, IsHighValueItem)
      LABEL Item PROPERTIES (ItemId, UnitCost, QuantityInStock, IsHighValueItem)
      LABEL Asset PROPERTIES (ItemId AS AssetId),

    FinishedProducts
      KEY (ItemId)
      DEFAULT LABEL OPTIONS (
        description = "Completed manufactured goods ready for shipment and sale.",
        synonyms = ["product", "good", "merchandise", "output"]
      ) NO PROPERTIES
      LABEL FinishedProduct PROPERTIES (ItemId, UnitCost, QuantityInStock, IsHighValueItem)
      LABEL Item PROPERTIES (ItemId, UnitCost, QuantityInStock, IsHighValueItem)
      LABEL Asset PROPERTIES (ItemId AS AssetId),

    -- Logistics Nodes
    Carriers
      KEY (CarrierId)
      DEFAULT LABEL OPTIONS (
        description = "Logistics service provider responsible for transporting shipments.",
        synonyms = ["carrier", "transporter", "shipper", "courier"]
      ) NO PROPERTIES
      LABEL Carrier PROPERTIES (CarrierId, CarrierName),

    Shipments
      KEY (ShipmentId)
      DEFAULT LABEL OPTIONS (
        description = "Consignment of items transported between locations by a carrier.",
        synonyms = ["shipment", "consignment", "delivery", "freight"]
      ) NO PROPERTIES
      LABEL Shipment PROPERTIES (ShipmentId, ShipmentTrackingNumber, ShipmentDate)
  )
  EDGE TABLES (
    -- Location Interconnections (ex:connectedTo)
    LocationConnections AS WarehouseToWarehouseConnections
      KEY (LocationId, ConnectedLocationId)
      SOURCE KEY (LocationId) REFERENCES Warehouses (WarehouseId)
      DESTINATION KEY (ConnectedLocationId) REFERENCES Warehouses (WarehouseId)
      DEFAULT LABEL OPTIONS (
        description = "Direct logistics transport connection between two warehouses.",
        synonyms = ["connects", "links", "routes"]
      ) NO PROPERTIES
      LABEL CONNECTED_TO NO PROPERTIES,

    LocationConnections AS PlantToWarehouseConnections
      KEY (LocationId, ConnectedLocationId)
      SOURCE KEY (LocationId) REFERENCES ManufacturingPlants (PlantId)
      DESTINATION KEY (ConnectedLocationId) REFERENCES Warehouses (WarehouseId)
      DEFAULT LABEL OPTIONS (
        description = "Direct transport link between a manufacturing plant and a warehouse.",
        synonyms = ["connects", "links", "routes"]
      ) NO PROPERTIES
      LABEL CONNECTED_TO NO PROPERTIES,

    LocationConnections AS SupplierToPlantConnections
      KEY (LocationId, ConnectedLocationId)
      SOURCE KEY (LocationId) REFERENCES SupplierFacilities (FacilityId)
      DESTINATION KEY (ConnectedLocationId) REFERENCES ManufacturingPlants (PlantId)
      DEFAULT LABEL OPTIONS (
        description = "Supply route from a supplier facility to a manufacturing plant.",
        synonyms = ["connects", "links", "routes"]
      ) NO PROPERTIES
      LABEL CONNECTED_TO NO PROPERTIES,

    -- Item Part Hierarchy (ex:partOf and inverse ex:hasPart)
    ItemParts AS RawMaterialPartOfSubAssembly
      KEY (ChildItemId, ParentItemId)
      SOURCE KEY (ChildItemId) REFERENCES RawMaterials (ItemId)
      DESTINATION KEY (ParentItemId) REFERENCES SubAssemblies (ItemId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates a raw material component is part of a sub-assembly.",
        synonyms = ["composes", "constitutes", "forms"]
      ) NO PROPERTIES
      LABEL PART_OF NO PROPERTIES,

    ItemParts AS SubAssemblyHasRawMaterialPart
      KEY (ParentItemId, ChildItemId)
      SOURCE KEY (ParentItemId) REFERENCES SubAssemblies (ItemId)
      DESTINATION KEY (ChildItemId) REFERENCES RawMaterials (ItemId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates a sub-assembly consists of a specific raw material.",
        synonyms = ["includes", "contains", "incorporates"]
      ) NO PROPERTIES
      LABEL HAS_PART NO PROPERTIES,

    ItemParts AS SubAssemblyPartOfFinishedProduct
      KEY (ChildItemId, ParentItemId)
      SOURCE KEY (ChildItemId) REFERENCES SubAssemblies (ItemId)
      DESTINATION KEY (ParentItemId) REFERENCES FinishedProducts (ItemId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates a sub-assembly is built into a finished product.",
        synonyms = ["composes", "constitutes", "forms"]
      ) NO PROPERTIES
      LABEL PART_OF NO PROPERTIES,

    ItemParts AS FinishedProductHasSubAssemblyPart
      KEY (ParentItemId, ChildItemId)
      SOURCE KEY (ParentItemId) REFERENCES FinishedProducts (ItemId)
      DESTINATION KEY (ChildItemId) REFERENCES SubAssemblies (ItemId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates a finished product contains a sub-assembly.",
        synonyms = ["includes", "contains", "incorporates"]
      ) NO PROPERTIES
      LABEL HAS_PART NO PROPERTIES,

    -- Sourcing and Manufacturing Relationships
    RawMaterials AS RawMaterialSuppliedBySupplier
      KEY (ItemId)
      SOURCE KEY (ItemId) REFERENCES RawMaterials (ItemId)
      DESTINATION KEY (SuppliedByFacilityId) REFERENCES SupplierFacilities (FacilityId)
      DEFAULT LABEL OPTIONS (
        description = "Associates a raw material with the supplying facility.",
        synonyms = ["sources", "procures", "provides"]
      ) NO PROPERTIES
      LABEL SUPPLIED_BY NO PROPERTIES,

    FinishedProducts AS ProductManufacturedAtPlant
      KEY (ItemId)
      SOURCE KEY (ItemId) REFERENCES FinishedProducts (ItemId)
      DESTINATION KEY (ManufacturedAtPlantId) REFERENCES ManufacturingPlants (PlantId)
      DEFAULT LABEL OPTIONS (
        description = "Associates a finished product with the manufacturing plant where it was produced.",
        synonyms = ["manufactures", "produces", "fabricates"]
      ) NO PROPERTIES
      LABEL MANUFACTURED_AT NO PROPERTIES,

    -- Storage Relationships (ex:storedIn)
    RawMaterials AS RawMaterialStoredInWarehouse
      KEY (ItemId)
      SOURCE KEY (ItemId) REFERENCES RawMaterials (ItemId)
      DESTINATION KEY (StoredInWarehouseId) REFERENCES Warehouses (WarehouseId)
      DEFAULT LABEL OPTIONS (
        description = "Associates a raw material with the warehouse where it is stored.",
        synonyms = ["stores", "houses", "stocks"]
      ) NO PROPERTIES
      LABEL STORED_IN NO PROPERTIES,

    SubAssemblies AS SubAssemblyStoredInWarehouse
      KEY (ItemId)
      SOURCE KEY (ItemId) REFERENCES SubAssemblies (ItemId)
      DESTINATION KEY (StoredInWarehouseId) REFERENCES Warehouses (WarehouseId)
      DEFAULT LABEL OPTIONS (
        description = "Associates a sub-assembly with the warehouse where it is stored.",
        synonyms = ["stores", "houses", "stocks"]
      ) NO PROPERTIES
      LABEL STORED_IN NO PROPERTIES,

    FinishedProducts AS FinishedProductStoredInWarehouse
      KEY (ItemId)
      SOURCE KEY (ItemId) REFERENCES FinishedProducts (ItemId)
      DESTINATION KEY (StoredInWarehouseId) REFERENCES Warehouses (WarehouseId)
      DEFAULT LABEL OPTIONS (
        description = "Associates a finished product with the warehouse where it is stored.",
        synonyms = ["stores", "houses", "stocks"]
      ) NO PROPERTIES
      LABEL STORED_IN NO PROPERTIES,

    -- Logistics & Transport Relationships
    Shipments AS ShipmentShippedViaCarrier
      KEY (ShipmentId)
      SOURCE KEY (ShipmentId) REFERENCES Shipments (ShipmentId)
      DESTINATION KEY (CarrierId) REFERENCES Carriers (CarrierId)
      DEFAULT LABEL OPTIONS (
        description = "Identifies the freight carrier transporting the shipment.",
        synonyms = ["conveys", "transports", "carries"]
      ) NO PROPERTIES
      LABEL SHIPPED_VIA NO PROPERTIES,

    Shipments AS ShipmentOriginWarehouse
      KEY (ShipmentId)
      SOURCE KEY (ShipmentId) REFERENCES Shipments (ShipmentId)
      DESTINATION KEY (OriginLocationId) REFERENCES Warehouses (WarehouseId)
      DEFAULT LABEL OPTIONS (
        description = "Identifies the origin warehouse for a shipment dispatch.",
        synonyms = ["departs", "originates", "leaves"]
      ) NO PROPERTIES
      LABEL ORIGIN NO PROPERTIES,

    Shipments AS ShipmentDestinationWarehouse
      KEY (ShipmentId)
      SOURCE KEY (ShipmentId) REFERENCES Shipments (ShipmentId)
      DESTINATION KEY (DestinationLocationId) REFERENCES Warehouses (WarehouseId)
      DEFAULT LABEL OPTIONS (
        description = "Identifies the destination warehouse receiving the shipment.",
        synonyms = ["terminates", "arrives", "lands"]
      ) NO PROPERTIES
      LABEL DESTINATION NO PROPERTIES,

    Shipments AS ShipmentOriginPlant
      KEY (ShipmentId)
      SOURCE KEY (ShipmentId) REFERENCES Shipments (ShipmentId)
      DESTINATION KEY (OriginLocationId) REFERENCES ManufacturingPlants (PlantId)
      DEFAULT LABEL OPTIONS (
        description = "Identifies the origin manufacturing plant dispatching a shipment.",
        synonyms = ["departs", "originates", "leaves"]
      ) NO PROPERTIES
      LABEL ORIGIN NO PROPERTIES,

    Shipments AS ShipmentDestinationPlant
      KEY (ShipmentId)
      SOURCE KEY (ShipmentId) REFERENCES Shipments (ShipmentId)
      DESTINATION KEY (DestinationLocationId) REFERENCES ManufacturingPlants (PlantId)
      DEFAULT LABEL OPTIONS (
        description = "Identifies the destination manufacturing plant receiving incoming goods.",
        synonyms = ["terminates", "arrives", "lands"]
      ) NO PROPERTIES
      LABEL DESTINATION NO PROPERTIES,

    ShipmentItems AS ShipmentContainsItem
      KEY (ShipmentId, ItemId)
      SOURCE KEY (ShipmentId) REFERENCES Shipments (ShipmentId)
      DESTINATION KEY (ItemId) REFERENCES FinishedProducts (ItemId)
      DEFAULT LABEL OPTIONS (
        description = "Connects a shipment to the finished products it contains.",
        synonyms = ["carries", "holds", "contains"]
      ) NO PROPERTIES
      LABEL `CONTAINS` PROPERTIES (Quantity)
  );