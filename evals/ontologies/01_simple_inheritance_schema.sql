-- =============================================================================
-- Google Cloud Spanner Relational & Property Graph Schema
-- Ontology: Simple Inheritance & Top-Down Propagation Test Ontology
-- =============================================================================

-- =============================================================================
-- Physical Relational Schema (Table-Per-Concrete-Class Pattern)
-- Top-down inheritance flattens Vehicle and MotorVehicle properties into leaf tables.
-- =============================================================================

CREATE TABLE Cars (
  CarId STRING(36) NOT NULL,
  Vin STRING(MAX) NOT NULL,
  Manufacturer STRING(MAX),
  EngineDisplacementCc INT64,
  FuelType STRING(MAX),
  SeatingCapacity INT64,
  HasSunroof BOOL
) PRIMARY KEY (CarId);

CREATE TABLE Trucks (
  TruckId STRING(36) NOT NULL,
  Vin STRING(MAX) NOT NULL,
  Manufacturer STRING(MAX),
  EngineDisplacementCc INT64,
  FuelType STRING(MAX),
  PayloadCapacityKg NUMERIC,
  AxleCount INT64
) PRIMARY KEY (TruckId);

-- =============================================================================
-- Logical Property Graph Schema
-- Multi-label hierarchies modeled with uniform shared label signatures.
-- =============================================================================

CREATE OR REPLACE PROPERTY GRAPH VehicleGraph
  NODE TABLES (
    Cars
      KEY (CarId)
      DEFAULT LABEL OPTIONS (
        description = "Concrete leaf class representing passenger cars.",
        synonyms = ["car", "automobile", "auto", "sedan"]
      ) NO PROPERTIES
      LABEL Car PROPERTIES (CarId, Vin, Manufacturer, EngineDisplacementCc, FuelType, SeatingCapacity, HasSunroof)
      LABEL MotorVehicle PROPERTIES (Vin, Manufacturer, EngineDisplacementCc, FuelType)
      LABEL Vehicle PROPERTIES (Vin, Manufacturer),
    Trucks
      KEY (TruckId)
      DEFAULT LABEL OPTIONS (
        description = "Concrete leaf class representing commercial and freight trucks.",
        synonyms = ["truck", "lorry", "hauler", "pickup"]
      ) NO PROPERTIES
      LABEL Truck PROPERTIES (TruckId, Vin, Manufacturer, EngineDisplacementCc, FuelType, PayloadCapacityKg, AxleCount)
      LABEL MotorVehicle PROPERTIES (Vin, Manufacturer, EngineDisplacementCc, FuelType)
      LABEL Vehicle PROPERTIES (Vin, Manufacturer)
  );