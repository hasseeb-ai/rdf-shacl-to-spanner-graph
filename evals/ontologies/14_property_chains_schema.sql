-- ============================================================================
-- Physical Relational Schema (Table-Per-Concrete-Class)
-- ============================================================================

CREATE TABLE Persons (
  PersonId STRING(36) NOT NULL
) PRIMARY KEY (PersonId);

CREATE TABLE Facilities (
  FacilityId STRING(36) NOT NULL
) PRIMARY KEY (FacilityId);

CREATE TABLE Organizations (
  OrgId STRING(36) NOT NULL
) PRIMARY KEY (OrgId);

CREATE TABLE Cities (
  CityId STRING(36) NOT NULL
) PRIMARY KEY (CityId);

CREATE TABLE Countries (
  CountryId STRING(36) NOT NULL
) PRIMARY KEY (CountryId);

-- Object Property Edge Tables

CREATE TABLE PersonWorksAtFacilities (
  PersonId STRING(36) NOT NULL,
  FacilityId STRING(36) NOT NULL,
  CONSTRAINT FK_PersonWorksAt_Person FOREIGN KEY (PersonId) REFERENCES Persons (PersonId),
  CONSTRAINT FK_PersonWorksAt_Facility FOREIGN KEY (FacilityId) REFERENCES Facilities (FacilityId)
) PRIMARY KEY (PersonId, FacilityId);

CREATE TABLE FacilityOfOrganizations (
  FacilityId STRING(36) NOT NULL,
  OrgId STRING(36) NOT NULL,
  CONSTRAINT FK_FacilityOf_Facility FOREIGN KEY (FacilityId) REFERENCES Facilities (FacilityId),
  CONSTRAINT FK_FacilityOf_Org FOREIGN KEY (OrgId) REFERENCES Organizations (OrgId)
) PRIMARY KEY (FacilityId, OrgId);

CREATE TABLE FacilityLocatedInCities (
  FacilityId STRING(36) NOT NULL,
  CityId STRING(36) NOT NULL,
  CONSTRAINT FK_FacilityLocated_Facility FOREIGN KEY (FacilityId) REFERENCES Facilities (FacilityId),
  CONSTRAINT FK_FacilityLocated_City FOREIGN KEY (CityId) REFERENCES Cities (CityId)
) PRIMARY KEY (FacilityId, CityId);

CREATE TABLE CityInCountries (
  CityId STRING(36) NOT NULL,
  CountryId STRING(36) NOT NULL,
  CONSTRAINT FK_CityIn_City FOREIGN KEY (CityId) REFERENCES Cities (CityId),
  CONSTRAINT FK_CityIn_Country FOREIGN KEY (CountryId) REFERENCES Countries (CountryId)
) PRIMARY KEY (CityId, CountryId);

-- ============================================================================
-- Logical Property Graph Schema
-- ============================================================================

CREATE OR REPLACE PROPERTY GRAPH PropertyChainGraph
  NODE TABLES (
    Persons
      KEY (PersonId)
      DEFAULT LABEL OPTIONS (
        description = "Represents an individual person.",
        synonyms = ["individual", "employee", "worker", "human"]
      ) NO PROPERTIES
      LABEL Person PROPERTIES (PersonId),

    Facilities
      KEY (FacilityId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a physical facility or campus.",
        synonyms = ["campus", "site", "building", "workplace"]
      ) NO PROPERTIES
      LABEL Facility PROPERTIES (FacilityId),

    Organizations
      KEY (OrgId)
      DEFAULT LABEL OPTIONS (
        description = "Represents an organization or company.",
        synonyms = ["company", "enterprise", "employer", "firm"]
      ) NO PROPERTIES
      LABEL Organization PROPERTIES (OrgId),

    Cities
      KEY (CityId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a city.",
        synonyms = ["municipality", "town", "urban", "metropolis"]
      ) NO PROPERTIES
      LABEL City PROPERTIES (CityId),

    Countries
      KEY (CountryId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a country or nation.",
        synonyms = ["nation", "state", "territory", "sovereign"]
      ) NO PROPERTIES
      LABEL Country PROPERTIES (CountryId)
  )
  EDGE TABLES (
    PersonWorksAtFacilities
      KEY (PersonId, FacilityId)
      SOURCE KEY (PersonId) REFERENCES Persons (PersonId)
      DESTINATION KEY (FacilityId) REFERENCES Facilities (FacilityId)
      DEFAULT LABEL OPTIONS (
        description = "Links a person to the facility where they work.",
        synonyms = ["works", "occupies", "attends", "stationed"]
      ) NO PROPERTIES
      LABEL WORKS_AT NO PROPERTIES,

    FacilityOfOrganizations
      KEY (FacilityId, OrgId)
      SOURCE KEY (FacilityId) REFERENCES Facilities (FacilityId)
      DESTINATION KEY (OrgId) REFERENCES Organizations (OrgId)
      DEFAULT LABEL OPTIONS (
        description = "Links a facility to the organization that owns or operates it.",
        synonyms = ["belongs", "operated", "owned", "affiliated"]
      ) NO PROPERTIES
      LABEL FACILITY_OF NO PROPERTIES,

    FacilityLocatedInCities
      KEY (FacilityId, CityId)
      SOURCE KEY (FacilityId) REFERENCES Facilities (FacilityId)
      DESTINATION KEY (CityId) REFERENCES Cities (CityId)
      DEFAULT LABEL OPTIONS (
        description = "Links a facility to the city in which it is located.",
        synonyms = ["located", "situated", "placed", "based"]
      ) NO PROPERTIES
      LABEL LOCATED_IN_CITY NO PROPERTIES,

    CityInCountries
      KEY (CityId, CountryId)
      SOURCE KEY (CityId) REFERENCES Cities (CityId)
      DESTINATION KEY (CountryId) REFERENCES Countries (CountryId)
      DEFAULT LABEL OPTIONS (
        description = "Links a city to the country in which it is located.",
        synonyms = ["within", "inside", "part", "located"]
      ) NO PROPERTIES
      LABEL IN_COUNTRY NO PROPERTIES
  );

-- ============================================================================
-- Non-Translatable OWL Capabilities (Property Chain Axioms)
-- ============================================================================
-- 1. ex:employedByOrg (owl:propertyChainAxiom ( ex:worksAt ex:facilityOf )):
--    Not materialized as a physical FK. Evaluate dynamically via GQL:
--    MATCH (p:Person)-[:WORKS_AT]->(:Facility)-[:FACILITY_OF]->(o:Organization)
--
-- 2. ex:facilityInCountry (owl:propertyChainAxiom ( ex:locatedInCity ex:inCountry )):
--    Not materialized as a physical FK. Evaluate dynamically via GQL:
--    MATCH (f:Facility)-[:LOCATED_IN_CITY]->(:City)-[:IN_COUNTRY]->(c:Country)