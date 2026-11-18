-- =============================================================================
-- Google Cloud Spanner Schema Definition
-- Ontology: DCSA-Aligned Container Shipping and Tracking Ontology
-- Strategy: Table-Per-Concrete-Class with Flattened Inheritance
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. RELATIONAL DDL (TABLES & CONSTRAINTS)
-- -----------------------------------------------------------------------------

CREATE TABLE BillsOfLading (
  BillOfLadingId STRING(36) NOT NULL,
  BolNumber STRING(MAX)
) PRIMARY KEY (BillOfLadingId);

CREATE TABLE Containers (
  ContainerId STRING(36) NOT NULL,
  ContainerNumber STRING(MAX) NOT NULL
) PRIMARY KEY (ContainerId);

CREATE TABLE Vessels (
  VesselId STRING(36) NOT NULL,
  VesselImo INT64,
  VesselName STRING(MAX),
  SharesAllianceWithVesselId STRING(36),
  CONSTRAINT FK_Vessels_Alliance FOREIGN KEY (SharesAllianceWithVesselId) REFERENCES Vessels (VesselId)
) PRIMARY KEY (VesselId);

CREATE TABLE Bookings (
  BookingId STRING(36) NOT NULL,
  BookingReference STRING(MAX),
  AssociatedWithBLId STRING(36),
  BookingHasContainerId STRING(36),
  CONSTRAINT FK_Bookings_BL FOREIGN KEY (AssociatedWithBLId) REFERENCES BillsOfLading (BillOfLadingId),
  CONSTRAINT FK_Bookings_Container FOREIGN KEY (BookingHasContainerId) REFERENCES Containers (ContainerId)
) PRIMARY KEY (BookingId);

CREATE TABLE Locations (
  LocationId STRING(36) NOT NULL,
  UnLocode STRING(MAX)
) PRIMARY KEY (LocationId);

CREATE TABLE Facilities (
  FacilityId STRING(36) NOT NULL,
  UnLocode STRING(MAX)
) PRIMARY KEY (FacilityId);

CREATE TABLE TransportCalls (
  TransportCallId STRING(36) NOT NULL,
  CallVesselId STRING(36) NOT NULL,
  CallLocationId STRING(36),
  FollowedByLegId STRING(36),
  CONSTRAINT FK_TransportCalls_Vessel FOREIGN KEY (CallVesselId) REFERENCES Vessels (VesselId),
  CONSTRAINT FK_TransportCalls_Location FOREIGN KEY (CallLocationId) REFERENCES Locations (LocationId),
  CONSTRAINT FK_TransportCalls_NextLeg FOREIGN KEY (FollowedByLegId) REFERENCES TransportCalls (TransportCallId)
) PRIMARY KEY (TransportCallId);

CREATE TABLE EquipmentEvents (
  EventId STRING(36) NOT NULL,
  EventClassifier STRING(MAX),
  EventDateTime TIMESTAMP,
  EventLocationId STRING(36),
  ContainerId STRING(36),
  IsActiveContainerEvent BOOL AS (EventClassifier = 'ACTUAL') STORED,
  CONSTRAINT FK_EquipmentEvents_Location FOREIGN KEY (EventLocationId) REFERENCES Locations (LocationId),
  CONSTRAINT FK_EquipmentEvents_Container FOREIGN KEY (ContainerId) REFERENCES Containers (ContainerId)
) PRIMARY KEY (EventId);

CREATE TABLE TransportEvents (
  EventId STRING(36) NOT NULL,
  EventClassifier STRING(MAX),
  EventDateTime TIMESTAMP,
  EventLocationId STRING(36),
  CONSTRAINT FK_TransportEvents_Location FOREIGN KEY (EventLocationId) REFERENCES Locations (LocationId)
) PRIMARY KEY (EventId);

CREATE TABLE ShipmentEvents (
  EventId STRING(36) NOT NULL,
  EventClassifier STRING(MAX),
  EventDateTime TIMESTAMP,
  EventLocationId STRING(36),
  CONSTRAINT FK_ShipmentEvents_Location FOREIGN KEY (EventLocationId) REFERENCES Locations (LocationId)
) PRIMARY KEY (EventId);

-- -----------------------------------------------------------------------------
-- 2. PROPERTY GRAPH DDL
-- -----------------------------------------------------------------------------

CREATE OR REPLACE PROPERTY GRAPH DcsaShippingGraph
  NODE TABLES (
    BillsOfLading
      DEFAULT LABEL OPTIONS (
        description = "Represents an official transport document detailing cargo, terms, and parties.",
        synonyms = ["waybill", "manifest", "documentation"]
      ) NO PROPERTIES
      LABEL BillOfLading PROPERTIES (BillOfLadingId, BolNumber),

    Containers
      DEFAULT LABEL OPTIONS (
        description = "An intermodal freight container unit used for transporting goods.",
        synonyms = ["box", "cargo", "equipment", "intermodal"]
      ) NO PROPERTIES
      LABEL Container PROPERTIES (ContainerId, ContainerNumber),

    Vessels
      DEFAULT LABEL OPTIONS (
        description = "A maritime watercraft or ship transporting containerized cargo.",
        synonyms = ["ship", "boat", "craft", "carrier"]
      ) NO PROPERTIES
      LABEL Vessel PROPERTIES (VesselId, VesselImo, VesselName),

    Bookings
      DEFAULT LABEL OPTIONS (
        description = "A commercial reservation for cargo transport across a shipping itinerary.",
        synonyms = ["reservation", "order", "shipment"]
      ) NO PROPERTIES
      LABEL Booking PROPERTIES (BookingId, BookingReference),

    Locations
      DEFAULT LABEL OPTIONS (
        description = "A geographic location or port identified by a standard UN/LOCODE.",
        synonyms = ["port", "place", "terminal", "station"]
      ) NO PROPERTIES
      LABEL Location PROPERTIES (LocationId, UnLocode),

    Facilities
      DEFAULT LABEL OPTIONS (
        description = "A physical maritime transport terminal, yard, or depot facility within a location.",
        synonyms = ["terminal", "facility", "depot", "yard"]
      ) NO PROPERTIES
      LABEL Facility PROPERTIES (FacilityId, UnLocode)
      LABEL Location PROPERTIES (FacilityId AS LocationId, UnLocode),

    TransportCalls
      DEFAULT LABEL OPTIONS (
        description = "A scheduled or actual visit of a vessel to a port location or facility.",
        synonyms = ["portcall", "arrival", "stop", "berth"]
      ) NO PROPERTIES
      LABEL TransportCall PROPERTIES (TransportCallId),

    EquipmentEvents
      DEFAULT LABEL OPTIONS (
        description = "A tracking and telemetry event representing status changes of a container.",
        synonyms = ["tracking", "telemetry", "milestone", "status"]
      ) NO PROPERTIES
      LABEL EquipmentEvent PROPERTIES (EventId, EventClassifier, EventDateTime, IsActiveContainerEvent)
      LABEL Event PROPERTIES (EventId, EventClassifier, EventDateTime),

    TransportEvents
      DEFAULT LABEL OPTIONS (
        description = "A tracking event associated with transport vessel movement and legs.",
        synonyms = ["movement", "transit", "voyage"]
      ) NO PROPERTIES
      LABEL TransportEvent PROPERTIES (EventId, EventClassifier, EventDateTime)
      LABEL Event PROPERTIES (EventId, EventClassifier, EventDateTime),

    ShipmentEvents
      DEFAULT LABEL OPTIONS (
        description = "A tracking event associated with commercial shipment milestones and documentation.",
        synonyms = ["milestone", "consignment", "notification"]
      ) NO PROPERTIES
      LABEL ShipmentEvent PROPERTIES (EventId, EventClassifier, EventDateTime)
      LABEL Event PROPERTIES (EventId, EventClassifier, EventDateTime)
  )
  EDGE TABLES (
    -- Booking -> BillOfLading
    Bookings AS BookingAssociatedWithBL
      SOURCE KEY (BookingId) REFERENCES Bookings (BookingId)
      DESTINATION KEY (AssociatedWithBLId) REFERENCES BillsOfLading (BillOfLadingId)
      DEFAULT LABEL OPTIONS (
        description = "Links a booking reservation to its associated bill of lading document.",
        synonyms = ["manifests", "documents", "certifies"]
      ) NO PROPERTIES
      LABEL ASSOCIATED_WITH_BL NO PROPERTIES,

    -- Booking -> Container (Forward)
    Bookings AS BookingHasContainers
      SOURCE KEY (BookingId) REFERENCES Bookings (BookingId)
      DESTINATION KEY (BookingHasContainerId) REFERENCES Containers (ContainerId)
      DEFAULT LABEL OPTIONS (
        description = "Specifies a container allocated to a specific booking.",
        synonyms = ["assigns", "allocates", "includes"]
      ) NO PROPERTIES
      LABEL BOOKING_HAS_CONTAINER NO PROPERTIES,

    -- Container -> Booking (Inverse: containerLinkedToBooking)
    Bookings AS ContainerLinkedToBookings
      SOURCE KEY (BookingHasContainerId) REFERENCES Containers (ContainerId)
      DESTINATION KEY (BookingId) REFERENCES Bookings (BookingId)
      DEFAULT LABEL OPTIONS (
        description = "Specifies the booking reservation to which a container is linked.",
        synonyms = ["belongs", "booked", "assigned"]
      ) NO PROPERTIES
      LABEL CONTAINER_LINKED_TO_BOOKING NO PROPERTIES,

    -- EquipmentEvent -> Container
    EquipmentEvents AS EquipmentEventContainers
      SOURCE KEY (EventId) REFERENCES EquipmentEvents (EventId)
      DESTINATION KEY (ContainerId) REFERENCES Containers (ContainerId)
      DEFAULT LABEL OPTIONS (
        description = "Connects an equipment tracking event to the container being tracked.",
        synonyms = ["observes", "monitors", "tracks"]
      ) NO PROPERTIES
      LABEL CONTAINER_IN_EVENT NO PROPERTIES,

    -- Events -> Location
    EquipmentEvents AS EquipmentEventLocations
      SOURCE KEY (EventId) REFERENCES EquipmentEvents (EventId)
      DESTINATION KEY (EventLocationId) REFERENCES Locations (LocationId)
      DEFAULT LABEL OPTIONS (
        description = "Specifies the location where an equipment event occurred.",
        synonyms = ["occurs", "located", "happens"]
      ) NO PROPERTIES
      LABEL EVENT_AT_LOCATION NO PROPERTIES,

    TransportEvents AS TransportEventLocations
      SOURCE KEY (EventId) REFERENCES TransportEvents (EventId)
      DESTINATION KEY (EventLocationId) REFERENCES Locations (LocationId)
      DEFAULT LABEL OPTIONS (
        description = "Specifies the location where a transport event occurred.",
        synonyms = ["occurs", "located", "happens"]
      ) NO PROPERTIES
      LABEL EVENT_AT_LOCATION NO PROPERTIES,

    ShipmentEvents AS ShipmentEventLocations
      SOURCE KEY (EventId) REFERENCES ShipmentEvents (EventId)
      DESTINATION KEY (EventLocationId) REFERENCES Locations (LocationId)
      DEFAULT LABEL OPTIONS (
        description = "Specifies the location where a shipment event occurred.",
        synonyms = ["occurs", "located", "happens"]
      ) NO PROPERTIES
      LABEL EVENT_AT_LOCATION NO PROPERTIES,

    -- TransportCall -> Vessel
    TransportCalls AS TransportCallVessels
      SOURCE KEY (TransportCallId) REFERENCES TransportCalls (TransportCallId)
      DESTINATION KEY (CallVesselId) REFERENCES Vessels (VesselId)
      DEFAULT LABEL OPTIONS (
        description = "Connects a transport port call to the operating vessel.",
        synonyms = ["serves", "carries", "docks"]
      ) NO PROPERTIES
      LABEL CALL_VESSEL NO PROPERTIES,

    -- TransportCall -> Location
    TransportCalls AS TransportCallLocations
      SOURCE KEY (TransportCallId) REFERENCES TransportCalls (TransportCallId)
      DESTINATION KEY (CallLocationId) REFERENCES Locations (LocationId)
      DEFAULT LABEL OPTIONS (
        description = "Identifies the port location for a transport call.",
        synonyms = ["berths", "visits", "stops"]
      ) NO PROPERTIES
      LABEL CALL_LOCATION NO PROPERTIES,

    -- TransportCall -> TransportCall (Transitive: followedByLeg)
    TransportCalls AS TransportCallFollowedByLegs
      SOURCE KEY (TransportCallId) REFERENCES TransportCalls (TransportCallId)
      DESTINATION KEY (FollowedByLegId) REFERENCES TransportCalls (TransportCallId)
      DEFAULT LABEL OPTIONS (
        description = "Links sequential port calls and route legs along a voyage itinerary.",
        synonyms = ["succeeds", "follows", "continues"]
      ) NO PROPERTIES
      LABEL FOLLOWED_BY_LEG NO PROPERTIES,

    -- Vessel -> Vessel (Symmetric: sharesAllianceWith)
    Vessels AS VesselAlliances
      SOURCE KEY (VesselId) REFERENCES Vessels (VesselId)
      DESTINATION KEY (SharesAllianceWithVesselId) REFERENCES Vessels (VesselId)
      DEFAULT LABEL OPTIONS (
        description = "Models cooperative vessel sharing and alliance agreements between carriers.",
        synonyms = ["partners", "shares", "allies"]
      ) NO PROPERTIES
      LABEL SHARES_ALLIANCE_WITH NO PROPERTIES
  );