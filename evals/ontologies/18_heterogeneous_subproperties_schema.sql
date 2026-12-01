-- =============================================================================
-- Physical Relational Schema (Table-Per-Concrete-Class)
-- =============================================================================

CREATE TABLE Buildings (
  BuildingId STRING(MAX) NOT NULL,
  BuildingName STRING(MAX) NOT NULL
) PRIMARY KEY (BuildingId);

CREATE TABLE Apartments (
  ApartmentId STRING(MAX) NOT NULL,
  ApartmentNumber STRING(MAX) NOT NULL,
  LocatedOnFloor INT64 NOT NULL
) PRIMARY KEY (ApartmentId);

CREATE TABLE States (
  StateId STRING(MAX) NOT NULL,
  StateName STRING(MAX) NOT NULL
) PRIMARY KEY (StateId);

CREATE TABLE Cities (
  CityId STRING(MAX) NOT NULL,
  CityName STRING(MAX) NOT NULL,
  EstablishedDate DATE
) PRIMARY KEY (CityId);

-- =============================================================================
-- Relationship / Edge Tables
-- =============================================================================

CREATE TABLE BuildingApartments (
  BuildingId STRING(MAX) NOT NULL,
  ApartmentId STRING(MAX) NOT NULL,
  CONSTRAINT FK_BuildingApartments_Building FOREIGN KEY (BuildingId) REFERENCES Buildings (BuildingId),
  CONSTRAINT FK_BuildingApartments_Apartment FOREIGN KEY (ApartmentId) REFERENCES Apartments (ApartmentId)
) PRIMARY KEY (BuildingId, ApartmentId);

CREATE TABLE StateCities (
  StateId STRING(MAX) NOT NULL,
  CityId STRING(MAX) NOT NULL,
  CONSTRAINT FK_StateCities_State FOREIGN KEY (StateId) REFERENCES States (StateId),
  CONSTRAINT FK_StateCities_City FOREIGN KEY (CityId) REFERENCES Cities (CityId)
) PRIMARY KEY (StateId, CityId);

-- =============================================================================
-- Logical Property Graph Schema
-- =============================================================================

CREATE OR REPLACE PROPERTY GRAPH ContainmentGraph
  NODE TABLES (
    Buildings
      KEY (BuildingId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a physical building structure.",
        synonyms = ["building", "structure", "edifice"]
      ) NO PROPERTIES
      LABEL Building PROPERTIES (BuildingId, BuildingName)
      LABEL SpatialEntity NO PROPERTIES,
    Apartments
      KEY (ApartmentId)
      DEFAULT LABEL OPTIONS (
        description = "Represents an individual apartment unit within a building.",
        synonyms = ["apartment", "unit", "flat", "suite"]
      ) NO PROPERTIES
      LABEL Apartment PROPERTIES (ApartmentId, ApartmentNumber, LocatedOnFloor)
      LABEL SpatialEntity NO PROPERTIES,
    States
      KEY (StateId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a state or province administrative region.",
        synonyms = ["state", "province", "region", "territory"]
      ) NO PROPERTIES
      LABEL State PROPERTIES (StateId, StateName)
      LABEL SpatialEntity NO PROPERTIES,
    Cities
      KEY (CityId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a city or municipality.",
        synonyms = ["city", "municipality", "town", "metropolis"]
      ) NO PROPERTIES
      LABEL City PROPERTIES (CityId, CityName, EstablishedDate)
      LABEL SpatialEntity NO PROPERTIES
  )
  EDGE TABLES (
    BuildingApartments
      KEY (BuildingId, ApartmentId)
      SOURCE KEY (BuildingId) REFERENCES Buildings (BuildingId)
      DESTINATION KEY (ApartmentId) REFERENCES Apartments (ApartmentId)
      DEFAULT LABEL OPTIONS (
        description = "Relates a building to an apartment located within it.",
        synonyms = ["contains", "houses", "includes", "holds"]
      ) NO PROPERTIES
      LABEL BUILDING_CONTAINS_APARTMENT NO PROPERTIES
      LABEL `CONTAINS` NO PROPERTIES,
    StateCities
      KEY (StateId, CityId)
      SOURCE KEY (StateId) REFERENCES States (StateId)
      DESTINATION KEY (CityId) REFERENCES Cities (CityId)
      DEFAULT LABEL OPTIONS (
        description = "Relates a state or province to a city located within it.",
        synonyms = ["contains", "encompasses", "includes", "governs"]
      ) NO PROPERTIES
      LABEL STATE_CONTAINS_CITY NO PROPERTIES
      LABEL `CONTAINS` NO PROPERTIES
  );