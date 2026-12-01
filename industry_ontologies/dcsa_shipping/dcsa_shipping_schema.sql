-- ============================================================================
-- 1. PHYSICAL RELATIONAL SCHEMA (GoogleSQL / Cloud Spanner)
-- ============================================================================

CREATE TABLE BillsOfLading (
  BillOfLadingId STRING(36) NOT NULL,
  BolNumber STRING(MAX)
) PRIMARY KEY (BillOfLadingId);

CREATE TABLE Containers (
  ContainerId STRING(36) NOT NULL,
  ContainerNumber STRING(MAX) NOT NULL
) PRIMARY KEY (ContainerId);

CREATE TABLE Bookings (
  BookingId STRING(36) NOT NULL,
  BookingReference STRING(MAX),
  BillOfLadingId STRING(36),
  ContainerId STRING(36),
  CONSTRAINT FK_Bookings_BillOfLading FOREIGN KEY (BillOfLadingId) REFERENCES BillsOfLading (BillOfLadingId),
  CONSTRAINT FK_Bookings_Container FOREIGN KEY (ContainerId) REFERENCES Containers (ContainerId)
) PRIMARY KEY (BookingId);

CREATE TABLE Vessels (
  VesselId STRING(36) NOT NULL,
  VesselImo INT64,
  VesselName STRING(MAX),
  AllianceVesselId STRING(36),
  CONSTRAINT FK_Vessels_AllianceVessel FOREIGN KEY (AllianceVesselId) REFERENCES Vessels (VesselId)
) PRIMARY KEY (VesselId);

CREATE TABLE Facilities (
  FacilityId STRING(36) NOT NULL,
  UnLocode STRING(MAX)
) PRIMARY KEY (FacilityId);

CREATE TABLE TransportCalls (
  TransportCallId STRING(36) NOT NULL,
  LocationId STRING(36),
  VesselId STRING(36) NOT NULL,
  NextTransportCallId STRING(36),
  CONSTRAINT FK_TransportCalls_Location FOREIGN KEY (LocationId) REFERENCES Facilities (FacilityId),
  CONSTRAINT FK_TransportCalls_Vessel FOREIGN KEY (VesselId) REFERENCES Vessels (VesselId),
  CONSTRAINT FK_TransportCalls_NextLeg FOREIGN KEY (NextTransportCallId) REFERENCES TransportCalls (TransportCallId)
) PRIMARY KEY (TransportCallId);

CREATE TABLE EquipmentEvents (
  EquipmentEventId STRING(36) NOT NULL,
  EventClassifier STRING(MAX),
  EventDateTime TIMESTAMP,
  IsActiveContainerEvent BOOL AS (EventClassifier = 'ACTUAL') STORED,
  LocationId STRING(36),
  ContainerId STRING(36),
  CONSTRAINT FK_EquipmentEvents_Location FOREIGN KEY (LocationId) REFERENCES Facilities (FacilityId),
  CONSTRAINT FK_EquipmentEvents_Container FOREIGN KEY (ContainerId) REFERENCES Containers (ContainerId)
) PRIMARY KEY (EquipmentEventId);

CREATE TABLE TransportEvents (
  TransportEventId STRING(36) NOT NULL,
  EventClassifier STRING(MAX),
  EventDateTime TIMESTAMP,
  LocationId STRING(36),
  CONSTRAINT FK_TransportEvents_Location FOREIGN KEY (LocationId) REFERENCES Facilities (FacilityId)
) PRIMARY KEY (TransportEventId);

CREATE TABLE ShipmentEvents (
  ShipmentEventId STRING(36) NOT NULL,
  EventClassifier STRING(MAX),
  EventDateTime TIMESTAMP,
  LocationId STRING(36),
  CONSTRAINT FK_ShipmentEvents_Location FOREIGN KEY (LocationId) REFERENCES Facilities (FacilityId)
) PRIMARY KEY (ShipmentEventId);

-- ============================================================================
-- 2. LOGICAL PROPERTY GRAPH SCHEMA (Spanner Graph)
-- ============================================================================

CREATE OR REPLACE PROPERTY GRAPH DcsaShippingGraph
  NODE TABLES (
    Bookings
      KEY (BookingId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a container shipping booking.",
        synonyms = ["reservation", "order", "booking"]
      ) NO PROPERTIES
      LABEL Booking PROPERTIES (BookingId, BookingReference),

    BillsOfLading
      KEY (BillOfLadingId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a Bill of Lading document for cargo shipment.",
        synonyms = ["document", "bol", "waybill", "manifest"]
      ) NO PROPERTIES
      LABEL BillOfLading PROPERTIES (BillOfLadingId, BolNumber),

    Containers
      KEY (ContainerId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a physical shipping container.",
        synonyms = ["box", "unit", "equipment", "container"]
      ) NO PROPERTIES
      LABEL Container PROPERTIES (ContainerId, ContainerNumber),

    Vessels
      KEY (VesselId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a maritime cargo vessel.",
        synonyms = ["ship", "carrier", "boat", "vessel"]
      ) NO PROPERTIES
      LABEL Vessel PROPERTIES (VesselId, VesselImo, VesselName),

    Facilities
      KEY (FacilityId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a physical logistics facility or port location.",
        synonyms = ["port", "terminal", "depot", "facility", "location"]
      ) NO PROPERTIES
      LABEL Facility PROPERTIES (FacilityId, UnLocode)
      LABEL Location PROPERTIES (UnLocode),

    TransportCalls
      KEY (TransportCallId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a vessel port call or logistics transport leg.",
        synonyms = ["portcall", "stop", "leg", "visit"]
      ) NO PROPERTIES
      LABEL TransportCall PROPERTIES (TransportCallId),

    EquipmentEvents
      KEY (EquipmentEventId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a tracking event related to container equipment.",
        synonyms = ["telemetry", "milestone", "scan", "event"]
      ) NO PROPERTIES
      LABEL EquipmentEvent PROPERTIES (EquipmentEventId, EventClassifier, EventDateTime, IsActiveContainerEvent)
      LABEL Event PROPERTIES (EventClassifier, EventDateTime),

    TransportEvents
      KEY (TransportEventId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a tracking event related to vessel transport.",
        synonyms = ["movement", "milestone", "schedule", "event"]
      ) NO PROPERTIES
      LABEL TransportEvent PROPERTIES (TransportEventId, EventClassifier, EventDateTime)
      LABEL Event PROPERTIES (EventClassifier, EventDateTime),

    ShipmentEvents
      KEY (ShipmentEventId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a tracking event related to a shipment.",
        synonyms = ["status", "milestone", "update", "event"]
      ) NO PROPERTIES
      LABEL ShipmentEvent PROPERTIES (ShipmentEventId, EventClassifier, EventDateTime)
      LABEL Event PROPERTIES (EventClassifier, EventDateTime)
  )
  EDGE TABLES (
    Bookings AS BookingAssociatedWithBL
      SOURCE KEY (BookingId) REFERENCES Bookings (BookingId)
      DESTINATION KEY (BillOfLadingId) REFERENCES BillsOfLading (BillOfLadingId)
      DEFAULT LABEL OPTIONS (
        description = "Associates a booking with its Bill of Lading.",
        synonyms = ["references", "documents", "links"]
      ) NO PROPERTIES
      LABEL ASSOCIATED_WITH_BL NO PROPERTIES,

    Bookings AS BookingHasContainer
      SOURCE KEY (BookingId) REFERENCES Bookings (BookingId)
      DESTINATION KEY (ContainerId) REFERENCES Containers (ContainerId)
      DEFAULT LABEL OPTIONS (
        description = "Links a booking to an assigned shipping container.",
        synonyms = ["includes", "assigns", "reserves"]
      ) NO PROPERTIES
      LABEL BOOKING_HAS_CONTAINER NO PROPERTIES,

    Bookings AS ContainerLinkedToBooking
      SOURCE KEY (ContainerId) REFERENCES Containers (ContainerId)
      DESTINATION KEY (BookingId) REFERENCES Bookings (BookingId)
      DEFAULT LABEL OPTIONS (
        description = "Links a shipping container back to its booking.",
        synonyms = ["assigned", "booked", "belongs"]
      ) NO PROPERTIES
      LABEL CONTAINER_LINKED_TO_BOOKING NO PROPERTIES,

    EquipmentEvents AS EquipmentEventAtLocation
      SOURCE KEY (EquipmentEventId) REFERENCES EquipmentEvents (EquipmentEventId)
      DESTINATION KEY (LocationId) REFERENCES Facilities (FacilityId)
      DEFAULT LABEL OPTIONS (
        description = "Links an equipment event to the facility where it occurred.",
        synonyms = ["occurred", "located", "at"]
      ) NO PROPERTIES
      LABEL EVENT_AT_LOCATION NO PROPERTIES,

    TransportEvents AS TransportEventAtLocation
      SOURCE KEY (TransportEventId) REFERENCES TransportEvents (TransportEventId)
      DESTINATION KEY (LocationId) REFERENCES Facilities (FacilityId)
      DEFAULT LABEL OPTIONS (
        description = "Links a transport event to the facility where it occurred.",
        synonyms = ["occurred", "located", "at"]
      ) NO PROPERTIES
      LABEL EVENT_AT_LOCATION NO PROPERTIES,

    ShipmentEvents AS ShipmentEventAtLocation
      SOURCE KEY (ShipmentEventId) REFERENCES ShipmentEvents (ShipmentEventId)
      DESTINATION KEY (LocationId) REFERENCES Facilities (FacilityId)
      DEFAULT LABEL OPTIONS (
        description = "Links a shipment event to the facility where it occurred.",
        synonyms = ["occurred", "located", "at"]
      ) NO PROPERTIES
      LABEL EVENT_AT_LOCATION NO PROPERTIES,

    EquipmentEvents AS EquipmentEventContainer
      SOURCE KEY (EquipmentEventId) REFERENCES EquipmentEvents (EquipmentEventId)
      DESTINATION KEY (ContainerId) REFERENCES Containers (ContainerId)
      DEFAULT LABEL OPTIONS (
        description = "Links an equipment event to the involved container.",
        synonyms = ["tracks", "involves", "references"]
      ) NO PROPERTIES
      LABEL CONTAINER_IN_EVENT NO PROPERTIES,

    TransportCalls AS TransportCallLocation
      SOURCE KEY (TransportCallId) REFERENCES TransportCalls (TransportCallId)
      DESTINATION KEY (LocationId) REFERENCES Facilities (FacilityId)
      DEFAULT LABEL OPTIONS (
        description = "Links a transport call to its port or facility location.",
        synonyms = ["visits", "docks", "at"]
      ) NO PROPERTIES
      LABEL CALL_LOCATION NO PROPERTIES,

    TransportCalls AS TransportCallVessel
      SOURCE KEY (TransportCallId) REFERENCES TransportCalls (TransportCallId)
      DESTINATION KEY (VesselId) REFERENCES Vessels (VesselId)
      DEFAULT LABEL OPTIONS (
        description = "Links a transport call to the operating vessel.",
        synonyms = ["operated", "uses", "vessel"]
      ) NO PROPERTIES
      LABEL CALL_VESSEL NO PROPERTIES,

    Vessels AS VesselSharesAlliance
      SOURCE KEY (VesselId) REFERENCES Vessels (VesselId)
      DESTINATION KEY (AllianceVesselId) REFERENCES Vessels (VesselId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a vessel-sharing alliance agreement between vessels.",
        synonyms = ["partners", "shares", "allies"]
      ) NO PROPERTIES
      LABEL SHARES_ALLIANCE_WITH NO PROPERTIES,

    TransportCalls AS TransportCallFollowedByLeg
      SOURCE KEY (TransportCallId) REFERENCES TransportCalls (TransportCallId)
      DESTINATION KEY (NextTransportCallId) REFERENCES TransportCalls (TransportCallId)
      DEFAULT LABEL OPTIONS (
        description = "Connects a transport call to the subsequent leg in a voyage.",
        synonyms = ["precedes", "follows", "next"]
      ) NO PROPERTIES
      LABEL FOLLOWED_BY_LEG NO PROPERTIES
  );