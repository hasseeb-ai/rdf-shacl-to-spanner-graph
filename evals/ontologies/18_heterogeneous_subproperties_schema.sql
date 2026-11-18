-- =============================================================================
-- Google Cloud Spanner Physical Relational Schema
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
-- Google Cloud Spanner Property Graph Schema
-- =============================================================================

CREATE PROPERTY GRAPH ContainmentGraph
  NODE TABLES (
    Buildings
      KEY (BuildingId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a physical building structure within a spatial domain.",
        synonyms = ["structure", "facility", "edifice", "property"]
      ) NO PROPERTIES
      LABEL Building PROPERTIES (BuildingId, BuildingName)
      LABEL SpatialEntity NO PROPERTIES,
    Apartments
      KEY (ApartmentId)
      DEFAULT LABEL OPTIONS (
        description = "Represents an individual residential apartment unit located within a building.",
        synonyms = ["unit", "flat", "suite", "residence"]
      ) NO PROPERTIES
      LABEL Apartment PROPERTIES (ApartmentId, ApartmentNumber, LocatedOnFloor)
      LABEL SpatialEntity NO PROPERTIES,
    States
      KEY (StateId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a state or provincial administrative division.",
        synonyms = ["province", "region", "territory", "jurisdiction"]
      ) NO PROPERTIES
      LABEL State PROPERTIES (StateId, StateName)
      LABEL SpatialEntity NO PROPERTIES,
    Cities
      KEY (CityId)
      DEFAULT LABEL OPTIONS (
        description = "Represents an incorporated city or municipal spatial area.",
        synonyms = ["municipality", "town", "metro", "settlement"]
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
        description = "Relates a building to the apartment units contained within it.",
        synonyms = ["houses", "encloses", "includes"]
      ) NO PROPERTIES
      LABEL BUILDING_CONTAINS_APARTMENT NO PROPERTIES
      LABEL `CONTAINS` NO PROPERTIES,
    StateCities
      KEY (StateId, CityId)
      SOURCE KEY (StateId) REFERENCES States (StateId)
      DESTINATION KEY (CityId) REFERENCES Cities (CityId)
      DEFAULT LABEL OPTIONS (
        description = "Relates an administrative state to the cities within its jurisdiction.",
        synonyms = ["governs", "encompasses", "includes"]
      ) NO PROPERTIES
      LABEL STATE_CONTAINS_CITY NO PROPERTIES
      LABEL `CONTAINS` NO PROPERTIES
  );