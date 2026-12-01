-- =============================================================================
-- 1. PHYSICAL RELATIONAL SCHEMA (Table-Per-Concrete-Class)
-- =============================================================================

CREATE TABLE CityZones (
  CityZoneId STRING(36) NOT NULL,
  SpatialName STRING(MAX),
  ContainedInSpatialEntityId STRING(36) -- Polymorphic reference to CityZones or SmartBuildings
) PRIMARY KEY (CityZoneId);

CREATE TABLE SmartBuildings (
  SmartBuildingId STRING(36) NOT NULL,
  SpatialName STRING(MAX),
  ContainedInSpatialEntityId STRING(36), -- Polymorphic reference to CityZones or SmartBuildings
  SharesMicrogridWithBuildingId STRING(36),
  CONSTRAINT FK_SmartBuildings_SharesMicrogrid FOREIGN KEY (SharesMicrogridWithBuildingId) REFERENCES SmartBuildings (SmartBuildingId)
) PRIMARY KEY (SmartBuildingId);

CREATE TABLE MaintenanceJobs (
  MaintenanceJobId STRING(36) NOT NULL,
  JobId STRING(MAX),
  JobStatus STRING(MAX)
) PRIMARY KEY (MaintenanceJobId);

CREATE TABLE TelemetryObservations (
  TelemetryObservationId STRING(36) NOT NULL,
  ReadingValue NUMERIC,
  ReadingTimestamp TIMESTAMP,
  IsAnomalousReading BOOL AS (ReadingValue > 100.00) STORED
) PRIMARY KEY (TelemetryObservationId);

CREATE TABLE GatewayNodes (
  GatewayNodeId STRING(36) NOT NULL,
  MacAddress STRING(MAX) NOT NULL,
  InstalledInBuildingId STRING(36),
  HasMaintenanceJobId STRING(36),
  CONSTRAINT FK_GatewayNodes_Building FOREIGN KEY (InstalledInBuildingId) REFERENCES SmartBuildings (SmartBuildingId),
  CONSTRAINT FK_GatewayNodes_MaintenanceJob FOREIGN KEY (HasMaintenanceJobId) REFERENCES MaintenanceJobs (MaintenanceJobId)
) PRIMARY KEY (GatewayNodeId);

CREATE TABLE TemperatureSensors (
  TemperatureSensorId STRING(36) NOT NULL,
  MacAddress STRING(MAX) NOT NULL,
  InstalledInBuildingId STRING(36),
  HasMaintenanceJobId STRING(36),
  RegisteredToGatewayId STRING(36) NOT NULL,
  RecordedObservationId STRING(36),
  CONSTRAINT FK_TemperatureSensors_Building FOREIGN KEY (InstalledInBuildingId) REFERENCES SmartBuildings (SmartBuildingId),
  CONSTRAINT FK_TemperatureSensors_MaintenanceJob FOREIGN KEY (HasMaintenanceJobId) REFERENCES MaintenanceJobs (MaintenanceJobId),
  CONSTRAINT FK_TemperatureSensors_Gateway FOREIGN KEY (RegisteredToGatewayId) REFERENCES GatewayNodes (GatewayNodeId),
  CONSTRAINT FK_TemperatureSensors_Observation FOREIGN KEY (RecordedObservationId) REFERENCES TelemetryObservations (TelemetryObservationId)
) PRIMARY KEY (TemperatureSensorId);

CREATE TABLE EnergySensors (
  EnergySensorId STRING(36) NOT NULL,
  MacAddress STRING(MAX) NOT NULL,
  InstalledInBuildingId STRING(36),
  HasMaintenanceJobId STRING(36),
  RegisteredToGatewayId STRING(36) NOT NULL,
  RecordedObservationId STRING(36),
  CONSTRAINT FK_EnergySensors_Building FOREIGN KEY (InstalledInBuildingId) REFERENCES SmartBuildings (SmartBuildingId),
  CONSTRAINT FK_EnergySensors_MaintenanceJob FOREIGN KEY (HasMaintenanceJobId) REFERENCES MaintenanceJobs (MaintenanceJobId),
  CONSTRAINT FK_EnergySensors_Gateway FOREIGN KEY (RegisteredToGatewayId) REFERENCES GatewayNodes (GatewayNodeId),
  CONSTRAINT FK_EnergySensors_Observation FOREIGN KEY (RecordedObservationId) REFERENCES TelemetryObservations (TelemetryObservationId)
) PRIMARY KEY (EnergySensorId);

-- =============================================================================
-- 2. LOGICAL PROPERTY GRAPH SCHEMA
-- =============================================================================

CREATE OR REPLACE PROPERTY GRAPH SmartCityGraph
  NODE TABLES (
    CityZones
      DEFAULT LABEL OPTIONS (
        description = "Represents a geographic city zone or district within the smart city.",
        synonyms = ["zone", "district", "sector", "area"]
      ) NO PROPERTIES
      LABEL CityZone PROPERTIES (CityZoneId, SpatialName, ContainedInSpatialEntityId)
      LABEL SpatialEntity PROPERTIES (SpatialName),

    SmartBuildings
      DEFAULT LABEL OPTIONS (
        description = "Represents a smart building equipped with IoT infrastructure and microgrid connections.",
        synonyms = ["building", "structure", "facility", "edifice"]
      ) NO PROPERTIES
      LABEL SmartBuilding PROPERTIES (SmartBuildingId, SpatialName, ContainedInSpatialEntityId, SharesMicrogridWithBuildingId)
      LABEL SpatialEntity PROPERTIES (SpatialName),

    GatewayNodes
      DEFAULT LABEL OPTIONS (
        description = "Represents an IoT gateway node that aggregates and routes telemetry from sensors.",
        synonyms = ["gateway", "hub", "router", "concentrator"]
      ) NO PROPERTIES
      LABEL GatewayNode PROPERTIES (GatewayNodeId, MacAddress, InstalledInBuildingId, HasMaintenanceJobId)
      LABEL IotDevice PROPERTIES (MacAddress),

    TemperatureSensors
      DEFAULT LABEL OPTIONS (
        description = "Represents an IoT sensor that measures ambient or equipment temperature.",
        synonyms = ["thermometer", "thermostat", "probe", "sensor"]
      ) NO PROPERTIES
      LABEL TemperatureSensor PROPERTIES (TemperatureSensorId, MacAddress, InstalledInBuildingId, HasMaintenanceJobId, RegisteredToGatewayId, RecordedObservationId)
      LABEL Sensor PROPERTIES (MacAddress, RegisteredToGatewayId)
      LABEL IotDevice PROPERTIES (MacAddress),

    EnergySensors
      DEFAULT LABEL OPTIONS (
        description = "Represents an IoT sensor that measures electrical energy consumption or generation.",
        synonyms = ["meter", "monitor", "sensor", "wattmeter"]
      ) NO PROPERTIES
      LABEL EnergySensor PROPERTIES (EnergySensorId, MacAddress, InstalledInBuildingId, HasMaintenanceJobId, RegisteredToGatewayId, RecordedObservationId)
      LABEL Sensor PROPERTIES (MacAddress, RegisteredToGatewayId)
      LABEL IotDevice PROPERTIES (MacAddress),

    TelemetryObservations
      DEFAULT LABEL OPTIONS (
        description = "Represents a time-stamped telemetry measurement recorded by a sensor.",
        synonyms = ["observation", "reading", "measurement", "telemetry"]
      ) NO PROPERTIES
      LABEL TelemetryObservation PROPERTIES (TelemetryObservationId, ReadingValue, ReadingTimestamp, IsAnomalousReading),

    MaintenanceJobs
      DEFAULT LABEL OPTIONS (
        description = "Represents a scheduled or active maintenance service job for an IoT device.",
        synonyms = ["job", "ticket", "workorder", "maintenance"]
      ) NO PROPERTIES
      LABEL MaintenanceJob PROPERTIES (MaintenanceJobId, JobId, JobStatus)
  )
  EDGE TABLES (
    -- Transitive containment: containedIn (and inverse containsSpace)
    CityZones AS CityZoneContainedInCityZone
      SOURCE KEY (CityZoneId) REFERENCES CityZones (CityZoneId)
      DESTINATION KEY (ContainedInSpatialEntityId) REFERENCES CityZones (CityZoneId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates that a city zone is spatially contained within another city zone.",
        synonyms = ["within", "inside", "nested", "belongs"]
      ) NO PROPERTIES
      LABEL CONTAINED_IN NO PROPERTIES,

    CityZones AS CityZoneContainsCityZone
      SOURCE KEY (ContainedInSpatialEntityId) REFERENCES CityZones (CityZoneId)
      DESTINATION KEY (CityZoneId) REFERENCES CityZones (CityZoneId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates that a city zone spatially contains another city zone.",
        synonyms = ["contains", "encloses", "includes", "holds"]
      ) NO PROPERTIES
      LABEL CONTAINS_SPACE NO PROPERTIES,

    CityZones AS CityZoneContainedInBuilding
      SOURCE KEY (CityZoneId) REFERENCES CityZones (CityZoneId)
      DESTINATION KEY (ContainedInSpatialEntityId) REFERENCES SmartBuildings (SmartBuildingId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates that a city zone is spatially contained within a smart building.",
        synonyms = ["within", "inside", "nested", "belongs"]
      ) NO PROPERTIES
      LABEL CONTAINED_IN NO PROPERTIES,

    CityZones AS BuildingContainsCityZone
      SOURCE KEY (ContainedInSpatialEntityId) REFERENCES SmartBuildings (SmartBuildingId)
      DESTINATION KEY (CityZoneId) REFERENCES CityZones (CityZoneId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates that a smart building spatially contains a city zone.",
        synonyms = ["contains", "encloses", "includes", "holds"]
      ) NO PROPERTIES
      LABEL CONTAINS_SPACE NO PROPERTIES,

    SmartBuildings AS BuildingContainedInCityZone
      SOURCE KEY (SmartBuildingId) REFERENCES SmartBuildings (SmartBuildingId)
      DESTINATION KEY (ContainedInSpatialEntityId) REFERENCES CityZones (CityZoneId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates that a smart building is located within a city zone.",
        synonyms = ["within", "inside", "located", "belongs"]
      ) NO PROPERTIES
      LABEL CONTAINED_IN NO PROPERTIES,

    SmartBuildings AS CityZoneContainsBuilding
      SOURCE KEY (ContainedInSpatialEntityId) REFERENCES CityZones (CityZoneId)
      DESTINATION KEY (SmartBuildingId) REFERENCES SmartBuildings (SmartBuildingId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates that a city zone contains a smart building.",
        synonyms = ["contains", "encloses", "includes", "hosts"]
      ) NO PROPERTIES
      LABEL CONTAINS_SPACE NO PROPERTIES,

    SmartBuildings AS BuildingContainedInBuilding
      SOURCE KEY (SmartBuildingId) REFERENCES SmartBuildings (SmartBuildingId)
      DESTINATION KEY (ContainedInSpatialEntityId) REFERENCES SmartBuildings (SmartBuildingId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates that a smart building is spatially contained within another smart building.",
        synonyms = ["within", "inside", "nested", "belongs"]
      ) NO PROPERTIES
      LABEL CONTAINED_IN NO PROPERTIES,

    SmartBuildings AS BuildingContainsBuilding
      SOURCE KEY (ContainedInSpatialEntityId) REFERENCES SmartBuildings (SmartBuildingId)
      DESTINATION KEY (SmartBuildingId) REFERENCES SmartBuildings (SmartBuildingId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates that a smart building spatially contains another smart building.",
        synonyms = ["contains", "encloses", "includes", "holds"]
      ) NO PROPERTIES
      LABEL CONTAINS_SPACE NO PROPERTIES,

    -- Symmetric microgrid interconnection
    SmartBuildings AS BuildingSharesMicrogrid
      SOURCE KEY (SmartBuildingId) REFERENCES SmartBuildings (SmartBuildingId)
      DESTINATION KEY (SharesMicrogridWithBuildingId) REFERENCES SmartBuildings (SmartBuildingId)
      DEFAULT LABEL OPTIONS (
        description = "Connects smart buildings that share a local electrical microgrid.",
        synonyms = ["shares", "interconnects", "links", "grid"]
      ) NO PROPERTIES
      LABEL SHARES_MICROGRID_WITH NO PROPERTIES,

    -- installedInBuilding
    GatewayNodes AS GatewayInstalledInBuilding
      SOURCE KEY (GatewayNodeId) REFERENCES GatewayNodes (GatewayNodeId)
      DESTINATION KEY (InstalledInBuildingId) REFERENCES SmartBuildings (SmartBuildingId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates the smart building where a gateway node is installed.",
        synonyms = ["installed", "located", "mounted", "deployed"]
      ) NO PROPERTIES
      LABEL INSTALLED_IN_BUILDING NO PROPERTIES,

    TemperatureSensors AS TempSensorInstalledInBuilding
      SOURCE KEY (TemperatureSensorId) REFERENCES TemperatureSensors (TemperatureSensorId)
      DESTINATION KEY (InstalledInBuildingId) REFERENCES SmartBuildings (SmartBuildingId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates the smart building where a temperature sensor is installed.",
        synonyms = ["installed", "located", "mounted", "deployed"]
      ) NO PROPERTIES
      LABEL INSTALLED_IN_BUILDING NO PROPERTIES,

    EnergySensors AS EnergySensorInstalledInBuilding
      SOURCE KEY (EnergySensorId) REFERENCES EnergySensors (EnergySensorId)
      DESTINATION KEY (InstalledInBuildingId) REFERENCES SmartBuildings (SmartBuildingId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates the smart building where an energy sensor is installed.",
        synonyms = ["installed", "located", "mounted", "deployed"]
      ) NO PROPERTIES
      LABEL INSTALLED_IN_BUILDING NO PROPERTIES,

    -- hasMaintenanceJob
    GatewayNodes AS GatewayHasMaintenanceJob
      SOURCE KEY (GatewayNodeId) REFERENCES GatewayNodes (GatewayNodeId)
      DESTINATION KEY (HasMaintenanceJobId) REFERENCES MaintenanceJobs (MaintenanceJobId)
      DEFAULT LABEL OPTIONS (
        description = "Links a gateway node to an associated maintenance job.",
        synonyms = ["serviced", "maintained", "repaired", "ticketed"]
      ) NO PROPERTIES
      LABEL HAS_MAINTENANCE_JOB NO PROPERTIES,

    TemperatureSensors AS TempSensorHasMaintenanceJob
      SOURCE KEY (TemperatureSensorId) REFERENCES TemperatureSensors (TemperatureSensorId)
      DESTINATION KEY (HasMaintenanceJobId) REFERENCES MaintenanceJobs (MaintenanceJobId)
      DEFAULT LABEL OPTIONS (
        description = "Links a temperature sensor to an associated maintenance job.",
        synonyms = ["serviced", "maintained", "repaired", "ticketed"]
      ) NO PROPERTIES
      LABEL HAS_MAINTENANCE_JOB NO PROPERTIES,

    EnergySensors AS EnergySensorHasMaintenanceJob
      SOURCE KEY (EnergySensorId) REFERENCES EnergySensors (EnergySensorId)
      DESTINATION KEY (HasMaintenanceJobId) REFERENCES MaintenanceJobs (MaintenanceJobId)
      DEFAULT LABEL OPTIONS (
        description = "Links an energy sensor to an associated maintenance job.",
        synonyms = ["serviced", "maintained", "repaired", "ticketed"]
      ) NO PROPERTIES
      LABEL HAS_MAINTENANCE_JOB NO PROPERTIES,

    -- registeredToGateway
    TemperatureSensors AS TempSensorRegisteredToGateway
      SOURCE KEY (TemperatureSensorId) REFERENCES TemperatureSensors (TemperatureSensorId)
      DESTINATION KEY (RegisteredToGatewayId) REFERENCES GatewayNodes (GatewayNodeId)
      DEFAULT LABEL OPTIONS (
        description = "Connects a temperature sensor to the gateway node it is registered with.",
        synonyms = ["registered", "connected", "paired", "reports"]
      ) NO PROPERTIES
      LABEL REGISTERED_TO_GATEWAY NO PROPERTIES,

    EnergySensors AS EnergySensorRegisteredToGateway
      SOURCE KEY (EnergySensorId) REFERENCES EnergySensors (EnergySensorId)
      DESTINATION KEY (RegisteredToGatewayId) REFERENCES GatewayNodes (GatewayNodeId)
      DEFAULT LABEL OPTIONS (
        description = "Connects an energy sensor to the gateway node it is registered with.",
        synonyms = ["registered", "connected", "paired", "reports"]
      ) NO PROPERTIES
      LABEL REGISTERED_TO_GATEWAY NO PROPERTIES,

    -- recordedObservation
    TemperatureSensors AS TempSensorRecordedObservation
      SOURCE KEY (TemperatureSensorId) REFERENCES TemperatureSensors (TemperatureSensorId)
      DESTINATION KEY (RecordedObservationId) REFERENCES TelemetryObservations (TelemetryObservationId)
      DEFAULT LABEL OPTIONS (
        description = "Links a temperature sensor to a telemetry observation it recorded.",
        synonyms = ["recorded", "measured", "observed", "emitted"]
      ) NO PROPERTIES
      LABEL RECORDED_OBSERVATION NO PROPERTIES,

    EnergySensors AS EnergySensorRecordedObservation
      SOURCE KEY (EnergySensorId) REFERENCES EnergySensors (EnergySensorId)
      DESTINATION KEY (RecordedObservationId) REFERENCES TelemetryObservations (TelemetryObservationId)
      DEFAULT LABEL OPTIONS (
        description = "Links an energy sensor to a telemetry observation it recorded.",
        synonyms = ["recorded", "measured", "observed", "emitted"]
      ) NO PROPERTIES
      LABEL RECORDED_OBSERVATION NO PROPERTIES
  );