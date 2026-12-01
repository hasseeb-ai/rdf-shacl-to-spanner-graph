-- =============================================================================
-- 1. Physical Relational Schema (Table-Per-Concrete-Class)
-- =============================================================================

CREATE TABLE Warehouses (
  WarehouseId STRING(36) NOT NULL,
  WarehouseCode STRING(12) NOT NULL,
  IsoCountryCode STRING(2) NOT NULL,
  CONSTRAINT CK_Warehouses_WarehouseCode_Pattern
    CHECK (REGEXP_CONTAINS(WarehouseCode, r'^WH-[A-Z0-9]{3,6}$')),
  CONSTRAINT CK_Warehouses_IsoCountryCode_Pattern
    CHECK (REGEXP_CONTAINS(IsoCountryCode, r'^[A-Z]{2}$'))
) PRIMARY KEY (WarehouseId);

CREATE TABLE Carriers (
  CarrierId STRING(36) NOT NULL,
  CarrierCode STRING(8) NOT NULL,
  CarrierName STRING(128) NOT NULL,
  CONSTRAINT CK_Carriers_CarrierCode_Pattern
    CHECK (REGEXP_CONTAINS(CarrierCode, r'^[A-Z]{2,4}$'))
) PRIMARY KEY (CarrierId);

CREATE TABLE Shipments (
  ShipmentId STRING(36) NOT NULL,
  TrackingCode STRING(16) NOT NULL,
  CustomsTariffCode STRING(10),
  WeightKg FLOAT64 NOT NULL,
  PriorityTier INT64 NOT NULL,
  DispatchedDate DATE NOT NULL,
  PromisedDeliveryDate DATE NOT NULL,
  QuotedPriceUsd NUMERIC,
  MaxBudgetUsd NUMERIC,
  DispatchedFromWarehouseId STRING(36) NOT NULL,
  HandledByCarrierId STRING(36) NOT NULL,
  CONSTRAINT FK_Shipments_DispatchedFrom
    FOREIGN KEY (DispatchedFromWarehouseId) REFERENCES Warehouses (WarehouseId),
  CONSTRAINT FK_Shipments_HandledBy
    FOREIGN KEY (HandledByCarrierId) REFERENCES Carriers (CarrierId),
  CONSTRAINT CK_Shipments_TrackingCode_Pattern
    CHECK (REGEXP_CONTAINS(TrackingCode, r'^[A-Z]{2}-[0-9]{6}$')),
  CONSTRAINT CK_Shipments_CustomsTariffCode_Pattern
    CHECK (CustomsTariffCode IS NULL OR REGEXP_CONTAINS(CustomsTariffCode, r'^[0-9]{6,10}$')),
  CONSTRAINT CK_Shipments_WeightKg_Range
    CHECK (WeightKg > 0.0 AND WeightKg <= 25000.0),
  CONSTRAINT CK_Shipments_PriorityTier_Range
    CHECK (PriorityTier >= 1 AND PriorityTier <= 5),
  CONSTRAINT CK_Shipments_DispatchedBeforePromised
    CHECK (DispatchedDate <= PromisedDeliveryDate),
  CONSTRAINT CK_Shipments_QuotedPriceUsd_Range
    CHECK (QuotedPriceUsd IS NULL OR QuotedPriceUsd >= 0.0),
  CONSTRAINT CK_Shipments_MaxBudgetUsd_Range
    CHECK (MaxBudgetUsd IS NULL OR MaxBudgetUsd > 0.0),
  CONSTRAINT CK_Shipments_QuotedPriceWithinBudget
    CHECK (QuotedPriceUsd IS NULL OR MaxBudgetUsd IS NULL OR QuotedPriceUsd <= MaxBudgetUsd)
) PRIMARY KEY (ShipmentId);

-- =============================================================================
-- 2. Logical Property Graph Schema
-- =============================================================================

CREATE OR REPLACE PROPERTY GRAPH LogisticsGraph
  NODE TABLES (
    Warehouses
      DEFAULT LABEL OPTIONS (
        description = "Regional logistics fulfillment warehouse.",
        synonyms = ["depot", "hub", "facility", "center"]
      ) NO PROPERTIES
      LABEL Warehouse PROPERTIES (
        WarehouseId,
        WarehouseCode,
        IsoCountryCode
      ),
    Carriers
      DEFAULT LABEL OPTIONS (
        description = "Freight or parcel delivery carrier.",
        synonyms = ["transporter", "courier", "shipper", "hauler"]
      ) NO PROPERTIES
      LABEL Carrier PROPERTIES (
        CarrierId,
        CarrierCode,
        CarrierName
      ),
    Shipments
      DEFAULT LABEL OPTIONS (
        description = "Tracked logistics consignment with strict SLA, pricing, weight, and formatting constraints.",
        synonyms = ["consignment", "parcel", "freight", "cargo"]
      ) NO PROPERTIES
      LABEL Shipment PROPERTIES (
        ShipmentId,
        TrackingCode,
        CustomsTariffCode,
        WeightKg,
        PriorityTier,
        DispatchedDate,
        PromisedDeliveryDate,
        QuotedPriceUsd,
        MaxBudgetUsd
      )
  )
  EDGE TABLES (
    Shipments AS ShipmentDispatchedFromWarehouse
      SOURCE KEY (ShipmentId) REFERENCES Shipments (ShipmentId)
      DESTINATION KEY (DispatchedFromWarehouseId) REFERENCES Warehouses (WarehouseId)
      DEFAULT LABEL OPTIONS (
        description = "Origin warehouse for the shipment.",
        synonyms = ["originates", "departs", "ships", "leaves"]
      ) NO PROPERTIES
      LABEL DISPATCHED_FROM NO PROPERTIES,
    Shipments AS ShipmentHandledByCarrier
      SOURCE KEY (ShipmentId) REFERENCES Shipments (ShipmentId)
      DESTINATION KEY (HandledByCarrierId) REFERENCES Carriers (CarrierId)
      DEFAULT LABEL OPTIONS (
        description = "Carrier responsible for transporting the shipment.",
        synonyms = ["carried", "transported", "delivered", "managed"]
      ) NO PROPERTIES
      LABEL HANDLED_BY NO PROPERTIES
  );