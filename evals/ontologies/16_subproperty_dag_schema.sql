-- =============================================================================
-- GOOGLE CLOUD SPANNER PHYSICAL DDL
-- Table-Per-Concrete-Class schema with subproperty DAG relational tables
-- =============================================================================

CREATE TABLE Airports (
  AirportCode STRING(50) NOT NULL,
  AirportName STRING(MAX),
  CityServiced STRING(MAX)
) PRIMARY KEY (AirportCode);

CREATE TABLE AirportConnections (
  OriginAirportCode STRING(50) NOT NULL,
  DestinationAirportCode STRING(50) NOT NULL,
  CONSTRAINT FK_AirportConn_Origin FOREIGN KEY (OriginAirportCode) REFERENCES Airports (AirportCode),
  CONSTRAINT FK_AirportConn_Dest FOREIGN KEY (DestinationAirportCode) REFERENCES Airports (AirportCode)
) PRIMARY KEY (OriginAirportCode, DestinationAirportCode);

CREATE TABLE CommercialRoutes (
  OriginAirportCode STRING(50) NOT NULL,
  DestinationAirportCode STRING(50) NOT NULL,
  CONSTRAINT FK_CommRoute_Origin FOREIGN KEY (OriginAirportCode) REFERENCES Airports (AirportCode),
  CONSTRAINT FK_CommRoute_Dest FOREIGN KEY (DestinationAirportCode) REFERENCES Airports (AirportCode)
) PRIMARY KEY (OriginAirportCode, DestinationAirportCode);

CREATE TABLE DirectRoutes (
  OriginAirportCode STRING(50) NOT NULL,
  DestinationAirportCode STRING(50) NOT NULL,
  CONSTRAINT FK_DirectRoute_Origin FOREIGN KEY (OriginAirportCode) REFERENCES Airports (AirportCode),
  CONSTRAINT FK_DirectRoute_Dest FOREIGN KEY (DestinationAirportCode) REFERENCES Airports (AirportCode)
) PRIMARY KEY (OriginAirportCode, DestinationAirportCode);

CREATE TABLE DirectNonstopCommercialFlights (
  OriginAirportCode STRING(50) NOT NULL,
  DestinationAirportCode STRING(50) NOT NULL,
  CONSTRAINT FK_NonstopFlight_Origin FOREIGN KEY (OriginAirportCode) REFERENCES Airports (AirportCode),
  CONSTRAINT FK_NonstopFlight_Dest FOREIGN KEY (DestinationAirportCode) REFERENCES Airports (AirportCode)
) PRIMARY KEY (OriginAirportCode, DestinationAirportCode);

-- =============================================================================
-- GOOGLE CLOUD SPANNER PROPERTY GRAPH DDL
-- GQL Graph with Multi-Parent Subproperty DAG Multi-Label Accumulation
-- =============================================================================

CREATE OR REPLACE PROPERTY GRAPH AirportRouteGraph
  NODE TABLES (
    Airports
      KEY (AirportCode)
      DEFAULT LABEL OPTIONS (
        description = "An airport facility providing flight connections and transport services.",
        synonyms = ["aerodrome", "airfield", "terminal", "station"]
      ) NO PROPERTIES
      LABEL Airport PROPERTIES (AirportCode, AirportName, CityServiced)
  )
  EDGE TABLES (
    AirportConnections
      KEY (OriginAirportCode, DestinationAirportCode)
      SOURCE KEY (OriginAirportCode) REFERENCES Airports (AirportCode)
      DESTINATION KEY (DestinationAirportCode) REFERENCES Airports (AirportCode)
      DEFAULT LABEL OPTIONS (
        description = "Root transport connection connecting an origin airport to a destination airport.",
        synonyms = ["connects", "links", "routes", "joins"]
      ) NO PROPERTIES
      LABEL CONNECTS_TO NO PROPERTIES,

    CommercialRoutes
      KEY (OriginAirportCode, DestinationAirportCode)
      SOURCE KEY (OriginAirportCode) REFERENCES Airports (AirportCode)
      DESTINATION KEY (DestinationAirportCode) REFERENCES Airports (AirportCode)
      DEFAULT LABEL OPTIONS (
        description = "Commercial airline route operating between two airports.",
        synonyms = ["operates", "services", "flies"]
      ) NO PROPERTIES
      LABEL OPERATES_COMMERCIAL_ROUTE NO PROPERTIES
      LABEL CONNECTS_TO NO PROPERTIES,

    DirectRoutes
      KEY (OriginAirportCode, DestinationAirportCode)
      SOURCE KEY (OriginAirportCode) REFERENCES Airports (AirportCode)
      DESTINATION KEY (DestinationAirportCode) REFERENCES Airports (AirportCode)
      DEFAULT LABEL OPTIONS (
        description = "Direct flight route scheduled between two airports.",
        synonyms = ["schedules", "directs", "routes"]
      ) NO PROPERTIES
      LABEL SCHEDULES_DIRECT_ROUTE NO PROPERTIES
      LABEL CONNECTS_TO NO PROPERTIES,

    DirectNonstopCommercialFlights
      KEY (OriginAirportCode, DestinationAirportCode)
      SOURCE KEY (OriginAirportCode) REFERENCES Airports (AirportCode)
      DESTINATION KEY (DestinationAirportCode) REFERENCES Airports (AirportCode)
      DEFAULT LABEL OPTIONS (
        description = "Direct nonstop commercial flight connecting two airports inheriting from multiple route hierarchies.",
        synonyms = ["flies", "nonstop", "express"]
      ) NO PROPERTIES
      LABEL DIRECT_NONSTOP_COMMERCIAL_FLIGHT NO PROPERTIES
      LABEL OPERATES_COMMERCIAL_ROUTE NO PROPERTIES
      LABEL SCHEDULES_DIRECT_ROUTE NO PROPERTIES
      LABEL CONNECTS_TO NO PROPERTIES
  );