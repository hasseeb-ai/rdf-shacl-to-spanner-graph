-- =============================================================================
-- Physical Relational Schema (Table-Per-Concrete-Class)
-- =============================================================================

CREATE TABLE Cars (
  CarsId STRING(36) NOT NULL,
  Vin STRING(MAX),
  Manufacturer STRING(MAX),
  EngineDisplacementCc INT64,
  FuelType STRING(MAX),
  SeatingCapacity INT64,
  HasSunroof BOOL
) PRIMARY KEY (CarsId);

CREATE TABLE Trucks (
  TrucksId STRING(36) NOT NULL,
  Vin STRING(MAX),
  Manufacturer STRING(MAX),
  EngineDisplacementCc INT64,
  FuelType STRING(MAX),
  PayloadCapacityKg NUMERIC,
  AxleCount INT64
) PRIMARY KEY (TrucksId);

-- =============================================================================
-- Logical Property Graph Schema
-- =============================================================================

CREATE PROPERTY GRAPH SimpleInheritanceGraph
  NODE TABLES (
    Cars
      DEFAULT LABEL OPTIONS (
        description = "Concrete leaf class representing a passenger car.",
        synonyms = ["car", "automobile", "sedan", "vehicle"]
      ) NO PROPERTIES
      LABEL Car PROPERTIES (CarsId, Vin, Manufacturer, EngineDisplacementCc, FuelType, SeatingCapacity, HasSunroof)
      LABEL MotorVehicle PROPERTIES (Vin, Manufacturer, EngineDisplacementCc, FuelType)
      LABEL Vehicle PROPERTIES (Vin, Manufacturer),
    Trucks
      DEFAULT LABEL OPTIONS (
        description = "Concrete leaf class representing a cargo truck.",
        synonyms = ["truck", "lorry", "hauler", "vehicle"]
      ) NO PROPERTIES
      LABEL Truck PROPERTIES (TrucksId, Vin, Manufacturer, EngineDisplacementCc, FuelType, PayloadCapacityKg, AxleCount)
      LABEL MotorVehicle PROPERTIES (Vin, Manufacturer, EngineDisplacementCc, FuelType)
      LABEL Vehicle PROPERTIES (Vin, Manufacturer)
  );