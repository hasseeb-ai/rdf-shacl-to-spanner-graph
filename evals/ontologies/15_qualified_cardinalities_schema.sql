-- ============================================================================
-- Physical Relational Schema (GoogleSQL)
-- Pattern: Table-Per-Concrete-Class with Flattened Superclass Properties
-- ============================================================================

-- Concrete Subclasses of ex:Vehicle
CREATE TABLE Bicycles (
  VehicleId STRING(MAX) NOT NULL,
  ModelName STRING(MAX)
) PRIMARY KEY (VehicleId);

CREATE TABLE Cars (
  VehicleId STRING(MAX) NOT NULL,
  ModelName STRING(MAX)
) PRIMARY KEY (VehicleId);

-- Concrete Subclasses of ex:VehiclePart
CREATE TABLE Wheels (
  PartId STRING(MAX) NOT NULL,
  PartSerialNum STRING(MAX)
) PRIMARY KEY (PartId);

CREATE TABLE Engines (
  PartId STRING(MAX) NOT NULL,
  PartSerialNum STRING(MAX)
) PRIMARY KEY (PartId);

-- Edge Tables for ex:hasPart
-- Note: Qualified cardinality restrictions (e.g., Bicycle has exactly 2 Wheels,
-- Car has exactly 4 Wheels and 1 Engine) cannot be enforced natively in Spanner DDL
-- and must be validated at the application layer or via database triggers.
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

-- ============================================================================
-- Logical Property Graph Schema (Spanner Graph / GQL)
-- ============================================================================

CREATE OR REPLACE PROPERTY GRAPH VehiclePartsGraph
  NODE TABLES (
    Bicycles
      DEFAULT LABEL OPTIONS (
        description = "A two-wheeled vehicle powered by pedals.",
        synonyms = ["bike", "cycle", "commuter", "wheeler"]
      ) NO PROPERTIES
      LABEL Bicycle PROPERTIES (VehicleId, ModelName)
      LABEL Vehicle PROPERTIES (VehicleId, ModelName),

    Cars
      DEFAULT LABEL OPTIONS (
        description = "A four-wheeled motor vehicle powered by an engine.",
        synonyms = ["automobile", "sedan", "auto", "motorcar"]
      ) NO PROPERTIES
      LABEL Car PROPERTIES (VehicleId, ModelName)
      LABEL Vehicle PROPERTIES (VehicleId, ModelName),

    Wheels
      DEFAULT LABEL OPTIONS (
        description = "A circular vehicle part that rotates to enable movement.",
        synonyms = ["tire", "rim", "roller", "disc"]
      ) NO PROPERTIES
      LABEL Wheel PROPERTIES (PartId, PartSerialNum)
      LABEL VehiclePart PROPERTIES (PartId, PartSerialNum),

    Engines
      DEFAULT LABEL OPTIONS (
        description = "A mechanical vehicle part that converts energy into motion.",
        synonyms = ["motor", "powerplant", "propulsion", "drivetrain"]
      ) NO PROPERTIES
      LABEL Engine PROPERTIES (PartId, PartSerialNum)
      LABEL VehiclePart PROPERTIES (PartId, PartSerialNum)
  )
  EDGE TABLES (
    BicycleWheels
      SOURCE KEY (VehicleId) REFERENCES Bicycles (VehicleId)
      DESTINATION KEY (PartId) REFERENCES Wheels (PartId)
      DEFAULT LABEL OPTIONS (
        description = "Associates a bicycle with its component wheel parts.",
        synonyms = ["includes", "contains", "uses", "mounts"]
      ) NO PROPERTIES
      LABEL HAS_PART NO PROPERTIES,

    CarWheels
      SOURCE KEY (VehicleId) REFERENCES Cars (VehicleId)
      DESTINATION KEY (PartId) REFERENCES Wheels (PartId)
      DEFAULT LABEL OPTIONS (
        description = "Associates a car with its component wheel parts.",
        synonyms = ["includes", "contains", "uses", "mounts"]
      ) NO PROPERTIES
      LABEL HAS_PART NO PROPERTIES,

    CarEngines
      SOURCE KEY (VehicleId) REFERENCES Cars (VehicleId)
      DESTINATION KEY (PartId) REFERENCES Engines (PartId)
      DEFAULT LABEL OPTIONS (
        description = "Associates a car with its component engine part.",
        synonyms = ["includes", "contains", "uses", "mounts"]
      ) NO PROPERTIES
      LABEL HAS_PART NO PROPERTIES
  );