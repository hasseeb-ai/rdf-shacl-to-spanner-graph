-- =============================================================================
-- Physical Relational Schema (Google Cloud Spanner GoogleSQL)
-- =============================================================================

CREATE TABLE Countries (
  IsoAlpha2Code STRING(2) NOT NULL,
  IsoAlpha3Code STRING(3) NOT NULL,
  CountryName STRING(MAX) NOT NULL,
  CONSTRAINT CK_Countries_IsoAlpha2Code_Pattern CHECK (REGEXP_CONTAINS(IsoAlpha2Code, r'^[A-Z]{2}$')),
  CONSTRAINT CK_Countries_IsoAlpha3Code_Pattern CHECK (REGEXP_CONTAINS(IsoAlpha3Code, r'^[A-Z]{3}$'))
) PRIMARY KEY (IsoAlpha2Code);

CREATE TABLE Facilities (
  FacilityId STRING(36) NOT NULL,
  FacilityName STRING(MAX) NOT NULL,
  LocatedInCountryCode STRING(2) NOT NULL,
  CONSTRAINT FK_Facilities_LocatedInCountry FOREIGN KEY (LocatedInCountryCode) REFERENCES Countries (IsoAlpha2Code)
) PRIMARY KEY (FacilityId);

CREATE TABLE Assets (
  AssetId STRING(36) NOT NULL,
  SerialNumber STRING(MAX) NOT NULL,
  HousedAtFacilityId STRING(36) NOT NULL,
  CONSTRAINT CK_Assets_SerialNumber_Pattern CHECK (REGEXP_CONTAINS(SerialNumber, r'^SN-[0-9]{5}$')),
  CONSTRAINT FK_Assets_HousedAt FOREIGN KEY (HousedAtFacilityId) REFERENCES Facilities (FacilityId)
) PRIMARY KEY (AssetId);

CREATE TABLE Inspections (
  InspectionId STRING(36) NOT NULL,
  InspectedTimeUtc TIMESTAMP NOT NULL,
  UtcOffsetMinutes INT64,
  Passed BOOL NOT NULL,
  InspectsAssetId STRING(36) NOT NULL,
  CONSTRAINT CK_Inspections_UtcOffsetMinutes_Range CHECK (UtcOffsetMinutes IS NULL OR (UtcOffsetMinutes >= -720 AND UtcOffsetMinutes <= 840)),
  CONSTRAINT FK_Inspections_InspectsAsset FOREIGN KEY (InspectsAssetId) REFERENCES Assets (AssetId)
) PRIMARY KEY (InspectionId);

-- =============================================================================
-- Logical Property Graph Schema (Spanner Graph DDL)
-- =============================================================================

CREATE OR REPLACE PROPERTY GRAPH AssetGraph
  NODE TABLES (
    Countries
      DEFAULT LABEL OPTIONS (
        description = "ISO 3166 sovereign country.",
        synonyms = ["nation", "state", "country", "territory"]
      ) NO PROPERTIES
      LABEL Country PROPERTIES (IsoAlpha2Code, IsoAlpha3Code, CountryName)
      LABEL Entity NO PROPERTIES,
    Facilities
      DEFAULT LABEL OPTIONS (
        description = "Industrial operating site or depot.",
        synonyms = ["site", "depot", "plant", "facility"]
      ) NO PROPERTIES
      LABEL Facility PROPERTIES (FacilityId, FacilityName, LocatedInCountryCode)
      LABEL Entity NO PROPERTIES,
    Assets
      DEFAULT LABEL OPTIONS (
        description = "Tracked physical machine or component.",
        synonyms = ["machine", "equipment", "component", "asset"]
      ) NO PROPERTIES
      LABEL Asset PROPERTIES (AssetId, SerialNumber, HousedAtFacilityId)
      LABEL Entity NO PROPERTIES,
    Inspections
      DEFAULT LABEL OPTIONS (
        description = "Scheduled safety or quality inspection performed on an asset.",
        synonyms = ["audit", "check", "review", "inspection"]
      ) NO PROPERTIES
      LABEL Inspection PROPERTIES (InspectionId, InspectedTimeUtc, UtcOffsetMinutes, Passed, InspectsAssetId)
      LABEL Event NO PROPERTIES
  )
  EDGE TABLES (
    Facilities AS FacilityLocatedInCountry
      SOURCE KEY (FacilityId) REFERENCES Facilities (FacilityId)
      DESTINATION KEY (LocatedInCountryCode) REFERENCES Countries (IsoAlpha2Code)
      DEFAULT LABEL OPTIONS (
        description = "Links a facility to the sovereign country in which it is located.",
        synonyms = ["located", "situated", "in", "country"]
      ) NO PROPERTIES
      LABEL LOCATED_IN_COUNTRY NO PROPERTIES,
    Assets AS AssetHousedAtFacility
      SOURCE KEY (AssetId) REFERENCES Assets (AssetId)
      DESTINATION KEY (HousedAtFacilityId) REFERENCES Facilities (FacilityId)
      DEFAULT LABEL OPTIONS (
        description = "Links an asset to the facility where it is housed.",
        synonyms = ["housed", "stored", "installed", "located"]
      ) NO PROPERTIES
      LABEL HOUSED_AT NO PROPERTIES,
    Inspections AS InspectionInspectsAsset
      SOURCE KEY (InspectionId) REFERENCES Inspections (InspectionId)
      DESTINATION KEY (InspectsAssetId) REFERENCES Assets (AssetId)
      DEFAULT LABEL OPTIONS (
        description = "Links an inspection event to the asset being inspected.",
        synonyms = ["inspects", "audits", "checks", "evaluates"]
      ) NO PROPERTIES
      LABEL INSPECTS_ASSET NO PROPERTIES
  );