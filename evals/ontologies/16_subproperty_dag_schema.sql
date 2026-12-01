-- ============================================================================
-- Physical Relational Schema (GoogleSQL)
-- ============================================================================

CREATE TABLE Airports (
  AirportId STRING(36) NOT NULL,
  AirportCode STRING(MAX),
  AirportName STRING(MAX),
  CityServiced STRING(MAX)
) PRIMARY KEY (AirportId);

CREATE TABLE AirportConnectsTo (
  FromAirportId STRING(36) NOT NULL,
  ToAirportId STRING(36) NOT NULL,
  CONSTRAINT FK_ConnectsTo_From FOREIGN KEY (FromAirportId) REFERENCES Airports (AirportId),
  CONSTRAINT FK_ConnectsTo_To FOREIGN KEY (ToAirportId) REFERENCES Airports (AirportId)
) PRIMARY KEY (FromAirportId, ToAirportId);

CREATE TABLE AirportOperatesCommercialRoute (
  FromAirportId STRING(36) NOT NULL,
  ToAirportId STRING(36) NOT NULL,
  CONSTRAINT FK_OperatesCommercialRoute_From FOREIGN KEY (FromAirportId) REFERENCES Airports (AirportId),
  CONSTRAINT FK_OperatesCommercialRoute_To FOREIGN KEY (ToAirportId) REFERENCES Airports (AirportId)
) PRIMARY KEY (FromAirportId, ToAirportId);

CREATE TABLE AirportSchedulesDirectRoute (
  FromAirportId STRING(36) NOT NULL,
  ToAirportId STRING(36) NOT NULL,
  CONSTRAINT FK_SchedulesDirectRoute_From FOREIGN KEY (FromAirportId) REFERENCES Airports (AirportId),
  CONSTRAINT FK_SchedulesDirectRoute_To FOREIGN KEY (ToAirportId) REFERENCES Airports (AirportId)
) PRIMARY KEY (FromAirportId, ToAirportId);

CREATE TABLE AirportDirectNonstopCommercialFlight (
  FromAirportId STRING(36) NOT NULL,
  ToAirportId STRING(36) NOT NULL,
  CONSTRAINT FK_DirectNonstopCommercialFlight_From FOREIGN KEY (FromAirportId) REFERENCES Airports (AirportId),
  CONSTRAINT FK_DirectNonstopCommercialFlight_To FOREIGN KEY (ToAirportId) REFERENCES Airports (AirportId)
) PRIMARY KEY (FromAirportId, ToAirportId);

-- ============================================================================
-- Logical Property Graph Schema (Spanner Graph)
-- ============================================================================

CREATE OR REPLACE PROPERTY GRAPH SubpropDagGraph
  NODE TABLES (
    Airports
      KEY (AirportId)
      DEFAULT LABEL OPTIONS (
        description = "Represents an airport facility servicing commercial and direct flight routes.",
        synonyms = ["airport", "airfield", "hub", "terminal"]
      ) NO PROPERTIES
      LABEL Airport PROPERTIES (AirportId, AirportCode, AirportName, CityServiced)
  )
  EDGE TABLES (
    AirportConnectsTo
      KEY (FromAirportId, ToAirportId)
      SOURCE KEY (FromAirportId) REFERENCES Airports (AirportId)
      DESTINATION KEY (ToAirportId) REFERENCES Airports (AirportId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a root route connection between two airports.",
        synonyms = ["connects", "links", "routes"]
      ) NO PROPERTIES
      LABEL CONNECTS_TO NO PROPERTIES,

    AirportOperatesCommercialRoute
      KEY (FromAirportId, ToAirportId)
      SOURCE KEY (FromAirportId) REFERENCES Airports (AirportId)
      DESTINATION KEY (ToAirportId) REFERENCES Airports (AirportId)
      DEFAULT LABEL OPTIONS (
        description = "Represents an operated commercial route between two airports.",
        synonyms = ["operates", "services", "flies"]
      ) NO PROPERTIES
      LABEL OPERATES_COMMERCIAL_ROUTE NO PROPERTIES
      LABEL CONNECTS_TO NO PROPERTIES,

    AirportSchedulesDirectRoute
      KEY (FromAirportId, ToAirportId)
      SOURCE KEY (FromAirportId) REFERENCES Airports (AirportId)
      DESTINATION KEY (ToAirportId) REFERENCES Airports (AirportId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a scheduled direct route between two airports.",
        synonyms = ["schedules", "plans", "directs"]
      ) NO PROPERTIES
      LABEL SCHEDULES_DIRECT_ROUTE NO PROPERTIES
      LABEL CONNECTS_TO NO PROPERTIES,

    AirportDirectNonstopCommercialFlight
      KEY (FromAirportId, ToAirportId)
      SOURCE KEY (FromAirportId) REFERENCES Airports (AirportId)
      DESTINATION KEY (ToAirportId) REFERENCES Airports (AirportId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a direct nonstop commercial flight inheriting from both commercial and direct route hierarchies.",
        synonyms = ["nonstop", "direct", "commercial", "flight"]
      ) NO PROPERTIES
      LABEL DIRECT_NONSTOP_COMMERCIAL_FLIGHT NO PROPERTIES
      LABEL OPERATES_COMMERCIAL_ROUTE NO PROPERTIES
      LABEL SCHEDULES_DIRECT_ROUTE NO PROPERTIES
      LABEL CONNECTS_TO NO PROPERTIES
  );