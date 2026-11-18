-- =============================================================================
-- Google Cloud Spanner Physical Relational Schema
-- =============================================================================

CREATE TABLE Countries (
  CountryId STRING(36) NOT NULL
) PRIMARY KEY (CountryId);

CREATE TABLE Cities (
  CityId STRING(36) NOT NULL,
  CountryId STRING(36) NOT NULL,
  CONSTRAINT FK_Cities_Country FOREIGN KEY (CountryId) REFERENCES Countries (CountryId)
) PRIMARY KEY (CityId);

CREATE TABLE Organizations (
  OrgId STRING(36) NOT NULL
) PRIMARY KEY (OrgId);

CREATE TABLE Facilities (
  FacilityId STRING(36) NOT NULL,
  OrgId STRING(36) NOT NULL,
  CityId STRING(36) NOT NULL,
  CONSTRAINT FK_Facilities_Org FOREIGN KEY (OrgId) REFERENCES Organizations (OrgId),
  CONSTRAINT FK_Facilities_City FOREIGN KEY (CityId) REFERENCES Cities (CityId)
) PRIMARY KEY (FacilityId);

CREATE TABLE Persons (
  PersonId STRING(36) NOT NULL,
  FacilityId STRING(36) NOT NULL,
  CONSTRAINT FK_Persons_Facility FOREIGN KEY (FacilityId) REFERENCES Facilities (FacilityId)
) PRIMARY KEY (PersonId);

-- =============================================================================
-- Google Cloud Spanner Logical Property Graph Schema
-- Note: Property chain axioms (ex:employedByOrg, ex:facilityInCountry) are
-- evaluated dynamically via GQL multi-hop graph path queries.
-- =============================================================================

CREATE PROPERTY GRAPH PropChainGraph
  NODE TABLES (
    Persons
      KEY (PersonId)
      DEFAULT LABEL OPTIONS (
        description = "An individual person or employee in the organization.",
        synonyms = ["individual", "employee", "member", "worker"]
      ) NO PROPERTIES
      LABEL Person PROPERTIES (PersonId),

    Facilities
      KEY (FacilityId)
      DEFAULT LABEL OPTIONS (
        description = "A physical campus, building, or operational facility.",
        synonyms = ["campus", "building", "site", "location"]
      ) NO PROPERTIES
      LABEL Facility PROPERTIES (FacilityId),

    Organizations
      KEY (OrgId)
      DEFAULT LABEL OPTIONS (
        description = "A corporate entity or governing organization.",
        synonyms = ["company", "enterprise", "institution", "corporation"]
      ) NO PROPERTIES
      LABEL Organization PROPERTIES (OrgId),

    Cities
      KEY (CityId)
      DEFAULT LABEL OPTIONS (
        description = "A municipal urban area or city.",
        synonyms = ["municipality", "town", "metro", "urban"]
      ) NO PROPERTIES
      LABEL City PROPERTIES (CityId),

    Countries
      KEY (CountryId)
      DEFAULT LABEL OPTIONS (
        description = "A sovereign nation or country.",
        synonyms = ["nation", "state", "territory", "sovereignty"]
      ) NO PROPERTIES
      LABEL Country PROPERTIES (CountryId)
  )
  EDGE TABLES (
    Persons AS PersonWorksAtFacility
      KEY (PersonId)
      SOURCE KEY (PersonId) REFERENCES Persons (PersonId)
      DESTINATION KEY (FacilityId) REFERENCES Facilities (FacilityId)
      DEFAULT LABEL OPTIONS (
        description = "Specifies the physical facility where a person works.",
        synonyms = ["operates", "stationed", "assigned"]
      ) NO PROPERTIES
      LABEL WORKS_AT NO PROPERTIES,

    Facilities AS FacilityOfOrganization
      KEY (FacilityId)
      SOURCE KEY (FacilityId) REFERENCES Facilities (FacilityId)
      DESTINATION KEY (OrgId) REFERENCES Organizations (OrgId)
      DEFAULT LABEL OPTIONS (
        description = "Identifies the parent organization that owns or operates a facility.",
        synonyms = ["belongs", "owned", "affiliated"]
      ) NO PROPERTIES
      LABEL FACILITY_OF NO PROPERTIES,

    Facilities AS FacilityLocatedInCity
      KEY (FacilityId)
      SOURCE KEY (FacilityId) REFERENCES Facilities (FacilityId)
      DESTINATION KEY (CityId) REFERENCES Cities (CityId)
      DEFAULT LABEL OPTIONS (
        description = "Specifies the city in which a facility is situated.",
        synonyms = ["located", "situated", "based"]
      ) NO PROPERTIES
      LABEL LOCATED_IN_CITY NO PROPERTIES,

    Cities AS CityInCountry
      KEY (CityId)
      SOURCE KEY (CityId) REFERENCES Cities (CityId)
      DESTINATION KEY (CountryId) REFERENCES Countries (CountryId)
      DEFAULT LABEL OPTIONS (
        description = "Specifies the country encompassing a city.",
        synonyms = ["within", "inside", "bounded"]
      ) NO PROPERTIES
      LABEL IN_COUNTRY NO PROPERTIES
  );