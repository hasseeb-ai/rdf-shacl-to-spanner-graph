-- =============================================================================
-- Google Cloud Spanner Schema Definition
-- Ontology: Qualified Cardinality Restrictions Ontology (QCR)
-- Pattern: Table-Per-Concrete-Class with Flattened Superclass Properties
-- =============================================================================

-- -----------------------------------------------------------------------------
-- Concrete Entity Tables: Vehicles
-- -----------------------------------------------------------------------------

CREATE TABLE Bicycles (
  VehicleId STRING(MAX) NOT NULL,
  ModelName STRING(MAX)
) PRIMARY KEY (VehicleId);

CREATE TABLE Cars (
  VehicleId STRING(MAX) NOT NULL,
  ModelName STRING(MAX)
) PRIMARY KEY (VehicleId);

-- -----------------------------------------------------------------------------
-- Concrete Entity Tables: Vehicle Parts
-- -----------------------------------------------------------------------------

CREATE TABLE Wheels (
  PartId STRING(MAX) NOT NULL,
  PartSerialNum STRING(MAX)
) PRIMARY KEY (PartId);

CREATE TABLE Engines (
  PartId STRING(MAX) NOT NULL,
  PartSerialNum STRING(MAX)
) PRIMARY KEY (PartId);

-- -----------------------------------------------------------------------------
-- Relationship Tables: ex:hasPart (Qualified Vehicle-to-Part Associations)
-- -----------------------------------------------------------------------------

CREATE TABLE BicycleWheels (
  VehicleId STRING(MAX) NOT NULL,
  PartId STRING(MAX) NOT NULL,
  CONSTRAINT FK_BicycleWheels_Bicycle FOREIGN KEY (VehicleId) REFERENCES Bicycles (VehicleId),
  CONSTRAINT FK_BicycleWheels_Wheel FOREIGN KEY (PartId) REFERENCES Wheels (PartId)
) PRIMARY KEY (VehicleId, PartId);

CREATE TABLE CarWheels (
  VehicleId STRING(MAX) NOT NULL,
  PartId STRING(MAX) NOT NULL,
  CONSTRAINT FK_CarWheels_Car FOREIGN KEY (VehicleId) REFERENCES Cars (VehicleId),
  CONSTRAINT FK_CarWheels_Wheel FOREIGN KEY (PartId) REFERENCES Wheels (PartId)
) PRIMARY KEY (VehicleId, PartId);

CREATE TABLE CarEngines (
  VehicleId STRING(MAX) NOT NULL,
  PartId STRING(MAX) NOT NULL,
  CONSTRAINT FK_CarEngines_Car FOREIGN KEY (VehicleId) REFERENCES Cars (VehicleId),
  CONSTRAINT FK_CarEngines_Engine FOREIGN KEY (PartId) REFERENCES Engines (PartId)
) PRIMARY KEY (VehicleId, PartId);

-- =============================================================================
-- Property Graph Schema: VehicleGraph
-- =============================================================================

CREATE OR REPLACE PROPERTY GRAPH VehicleGraph
  NODE TABLES (
    Bicycles
      KEY (VehicleId)
      DEFAULT LABEL OPTIONS (
        description = "A two-wheeled non-motorized vehicle propelled by pedaling.",
        synonyms = ["bicycle", "bike", "cycle"]
      ) NO PROPERTIES
      LABEL Bicycle PROPERTIES (VehicleId, ModelName)
      LABEL Vehicle PROPERTIES (VehicleId, ModelName),

    Cars
      KEY (VehicleId)
      DEFAULT LABEL OPTIONS (
        description = "A road vehicle typically with four wheels powered by an internal combustion engine or electric motor.",
        synonyms = ["car", "automobile", "auto", "vehicle"]
      ) NO PROPERTIES
      LABEL Car PROPERTIES (VehicleId, ModelName)
      LABEL Vehicle PROPERTIES (VehicleId, ModelName),

    Wheels
      KEY (PartId)
      DEFAULT LABEL OPTIONS (
        description = "A circular component that revolves around an axle and facilitates vehicle movement.",
        synonyms = ["wheel", "tire", "rim"]
      ) NO PROPERTIES
      LABEL Wheel PROPERTIES (PartId, PartSerialNum)
      LABEL VehiclePart PROPERTIES (PartId, PartSerialNum),

    Engines
      KEY (PartId)
      DEFAULT LABEL OPTIONS (
        description = "A machine with moving parts that converts power into motion.",
        synonyms = ["engine", "motor", "powertrain"]
      ) NO PROPERTIES
      LABEL Engine PROPERTIES (PartId, PartSerialNum)
      LABEL VehiclePart PROPERTIES (PartId, PartSerialNum)
  )
  EDGE TABLES (
    BicycleWheels
      KEY (VehicleId, PartId)
      SOURCE KEY (VehicleId) REFERENCES Bicycles (VehicleId)
      DESTINATION KEY (PartId) REFERENCES Wheels (PartId)
      DEFAULT LABEL OPTIONS (
        description = "Relates a bicycle to its constituent wheel parts.",
        synonyms = ["has", "contains", "equipped", "includes"]
      ) NO PROPERTIES
      LABEL HAS_PART NO PROPERTIES,

    CarWheels
      KEY (VehicleId, PartId)
      SOURCE KEY (VehicleId) REFERENCES Cars (VehicleId)
      DESTINATION KEY (PartId) REFERENCES Wheels (PartId)
      DEFAULT LABEL OPTIONS (
        description = "Relates a car to its constituent wheel parts.",
        synonyms = ["has", "contains", "equipped", "includes"]
      ) NO PROPERTIES
      LABEL HAS_PART NO PROPERTIES,

    CarEngines
      KEY (VehicleId, PartId)
      SOURCE KEY (VehicleId) REFERENCES Cars (VehicleId)
      DESTINATION KEY (PartId) REFERENCES Engines (PartId)
      DEFAULT LABEL OPTIONS (
        description = "Relates a car to its constituent engine.",
        synonyms = ["has", "contains", "equipped", "includes"]
      ) NO PROPERTIES
      LABEL HAS_PART NO PROPERTIES
  );