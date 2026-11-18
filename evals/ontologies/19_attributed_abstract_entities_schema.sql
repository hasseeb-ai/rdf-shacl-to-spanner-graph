-- =============================================================================
-- Google Cloud Spanner Physical Relational Schema
-- Architecture: Table-Per-Concrete-Class with Flattened Top-Down Inheritance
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

-- Relational Edge Table for Building -> Apartment containment
CREATE TABLE BuildingApartments (
  BuildingId STRING(MAX) NOT NULL,
  ApartmentId STRING(MAX) NOT NULL,
  CONSTRAINT FK_BuildingApartments_Building FOREIGN KEY (BuildingId) REFERENCES Buildings (SpatialEntityId),
  CONSTRAINT FK_BuildingApartments_Apartment FOREIGN KEY (ApartmentId) REFERENCES Apartments (SpatialEntityId)
) PRIMARY KEY (BuildingId, ApartmentId);

-- Relational Edge Table for State -> City containment
CREATE TABLE StateCities (
  StateId STRING(MAX) NOT NULL,
  CityId STRING(MAX) NOT NULL,
  CONSTRAINT FK_StateCities_State FOREIGN KEY (StateId) REFERENCES States (SpatialEntityId),
  CONSTRAINT FK_StateCities_City FOREIGN KEY (CityId) REFERENCES Cities (SpatialEntityId)
) PRIMARY KEY (StateId, CityId);

-- =============================================================================
-- Google Cloud Spanner Property Graph Schema
-- Compliant with GoogleSQL/GQL multi-label inheritance and uniform signatures
-- =============================================================================

CREATE OR REPLACE PROPERTY GRAPH SpatialGraph
  NODE TABLES (
    Buildings
      KEY (SpatialEntityId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a physical building structure inheriting universal spatial attributes.",
        synonyms = ["building", "structure", "facility", "edifice"]
      ) NO PROPERTIES
      LABEL Building PROPERTIES (SpatialEntityId, DisplayName, BuildingCode)
      LABEL SpatialEntity PROPERTIES (SpatialEntityId, DisplayName),

    Apartments
      KEY (SpatialEntityId)
      DEFAULT LABEL OPTIONS (
        description = "Represents an individual residential or commercial unit within a building.",
        synonyms = ["apartment", "unit", "flat", "suite"]
      ) NO PROPERTIES
      LABEL Apartment PROPERTIES (SpatialEntityId, DisplayName, UnitNumber, FloorNumber)
      LABEL SpatialEntity PROPERTIES (SpatialEntityId, DisplayName),

    States
      KEY (SpatialEntityId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a primary sub-national geopolitical division or province.",
        synonyms = ["state", "province", "territory", "region"]
      ) NO PROPERTIES
      LABEL State PROPERTIES (SpatialEntityId, DisplayName, StateCode)
      LABEL SpatialEntity PROPERTIES (SpatialEntityId, DisplayName),

    Cities
      KEY (SpatialEntityId)
      DEFAULT LABEL OPTIONS (
        description = "Represents an incorporated urban municipality or population center.",
        synonyms = ["city", "municipality", "town", "metro"]
      ) NO PROPERTIES
      LABEL City PROPERTIES (SpatialEntityId, DisplayName, PostalCode, PopulationCount)
      LABEL SpatialEntity PROPERTIES (SpatialEntityId, DisplayName)
  )
  EDGE TABLES (
    BuildingApartments
      KEY (BuildingId, ApartmentId)
      SOURCE KEY (BuildingId) REFERENCES Buildings (SpatialEntityId)
      DESTINATION KEY (ApartmentId) REFERENCES Apartments (SpatialEntityId)
      DEFAULT LABEL OPTIONS (
        description = "Represents the spatial containment relationship of an apartment inside a building.",
        synonyms = ["contains", "houses", "includes", "encloses"]
      ) NO PROPERTIES
      LABEL BUILDING_CONTAINS_APARTMENT NO PROPERTIES
      LABEL `CONTAINS` NO PROPERTIES,

    StateCities
      KEY (StateId, CityId)
      SOURCE KEY (StateId) REFERENCES States (SpatialEntityId)
      DESTINATION KEY (CityId) REFERENCES Cities (SpatialEntityId)
      DEFAULT LABEL OPTIONS (
        description = "Represents the geopolitical containment relationship of a city inside a state.",
        synonyms = ["contains", "encompasses", "includes", "governs"]
      ) NO PROPERTIES
      LABEL STATE_CONTAINS_CITY NO PROPERTIES
      LABEL `CONTAINS` NO PROPERTIES
  );