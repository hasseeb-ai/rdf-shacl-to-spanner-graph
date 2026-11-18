-- =============================================================================
-- GOOGLE CLOUD SPANNER PHYSICAL RELATIONAL SCHEMA
-- =============================================================================

-- Concrete Table: City Zones (Subclass of SpatialEntity)
CREATE TABLE CityZones (
  CityZoneId STRING(36) NOT NULL,
  SpatialName STRING(MAX),
  ParentSpatialEntityId STRING(36)
) PRIMARY KEY (CityZoneId);

-- Concrete Table: Smart Buildings (Subclass of SpatialEntity)
CREATE TABLE SmartBuildings (
  BuildingId STRING(36) NOT NULL,
  SpatialName STRING(MAX),
  ParentSpatialEntityId STRING(36)
) PRIMARY KEY (BuildingId);

-- Concrete Table: Maintenance Jobs
CREATE TABLE MaintenanceJobs (
  JobId STRING(36) NOT NULL,
  JobStatus STRING(MAX)
) PRIMARY KEY (JobId);

-- Concrete Table: Telemetry Observations
-- Implements equivalent class 'AnomalousReading' via a STORED generated column
CREATE TABLE TelemetryObservations (
  ObservationId STRING(36) NOT NULL,
  ReadingValue NUMERIC,
  ReadingTimestamp TIMESTAMP,
  IsAnomalousReading BOOL AS (ReadingValue > 100.00) STORED
) PRIMARY KEY (ObservationId);

-- Concrete Table: Gateway Nodes (Subclass of IotDevice)
CREATE TABLE GatewayNodes (
  GatewayNodeId STRING(36) NOT NULL,
  MacAddress STRING(MAX) NOT NULL,
  InstalledInBuildingId STRING(36),
  MaintenanceJobId STRING(36),
  CONSTRAINT FK_Gateway_Building FOREIGN KEY (InstalledInBuildingId) REFERENCES SmartBuildings (BuildingId),
  CONSTRAINT FK_Gateway_Job FOREIGN KEY (MaintenanceJobId) REFERENCES MaintenanceJobs (JobId)
) PRIMARY KEY (GatewayNodeId);

-- Concrete Table: Temperature Sensors (Subclass of Sensor -> IotDevice)
CREATE TABLE TemperatureSensors (
  SensorId STRING(36) NOT NULL,
  MacAddress STRING(MAX) NOT NULL,
  RegisteredToGatewayId STRING(36) NOT NULL,
  InstalledInBuildingId STRING(36),
  MaintenanceJobId STRING(36),
  TelemetryObservationId STRING(36),
  CONSTRAINT FK_TempSensor_Gateway FOREIGN KEY (RegisteredToGatewayId) REFERENCES GatewayNodes (GatewayNodeId),
  CONSTRAINT FK_TempSensor_Building FOREIGN KEY (InstalledInBuildingId) REFERENCES SmartBuildings (BuildingId),
  CONSTRAINT FK_TempSensor_Job FOREIGN KEY (MaintenanceJobId) REFERENCES MaintenanceJobs (JobId),
  CONSTRAINT FK_TempSensor_Observation FOREIGN KEY (TelemetryObservationId) REFERENCES TelemetryObservations (ObservationId)
) PRIMARY KEY (SensorId);

-- Concrete Table: Energy Sensors (Subclass of Sensor -> IotDevice)
CREATE TABLE EnergySensors (
  SensorId STRING(36) NOT NULL,
  MacAddress STRING(MAX) NOT NULL,
  RegisteredToGatewayId STRING(36) NOT NULL,
  InstalledInBuildingId STRING(36),
  MaintenanceJobId STRING(36),
  TelemetryObservationId STRING(36),
  CONSTRAINT FK_EnergySensor_Gateway FOREIGN KEY (RegisteredToGatewayId) REFERENCES GatewayNodes (GatewayNodeId),
  CONSTRAINT FK_EnergySensor_Building FOREIGN KEY (InstalledInBuildingId) REFERENCES SmartBuildings (BuildingId),
  CONSTRAINT FK_EnergySensor_Job FOREIGN KEY (MaintenanceJobId) REFERENCES MaintenanceJobs (JobId),
  CONSTRAINT FK_EnergySensor_Observation FOREIGN KEY (TelemetryObservationId) REFERENCES TelemetryObservations (ObservationId)
) PRIMARY KEY (SensorId);

-- Relational Junction Table: Spatial Containment (Transitive Hierarchy)
CREATE TABLE SpatialContainments (
  ChildSpatialEntityId STRING(36) NOT NULL,
  ParentSpatialEntityId STRING(36) NOT NULL
) PRIMARY KEY (ChildSpatialEntityId, ParentSpatialEntityId);

-- Relational Junction Table: Symmetric Microgrid Interconnections
CREATE TABLE BuildingMicrogridShares (
  BuildingId STRING(36) NOT NULL,
  SharedBuildingId STRING(36) NOT NULL,
  CONSTRAINT FK_Microgrid_Source FOREIGN KEY (BuildingId) REFERENCES SmartBuildings (BuildingId),
  CONSTRAINT FK_Microgrid_Target FOREIGN KEY (SharedBuildingId) REFERENCES SmartBuildings (BuildingId)
) PRIMARY KEY (BuildingId, SharedBuildingId);

-- =============================================================================
-- GOOGLE CLOUD SPANNER PROPERTY GRAPH SCHEMA
-- =============================================================================

CREATE PROPERTY GRAPH SmartCityGraph
  NODE TABLES (
    -- Node Table: CityZones
    CityZones
      KEY (CityZoneId)
      DEFAULT LABEL OPTIONS (
        description = "A designated urban zone or geographical sector within the smart city.",
        synonyms = ["zone", "district", "sector", "area", "region"]
      ) NO PROPERTIES
      LABEL CityZone PROPERTIES (CityZoneId, SpatialName)
      LABEL SpatialEntity PROPERTIES (SpatialName),

    -- Node Table: SmartBuildings
    SmartBuildings
      KEY (BuildingId)
      DEFAULT LABEL OPTIONS (
        description = "A connected smart building equipped with telemetry, microgrids, and IoT hardware.",
        synonyms = ["building", "facility", "structure", "premise"]
      ) NO PROPERTIES
      LABEL SmartBuilding PROPERTIES (BuildingId, SpatialName)
      LABEL SpatialEntity PROPERTIES (SpatialName),

    -- Node Table: MaintenanceJobs
    MaintenanceJobs
      KEY (JobId)
      DEFAULT LABEL OPTIONS (
        description = "An operational service ticket or maintenance task assigned to IoT equipment.",
        synonyms = ["job", "ticket", "task", "workorder", "repair"]
      ) NO PROPERTIES
      LABEL MaintenanceJob PROPERTIES (JobId, JobStatus),

    -- Node Table: TelemetryObservations
    TelemetryObservations
      KEY (ObservationId)
      DEFAULT LABEL OPTIONS (
        description = "A metric reading recorded by an IoT sensor, flagged if values exceed normal thresholds.",
        synonyms = ["reading", "measurement", "observation", "telemetry", "metric"]
      ) NO PROPERTIES
      LABEL TelemetryObservation PROPERTIES (ObservationId, ReadingValue, ReadingTimestamp, IsAnomalousReading)
      LABEL AnomalousReading PROPERTIES (ObservationId, ReadingValue, ReadingTimestamp, IsAnomalousReading),

    -- Node Table: GatewayNodes
    GatewayNodes
      KEY (GatewayNodeId)
      DEFAULT LABEL OPTIONS (
        description = "An edge gateway hub aggregating sensor communication within a facility.",
        synonyms = ["gateway", "hub", "concentrator", "router"]
      ) NO PROPERTIES
      LABEL GatewayNode PROPERTIES (GatewayNodeId, MacAddress)
      LABEL IotDevice PROPERTIES (MacAddress),

    -- Node Table: TemperatureSensors
    TemperatureSensors
      KEY (SensorId)
      DEFAULT LABEL OPTIONS (
        description = "A telemetry device monitoring environmental temperature in smart infrastructure.",
        synonyms = ["thermometer", "thermostat", "sensor", "probe"]
      ) NO PROPERTIES
      LABEL TemperatureSensor PROPERTIES (SensorId, MacAddress)
      LABEL Sensor PROPERTIES (SensorId, MacAddress)
      LABEL IotDevice PROPERTIES (MacAddress),

    -- Node Table: EnergySensors
    EnergySensors
      KEY (SensorId)
      DEFAULT LABEL OPTIONS (
        description = "A telemetry device measuring electrical consumption and power metrics.",
        synonyms = ["powermeter", "meter", "sensor", "ammeter"]
      ) NO PROPERTIES
      LABEL EnergySensor PROPERTIES (SensorId, MacAddress)
      LABEL Sensor PROPERTIES (SensorId, MacAddress)
      LABEL IotDevice PROPERTIES (MacAddress)
  )
  EDGE TABLES (
    -- Edge Table: TemperatureSensor -> GatewayNode (registeredToGateway)
    TemperatureSensors AS TempSensorRegisteredToGateway
      KEY (SensorId, RegisteredToGatewayId)
      SOURCE KEY (SensorId) REFERENCES TemperatureSensors (SensorId)
      DESTINATION KEY (RegisteredToGatewayId) REFERENCES GatewayNodes (GatewayNodeId)
      DEFAULT LABEL OPTIONS (
        description = "Associates a temperature sensor with its communication gateway node.",
        synonyms = ["registers", "connects", "links"]
      ) NO PROPERTIES
      LABEL REGISTERED_TO_GATEWAY NO PROPERTIES,

    -- Edge Table: EnergySensor -> GatewayNode (registeredToGateway)
    EnergySensors AS EnergySensorRegisteredToGateway
      KEY (SensorId, RegisteredToGatewayId)
      SOURCE KEY (SensorId) REFERENCES EnergySensors (SensorId)
      DESTINATION KEY (RegisteredToGatewayId) REFERENCES GatewayNodes (GatewayNodeId)
      DEFAULT LABEL OPTIONS (
        description = "Associates an energy sensor with its communication gateway node.",
        synonyms = ["registers", "connects", "links"]
      ) NO PROPERTIES
      LABEL REGISTERED_TO_GATEWAY NO PROPERTIES,

    -- Edge Table: GatewayNode -> SmartBuilding (installedInBuilding)
    GatewayNodes AS GatewayInstalledInBuilding
      KEY (GatewayNodeId, InstalledInBuildingId)
      SOURCE KEY (GatewayNodeId) REFERENCES GatewayNodes (GatewayNodeId)
      DESTINATION KEY (InstalledInBuildingId) REFERENCES SmartBuildings (BuildingId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates the physical smart building hosting a gateway node.",
        synonyms = ["located", "placed", "housed"]
      ) NO PROPERTIES
      LABEL INSTALLED_IN_BUILDING NO PROPERTIES,

    -- Edge Table: TemperatureSensor -> SmartBuilding (installedInBuilding)
    TemperatureSensors AS TempSensorInstalledInBuilding
      KEY (SensorId, InstalledInBuildingId)
      SOURCE KEY (SensorId) REFERENCES TemperatureSensors (SensorId)
      DESTINATION KEY (InstalledInBuildingId) REFERENCES SmartBuildings (BuildingId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates the physical smart building hosting a temperature sensor.",
        synonyms = ["located", "placed", "housed"]
      ) NO PROPERTIES
      LABEL INSTALLED_IN_BUILDING NO PROPERTIES,

    -- Edge Table: EnergySensor -> SmartBuilding (installedInBuilding)
    EnergySensors AS EnergySensorInstalledInBuilding
      KEY (SensorId, InstalledInBuildingId)
      SOURCE KEY (SensorId) REFERENCES EnergySensors (SensorId)
      DESTINATION KEY (InstalledInBuildingId) REFERENCES SmartBuildings (BuildingId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates the physical smart building hosting an energy sensor.",
        synonyms = ["located", "placed", "housed"]
      ) NO PROPERTIES
      LABEL INSTALLED_IN_BUILDING NO PROPERTIES,

    -- Edge Table: TemperatureSensor -> TelemetryObservation (recordedObservation)
    TemperatureSensors AS TempSensorRecordedObservation
      KEY (SensorId, TelemetryObservationId)
      SOURCE KEY (SensorId) REFERENCES TemperatureSensors (SensorId)
      DESTINATION KEY (TelemetryObservationId) REFERENCES TelemetryObservations (ObservationId)
      DEFAULT LABEL OPTIONS (
        description = "Links a temperature sensor to an emitted telemetry reading record.",
        synonyms = ["records", "emits", "captures", "produces"]
      ) NO PROPERTIES
      LABEL RECORDED_OBSERVATION NO PROPERTIES,

    -- Edge Table: EnergySensor -> TelemetryObservation (recordedObservation)
    EnergySensors AS EnergySensorRecordedObservation
      KEY (SensorId, TelemetryObservationId)
      SOURCE KEY (SensorId) REFERENCES EnergySensors (SensorId)
      DESTINATION KEY (TelemetryObservationId) REFERENCES TelemetryObservations (ObservationId)
      DEFAULT LABEL OPTIONS (
        description = "Links an energy sensor to an emitted telemetry reading record.",
        synonyms = ["records", "emits", "captures", "produces"]
      ) NO PROPERTIES
      LABEL RECORDED_OBSERVATION NO PROPERTIES,

    -- Edge Table: GatewayNode -> MaintenanceJob (hasMaintenanceJob)
    GatewayNodes AS GatewayHasMaintenanceJob
      KEY (GatewayNodeId, MaintenanceJobId)
      SOURCE KEY (GatewayNodeId) REFERENCES GatewayNodes (GatewayNodeId)
      DESTINATION KEY (MaintenanceJobId) REFERENCES MaintenanceJobs (JobId)
      DEFAULT LABEL OPTIONS (
        description = "Assigns a service or maintenance work order to a gateway device.",
        synonyms = ["assigned", "servicing", "maintains"]
      ) NO PROPERTIES
      LABEL HAS_MAINTENANCE_JOB NO PROPERTIES,

    -- Edge Table: TemperatureSensor -> MaintenanceJob (hasMaintenanceJob)
    TemperatureSensors AS TempSensorHasMaintenanceJob
      KEY (SensorId, MaintenanceJobId)
      SOURCE KEY (SensorId) REFERENCES TemperatureSensors (SensorId)
      DESTINATION KEY (MaintenanceJobId) REFERENCES MaintenanceJobs (JobId)
      DEFAULT LABEL OPTIONS (
        description = "Assigns a service or maintenance work order to a temperature sensor.",
        synonyms = ["assigned", "servicing", "maintains"]
      ) NO PROPERTIES
      LABEL HAS_MAINTENANCE_JOB NO PROPERTIES,

    -- Edge Table: EnergySensor -> MaintenanceJob (hasMaintenanceJob)
    EnergySensors AS EnergySensorHasMaintenanceJob
      KEY (SensorId, MaintenanceJobId)
      SOURCE KEY (SensorId) REFERENCES EnergySensors (SensorId)
      DESTINATION KEY (MaintenanceJobId) REFERENCES MaintenanceJobs (JobId)
      DEFAULT LABEL OPTIONS (
        description = "Assigns a service or maintenance work order to an energy sensor.",
        synonyms = ["assigned", "servicing", "maintains"]
      ) NO PROPERTIES
      LABEL HAS_MAINTENANCE_JOB NO PROPERTIES,

    -- Edge Table: SmartBuilding -> SmartBuilding (sharesMicrogridWith, Symmetric)
    BuildingMicrogridShares
      KEY (BuildingId, SharedBuildingId)
      SOURCE KEY (BuildingId) REFERENCES SmartBuildings (BuildingId)
      DESTINATION KEY (SharedBuildingId) REFERENCES SmartBuildings (BuildingId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a symmetric power sharing connection between two smart buildings.",
        synonyms = ["shares", "interconnects", "powers", "supplies"]
      ) NO PROPERTIES
      LABEL SHARES_MICROGRID_WITH NO PROPERTIES,

    -- Edge Table: Forward Spatial Containment (containedIn)
    SpatialContainments AS SpatialEntityContainedIn
      KEY (ChildSpatialEntityId, ParentSpatialEntityId)
      SOURCE KEY (ChildSpatialEntityId) REFERENCES SmartBuildings (BuildingId)
      DESTINATION KEY (ParentSpatialEntityId) REFERENCES CityZones (CityZoneId)
      DEFAULT LABEL OPTIONS (
        description = "Represents hierarchical spatial containment of a structure within a zone.",
        synonyms = ["inside", "within", "enclosed"]
      ) NO PROPERTIES
      LABEL CONTAINED_IN NO PROPERTIES,

    -- Edge Table: Inverse Spatial Containment (containsSpace inverseOf containedIn)
    SpatialContainments AS SpatialEntityContainsSpace
      KEY (ParentSpatialEntityId, ChildSpatialEntityId)
      SOURCE KEY (ParentSpatialEntityId) REFERENCES CityZones (CityZoneId)
      DESTINATION KEY (ChildSpatialEntityId) REFERENCES SmartBuildings (BuildingId)
      DEFAULT LABEL OPTIONS (
        description = "Represents the inverse containment of a smart building inside an urban zone.",
        synonyms = ["contains", "encloses", "encompasses"]
      ) NO PROPERTIES
      LABEL `CONTAINS` NO PROPERTIES
      LABEL CONTAINS_SPACE NO PROPERTIES
  );