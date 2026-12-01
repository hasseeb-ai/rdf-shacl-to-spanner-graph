-- =============================================================================
-- 1. Physical Relational Schema (Table-Per-Concrete-Class)
-- =============================================================================

CREATE TABLE Buildings (
  SpatialEntityId STRING(MAX) NOT NULL,
  DisplayName STRING(MAX) NOT NULL,
  BuildingCode STRING(MAX) NOT NULL
) PRIMARY KEY (SpatialEntityId);

CREATE TABLE Apartments (
  SpatialEntityId STRING(MAX) NOT NULL,
  DisplayName STRING(MAX) NOT NULL,
  UnitNumber STRING(MAX) NOT NULL,
  FloorNumber INT64 NOT NULL
) PRIMARY KEY (SpatialEntityId);

CREATE TABLE States (
  SpatialEntityId STRING(MAX) NOT NULL,
  DisplayName STRING(MAX) NOT NULL,
  StateCode STRING(MAX) NOT NULL
) PRIMARY KEY (SpatialEntityId);

CREATE TABLE Cities (
  SpatialEntityId STRING(MAX) NOT NULL,
  DisplayName STRING(MAX) NOT NULL,
  PostalCode STRING(MAX) NOT NULL,
  PopulationCount INT64
) PRIMARY KEY (SpatialEntityId);

-- Relationship Edge Tables
CREATE TABLE BuildingApartments (
  BuildingId STRING(MAX) NOT NULL,
  ApartmentId STRING(MAX) NOT NULL,
  CONSTRAINT FK_BuildingApartments_Building FOREIGN KEY (BuildingId) REFERENCES Buildings (SpatialEntityId),
  CONSTRAINT FK_BuildingApartments_Apartment FOREIGN KEY (ApartmentId) REFERENCES Apartments (SpatialEntityId)
) PRIMARY KEY (BuildingId, ApartmentId);

CREATE TABLE StateCities (
  StateId STRING(MAX) NOT NULL,
  CityId STRING(MAX) NOT NULL,
  CONSTRAINT FK_StateCities_State FOREIGN KEY (StateId) REFERENCES States (SpatialEntityId),
  CONSTRAINT FK_StateCities_City FOREIGN KEY (CityId) REFERENCES Cities (SpatialEntityId)
) PRIMARY KEY (StateId, CityId);

-- =============================================================================
-- 2. Logical Property Graph Schema
-- =============================================================================

CREATE OR REPLACE PROPERTY GRAPH SpatialGraph
  NODE TABLES (
    Buildings
      DEFAULT LABEL OPTIONS (
        description = "Represents a physical building structure.",
        synonyms = ["building", "structure", "edifice", "property"]
      ) NO PROPERTIES
      LABEL Building PROPERTIES (SpatialEntityId, DisplayName, BuildingCode)
      LABEL SpatialEntity PROPERTIES (SpatialEntityId, DisplayName),
    Apartments
      DEFAULT LABEL OPTIONS (
        description = "Represents an individual apartment unit within a building.",
        synonyms = ["apartment", "unit", "flat", "suite"]
      ) NO PROPERTIES
      LABEL Apartment PROPERTIES (SpatialEntityId, DisplayName, UnitNumber, FloorNumber)
      LABEL SpatialEntity PROPERTIES (SpatialEntityId, DisplayName),
    States
      DEFAULT LABEL OPTIONS (
        description = "Represents a state or province administrative region.",
        synonyms = ["state", "province", "region", "territory"]
      ) NO PROPERTIES
      LABEL State PROPERTIES (SpatialEntityId, DisplayName, StateCode)
      LABEL SpatialEntity PROPERTIES (SpatialEntityId, DisplayName),
    Cities
      DEFAULT LABEL OPTIONS (
        description = "Represents a city or municipality within a state.",
        synonyms = ["city", "municipality", "town", "locality"]
      ) NO PROPERTIES
      LABEL City PROPERTIES (SpatialEntityId, DisplayName, PostalCode, PopulationCount)
      LABEL SpatialEntity PROPERTIES (SpatialEntityId, DisplayName)
  )
  EDGE TABLES (
    BuildingApartments
      SOURCE KEY (BuildingId) REFERENCES Buildings (SpatialEntityId)
      DESTINATION KEY (ApartmentId) REFERENCES Apartments (SpatialEntityId)
      DEFAULT LABEL OPTIONS (
        description = "Relates a building to an apartment unit contained within it.",
        synonyms = ["contains", "houses", "includes", "holds"]
      ) NO PROPERTIES
      LABEL BUILDING_CONTAINS_APARTMENT NO PROPERTIES
      LABEL `CONTAINS` NO PROPERTIES,
    StateCities
      SOURCE KEY (StateId) REFERENCES States (SpatialEntityId)
      DESTINATION KEY (CityId) REFERENCES Cities (SpatialEntityId)
      DEFAULT LABEL OPTIONS (
        description = "Relates a state or province to a city contained within it.",
        synonyms = ["contains", "encompasses", "includes", "governs"]
      ) NO PROPERTIES
      LABEL STATE_CONTAINS_CITY NO PROPERTIES
      LABEL `CONTAINS` NO PROPERTIES
  );