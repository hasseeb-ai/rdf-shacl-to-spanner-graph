-- =============================================================================
-- Enterprise Aviation Group Knowledge Graph - Google Cloud Spanner DDL
-- =============================================================================
-- Generated from: Enterprise Aviation OWL Ontology, SHACL Shapes, & SKOS Taxonomies
-- Pattern: Table-Per-Concrete-Class + Unified SKOS 4-Table Pattern + Property Graph
-- =============================================================================

-- =============================================================================
-- SECTION 0: UNIFIED SKOS TAXONOMY TABLES (4-Table Pattern)
-- =============================================================================

CREATE TABLE ConceptSchemes (
  SchemeCode STRING(64) NOT NULL,
  SchemeIri STRING(MAX) NOT NULL,
  PrefLabel STRING(MAX) NOT NULL,
  Definition STRING(MAX),
  Creator STRING(MAX),
  ScopeNote STRING(MAX),
  VersionInfo STRING(32)
) PRIMARY KEY (SchemeCode);

CREATE TABLE Concepts (
  SchemeCode STRING(64) NOT NULL,
  ConceptCode STRING(64) NOT NULL,
  ConceptIri STRING(MAX) NOT NULL,
  PrefLabel STRING(MAX) NOT NULL,
  Notations ARRAY<STRING(64)>,
  Definition STRING(MAX),
  ScopeNote STRING(MAX),
  IsTopConcept BOOL NOT NULL,
  IsAssignable BOOL NOT NULL,
  ExtraAttributes JSON,
  CONSTRAINT FK_Concepts_Scheme FOREIGN KEY (SchemeCode) REFERENCES ConceptSchemes (SchemeCode)
) PRIMARY KEY (SchemeCode, ConceptCode);

CREATE TABLE ConceptBroaderEdges (
  SchemeCode STRING(64) NOT NULL,
  ConceptCode STRING(64) NOT NULL,
  BroaderConceptCode STRING(64) NOT NULL,
  CONSTRAINT FK_ConceptBroader_Child FOREIGN KEY (SchemeCode, ConceptCode) REFERENCES Concepts (SchemeCode, ConceptCode),
  CONSTRAINT FK_ConceptBroader_Parent FOREIGN KEY (SchemeCode, BroaderConceptCode) REFERENCES Concepts (SchemeCode, ConceptCode),
  CONSTRAINT CK_ConceptBroader_NoSelfLoop CHECK (ConceptCode != BroaderConceptCode)
) PRIMARY KEY (SchemeCode, ConceptCode, BroaderConceptCode);

CREATE TABLE ConceptRelatedEdges (
  FromSchemeCode STRING(64) NOT NULL,
  FromConceptCode STRING(64) NOT NULL,
  ToSchemeCode STRING(64) NOT NULL,
  ToConceptCode STRING(64) NOT NULL,
  RelationType STRING(32) NOT NULL,
  CONSTRAINT FK_ConceptRelated_From FOREIGN KEY (FromSchemeCode, FromConceptCode) REFERENCES Concepts (SchemeCode, ConceptCode),
  CONSTRAINT FK_ConceptRelated_To FOREIGN KEY (ToSchemeCode, ToConceptCode) REFERENCES Concepts (SchemeCode, ConceptCode),
  CONSTRAINT CK_ConceptRelated_Type CHECK (RelationType IN ('RELATED', 'BROAD_MATCH', 'NARROW_MATCH', 'CLOSE_MATCH', 'EXACT_MATCH', 'RELATED_MATCH'))
) PRIMARY KEY (FromSchemeCode, FromConceptCode, ToSchemeCode, ToConceptCode, RelationType);

-- =============================================================================
-- SECTION 1: CORE REFERENCE DOMAIN (avcore)
-- =============================================================================

CREATE TABLE Countries (
  IsoCountryCode STRING(2) NOT NULL,
  IsoAlpha3CountryCode STRING(3),
  CountryName STRING(120) NOT NULL,
  CONSTRAINT CK_Countries_IsoCountryCode CHECK (REGEXP_CONTAINS(IsoCountryCode, r'^[A-Z]{2}$')),
  CONSTRAINT CK_Countries_IsoAlpha3CountryCode CHECK (IsoAlpha3CountryCode IS NULL OR REGEXP_CONTAINS(IsoAlpha3CountryCode, r'^[A-Z]{3}$'))
) PRIMARY KEY (IsoCountryCode);

CREATE TABLE Cities (
  IataCityCode STRING(3) NOT NULL,
  CityName STRING(120) NOT NULL,
  CountryCode STRING(2) NOT NULL,
  CONSTRAINT CK_Cities_IataCityCode CHECK (REGEXP_CONTAINS(IataCityCode, r'^[A-Z]{3}$')),
  CONSTRAINT FK_Cities_Country FOREIGN KEY (CountryCode) REFERENCES Countries (IsoCountryCode)
) PRIMARY KEY (IataCityCode);

CREATE TABLE Airports (
  IataAirportCode STRING(3) NOT NULL,
  IcaoAirportCode STRING(4),
  AirportName STRING(200) NOT NULL,
  TimeZoneId STRING(64) NOT NULL,
  CityCode STRING(3) NOT NULL,
  CountryCode STRING(2) NOT NULL,
  CONSTRAINT CK_Airports_IataAirportCode CHECK (REGEXP_CONTAINS(IataAirportCode, r'^[A-Z]{3}$')),
  CONSTRAINT CK_Airports_IcaoAirportCode CHECK (IcaoAirportCode IS NULL OR REGEXP_CONTAINS(IcaoAirportCode, r'^[A-Z]{4}$')),
  CONSTRAINT FK_Airports_City FOREIGN KEY (CityCode) REFERENCES Cities (IataCityCode),
  CONSTRAINT FK_Airports_Country FOREIGN KEY (CountryCode) REFERENCES Countries (IsoCountryCode)
) PRIMARY KEY (IataAirportCode);

CREATE TABLE Routes (
  RouteKey STRING(7) NOT NULL,
  GreatCircleDistanceKm INT64,
  OriginAirportCode STRING(3) NOT NULL,
  DestinationAirportCode STRING(3) NOT NULL,
  CONSTRAINT CK_Routes_RouteKey CHECK (REGEXP_CONTAINS(RouteKey, r'^[A-Z]{3}-[A-Z]{3}$')),
  CONSTRAINT CK_Routes_Distance CHECK (GreatCircleDistanceKm IS NULL OR GreatCircleDistanceKm >= 1),
  CONSTRAINT FK_Routes_Origin FOREIGN KEY (OriginAirportCode) REFERENCES Airports (IataAirportCode),
  CONSTRAINT FK_Routes_Destination FOREIGN KEY (DestinationAirportCode) REFERENCES Airports (IataAirportCode)
) PRIMARY KEY (RouteKey);

CREATE TABLE AircraftTypes (
  IataAircraftTypeCode STRING(8) NOT NULL,
  ManufacturerName STRING(80) NOT NULL,
  ModelName STRING(80) NOT NULL,
  BodyType STRING(32),
  CONSTRAINT CK_AircraftTypes_BodyType CHECK (BodyType IS NULL OR BodyType IN ('NARROWBODY', 'WIDEBODY', 'REGIONAL'))
) PRIMARY KEY (IataAircraftTypeCode);

CREATE TABLE Organisations (
  OrganisationId STRING(64) NOT NULL,
  OrganisationName STRING(200) NOT NULL,
  OrganisationType STRING(32),
  SubsidiaryOfOrganisationId STRING(64),
  CONSTRAINT CK_Organisations_Type CHECK (OrganisationType IS NULL OR OrganisationType IN ('AIRLINE', 'ALLIANCE', 'LOYALTY_PARTNER', 'GROUND_HANDLER', 'CATERER', 'RETAILER', 'HOLDING_GROUP', 'LESSOR'))
) PRIMARY KEY (OrganisationId);

CREATE TABLE Alliances (
  OrganisationId STRING(64) NOT NULL,
  OrganisationName STRING(200) NOT NULL,
  OrganisationType STRING(32),
  SubsidiaryOfOrganisationId STRING(64),
  AllianceCode STRING(32) NOT NULL,
  CONSTRAINT CK_Alliances_Type CHECK (OrganisationType IS NULL OR OrganisationType IN ('AIRLINE', 'ALLIANCE', 'LOYALTY_PARTNER', 'GROUND_HANDLER', 'CATERER', 'RETAILER', 'HOLDING_GROUP', 'LESSOR'))
) PRIMARY KEY (OrganisationId);

CREATE TABLE Airlines (
  OrganisationId STRING(64) NOT NULL,
  OrganisationName STRING(200) NOT NULL,
  OrganisationType STRING(32),
  SubsidiaryOfOrganisationId STRING(64),
  IataAirlineCode STRING(2) NOT NULL,
  IcaoAirlineCode STRING(3),
  MemberOfAllianceId STRING(64),
  CONSTRAINT CK_Airlines_Type CHECK (OrganisationType IS NULL OR OrganisationType IN ('AIRLINE', 'ALLIANCE', 'LOYALTY_PARTNER', 'GROUND_HANDLER', 'CATERER', 'RETAILER', 'HOLDING_GROUP', 'LESSOR')),
  CONSTRAINT CK_Airlines_IataCode CHECK (REGEXP_CONTAINS(IataAirlineCode, r'^[A-Z0-9]{2}$')),
  CONSTRAINT CK_Airlines_IcaoCode CHECK (IcaoAirlineCode IS NULL OR REGEXP_CONTAINS(IcaoAirlineCode, r'^[A-Z]{3}$')),
  CONSTRAINT FK_Airlines_Alliance FOREIGN KEY (MemberOfAllianceId) REFERENCES Alliances (OrganisationId)
) PRIMARY KEY (OrganisationId);

CREATE TABLE Aircrafts (
  RegistrationNumber STRING(10) NOT NULL,
  AircraftStatus STRING(32) NOT NULL,
  AircraftTypeCode STRING(8) NOT NULL,
  OwnedOrLeasedByOrganisationId STRING(64),
  CONSTRAINT CK_Aircrafts_Registration CHECK (REGEXP_CONTAINS(RegistrationNumber, r'^[A-Z0-9-]{3,10}$')),
  CONSTRAINT CK_Aircrafts_Status CHECK (AircraftStatus IN ('ACTIVE', 'MAINTENANCE', 'STORED', 'RETIRED')),
  CONSTRAINT FK_Aircrafts_Type FOREIGN KEY (AircraftTypeCode) REFERENCES AircraftTypes (IataAircraftTypeCode)
) PRIMARY KEY (RegistrationNumber);

CREATE TABLE People (
  PersonId STRING(64) NOT NULL,
  FullName STRING(200) NOT NULL
) PRIMARY KEY (PersonId);

-- =============================================================================
-- SECTION 2: FLIGHT OPERATIONS DOMAIN (avops)
-- =============================================================================

CREATE TABLE Flights (
  FlightKey STRING(64) NOT NULL,
  CarrierCode STRING(2) NOT NULL,
  FlightNumber INT64 NOT NULL,
  ScheduledDepartureDateLocal DATE NOT NULL,
  ScheduledDepartureTimeUtc TIMESTAMP NOT NULL,
  ScheduledArrivalTimeUtc TIMESTAMP NOT NULL,
  ActualDepartureTimeUtc TIMESTAMP,
  ActualArrivalTimeUtc TIMESTAMP,
  DepartureUtcOffsetMinutes INT64 NOT NULL,
  ScheduledArrivalUtcOffsetMinutes INT64 NOT NULL,
  ActualArrivalUtcOffsetMinutes INT64,
  FlightStatus STRING(32) NOT NULL,
  OperatedByAirlineId STRING(64) NOT NULL,
  OperatedByAircraftReg STRING(10),
  DepartsFromAirportCode STRING(3) NOT NULL,
  ArrivesAtAirportCode STRING(3) NOT NULL,
  FliesRouteKey STRING(7) NOT NULL,
  CONSTRAINT CK_Flights_CarrierCode CHECK (REGEXP_CONTAINS(CarrierCode, r'^[A-Z0-9]{2}$')),
  CONSTRAINT CK_Flights_FlightNumber CHECK (FlightNumber >= 1 AND FlightNumber <= 9999),
  CONSTRAINT CK_Flights_DepOffset CHECK (DepartureUtcOffsetMinutes >= -720 AND DepartureUtcOffsetMinutes <= 840),
  CONSTRAINT CK_Flights_SchedArrOffset CHECK (ScheduledArrivalUtcOffsetMinutes >= -720 AND ScheduledArrivalUtcOffsetMinutes <= 840),
  CONSTRAINT CK_Flights_ActArrOffset CHECK (ActualArrivalUtcOffsetMinutes IS NULL OR (ActualArrivalUtcOffsetMinutes >= -720 AND ActualArrivalUtcOffsetMinutes <= 840)),
  CONSTRAINT CK_Flights_Status CHECK (FlightStatus IN ('SCHEDULED', 'DEPARTED', 'IN_FLIGHT', 'ARRIVED', 'DIVERTED', 'CANCELLED')),
  CONSTRAINT FK_Flights_Airline FOREIGN KEY (OperatedByAirlineId) REFERENCES Airlines (OrganisationId),
  CONSTRAINT FK_Flights_Aircraft FOREIGN KEY (OperatedByAircraftReg) REFERENCES Aircrafts (RegistrationNumber),
  CONSTRAINT FK_Flights_DepartsFrom FOREIGN KEY (DepartsFromAirportCode) REFERENCES Airports (IataAirportCode),
  CONSTRAINT FK_Flights_ArrivesAt FOREIGN KEY (ArrivesAtAirportCode) REFERENCES Airports (IataAirportCode),
  CONSTRAINT FK_Flights_Route FOREIGN KEY (FliesRouteKey) REFERENCES Routes (RouteKey)
) PRIMARY KEY (FlightKey);

CREATE TABLE Delays (
  DelayId STRING(64) NOT NULL,
  DelayMinutes INT64 NOT NULL,
  DelayPhase STRING(32) NOT NULL,
  DelayCode STRING(64) NOT NULL,
  DelayCodeScheme STRING(64) AS (IF(DelayCode IS NOT NULL, 'delay-code', NULL)) STORED,
  DelayCodeAssignable BOOL AS (IF(DelayCode IS NOT NULL, TRUE, NULL)) STORED,
  CONSTRAINT CK_Delays_Minutes CHECK (DelayMinutes >= 0),
  CONSTRAINT CK_Delays_Phase CHECK (DelayPhase IN ('DEPARTURE', 'ARRIVAL', 'ENROUTE')),
  CONSTRAINT FK_Delays_DelayCode FOREIGN KEY (DelayCodeScheme, DelayCode, DelayCodeAssignable) REFERENCES Concepts (SchemeCode, ConceptCode, IsAssignable)
) PRIMARY KEY (DelayId);

CREATE TABLE FlightDelays (
  FlightKey STRING(64) NOT NULL,
  DelayId STRING(64) NOT NULL,
  CONSTRAINT FK_FlightDelays_Flight FOREIGN KEY (FlightKey) REFERENCES Flights (FlightKey),
  CONSTRAINT FK_FlightDelays_Delay FOREIGN KEY (DelayId) REFERENCES Delays (DelayId)
) PRIMARY KEY (FlightKey, DelayId);

-- =============================================================================
-- SECTION 3: LOYALTY DOMAIN (avloy)
-- =============================================================================

CREATE TABLE LoyaltyProgrammes (
  ProgrammeCode STRING(32) NOT NULL,
  ProgrammeName STRING(120) NOT NULL,
  OwnedByOrganisationId STRING(64) NOT NULL
) PRIMARY KEY (ProgrammeCode);

CREATE TABLE LoyaltyPartners (
  OrganisationId STRING(64) NOT NULL,
  OrganisationName STRING(200) NOT NULL,
  OrganisationType STRING(32),
  SubsidiaryOfOrganisationId STRING(64),
  PartnerCode STRING(32) NOT NULL,
  PartnerCategory STRING(32),
  CONSTRAINT CK_LoyaltyPartners_Type CHECK (OrganisationType IS NULL OR OrganisationType IN ('AIRLINE', 'ALLIANCE', 'LOYALTY_PARTNER', 'GROUND_HANDLER', 'CATERER', 'RETAILER', 'HOLDING_GROUP', 'LESSOR')),
  CONSTRAINT CK_LoyaltyPartners_Category CHECK (PartnerCategory IS NULL OR PartnerCategory IN ('AIRLINE', 'HOTEL', 'BANK', 'RETAIL', 'CAR_RENTAL'))
) PRIMARY KEY (OrganisationId);

CREATE TABLE LoyaltyAccounts (
  MemberProfileId STRING(64) NOT NULL,
  MembershipNumber STRING(32) NOT NULL,
  RewardMilesBalance INT64 NOT NULL,
  StatusPointsBalance INT64 NOT NULL,
  EnrolledInProgrammeCode STRING(32) NOT NULL,
  TierCode STRING(64) NOT NULL,
  TierCodeScheme STRING(64) AS (IF(TierCode IS NOT NULL, 'loyalty-tier', NULL)) STORED,
  CONSTRAINT CK_LoyaltyAccounts_RewardMiles CHECK (RewardMilesBalance >= 0),
  CONSTRAINT CK_LoyaltyAccounts_StatusPoints CHECK (StatusPointsBalance >= 0),
  CONSTRAINT FK_LoyaltyAccounts_Programme FOREIGN KEY (EnrolledInProgrammeCode) REFERENCES LoyaltyProgrammes (ProgrammeCode),
  CONSTRAINT FK_LoyaltyAccounts_Tier FOREIGN KEY (TierCodeScheme, TierCode) REFERENCES Concepts (SchemeCode, ConceptCode)
) PRIMARY KEY (MemberProfileId);

CREATE TABLE PersonLoyaltyAccounts (
  PersonId STRING(64) NOT NULL,
  MemberProfileId STRING(64) NOT NULL,
  CONSTRAINT FK_PersonLoyaltyAccounts_Person FOREIGN KEY (PersonId) REFERENCES People (PersonId),
  CONSTRAINT FK_PersonLoyaltyAccounts_Account FOREIGN KEY (MemberProfileId) REFERENCES LoyaltyAccounts (MemberProfileId)
) PRIMARY KEY (PersonId, MemberProfileId);

CREATE TABLE TierStatuses (
  TierStatusId STRING(64) NOT NULL,
  EffectiveFrom DATE NOT NULL,
  EffectiveTo DATE,
  TierCode STRING(64) NOT NULL,
  TierCodeScheme STRING(64) AS (IF(TierCode IS NOT NULL, 'loyalty-tier', NULL)) STORED,
  CONSTRAINT CK_TierStatuses_EffectiveDates CHECK (EffectiveTo IS NULL OR EffectiveFrom <= EffectiveTo),
  CONSTRAINT FK_TierStatuses_Tier FOREIGN KEY (TierCodeScheme, TierCode) REFERENCES Concepts (SchemeCode, ConceptCode)
) PRIMARY KEY (TierStatusId);

CREATE TABLE LoyaltyAccountTierStatuses (
  MemberProfileId STRING(64) NOT NULL,
  TierStatusId STRING(64) NOT NULL,
  CONSTRAINT FK_LATS_Account FOREIGN KEY (MemberProfileId) REFERENCES LoyaltyAccounts (MemberProfileId),
  CONSTRAINT FK_LATS_TierStatus FOREIGN KEY (TierStatusId) REFERENCES TierStatuses (TierStatusId)
) PRIMARY KEY (MemberProfileId, TierStatusId);

CREATE TABLE Accruals (
  AccrualId STRING(64) NOT NULL,
  RewardMilesEarned INT64 NOT NULL,
  PostedTimeUtc TIMESTAMP NOT NULL,
  AccruedToAccountId STRING(64) NOT NULL,
  AccruedWithPartnerId STRING(64),
  AccrualSourceTypeCode STRING(64) NOT NULL,
  AccrualSourceTypeScheme STRING(64) AS (IF(AccrualSourceTypeCode IS NOT NULL, 'accrual-source-type', NULL)) STORED,
  CONSTRAINT CK_Accruals_Miles CHECK (RewardMilesEarned >= 1),
  CONSTRAINT FK_Accruals_Account FOREIGN KEY (AccruedToAccountId) REFERENCES LoyaltyAccounts (MemberProfileId),
  CONSTRAINT FK_Accruals_Partner FOREIGN KEY (AccruedWithPartnerId) REFERENCES LoyaltyPartners (OrganisationId),
  CONSTRAINT FK_Accruals_SourceType FOREIGN KEY (AccrualSourceTypeScheme, AccrualSourceTypeCode) REFERENCES Concepts (SchemeCode, ConceptCode)
) PRIMARY KEY (AccrualId);

CREATE TABLE Redemptions (
  RedemptionId STRING(64) NOT NULL,
  RewardMilesBurned INT64 NOT NULL,
  RedeemedTimeUtc TIMESTAMP NOT NULL,
  RedeemedFromAccountId STRING(64) NOT NULL,
  RedemptionTypeCode STRING(64) NOT NULL,
  RedemptionTypeScheme STRING(64) AS (IF(RedemptionTypeCode IS NOT NULL, 'redemption-type', NULL)) STORED,
  CONSTRAINT CK_Redemptions_Miles CHECK (RewardMilesBurned >= 1),
  CONSTRAINT FK_Redemptions_Account FOREIGN KEY (RedeemedFromAccountId) REFERENCES LoyaltyAccounts (MemberProfileId),
  CONSTRAINT FK_Redemptions_Type FOREIGN KEY (RedemptionTypeScheme, RedemptionTypeCode) REFERENCES Concepts (SchemeCode, ConceptCode)
) PRIMARY KEY (RedemptionId);

-- =============================================================================
-- SECTION 4: RESERVATIONS, TICKETING & AIRPORT DOMAIN (avres)
-- =============================================================================

CREATE TABLE PointsOfSale (
  PosCode STRING(32) NOT NULL,
  ChannelType STRING(32) NOT NULL,
  OwnedByOrganisationId STRING(64),
  PosCountryCode STRING(2) NOT NULL,
  CONSTRAINT CK_PointsOfSale_ChannelType CHECK (ChannelType IN ('WEB', 'MOBILE', 'GDS', 'NDC', 'CALL_CENTRE', 'AIRPORT_TICKET_OFFICE')),
  CONSTRAINT FK_PointsOfSale_Country FOREIGN KEY (PosCountryCode) REFERENCES Countries (IsoCountryCode)
) PRIMARY KEY (PosCode);

CREATE TABLE Bookings (
  BookingKey STRING(64) NOT NULL,
  RecordLocator STRING(6) NOT NULL,
  BookingStatus STRING(32) NOT NULL,
  BookedThroughPosCode STRING(32),
  CONSTRAINT CK_Bookings_RecordLocator CHECK (REGEXP_CONTAINS(RecordLocator, r'^[A-Z0-9]{6}$')),
  CONSTRAINT CK_Bookings_Status CHECK (BookingStatus IN ('CONFIRMED', 'TICKETED', 'CANCELLED', 'WAITLISTED')),
  CONSTRAINT FK_Bookings_Pos FOREIGN KEY (BookedThroughPosCode) REFERENCES PointsOfSale (PosCode)
) PRIMARY KEY (BookingKey);

CREATE TABLE Passengers (
  PassengerKey STRING(64) NOT NULL,
  PassengerTypeCode STRING(8) NOT NULL,
  PlayedByPersonId STRING(64) NOT NULL,
  CreditedToAccountId STRING(64),
  CONSTRAINT CK_Passengers_TypeCode CHECK (PassengerTypeCode IN ('ADT', 'CHD', 'INF', 'YTH')),
  CONSTRAINT FK_Passengers_Person FOREIGN KEY (PlayedByPersonId) REFERENCES People (PersonId),
  CONSTRAINT FK_Passengers_LoyaltyAccount FOREIGN KEY (CreditedToAccountId) REFERENCES LoyaltyAccounts (MemberProfileId)
) PRIMARY KEY (PassengerKey);

CREATE TABLE BookingPassengers (
  BookingKey STRING(64) NOT NULL,
  PassengerKey STRING(64) NOT NULL,
  CONSTRAINT FK_BookingPassengers_Booking FOREIGN KEY (BookingKey) REFERENCES Bookings (BookingKey),
  CONSTRAINT FK_BookingPassengers_Passenger FOREIGN KEY (PassengerKey) REFERENCES Passengers (PassengerKey)
) PRIMARY KEY (BookingKey, PassengerKey);

CREATE TABLE Journeys (
  JourneyKey STRING(64) NOT NULL
) PRIMARY KEY (JourneyKey);

CREATE TABLE BookingJourneys (
  BookingKey STRING(64) NOT NULL,
  JourneyKey STRING(64) NOT NULL,
  CONSTRAINT FK_BookingJourneys_Booking FOREIGN KEY (BookingKey) REFERENCES Bookings (BookingKey),
  CONSTRAINT FK_BookingJourneys_Journey FOREIGN KEY (JourneyKey) REFERENCES Journeys (JourneyKey)
) PRIMARY KEY (BookingKey, JourneyKey);

CREATE TABLE FlightSegments (
  FlightSegmentKey STRING(64) NOT NULL
) PRIMARY KEY (FlightSegmentKey);

CREATE TABLE FlightSegmentFlights (
  FlightSegmentKey STRING(64) NOT NULL,
  FlightKey STRING(64) NOT NULL,
  CONSTRAINT FK_FSF_Segment FOREIGN KEY (FlightSegmentKey) REFERENCES FlightSegments (FlightSegmentKey),
  CONSTRAINT FK_FSF_Flight FOREIGN KEY (FlightKey) REFERENCES Flights (FlightKey)
) PRIMARY KEY (FlightSegmentKey, FlightKey);

CREATE TABLE BookedSegments (
  BookedSegmentKey STRING(64) NOT NULL,
  CabinCode STRING(4) NOT NULL,
  PartOfJourneyKey STRING(64) NOT NULL,
  OperatedAsFlightSegmentKey STRING(64) NOT NULL,
  TransportModeCode STRING(64) NOT NULL,
  TransportModeScheme STRING(64) AS (IF(TransportModeCode IS NOT NULL, 'transport-mode', NULL)) STORED,
  BookingClassCode STRING(64) NOT NULL,
  BookingClassScheme STRING(64) AS (IF(BookingClassCode IS NOT NULL, 'booking-class', NULL)) STORED,
  CONSTRAINT CK_BookedSegments_CabinCode CHECK (CabinCode IN ('F', 'J', 'W', 'Y')),
  CONSTRAINT FK_BookedSegments_Journey FOREIGN KEY (PartOfJourneyKey) REFERENCES Journeys (JourneyKey),
  CONSTRAINT FK_BookedSegments_FlightSegment FOREIGN KEY (OperatedAsFlightSegmentKey) REFERENCES FlightSegments (FlightSegmentKey),
  CONSTRAINT FK_BookedSegments_TransportMode FOREIGN KEY (TransportModeScheme, TransportModeCode) REFERENCES Concepts (SchemeCode, ConceptCode),
  CONSTRAINT FK_BookedSegments_BookingClass FOREIGN KEY (BookingClassScheme, BookingClassCode) REFERENCES Concepts (SchemeCode, ConceptCode)
) PRIMARY KEY (BookedSegmentKey);

CREATE TABLE BookingSegments (
  BookingKey STRING(64) NOT NULL,
  BookedSegmentKey STRING(64) NOT NULL,
  CONSTRAINT FK_BookingSegments_Booking FOREIGN KEY (BookingKey) REFERENCES Bookings (BookingKey),
  CONSTRAINT FK_BookingSegments_Segment FOREIGN KEY (BookedSegmentKey) REFERENCES BookedSegments (BookedSegmentKey)
) PRIMARY KEY (BookingKey, BookedSegmentKey);

CREATE TABLE Connections (
  ConnectionKey STRING(64) NOT NULL,
  MinimumConnectMinutes INT64 NOT NULL,
  ActualConnectMinutes INT64 NOT NULL,
  InboundSegmentKey STRING(64) NOT NULL,
  OutboundSegmentKey STRING(64) NOT NULL,
  ConnectsAtAirportCode STRING(3) NOT NULL,
  CONSTRAINT CK_Connections_MinConnect CHECK (MinimumConnectMinutes >= 0),
  CONSTRAINT CK_Connections_ActualConnect CHECK (ActualConnectMinutes >= 0),
  CONSTRAINT FK_Connections_Inbound FOREIGN KEY (InboundSegmentKey) REFERENCES BookedSegments (BookedSegmentKey),
  CONSTRAINT FK_Connections_Outbound FOREIGN KEY (OutboundSegmentKey) REFERENCES BookedSegments (BookedSegmentKey),
  CONSTRAINT FK_Connections_Airport FOREIGN KEY (ConnectsAtAirportCode) REFERENCES Airports (IataAirportCode)
) PRIMARY KEY (ConnectionKey);

CREATE TABLE SpecialServiceRequests (
  SsrKey STRING(64) NOT NULL,
  SsrCode STRING(4) NOT NULL,
  SsrFreeText STRING(200),
  SsrForPassengerKey STRING(64) NOT NULL,
  SsrForSegmentKey STRING(64) NOT NULL,
  SsrTypeCode STRING(64) NOT NULL,
  SsrTypeScheme STRING(64) AS (IF(SsrTypeCode IS NOT NULL, 'ssr-type', NULL)) STORED,
  SsrTypeAssignable BOOL AS (IF(SsrTypeCode IS NOT NULL, TRUE, NULL)) STORED,
  CONSTRAINT CK_SSR_Code CHECK (REGEXP_CONTAINS(SsrCode, r'^[A-Z]{4}$')),
  CONSTRAINT FK_SSR_Passenger FOREIGN KEY (SsrForPassengerKey) REFERENCES Passengers (PassengerKey),
  CONSTRAINT FK_SSR_Segment FOREIGN KEY (SsrForSegmentKey) REFERENCES BookedSegments (BookedSegmentKey),
  CONSTRAINT FK_SSR_Type FOREIGN KEY (SsrTypeScheme, SsrTypeCode, SsrTypeAssignable) REFERENCES Concepts (SchemeCode, ConceptCode, IsAssignable)
) PRIMARY KEY (SsrKey);

CREATE TABLE SeatAssignments (
  SeatAssignmentKey STRING(64) NOT NULL,
  SeatNumber STRING(4) NOT NULL,
  SeatForPassengerKey STRING(64) NOT NULL,
  SeatOnSegmentKey STRING(64) NOT NULL,
  CONSTRAINT CK_SeatAssignments_SeatNumber CHECK (REGEXP_CONTAINS(SeatNumber, r'^[0-9]{1,2}[A-K]$')),
  CONSTRAINT FK_SeatAssignments_Passenger FOREIGN KEY (SeatForPassengerKey) REFERENCES Passengers (PassengerKey),
  CONSTRAINT FK_SeatAssignments_Segment FOREIGN KEY (SeatOnSegmentKey) REFERENCES BookedSegments (BookedSegmentKey)
) PRIMARY KEY (SeatAssignmentKey);

CREATE TABLE BaggageAllowances (
  AllowanceId STRING(64) NOT NULL,
  MaxPieces INT64,
  MaxWeightKg INT64,
  AllowanceForSegmentKey STRING(64) NOT NULL,
  CONSTRAINT CK_BaggageAllowances_MaxPieces CHECK (MaxPieces IS NULL OR MaxPieces >= 0),
  CONSTRAINT CK_BaggageAllowances_MaxWeightKg CHECK (MaxWeightKg IS NULL OR MaxWeightKg >= 0),
  CONSTRAINT FK_BaggageAllowances_Segment FOREIGN KEY (AllowanceForSegmentKey) REFERENCES BookedSegments (BookedSegmentKey)
) PRIMARY KEY (AllowanceId);

CREATE TABLE Tickets (
  DocumentNumber STRING(13) NOT NULL,
  IssuedDate DATE NOT NULL,
  TotalAmountUsd NUMERIC,
  TicketForBookingKey STRING(64) NOT NULL,
  TicketForPassengerKey STRING(64) NOT NULL,
  CONSTRAINT CK_Tickets_DocNum CHECK (REGEXP_CONTAINS(DocumentNumber, r'^[0-9]{13}$')),
  CONSTRAINT CK_Tickets_TotalAmount CHECK (TotalAmountUsd IS NULL OR TotalAmountUsd >= 0),
  CONSTRAINT FK_Tickets_Booking FOREIGN KEY (TicketForBookingKey) REFERENCES Bookings (BookingKey),
  CONSTRAINT FK_Tickets_Passenger FOREIGN KEY (TicketForPassengerKey) REFERENCES Passengers (PassengerKey)
) PRIMARY KEY (DocumentNumber);

CREATE TABLE Emds (
  DocumentNumber STRING(13) NOT NULL,
  IssuedDate DATE NOT NULL,
  TotalAmountUsd NUMERIC,
  EmdForBookingKey STRING(64) NOT NULL,
  CONSTRAINT CK_Emds_DocNum CHECK (REGEXP_CONTAINS(DocumentNumber, r'^[0-9]{13}$')),
  CONSTRAINT CK_Emds_TotalAmount CHECK (TotalAmountUsd IS NULL OR TotalAmountUsd >= 0),
  CONSTRAINT FK_Emds_Booking FOREIGN KEY (EmdForBookingKey) REFERENCES Bookings (BookingKey)
) PRIMARY KEY (DocumentNumber);

CREATE TABLE Coupons (
  CouponKey STRING(64) NOT NULL,
  CouponStatus STRING(32) NOT NULL,
  CouponForSegmentKey STRING(64) NOT NULL,
  CONSTRAINT CK_Coupons_Status CHECK (CouponStatus IN ('OPEN', 'CHECKED_IN', 'BOARDED', 'FLOWN', 'EXCHANGED', 'REFUNDED', 'VOID')),
  CONSTRAINT FK_Coupons_Segment FOREIGN KEY (CouponForSegmentKey) REFERENCES BookedSegments (BookedSegmentKey)
) PRIMARY KEY (CouponKey);

CREATE TABLE TicketCoupons (
  DocumentNumber STRING(13) NOT NULL,
  CouponKey STRING(64) NOT NULL,
  CONSTRAINT FK_TicketCoupons_Ticket FOREIGN KEY (DocumentNumber) REFERENCES Tickets (DocumentNumber),
  CONSTRAINT FK_TicketCoupons_Coupon FOREIGN KEY (CouponKey) REFERENCES Coupons (CouponKey)
) PRIMARY KEY (DocumentNumber, CouponKey);

CREATE TABLE TravelDocuments (
  TravelDocumentKey STRING(64) NOT NULL,
  DocumentType STRING(32) NOT NULL,
  ExpiryDate DATE NOT NULL,
  IssuedByCountryCode STRING(2) NOT NULL,
  CONSTRAINT CK_TravelDocuments_Type CHECK (DocumentType IN ('PASSPORT', 'NATIONAL_ID', 'VISA', 'RESIDENCE_PERMIT')),
  CONSTRAINT FK_TravelDocuments_Country FOREIGN KEY (IssuedByCountryCode) REFERENCES Countries (IsoCountryCode)
) PRIMARY KEY (TravelDocumentKey);

CREATE TABLE PersonTravelDocuments (
  PersonId STRING(64) NOT NULL,
  TravelDocumentKey STRING(64) NOT NULL,
  CONSTRAINT FK_PTD_Person FOREIGN KEY (PersonId) REFERENCES People (PersonId),
  CONSTRAINT FK_PTD_TravelDocument FOREIGN KEY (TravelDocumentKey) REFERENCES TravelDocuments (TravelDocumentKey)
) PRIMARY KEY (PersonId, TravelDocumentKey);

CREATE TABLE CheckIns (
  CheckInId STRING(64) NOT NULL,
  CheckInTimeUtc TIMESTAMP NOT NULL,
  CheckInForPassengerKey STRING(64) NOT NULL,
  CheckInForFlightKey STRING(64) NOT NULL,
  CONSTRAINT FK_CheckIns_Passenger FOREIGN KEY (CheckInForPassengerKey) REFERENCES Passengers (PassengerKey),
  CONSTRAINT FK_CheckIns_Flight FOREIGN KEY (CheckInForFlightKey) REFERENCES Flights (FlightKey)
) PRIMARY KEY (CheckInId);

CREATE TABLE Boardings (
  BoardingId STRING(64) NOT NULL,
  BoardingTimeUtc TIMESTAMP NOT NULL,
  BoardingForPassengerKey STRING(64) NOT NULL,
  BoardingForFlightKey STRING(64) NOT NULL,
  CONSTRAINT FK_Boardings_Passenger FOREIGN KEY (BoardingForPassengerKey) REFERENCES Passengers (PassengerKey),
  CONSTRAINT FK_Boardings_Flight FOREIGN KEY (BoardingForFlightKey) REFERENCES Flights (FlightKey)
) PRIMARY KEY (BoardingId);

-- =============================================================================
-- SECTION 5: BAGGAGE DOMAIN (avbag)
-- =============================================================================

CREATE TABLE Bags (
  BagTagNumber STRING(10) NOT NULL,
  BagWeightKg FLOAT64,
  CheckedByPassengerKey STRING(64) NOT NULL,
  CONSTRAINT CK_Bags_TagNumber CHECK (REGEXP_CONTAINS(BagTagNumber, r'^[0-9]{10}$')),
  CONSTRAINT CK_Bags_Weight CHECK (BagWeightKg IS NULL OR BagWeightKg >= 0.0),
  CONSTRAINT FK_Bags_Passenger FOREIGN KEY (CheckedByPassengerKey) REFERENCES Passengers (PassengerKey)
) PRIMARY KEY (BagTagNumber);

CREATE TABLE BagEvents (
  BagEventId STRING(64) NOT NULL,
  EventTimeUtc TIMESTAMP NOT NULL,
  EventForBagTagNumber STRING(10) NOT NULL,
  EventAtAirportCode STRING(3) NOT NULL,
  EventForFlightKey STRING(64),
  BagEventTypeCode STRING(64) NOT NULL,
  BagEventTypeScheme STRING(64) AS (IF(BagEventTypeCode IS NOT NULL, 'bag-event-type', NULL)) STORED,
  CONSTRAINT FK_BagEvents_Bag FOREIGN KEY (EventForBagTagNumber) REFERENCES Bags (BagTagNumber),
  CONSTRAINT FK_BagEvents_Airport FOREIGN KEY (EventAtAirportCode) REFERENCES Airports (IataAirportCode),
  CONSTRAINT FK_BagEvents_Flight FOREIGN KEY (EventForFlightKey) REFERENCES Flights (FlightKey),
  CONSTRAINT FK_BagEvents_Type FOREIGN KEY (BagEventTypeScheme, BagEventTypeCode) REFERENCES Concepts (SchemeCode, ConceptCode)
) PRIMARY KEY (BagEventId);

CREATE TABLE MishandledBagCases (
  CaseFileReference STRING(32) NOT NULL,
  CaseStatus STRING(32) NOT NULL,
  CONSTRAINT CK_MishandledBagCases_Status CHECK (CaseStatus IN ('OPEN', 'TRACING', 'LOCATED', 'DELIVERED', 'CLOSED'))
) PRIMARY KEY (CaseFileReference);

CREATE TABLE MishandledBagCaseBags (
  CaseFileReference STRING(32) NOT NULL,
  BagTagNumber STRING(10) NOT NULL,
  CONSTRAINT FK_MBCB_Case FOREIGN KEY (CaseFileReference) REFERENCES MishandledBagCases (CaseFileReference),
  CONSTRAINT FK_MBCB_Bag FOREIGN KEY (BagTagNumber) REFERENCES Bags (BagTagNumber)
) PRIMARY KEY (CaseFileReference, BagTagNumber);

CREATE TABLE MishandledBagCaseReflights (
  CaseFileReference STRING(32) NOT NULL,
  FlightKey STRING(64) NOT NULL,
  CONSTRAINT FK_MBCR_Case FOREIGN KEY (CaseFileReference) REFERENCES MishandledBagCases (CaseFileReference),
  CONSTRAINT FK_MBCR_Flight FOREIGN KEY (FlightKey) REFERENCES Flights (FlightKey)
) PRIMARY KEY (CaseFileReference, FlightKey);

-- =============================================================================
-- SECTION 6: CREW & VOYAGE INTELLIGENCE DOMAIN (avcrew)
-- =============================================================================

CREATE TABLE CrewMembers (
  CrewMemberId STRING(64) NOT NULL,
  CrewRank STRING(32) NOT NULL,
  BasedAtAirportCode STRING(3) NOT NULL,
  CONSTRAINT CK_CrewMembers_Rank CHECK (CrewRank IN ('CAPTAIN', 'FIRST_OFFICER', 'PURSER', 'CABIN_SENIOR', 'CABIN_CREW')),
  CONSTRAINT FK_CrewMembers_Airport FOREIGN KEY (BasedAtAirportCode) REFERENCES Airports (IataAirportCode)
) PRIMARY KEY (CrewMemberId);

CREATE TABLE CrewAssignments (
  AssignmentId STRING(64) NOT NULL,
  DutyRole STRING(32) NOT NULL,
  AssignedCrewMemberId STRING(64) NOT NULL,
  AssignedToFlightKey STRING(64) NOT NULL,
  CONSTRAINT CK_CrewAssignments_DutyRole CHECK (DutyRole IN ('PIC', 'FO', 'SCCM', 'CABIN_LEAD', 'CABIN_ATTENDANT')),
  CONSTRAINT FK_CrewAssignments_Crew FOREIGN KEY (AssignedCrewMemberId) REFERENCES CrewMembers (CrewMemberId),
  CONSTRAINT FK_CrewAssignments_Flight FOREIGN KEY (AssignedToFlightKey) REFERENCES Flights (FlightKey)
) PRIMARY KEY (AssignmentId);

CREATE TABLE VoyageReports (
  VoyageReportId STRING(64) NOT NULL,
  SubmittedTimeUtc TIMESTAMP NOT NULL,
  ReportForFlightKey STRING(64) NOT NULL,
  SubmittedByCrewMemberId STRING(64) NOT NULL,
  CONSTRAINT FK_VoyageReports_Flight FOREIGN KEY (ReportForFlightKey) REFERENCES Flights (FlightKey),
  CONSTRAINT FK_VoyageReports_Crew FOREIGN KEY (SubmittedByCrewMemberId) REFERENCES CrewMembers (CrewMemberId)
) PRIMARY KEY (VoyageReportId);

CREATE TABLE Observations (
  ObservationId STRING(64) NOT NULL,
  Summary STRING(1000) NOT NULL,
  Confidence FLOAT64 NOT NULL,
  OriginalExcerptRef STRING(128),
  ExtractorVersion STRING(32) NOT NULL,
  PromptVersion STRING(32),
  TaxonomyVersion STRING(32) NOT NULL,
  ModelId STRING(64) NOT NULL,
  ExtractedTimeUtc TIMESTAMP NOT NULL,
  PrimaryCategoryCode STRING(64) NOT NULL,
  PrimaryCategoryScheme STRING(64) AS (IF(PrimaryCategoryCode IS NOT NULL, 'observation-category', NULL)) STORED,
  PolarityCode STRING(64) NOT NULL,
  PolarityScheme STRING(64) AS (IF(PolarityCode IS NOT NULL, 'observation-polarity', NULL)) STORED,
  ReviewStatusCode STRING(64) NOT NULL,
  ReviewStatusScheme STRING(64) AS (IF(ReviewStatusCode IS NOT NULL, 'observation-review-status', NULL)) STORED,
  AttributedToOrganisationId STRING(64),
  ObservedAtStationAirportCode STRING(3),
  SupersededByObservationId STRING(64),
  CONSTRAINT CK_Observations_Confidence CHECK (Confidence >= 0.0 AND Confidence <= 1.0),
  CONSTRAINT FK_Observations_PrimaryCategory FOREIGN KEY (PrimaryCategoryScheme, PrimaryCategoryCode) REFERENCES Concepts (SchemeCode, ConceptCode),
  CONSTRAINT FK_Observations_Polarity FOREIGN KEY (PolarityScheme, PolarityCode) REFERENCES Concepts (SchemeCode, ConceptCode),
  CONSTRAINT FK_Observations_ReviewStatus FOREIGN KEY (ReviewStatusScheme, ReviewStatusCode) REFERENCES Concepts (SchemeCode, ConceptCode),
  CONSTRAINT FK_Observations_Airport FOREIGN KEY (ObservedAtStationAirportCode) REFERENCES Airports (IataAirportCode)
) PRIMARY KEY (ObservationId);

CREATE TABLE VoyageReportObservations (
  VoyageReportId STRING(64) NOT NULL,
  ObservationId STRING(64) NOT NULL,
  CONSTRAINT FK_VRO_Report FOREIGN KEY (VoyageReportId) REFERENCES VoyageReports (VoyageReportId),
  CONSTRAINT FK_VRO_Observation FOREIGN KEY (ObservationId) REFERENCES Observations (ObservationId)
) PRIMARY KEY (VoyageReportId, ObservationId);

CREATE TABLE BriefingPacks (
  BriefingPackId STRING(64) NOT NULL,
  GeneratedTimeUtc TIMESTAMP NOT NULL,
  BriefingForFlightKey STRING(64) NOT NULL,
  CONSTRAINT FK_BriefingPacks_Flight FOREIGN KEY (BriefingForFlightKey) REFERENCES Flights (FlightKey)
) PRIMARY KEY (BriefingPackId);

-- =============================================================================
-- SECTION 7: AIRPORT DUTY-FREE RETAIL DOMAIN (avrtl)
-- =============================================================================

CREATE TABLE RetailOutlets (
  OutletCode STRING(32) NOT NULL,
  OutletName STRING(160) NOT NULL,
  TerminalArea STRING(64),
  OutletAtAirportCode STRING(3) NOT NULL,
  CONSTRAINT FK_RetailOutlets_Airport FOREIGN KEY (OutletAtAirportCode) REFERENCES Airports (IataAirportCode)
) PRIMARY KEY (OutletCode);

CREATE TABLE RetailProducts (
  SkuCode STRING(32) NOT NULL,
  ProductName STRING(160) NOT NULL,
  CategoryCode STRING(64) NOT NULL,
  CategoryScheme STRING(64) AS (IF(CategoryCode IS NOT NULL, 'retail-product-category', NULL)) STORED,
  CONSTRAINT FK_RetailProducts_Category FOREIGN KEY (CategoryScheme, CategoryCode) REFERENCES Concepts (SchemeCode, ConceptCode)
) PRIMARY KEY (SkuCode);

CREATE TABLE RetailSales (
  SaleId STRING(64) NOT NULL,
  SaleTimeUtc TIMESTAMP NOT NULL,
  AtOutletCode STRING(32) NOT NULL,
  EarnsAccrualId STRING(64),
  PaidWithRedemptionId STRING(64),
  BoardingPassFlightKey STRING(64),
  CONSTRAINT FK_RetailSales_Outlet FOREIGN KEY (AtOutletCode) REFERENCES RetailOutlets (OutletCode),
  CONSTRAINT FK_RetailSales_Accrual FOREIGN KEY (EarnsAccrualId) REFERENCES Accruals (AccrualId),
  CONSTRAINT FK_RetailSales_Redemption FOREIGN KEY (PaidWithRedemptionId) REFERENCES Redemptions (RedemptionId),
  CONSTRAINT FK_RetailSales_Flight FOREIGN KEY (BoardingPassFlightKey) REFERENCES Flights (FlightKey)
) PRIMARY KEY (SaleId);

CREATE TABLE RetailSaleLines (
  SaleLineId STRING(64) NOT NULL,
  Quantity INT64 NOT NULL,
  PaidAmountUsd NUMERIC NOT NULL,
  ForProductSkuCode STRING(32) NOT NULL,
  CONSTRAINT CK_RetailSaleLines_Quantity CHECK (Quantity >= 1),
  CONSTRAINT CK_RetailSaleLines_PaidAmount CHECK (PaidAmountUsd >= 0),
  CONSTRAINT FK_RetailSaleLines_Product FOREIGN KEY (ForProductSkuCode) REFERENCES RetailProducts (SkuCode)
) PRIMARY KEY (SaleLineId);

CREATE TABLE RetailSaleHasLines (
  SaleId STRING(64) NOT NULL,
  SaleLineId STRING(64) NOT NULL,
  CONSTRAINT FK_RSHL_Sale FOREIGN KEY (SaleId) REFERENCES RetailSales (SaleId),
  CONSTRAINT FK_RSHL_Line FOREIGN KEY (SaleLineId) REFERENCES RetailSaleLines (SaleLineId)
) PRIMARY KEY (SaleId, SaleLineId);

-- =============================================================================
-- SECTION 8: PROPERTY GRAPH SCHEMA
-- =============================================================================

CREATE OR REPLACE PROPERTY GRAPH SkybridgeAviationGraph
  NODE TABLES (
    -- SKOS Taxonomy Nodes
    ConceptSchemes
      DEFAULT LABEL OPTIONS (
        description = "Controlled SKOS concept scheme defining a governed aviation taxonomy.",
        synonyms = ["taxonomy", "vocabulary", "scheme", "classification"]
      ) NO PROPERTIES
      LABEL ConceptScheme PROPERTIES (SchemeCode, SchemeIri, PrefLabel, Definition, Creator, ScopeNote, VersionInfo),

    Concepts
      DEFAULT LABEL OPTIONS (
        description = "Governed SKOS concept belonging to a controlled aviation vocabulary.",
        synonyms = ["term", "code", "category", "concept"]
      ) NO PROPERTIES
      LABEL SkosConcept PROPERTIES (SchemeCode, ConceptCode, ConceptIri, PrefLabel, Notations, Definition, ScopeNote, IsTopConcept, IsAssignable, ExtraAttributes),

    -- Core Reference Nodes
    Countries
      DEFAULT LABEL OPTIONS (
        description = "ISO 3166 sovereign country or territory.",
        synonyms = ["nation", "state", "territory", "country"]
      ) NO PROPERTIES
      LABEL Country PROPERTIES (IsoCountryCode, IsoAlpha3CountryCode, CountryName)
      LABEL Place NO PROPERTIES
      LABEL Entity NO PROPERTIES,

    Cities
      DEFAULT LABEL OPTIONS (
        description = "Metropolitan area identified by a 3-letter IATA city code.",
        synonyms = ["metropolis", "municipality", "town", "city"]
      ) NO PROPERTIES
      LABEL City PROPERTIES (IataCityCode, CityName)
      LABEL Place NO PROPERTIES
      LABEL Entity NO PROPERTIES,

    Airports
      DEFAULT LABEL OPTIONS (
        description = "Commercial airport or station identified by IATA and ICAO codes.",
        synonyms = ["station", "airfield", "terminal", "hub"]
      ) NO PROPERTIES
      LABEL Airport PROPERTIES (IataAirportCode, IcaoAirportCode, AirportName, TimeZoneId)
      LABEL Place NO PROPERTIES
      LABEL Entity NO PROPERTIES,

    Routes
      DEFAULT LABEL OPTIONS (
        description = "Directional airport-pair corridor.",
        synonyms = ["corridor", "sector", "pair", "lane"]
      ) NO PROPERTIES
      LABEL Route PROPERTIES (RouteKey, GreatCircleDistanceKm)
      LABEL Entity NO PROPERTIES,

    AircraftTypes
      DEFAULT LABEL OPTIONS (
        description = "Fleet aircraft subtype such as A350-900 or B787-9.",
        synonyms = ["fleet", "subtype", "model", "equipment"]
      ) NO PROPERTIES
      LABEL AircraftType PROPERTIES (IataAircraftTypeCode, ManufacturerName, ModelName, BodyType)
      LABEL Entity NO PROPERTIES,

    Aircrafts
      DEFAULT LABEL OPTIONS (
        description = "Individual airframe identified by tail registration number.",
        synonyms = ["airframe", "plane", "tail", "jet"]
      ) NO PROPERTIES
      LABEL Aircraft PROPERTIES (RegistrationNumber, AircraftStatus)
      LABEL Entity NO PROPERTIES,

    Organisations
      DEFAULT LABEL OPTIONS (
        description = "Legal or operating business organisation across the aviation group and partners.",
        synonyms = ["company", "corporation", "firm", "vendor"]
      ) NO PROPERTIES
      LABEL Organisation PROPERTIES (OrganisationId, OrganisationName, OrganisationType)
      LABEL Agent NO PROPERTIES,

    Alliances
      DEFAULT LABEL OPTIONS (
        description = "Global airline marketing and frequent-flyer alliance.",
        synonyms = ["coalition", "consortium", "network", "alliance"]
      ) NO PROPERTIES
      LABEL Alliance PROPERTIES (AllianceCode, OrganisationId, OrganisationName, OrganisationType)
      LABEL Organisation PROPERTIES (OrganisationId, OrganisationName, OrganisationType)
      LABEL Agent NO PROPERTIES,

    Airlines
      DEFAULT LABEL OPTIONS (
        description = "Operating or marketing air carrier.",
        synonyms = ["carrier", "operator", "airline", "flyer"]
      ) NO PROPERTIES
      LABEL Airline PROPERTIES (IataAirlineCode, IcaoAirlineCode, OrganisationId, OrganisationName, OrganisationType)
      LABEL Organisation PROPERTIES (OrganisationId, OrganisationName, OrganisationType)
      LABEL Agent NO PROPERTIES,

    People
      DEFAULT LABEL OPTIONS (
        description = "Golden-record natural person (customer, member, passenger, or employee).",
        synonyms = ["individual", "customer", "person", "traveller"]
      ) NO PROPERTIES
      LABEL Person PROPERTIES (PersonId, FullName)
      LABEL Agent NO PROPERTIES,

    -- Flight Operations Nodes
    Flights
      DEFAULT LABEL OPTIONS (
        description = "Dated operating flight leg between departure and arrival airports.",
        synonyms = ["leg", "sortie", "flight", "departure"]
      ) NO PROPERTIES
      LABEL Flight PROPERTIES (FlightKey, CarrierCode, FlightNumber, ScheduledDepartureDateLocal, ScheduledDepartureTimeUtc, ScheduledArrivalTimeUtc, ActualDepartureTimeUtc, ActualArrivalTimeUtc, DepartureUtcOffsetMinutes, ScheduledArrivalUtcOffsetMinutes, ActualArrivalUtcOffsetMinutes, FlightStatus)
      LABEL Event NO PROPERTIES,

    Delays
      DEFAULT LABEL OPTIONS (
        description = "Operational departure or arrival delay classified by a leaf IATA delay code.",
        synonyms = ["disruption", "hold", "delay", "lateness"]
      ) NO PROPERTIES
      LABEL Delay PROPERTIES (DelayId, DelayMinutes, DelayPhase, DelayCode)
      LABEL Event NO PROPERTIES,

    -- Loyalty Nodes
    LoyaltyProgrammes
      DEFAULT LABEL OPTIONS (
        description = "Frequent-flyer loyalty programme operated by an airline group.",
        synonyms = ["programme", "club", "rewards", "scheme"]
      ) NO PROPERTIES
      LABEL LoyaltyProgramme PROPERTIES (ProgrammeCode, ProgrammeName)
      LABEL Entity NO PROPERTIES,

    LoyaltyPartners
      DEFAULT LABEL OPTIONS (
        description = "Commercial or airline partner participating in point earning or redemption.",
        synonyms = ["merchant", "partner", "affiliate", "sponsor"]
      ) NO PROPERTIES
      LABEL LoyaltyPartner PROPERTIES (PartnerCode, PartnerCategory, OrganisationId, OrganisationName, OrganisationType)
      LABEL Organisation PROPERTIES (OrganisationId, OrganisationName, OrganisationType)
      LABEL Agent NO PROPERTIES,

    LoyaltyAccounts
      DEFAULT LABEL OPTIONS (
        description = "Frequent-flyer membership account holding reward points and status tier.",
        synonyms = ["membership", "account", "wallet", "profile"]
      ) NO PROPERTIES
      LABEL LoyaltyAccount PROPERTIES (MemberProfileId, MembershipNumber, RewardMilesBalance, StatusPointsBalance, TierCode)
      LABEL Entity NO PROPERTIES,

    TierStatuses
      DEFAULT LABEL OPTIONS (
        description = "Time-bounded tier membership record for a loyalty account.",
        synonyms = ["status", "tier", "level", "standing"]
      ) NO PROPERTIES
      LABEL TierStatus PROPERTIES (TierStatusId, EffectiveFrom, EffectiveTo, TierCode)
      LABEL Event NO PROPERTIES,

    Accruals
      DEFAULT LABEL OPTIONS (
        description = "Points-earning transaction credited to a loyalty account.",
        synonyms = ["earning", "credit", "accrual", "award"]
      ) NO PROPERTIES
      LABEL Accrual PROPERTIES (AccrualId, RewardMilesEarned, PostedTimeUtc, AccrualSourceTypeCode)
      LABEL Event NO PROPERTIES,

    Redemptions
      DEFAULT LABEL OPTIONS (
        description = "Points-burning award transaction debited from a loyalty account.",
        synonyms = ["burn", "debit", "redemption", "spend"]
      ) NO PROPERTIES
      LABEL Redemption PROPERTIES (RedemptionId, RewardMilesBurned, RedeemedTimeUtc, RedemptionTypeCode)
      LABEL Event NO PROPERTIES,

    -- Reservations, Ticketing & Airport Nodes
    PointsOfSale
      DEFAULT LABEL OPTIONS (
        description = "Sales channel or office where a booking was created.",
        synonyms = ["channel", "agency", "office", "storefront"]
      ) NO PROPERTIES
      LABEL PointOfSale PROPERTIES (PosCode, ChannelType)
      LABEL Entity NO PROPERTIES,

    Bookings
      DEFAULT LABEL OPTIONS (
        description = "Passenger Name Record (PNR) reservation.",
        synonyms = ["pnr", "reservation", "booking", "itinerary"]
      ) NO PROPERTIES
      LABEL Booking PROPERTIES (BookingKey, RecordLocator, BookingStatus)
      LABEL Document NO PROPERTIES,

    Passengers
      DEFAULT LABEL OPTIONS (
        description = "Contextual traveller role within a specific booking.",
        synonyms = ["traveller", "pax", "passenger", "guest"]
      ) NO PROPERTIES
      LABEL Passenger PROPERTIES (PassengerKey, PassengerTypeCode)
      LABEL Role NO PROPERTIES,

    Journeys
      DEFAULT LABEL OPTIONS (
        description = "End-to-end directional travel journey within a booking.",
        synonyms = ["trip", "itinerary", "journey", "bound"]
      ) NO PROPERTIES
      LABEL Journey PROPERTIES (JourneyKey)
      LABEL Entity NO PROPERTIES,

    FlightSegments
      DEFAULT LABEL OPTIONS (
        description = "Operational flight segment marketed or operated in a schedule.",
        synonyms = ["segment", "leg", "sector", "flightsegment"]
      ) NO PROPERTIES
      LABEL FlightSegment PROPERTIES (FlightSegmentKey)
      LABEL Entity NO PROPERTIES,

    BookedSegments
      DEFAULT LABEL OPTIONS (
        description = "Booked passenger segment with cabin, booking class, and transport mode.",
        synonyms = ["segment", "coupon", "leg", "booking"]
      ) NO PROPERTIES
      LABEL BookedSegment PROPERTIES (BookedSegmentKey, CabinCode, TransportModeCode, BookingClassCode)
      LABEL Entity NO PROPERTIES,

    Connections
      DEFAULT LABEL OPTIONS (
        description = "Inbound-to-outbound passenger transfer link for MCT misconnection analysis.",
        synonyms = ["transfer", "layover", "connection", "transit"]
      ) NO PROPERTIES
      LABEL Connection PROPERTIES (ConnectionKey, MinimumConnectMinutes, ActualConnectMinutes)
      LABEL Entity NO PROPERTIES,

    SpecialServiceRequests
      DEFAULT LABEL OPTIONS (
        description = "IATA SSR service request (PRM, special meals, seating, pets) linked to ssr-type taxonomy.",
        synonyms = ["ssr", "assistance", "request", "meal"]
      ) NO PROPERTIES
      LABEL SpecialServiceRequest PROPERTIES (SsrKey, SsrCode, SsrFreeText, SsrTypeCode)
      LABEL Entity NO PROPERTIES,

    SeatAssignments
      DEFAULT LABEL OPTIONS (
        description = "Assigned aircraft seat for a passenger on a booked segment.",
        synonyms = ["seat", "assignment", "berth", "place"]
      ) NO PROPERTIES
      LABEL SeatAssignment PROPERTIES (SeatAssignmentKey, SeatNumber)
      LABEL Entity NO PROPERTIES,

    BaggageAllowances
      DEFAULT LABEL OPTIONS (
        description = "Checked baggage piece and weight allowance for a booked segment.",
        synonyms = ["allowance", "entitlement", "quota", "limit"]
      ) NO PROPERTIES
      LABEL BaggageAllowance PROPERTIES (AllowanceId, MaxPieces, MaxWeightKg)
      LABEL Entity NO PROPERTIES,

    Tickets
      DEFAULT LABEL OPTIONS (
        description = "Accountable electronic flight ticket document.",
        synonyms = ["eticket", "ticket", "document", "fare"]
      ) NO PROPERTIES
      LABEL Ticket PROPERTIES (DocumentNumber, IssuedDate, TotalAmountUsd)
      LABEL AccountableDocument PROPERTIES (DocumentNumber, IssuedDate, TotalAmountUsd)
      LABEL Document NO PROPERTIES,

    Emds
      DEFAULT LABEL OPTIONS (
        description = "Electronic Miscellaneous Document (EMD) for ancillary fees.",
        synonyms = ["emd", "ancillary", "voucher", "receipt"]
      ) NO PROPERTIES
      LABEL Emd PROPERTIES (DocumentNumber, IssuedDate, TotalAmountUsd)
      LABEL AccountableDocument PROPERTIES (DocumentNumber, IssuedDate, TotalAmountUsd)
      LABEL Document NO PROPERTIES,

    Coupons
      DEFAULT LABEL OPTIONS (
        description = "Individual flight coupon belonging to an electronic ticket.",
        synonyms = ["coupon", "voucher", "stub", "segment"]
      ) NO PROPERTIES
      LABEL Coupon PROPERTIES (CouponKey, CouponStatus)
      LABEL Entity NO PROPERTIES,

    TravelDocuments
      DEFAULT LABEL OPTIONS (
        description = "Passenger identity or travel document such as passport or visa.",
        synonyms = ["passport", "visa", "id", "credential"]
      ) NO PROPERTIES
      LABEL TravelDocument PROPERTIES (TravelDocumentKey, DocumentType, ExpiryDate)
      LABEL Document NO PROPERTIES,

    CheckIns
      DEFAULT LABEL OPTIONS (
        description = "Passenger check-in acceptance event for a flight.",
        synonyms = ["checkin", "acceptance", "registration", "clearance"]
      ) NO PROPERTIES
      LABEL CheckIn PROPERTIES (CheckInId, CheckInTimeUtc)
      LABEL Event NO PROPERTIES,

    Boardings
      DEFAULT LABEL OPTIONS (
        description = "Passenger gate boarding event for a flight.",
        synonyms = ["boarding", "embarkation", "gate", "scan"]
      ) NO PROPERTIES
      LABEL Boarding PROPERTIES (BoardingId, BoardingTimeUtc)
      LABEL Event NO PROPERTIES,

    -- Baggage Nodes
    Bags
      DEFAULT LABEL OPTIONS (
        description = "Checked baggage piece identified by a 10-digit IATA license plate.",
        synonyms = ["luggage", "baggage", "suitcase", "bag"]
      ) NO PROPERTIES
      LABEL Bag PROPERTIES (BagTagNumber, BagWeightKg)
      LABEL Entity NO PROPERTIES,

    BagEvents
      DEFAULT LABEL OPTIONS (
        description = "Baggage handling scan event (check-in, sort, load, transfer, arrival).",
        synonyms = ["scan", "tracking", "milestone", "event"]
      ) NO PROPERTIES
      LABEL BagEvent PROPERTIES (BagEventId, EventTimeUtc, BagEventTypeCode)
      LABEL Event NO PROPERTIES,

    MishandledBagCases
      DEFAULT LABEL OPTIONS (
        description = "WorldTracer-style mishandled baggage recovery file.",
        synonyms = ["claim", "case", "pir", "recovery"]
      ) NO PROPERTIES
      LABEL MishandledBagCase PROPERTIES (CaseFileReference, CaseStatus)
      LABEL Document NO PROPERTIES,

    -- Crew & Voyage Intelligence Nodes
    CrewMembers
      DEFAULT LABEL OPTIONS (
        description = "Operating flight deck or cabin crew member.",
        synonyms = ["crew", "pilot", "attendant", "staff"]
      ) NO PROPERTIES
      LABEL CrewMember PROPERTIES (CrewMemberId, CrewRank)
      LABEL Agent NO PROPERTIES,

    CrewAssignments
      DEFAULT LABEL OPTIONS (
        description = "Assignment of a crew member to an operating flight.",
        synonyms = ["roster", "pairing", "duty", "assignment"]
      ) NO PROPERTIES
      LABEL CrewAssignment PROPERTIES (AssignmentId, DutyRole)
      LABEL Event NO PROPERTIES,

    VoyageReports
      DEFAULT LABEL OPTIONS (
        description = "Electronic voyage report submitted by operating cabin crew.",
        synonyms = ["report", "log", "debrief", "submission"]
      ) NO PROPERTIES
      LABEL VoyageReport PROPERTIES (VoyageReportId, SubmittedTimeUtc)
      LABEL Document NO PROPERTIES,

    Observations
      DEFAULT LABEL OPTIONS (
        description = "Structured operational or service observation extracted from a voyage report.",
        synonyms = ["insight", "finding", "note", "observation"]
      ) NO PROPERTIES
      LABEL Observation PROPERTIES (ObservationId, Summary, Confidence, OriginalExcerptRef, ExtractorVersion, PromptVersion, TaxonomyVersion, ModelId, ExtractedTimeUtc, PrimaryCategoryCode, PolarityCode, ReviewStatusCode)
      LABEL Event NO PROPERTIES,

    BriefingPacks
      DEFAULT LABEL OPTIONS (
        description = "Pre-departure sector intelligence pack prepared for operating crew.",
        synonyms = ["briefing", "pack", "dossier", "summary"]
      ) NO PROPERTIES
      LABEL BriefingPack PROPERTIES (BriefingPackId, GeneratedTimeUtc)
      LABEL Document NO PROPERTIES,

    -- Airport Duty-Free Retail Nodes
    RetailOutlets
      DEFAULT LABEL OPTIONS (
        description = "Airport duty-free or travel retail store.",
        synonyms = ["store", "shop", "boutique", "outlet"]
      ) NO PROPERTIES
      LABEL RetailOutlet PROPERTIES (OutletCode, OutletName, TerminalArea)
      LABEL Place NO PROPERTIES
      LABEL Entity NO PROPERTIES,

    RetailProducts
      DEFAULT LABEL OPTIONS (
        description = "Duty-free or travel retail merchandise SKU.",
        synonyms = ["product", "item", "merchandise", "sku"]
      ) NO PROPERTIES
      LABEL RetailProduct PROPERTIES (SkuCode, ProductName, CategoryCode)
      LABEL Entity NO PROPERTIES,

    RetailSales
      DEFAULT LABEL OPTIONS (
        description = "Point-of-sale retail transaction at an airport outlet.",
        synonyms = ["purchase", "transaction", "sale", "order"]
      ) NO PROPERTIES
      LABEL RetailSale PROPERTIES (SaleId, SaleTimeUtc)
      LABEL Event NO PROPERTIES,

    RetailSaleLines
      DEFAULT LABEL OPTIONS (
        description = "Individual product line item within a retail sale.",
        synonyms = ["line", "item", "entry", "detail"]
      ) NO PROPERTIES
      LABEL RetailSaleLine PROPERTIES (SaleLineId, Quantity, PaidAmountUsd)
      LABEL Entity NO PROPERTIES
  )
  EDGE TABLES (
    -- SKOS Core Edges
    Concepts AS ConceptInSchemeEdge
      SOURCE KEY (SchemeCode, ConceptCode) REFERENCES Concepts (SchemeCode, ConceptCode)
      DESTINATION KEY (SchemeCode) REFERENCES ConceptSchemes (SchemeCode)
      DEFAULT LABEL OPTIONS (
        description = "Links a SKOS concept to its governing concept scheme.",
        synonyms = ["belongs", "in", "member", "scheme"]
      ) NO PROPERTIES
      LABEL IN_SCHEME NO PROPERTIES,

    ConceptBroaderEdges AS ConceptBroaderEdge
      SOURCE KEY (SchemeCode, ConceptCode) REFERENCES Concepts (SchemeCode, ConceptCode)
      DESTINATION KEY (SchemeCode, BroaderConceptCode) REFERENCES Concepts (SchemeCode, ConceptCode)
      DEFAULT LABEL OPTIONS (
        description = "Links a narrower SKOS concept to its broader parent concept.",
        synonyms = ["broader", "parent", "generalizes", "superclass"]
      ) NO PROPERTIES
      LABEL BROADER NO PROPERTIES,

    ConceptBroaderEdges AS ConceptNarrowerEdge
      SOURCE KEY (SchemeCode, BroaderConceptCode) REFERENCES Concepts (SchemeCode, ConceptCode)
      DESTINATION KEY (SchemeCode, ConceptCode) REFERENCES Concepts (SchemeCode, ConceptCode)
      DEFAULT LABEL OPTIONS (
        description = "Links a broader SKOS concept to its narrower child concept.",
        synonyms = ["narrower", "child", "specializes", "subclass"]
      ) NO PROPERTIES
      LABEL NARROWER NO PROPERTIES,

    ConceptRelatedEdges AS ConceptRelatedEdge
      SOURCE KEY (FromSchemeCode, FromConceptCode) REFERENCES Concepts (SchemeCode, ConceptCode)
      DESTINATION KEY (ToSchemeCode, ToConceptCode) REFERENCES Concepts (SchemeCode, ConceptCode)
      DEFAULT LABEL OPTIONS (
        description = "Associative or cross-scheme mapping between two SKOS concepts.",
        synonyms = ["related", "mapped", "linked", "associated"]
      ) NO PROPERTIES
      LABEL RELATED PROPERTIES (RelationType),

    -- Core Reference Edges
    Cities AS CityInCountryEdge
      SOURCE KEY (IataCityCode) REFERENCES Cities (IataCityCode)
      DESTINATION KEY (CountryCode) REFERENCES Countries (IsoCountryCode)
      DEFAULT LABEL OPTIONS (
        description = "Links a city to its sovereign country.",
        synonyms = ["located", "in", "country", "belongs"]
      ) NO PROPERTIES
      LABEL CITY_IN_COUNTRY NO PROPERTIES,

    Airports AS AirportInCityEdge
      SOURCE KEY (IataAirportCode) REFERENCES Airports (IataAirportCode)
      DESTINATION KEY (CityCode) REFERENCES Cities (IataCityCode)
      DEFAULT LABEL OPTIONS (
        description = "Links an airport to the metropolitan city it serves.",
        synonyms = ["serves", "located", "city", "in"]
      ) NO PROPERTIES
      LABEL AIRPORT_IN_CITY NO PROPERTIES,

    Airports AS AirportInCountryEdge
      SOURCE KEY (IataAirportCode) REFERENCES Airports (IataAirportCode)
      DESTINATION KEY (CountryCode) REFERENCES Countries (IsoCountryCode)
      DEFAULT LABEL OPTIONS (
        description = "Links an airport to its sovereign country.",
        synonyms = ["located", "in", "country", "territory"]
      ) NO PROPERTIES
      LABEL AIRPORT_IN_COUNTRY NO PROPERTIES,

    Routes AS RouteOriginAirportEdge
      SOURCE KEY (RouteKey) REFERENCES Routes (RouteKey)
      DESTINATION KEY (OriginAirportCode) REFERENCES Airports (IataAirportCode)
      DEFAULT LABEL OPTIONS (
        description = "Links a directional route to its origin airport.",
        synonyms = ["starts", "originates", "from", "departs"]
      ) NO PROPERTIES
      LABEL ORIGIN_AIRPORT NO PROPERTIES,

    Routes AS RouteDestinationAirportEdge
      SOURCE KEY (RouteKey) REFERENCES Routes (RouteKey)
      DESTINATION KEY (DestinationAirportCode) REFERENCES Airports (IataAirportCode)
      DEFAULT LABEL OPTIONS (
        description = "Links a directional route to its destination airport.",
        synonyms = ["ends", "terminates", "arrives", "to"]
      ) NO PROPERTIES
      LABEL DESTINATION_AIRPORT NO PROPERTIES,

    Aircrafts AS AircraftOfTypeEdge
      SOURCE KEY (RegistrationNumber) REFERENCES Aircrafts (RegistrationNumber)
      DESTINATION KEY (AircraftTypeCode) REFERENCES AircraftTypes (IataAircraftTypeCode)
      DEFAULT LABEL OPTIONS (
        description = "Links an individual aircraft to its fleet aircraft type.",
        synonyms = ["type", "model", "variant", "class"]
      ) NO PROPERTIES
      LABEL OF_TYPE NO PROPERTIES,

    Aircrafts AS AircraftOwnedOrLeasedByEdge
      SOURCE KEY (RegistrationNumber) REFERENCES Aircrafts (RegistrationNumber)
      DESTINATION KEY (OwnedOrLeasedByOrganisationId) REFERENCES Organisations (OrganisationId)
      DEFAULT LABEL OPTIONS (
        description = "Links an aircraft to its owning or leasing organisation.",
        synonyms = ["owned", "leased", "held", "lessor"]
      ) NO PROPERTIES
      LABEL OWNED_OR_LEASED_BY NO PROPERTIES,

    Airlines AS AirlineMemberOfAllianceEdge
      SOURCE KEY (OrganisationId) REFERENCES Airlines (OrganisationId)
      DESTINATION KEY (MemberOfAllianceId) REFERENCES Alliances (OrganisationId)
      DEFAULT LABEL OPTIONS (
        description = "Links an airline to its global airline alliance.",
        synonyms = ["member", "belongs", "affiliated", "alliance"]
      ) NO PROPERTIES
      LABEL MEMBER_OF NO PROPERTIES,

    Organisations AS OrganisationSubsidiaryOfEdge
      SOURCE KEY (OrganisationId) REFERENCES Organisations (OrganisationId)
      DESTINATION KEY (SubsidiaryOfOrganisationId) REFERENCES Organisations (OrganisationId)
      DEFAULT LABEL OPTIONS (
        description = "Links a subsidiary organisation to its parent organisation.",
        synonyms = ["subsidiary", "owned", "parent", "under"]
      ) NO PROPERTIES
      LABEL SUBSIDIARY_OF NO PROPERTIES,

    -- Flight Operations Edges
    Flights AS FlightOperatedByAirlineEdge
      SOURCE KEY (FlightKey) REFERENCES Flights (FlightKey)
      DESTINATION KEY (OperatedByAirlineId) REFERENCES Airlines (OrganisationId)
      DEFAULT LABEL OPTIONS (
        description = "Links an operating flight to its operating airline.",
        synonyms = ["operated", "carrier", "airline", "flown"]
      ) NO PROPERTIES
      LABEL OPERATED_BY_AIRLINE NO PROPERTIES,

    Flights AS FlightOperatedByAircraftEdge
      SOURCE KEY (FlightKey) REFERENCES Flights (FlightKey)
      DESTINATION KEY (OperatedByAircraftReg) REFERENCES Aircrafts (RegistrationNumber)
      DEFAULT LABEL OPTIONS (
        description = "Links an operating flight to the assigned airframe.",
        synonyms = ["aircraft", "tail", "flown", "uses"]
      ) NO PROPERTIES
      LABEL OPERATED_BY_AIRCRAFT NO PROPERTIES,

    Flights AS FlightDepartsFromEdge
      SOURCE KEY (FlightKey) REFERENCES Flights (FlightKey)
      DESTINATION KEY (DepartsFromAirportCode) REFERENCES Airports (IataAirportCode)
      DEFAULT LABEL OPTIONS (
        description = "Links an operating flight to its departure airport.",
        synonyms = ["departs", "origin", "from", "leaves"]
      ) NO PROPERTIES
      LABEL DEPARTS_FROM NO PROPERTIES,

    Flights AS FlightArrivesAtEdge
      SOURCE KEY (FlightKey) REFERENCES Flights (FlightKey)
      DESTINATION KEY (ArrivesAtAirportCode) REFERENCES Airports (IataAirportCode)
      DEFAULT LABEL OPTIONS (
        description = "Links an operating flight to its arrival airport.",
        synonyms = ["arrives", "destination", "lands", "to"]
      ) NO PROPERTIES
      LABEL ARRIVES_AT NO PROPERTIES,

    Flights AS FlightFliesRouteEdge
      SOURCE KEY (FlightKey) REFERENCES Flights (FlightKey)
      DESTINATION KEY (FliesRouteKey) REFERENCES Routes (RouteKey)
      DEFAULT LABEL OPTIONS (
        description = "Links an operating flight to its directional route.",
        synonyms = ["flies", "route", "corridor", "serves"]
      ) NO PROPERTIES
      LABEL FLIES_ROUTE NO PROPERTIES,

    FlightDelays
      SOURCE KEY (FlightKey) REFERENCES Flights (FlightKey)
      DESTINATION KEY (DelayId) REFERENCES Delays (DelayId)
      DEFAULT LABEL OPTIONS (
        description = "Links a flight to an operational delay event.",
        synonyms = ["delayed", "disruption", "has", "incident"]
      ) NO PROPERTIES
      LABEL HAS_DELAY NO PROPERTIES,

    Delays AS DelayHasCodeEdge
      SOURCE KEY (DelayId) REFERENCES Delays (DelayId)
      DESTINATION KEY (DelayCodeScheme, DelayCode) REFERENCES Concepts (SchemeCode, ConceptCode)
      DEFAULT LABEL OPTIONS (
        description = "Classifies a delay event using a leaf IATA delay code.",
        synonyms = ["classified", "code", "reason", "cause"]
      ) NO PROPERTIES
      LABEL HAS_DELAY_CODE NO PROPERTIES,

    -- Loyalty Edges
    LoyaltyProgrammes AS LoyaltyProgrammeOwnedByEdge
      SOURCE KEY (ProgrammeCode) REFERENCES LoyaltyProgrammes (ProgrammeCode)
      DESTINATION KEY (OwnedByOrganisationId) REFERENCES Organisations (OrganisationId)
      DEFAULT LABEL OPTIONS (
        description = "Links a loyalty programme to its owning organisation.",
        synonyms = ["owned", "operated", "sponsor", "parent"]
      ) NO PROPERTIES
      LABEL OWNED_BY NO PROPERTIES,

    PersonLoyaltyAccounts
      SOURCE KEY (PersonId) REFERENCES People (PersonId)
      DESTINATION KEY (MemberProfileId) REFERENCES LoyaltyAccounts (MemberProfileId)
      DEFAULT LABEL OPTIONS (
        description = "Links a person to their frequent-flyer loyalty account.",
        synonyms = ["holds", "owns", "member", "account"]
      ) NO PROPERTIES
      LABEL HOLDS_ACCOUNT NO PROPERTIES,

    LoyaltyAccounts AS LoyaltyAccountEnrolledInEdge
      SOURCE KEY (MemberProfileId) REFERENCES LoyaltyAccounts (MemberProfileId)
      DESTINATION KEY (EnrolledInProgrammeCode) REFERENCES LoyaltyProgrammes (ProgrammeCode)
      DEFAULT LABEL OPTIONS (
        description = "Links a loyalty account to its enrolled loyalty programme.",
        synonyms = ["enrolled", "in", "programme", "member"]
      ) NO PROPERTIES
      LABEL ENROLLED_IN NO PROPERTIES,

    LoyaltyAccounts AS LoyaltyAccountHasTierEdge
      SOURCE KEY (MemberProfileId) REFERENCES LoyaltyAccounts (MemberProfileId)
      DESTINATION KEY (TierCodeScheme, TierCode) REFERENCES Concepts (SchemeCode, ConceptCode)
      DEFAULT LABEL OPTIONS (
        description = "Links a loyalty account to its current tier concept.",
        synonyms = ["tier", "status", "level", "rank"]
      ) NO PROPERTIES
      LABEL HAS_TIER NO PROPERTIES,

    LoyaltyAccountTierStatuses
      SOURCE KEY (MemberProfileId) REFERENCES LoyaltyAccounts (MemberProfileId)
      DESTINATION KEY (TierStatusId) REFERENCES TierStatuses (TierStatusId)
      DEFAULT LABEL OPTIONS (
        description = "Links a loyalty account to its historical tier status records.",
        synonyms = ["history", "status", "tier", "record"]
      ) NO PROPERTIES
      LABEL HAS_TIER_STATUS NO PROPERTIES,

    TierStatuses AS TierStatusHasTierEdge
      SOURCE KEY (TierStatusId) REFERENCES TierStatuses (TierStatusId)
      DESTINATION KEY (TierCodeScheme, TierCode) REFERENCES Concepts (SchemeCode, ConceptCode)
      DEFAULT LABEL OPTIONS (
        description = "Links a tier status record to its loyalty tier concept.",
        synonyms = ["tier", "level", "rank", "classification"]
      ) NO PROPERTIES
      LABEL TIER_STATUS_HAS_TIER NO PROPERTIES,

    Accruals AS AccrualAccruedToEdge
      SOURCE KEY (AccrualId) REFERENCES Accruals (AccrualId)
      DESTINATION KEY (AccruedToAccountId) REFERENCES LoyaltyAccounts (MemberProfileId)
      DEFAULT LABEL OPTIONS (
        description = "Links an accrual transaction to the credited loyalty account.",
        synonyms = ["credited", "earned", "account", "to"]
      ) NO PROPERTIES
      LABEL ACCRUED_TO NO PROPERTIES,

    Accruals AS AccrualWithPartnerEdge
      SOURCE KEY (AccrualId) REFERENCES Accruals (AccrualId)
      DESTINATION KEY (AccruedWithPartnerId) REFERENCES LoyaltyPartners (OrganisationId)
      DEFAULT LABEL OPTIONS (
        description = "Links an accrual transaction to the participating loyalty partner.",
        synonyms = ["partner", "merchant", "with", "source"]
      ) NO PROPERTIES
      LABEL ACCRUED_WITH_PARTNER NO PROPERTIES,

    Accruals AS AccrualHasSourceTypeEdge
      SOURCE KEY (AccrualId) REFERENCES Accruals (AccrualId)
      DESTINATION KEY (AccrualSourceTypeScheme, AccrualSourceTypeCode) REFERENCES Concepts (SchemeCode, ConceptCode)
      DEFAULT LABEL OPTIONS (
        description = "Classifies an accrual transaction by its source type concept.",
        synonyms = ["source", "type", "category", "channel"]
      ) NO PROPERTIES
      LABEL HAS_ACCRUAL_SOURCE_TYPE NO PROPERTIES,

    Redemptions AS RedemptionRedeemedFromEdge
      SOURCE KEY (RedemptionId) REFERENCES Redemptions (RedemptionId)
      DESTINATION KEY (RedeemedFromAccountId) REFERENCES LoyaltyAccounts (MemberProfileId)
      DEFAULT LABEL OPTIONS (
        description = "Links a redemption transaction to the debited loyalty account.",
        synonyms = ["debited", "burned", "from", "account"]
      ) NO PROPERTIES
      LABEL REDEEMED_FROM NO PROPERTIES,

    Redemptions AS RedemptionHasTypeEdge
      SOURCE KEY (RedemptionId) REFERENCES Redemptions (RedemptionId)
      DESTINATION KEY (RedemptionTypeScheme, RedemptionTypeCode) REFERENCES Concepts (SchemeCode, ConceptCode)
      DEFAULT LABEL OPTIONS (
        description = "Classifies a redemption transaction by its redemption type concept.",
        synonyms = ["type", "category", "award", "purpose"]
      ) NO PROPERTIES
      LABEL HAS_REDEMPTION_TYPE NO PROPERTIES,

    -- Reservations, Ticketing & Airport Edges
    PointsOfSale AS PosOwnedByEdge
      SOURCE KEY (PosCode) REFERENCES PointsOfSale (PosCode)
      DESTINATION KEY (OwnedByOrganisationId) REFERENCES Organisations (OrganisationId)
      DEFAULT LABEL OPTIONS (
        description = "Links a point of sale to its owning organisation.",
        synonyms = ["owned", "operated", "agency", "parent"]
      ) NO PROPERTIES
      LABEL OWNED_BY NO PROPERTIES,

    PointsOfSale AS PosCountryEdge
      SOURCE KEY (PosCode) REFERENCES PointsOfSale (PosCode)
      DESTINATION KEY (PosCountryCode) REFERENCES Countries (IsoCountryCode)
      DEFAULT LABEL OPTIONS (
        description = "Links a point of sale to its country.",
        synonyms = ["country", "market", "located", "in"]
      ) NO PROPERTIES
      LABEL POS_COUNTRY NO PROPERTIES,

    Bookings AS BookingBookedThroughEdge
      SOURCE KEY (BookingKey) REFERENCES Bookings (BookingKey)
      DESTINATION KEY (BookedThroughPosCode) REFERENCES PointsOfSale (PosCode)
      DEFAULT LABEL OPTIONS (
        description = "Links a booking to the point of sale where it was created.",
        synonyms = ["booked", "channel", "via", "through"]
      ) NO PROPERTIES
      LABEL BOOKED_THROUGH NO PROPERTIES,

    BookingPassengers
      SOURCE KEY (BookingKey) REFERENCES Bookings (BookingKey)
      DESTINATION KEY (PassengerKey) REFERENCES Passengers (PassengerKey)
      DEFAULT LABEL OPTIONS (
        description = "Links a booking to its included passengers.",
        synonyms = ["includes", "traveller", "passenger", "pax"]
      ) NO PROPERTIES
      LABEL INCLUDES_PASSENGER NO PROPERTIES,

    BookingJourneys
      SOURCE KEY (BookingKey) REFERENCES Bookings (BookingKey)
      DESTINATION KEY (JourneyKey) REFERENCES Journeys (JourneyKey)
      DEFAULT LABEL OPTIONS (
        description = "Links a booking to its journeys.",
        synonyms = ["journey", "trip", "bound", "has"]
      ) NO PROPERTIES
      LABEL HAS_JOURNEY NO PROPERTIES,

    BookingSegments
      SOURCE KEY (BookingKey) REFERENCES Bookings (BookingKey)
      DESTINATION KEY (BookedSegmentKey) REFERENCES BookedSegments (BookedSegmentKey)
      DEFAULT LABEL OPTIONS (
        description = "Links a booking to its booked segments.",
        synonyms = ["segment", "leg", "sector", "has"]
      ) NO PROPERTIES
      LABEL HAS_SEGMENT NO PROPERTIES,

    Passengers AS PassengerPlayedByEdge
      SOURCE KEY (PassengerKey) REFERENCES Passengers (PassengerKey)
      DESTINATION KEY (PlayedByPersonId) REFERENCES People (PersonId)
      DEFAULT LABEL OPTIONS (
        description = "Links a contextual passenger role to the underlying person.",
        synonyms = ["person", "identity", "traveller", "is"]
      ) NO PROPERTIES
      LABEL PLAYED_BY NO PROPERTIES,

    Passengers AS PassengerCreditedToEdge
      SOURCE KEY (PassengerKey) REFERENCES Passengers (PassengerKey)
      DESTINATION KEY (CreditedToAccountId) REFERENCES LoyaltyAccounts (MemberProfileId)
      DEFAULT LABEL OPTIONS (
        description = "Links a passenger to the loyalty account credited for the trip.",
        synonyms = ["credited", "loyalty", "account", "earns"]
      ) NO PROPERTIES
      LABEL CREDITED_TO NO PROPERTIES,

    BookedSegments AS BookedSegmentPartOfJourneyEdge
      SOURCE KEY (BookedSegmentKey) REFERENCES BookedSegments (BookedSegmentKey)
      DESTINATION KEY (PartOfJourneyKey) REFERENCES Journeys (JourneyKey)
      DEFAULT LABEL OPTIONS (
        description = "Links a booked segment to its parent journey.",
        synonyms = ["part", "journey", "belongs", "within"]
      ) NO PROPERTIES
      LABEL PART_OF_JOURNEY NO PROPERTIES,

    BookedSegments AS BookedSegmentOperatedAsEdge
      SOURCE KEY (BookedSegmentKey) REFERENCES BookedSegments (BookedSegmentKey)
      DESTINATION KEY (OperatedAsFlightSegmentKey) REFERENCES FlightSegments (FlightSegmentKey)
      DEFAULT LABEL OPTIONS (
        description = "Links a booked segment to its operational flight segment.",
        synonyms = ["operated", "segment", "maps", "as"]
      ) NO PROPERTIES
      LABEL OPERATED_AS NO PROPERTIES,

    FlightSegmentFlights
      SOURCE KEY (FlightSegmentKey) REFERENCES FlightSegments (FlightSegmentKey)
      DESTINATION KEY (FlightKey) REFERENCES Flights (FlightKey)
      DEFAULT LABEL OPTIONS (
        description = "Links a flight segment to the operating flight leg.",
        synonyms = ["operated", "flight", "via", "leg"]
      ) NO PROPERTIES
      LABEL OPERATED_VIA NO PROPERTIES,

    BookedSegments AS BookedSegmentTransportModeEdge
      SOURCE KEY (BookedSegmentKey) REFERENCES BookedSegments (BookedSegmentKey)
      DESTINATION KEY (TransportModeScheme, TransportModeCode) REFERENCES Concepts (SchemeCode, ConceptCode)
      DEFAULT LABEL OPTIONS (
        description = "Classifies a booked segment by its transport mode concept.",
        synonyms = ["mode", "transport", "air", "rail"]
      ) NO PROPERTIES
      LABEL HAS_TRANSPORT_MODE NO PROPERTIES,

    BookedSegments AS BookedSegmentBookingClassEdge
      SOURCE KEY (BookedSegmentKey) REFERENCES BookedSegments (BookedSegmentKey)
      DESTINATION KEY (BookingClassScheme, BookingClassCode) REFERENCES Concepts (SchemeCode, ConceptCode)
      DEFAULT LABEL OPTIONS (
        description = "Classifies a booked segment by its reservation booking designator.",
        synonyms = ["class", "rbd", "fare", "cabin"]
      ) NO PROPERTIES
      LABEL HAS_BOOKING_CLASS NO PROPERTIES,

    Connections AS ConnectionInboundSegmentEdge
      SOURCE KEY (ConnectionKey) REFERENCES Connections (ConnectionKey)
      DESTINATION KEY (InboundSegmentKey) REFERENCES BookedSegments (BookedSegmentKey)
      DEFAULT LABEL OPTIONS (
        description = "Links a connection to its inbound booked segment.",
        synonyms = ["inbound", "arriving", "from", "feeder"]
      ) NO PROPERTIES
      LABEL INBOUND_SEGMENT NO PROPERTIES,

    Connections AS ConnectionOutboundSegmentEdge
      SOURCE KEY (ConnectionKey) REFERENCES Connections (ConnectionKey)
      DESTINATION KEY (OutboundSegmentKey) REFERENCES BookedSegments (BookedSegmentKey)
      DEFAULT LABEL OPTIONS (
        description = "Links a connection to its outbound booked segment.",
        synonyms = ["outbound", "departing", "to", "onward"]
      ) NO PROPERTIES
      LABEL OUTBOUND_SEGMENT NO PROPERTIES,

    Connections AS ConnectionConnectsAtEdge
      SOURCE KEY (ConnectionKey) REFERENCES Connections (ConnectionKey)
      DESTINATION KEY (ConnectsAtAirportCode) REFERENCES Airports (IataAirportCode)
      DEFAULT LABEL OPTIONS (
        description = "Links a connection to the transfer airport.",
        synonyms = ["connects", "hub", "transfer", "at"]
      ) NO PROPERTIES
      LABEL CONNECTS_AT NO PROPERTIES,

    SpecialServiceRequests AS SsrForPassengerEdge
      SOURCE KEY (SsrKey) REFERENCES SpecialServiceRequests (SsrKey)
      DESTINATION KEY (SsrForPassengerKey) REFERENCES Passengers (PassengerKey)
      DEFAULT LABEL OPTIONS (
        description = "Links a special service request to the requesting passenger.",
        synonyms = ["for", "passenger", "traveller", "requested"]
      ) NO PROPERTIES
      LABEL SSR_FOR_PASSENGER NO PROPERTIES,

    SpecialServiceRequests AS SsrForSegmentEdge
      SOURCE KEY (SsrKey) REFERENCES SpecialServiceRequests (SsrKey)
      DESTINATION KEY (SsrForSegmentKey) REFERENCES BookedSegments (BookedSegmentKey)
      DEFAULT LABEL OPTIONS (
        description = "Links a special service request to the booked segment.",
        synonyms = ["segment", "flight", "on", "for"]
      ) NO PROPERTIES
      LABEL SSR_FOR_SEGMENT NO PROPERTIES,

    SpecialServiceRequests AS SsrHasTypeEdge
      SOURCE KEY (SsrKey) REFERENCES SpecialServiceRequests (SsrKey)
      DESTINATION KEY (SsrTypeScheme, SsrTypeCode) REFERENCES Concepts (SchemeCode, ConceptCode)
      DEFAULT LABEL OPTIONS (
        description = "Classifies a special service request by its IATA SSR type concept.",
        synonyms = ["type", "ssr", "category", "service"]
      ) NO PROPERTIES
      LABEL HAS_SSR_TYPE NO PROPERTIES,

    SeatAssignments AS SeatForPassengerEdge
      SOURCE KEY (SeatAssignmentKey) REFERENCES SeatAssignments (SeatAssignmentKey)
      DESTINATION KEY (SeatForPassengerKey) REFERENCES Passengers (PassengerKey)
      DEFAULT LABEL OPTIONS (
        description = "Links a seat assignment to the passenger.",
        synonyms = ["passenger", "assigned", "for", "occupant"]
      ) NO PROPERTIES
      LABEL SEAT_FOR_PASSENGER NO PROPERTIES,

    SeatAssignments AS SeatOnSegmentEdge
      SOURCE KEY (SeatAssignmentKey) REFERENCES SeatAssignments (SeatAssignmentKey)
      DESTINATION KEY (SeatOnSegmentKey) REFERENCES BookedSegments (BookedSegmentKey)
      DEFAULT LABEL OPTIONS (
        description = "Links a seat assignment to the booked segment.",
        synonyms = ["segment", "on", "flight", "for"]
      ) NO PROPERTIES
      LABEL SEAT_ON_SEGMENT NO PROPERTIES,

    BaggageAllowances AS AllowanceForSegmentEdge
      SOURCE KEY (AllowanceId) REFERENCES BaggageAllowances (AllowanceId)
      DESTINATION KEY (AllowanceForSegmentKey) REFERENCES BookedSegments (BookedSegmentKey)
      DEFAULT LABEL OPTIONS (
        description = "Links a baggage allowance to the booked segment.",
        synonyms = ["segment", "for", "applies", "entitlement"]
      ) NO PROPERTIES
      LABEL ALLOWANCE_FOR_SEGMENT NO PROPERTIES,

    Tickets AS TicketForBookingEdge
      SOURCE KEY (DocumentNumber) REFERENCES Tickets (DocumentNumber)
      DESTINATION KEY (TicketForBookingKey) REFERENCES Bookings (BookingKey)
      DEFAULT LABEL OPTIONS (
        description = "Links an electronic ticket to its booking.",
        synonyms = ["booking", "pnr", "for", "issued"]
      ) NO PROPERTIES
      LABEL TICKET_FOR_BOOKING NO PROPERTIES,

    Tickets AS TicketForPassengerEdge
      SOURCE KEY (DocumentNumber) REFERENCES Tickets (DocumentNumber)
      DESTINATION KEY (TicketForPassengerKey) REFERENCES Passengers (PassengerKey)
      DEFAULT LABEL OPTIONS (
        description = "Links an electronic ticket to the passenger.",
        synonyms = ["passenger", "holder", "for", "traveller"]
      ) NO PROPERTIES
      LABEL TICKET_FOR_PASSENGER NO PROPERTIES,

    Emds AS EmdForBookingEdge
      SOURCE KEY (DocumentNumber) REFERENCES Emds (DocumentNumber)
      DESTINATION KEY (EmdForBookingKey) REFERENCES Bookings (BookingKey)
      DEFAULT LABEL OPTIONS (
        description = "Links an EMD to its booking.",
        synonyms = ["booking", "pnr", "for", "ancillary"]
      ) NO PROPERTIES
      LABEL EMD_FOR_BOOKING NO PROPERTIES,

    TicketCoupons
      SOURCE KEY (DocumentNumber) REFERENCES Tickets (DocumentNumber)
      DESTINATION KEY (CouponKey) REFERENCES Coupons (CouponKey)
      DEFAULT LABEL OPTIONS (
        description = "Links an electronic ticket to its flight coupons.",
        synonyms = ["coupon", "has", "contains", "segment"]
      ) NO PROPERTIES
      LABEL HAS_COUPON NO PROPERTIES,

    Coupons AS CouponForSegmentEdge
      SOURCE KEY (CouponKey) REFERENCES Coupons (CouponKey)
      DESTINATION KEY (CouponForSegmentKey) REFERENCES BookedSegments (BookedSegmentKey)
      DEFAULT LABEL OPTIONS (
        description = "Links a flight coupon to its booked segment.",
        synonyms = ["segment", "covers", "for", "flight"]
      ) NO PROPERTIES
      LABEL COUPON_FOR_SEGMENT NO PROPERTIES,

    PersonTravelDocuments
      SOURCE KEY (PersonId) REFERENCES People (PersonId)
      DESTINATION KEY (TravelDocumentKey) REFERENCES TravelDocuments (TravelDocumentKey)
      DEFAULT LABEL OPTIONS (
        description = "Links a person to their travel documents.",
        synonyms = ["holds", "passport", "document", "owns"]
      ) NO PROPERTIES
      LABEL HOLDS_TRAVEL_DOCUMENT NO PROPERTIES,

    TravelDocuments AS TravelDocumentIssuedByCountryEdge
      SOURCE KEY (TravelDocumentKey) REFERENCES TravelDocuments (TravelDocumentKey)
      DESTINATION KEY (IssuedByCountryCode) REFERENCES Countries (IsoCountryCode)
      DEFAULT LABEL OPTIONS (
        description = "Links a travel document to its issuing country.",
        synonyms = ["issued", "country", "authority", "nationality"]
      ) NO PROPERTIES
      LABEL ISSUED_BY_COUNTRY NO PROPERTIES,

    CheckIns AS CheckInForPassengerEdge
      SOURCE KEY (CheckInId) REFERENCES CheckIns (CheckInId)
      DESTINATION KEY (CheckInForPassengerKey) REFERENCES Passengers (PassengerKey)
      DEFAULT LABEL OPTIONS (
        description = "Links a check-in event to the passenger.",
        synonyms = ["passenger", "for", "checked", "traveller"]
      ) NO PROPERTIES
      LABEL CHECK_IN_FOR_PASSENGER NO PROPERTIES,

    CheckIns AS CheckInForFlightEdge
      SOURCE KEY (CheckInId) REFERENCES CheckIns (CheckInId)
      DESTINATION KEY (CheckInForFlightKey) REFERENCES Flights (FlightKey)
      DEFAULT LABEL OPTIONS (
        description = "Links a check-in event to the operating flight.",
        synonyms = ["flight", "for", "departure", "leg"]
      ) NO PROPERTIES
      LABEL CHECK_IN_FOR_FLIGHT NO PROPERTIES,

    Boardings AS BoardingForPassengerEdge
      SOURCE KEY (BoardingId) REFERENCES Boardings (BoardingId)
      DESTINATION KEY (BoardingForPassengerKey) REFERENCES Passengers (PassengerKey)
      DEFAULT LABEL OPTIONS (
        description = "Links a boarding event to the passenger.",
        synonyms = ["passenger", "boarded", "for", "traveller"]
      ) NO PROPERTIES
      LABEL BOARDING_FOR_PASSENGER NO PROPERTIES,

    Boardings AS BoardingForFlightEdge
      SOURCE KEY (BoardingId) REFERENCES Boardings (BoardingId)
      DESTINATION KEY (BoardingForFlightKey) REFERENCES Flights (FlightKey)
      DEFAULT LABEL OPTIONS (
        description = "Links a boarding event to the operating flight.",
        synonyms = ["flight", "boarded", "for", "leg"]
      ) NO PROPERTIES
      LABEL BOARDING_FOR_FLIGHT NO PROPERTIES,

    -- Baggage Edges
    Bags AS BagCheckedByPassengerEdge
      SOURCE KEY (BagTagNumber) REFERENCES Bags (BagTagNumber)
      DESTINATION KEY (CheckedByPassengerKey) REFERENCES Passengers (PassengerKey)
      DEFAULT LABEL OPTIONS (
        description = "Links a checked bag to the passenger who checked it.",
        synonyms = ["checked", "owner", "passenger", "belongs"]
      ) NO PROPERTIES
      LABEL CHECKED_BY_PASSENGER NO PROPERTIES,

    BagEvents AS BagEventForBagEdge
      SOURCE KEY (BagEventId) REFERENCES BagEvents (BagEventId)
      DESTINATION KEY (EventForBagTagNumber) REFERENCES Bags (BagTagNumber)
      DEFAULT LABEL OPTIONS (
        description = "Links a baggage scan event to the checked bag.",
        synonyms = ["bag", "tracks", "for", "luggage"]
      ) NO PROPERTIES
      LABEL EVENT_FOR_BAG NO PROPERTIES,

    BagEvents AS BagEventAtAirportEdge
      SOURCE KEY (BagEventId) REFERENCES BagEvents (BagEventId)
      DESTINATION KEY (EventAtAirportCode) REFERENCES Airports (IataAirportCode)
      DEFAULT LABEL OPTIONS (
        description = "Links a baggage scan event to the airport where it occurred.",
        synonyms = ["airport", "station", "at", "location"]
      ) NO PROPERTIES
      LABEL EVENT_AT_AIRPORT NO PROPERTIES,

    BagEvents AS BagEventForFlightEdge
      SOURCE KEY (BagEventId) REFERENCES BagEvents (BagEventId)
      DESTINATION KEY (EventForFlightKey) REFERENCES Flights (FlightKey)
      DEFAULT LABEL OPTIONS (
        description = "Links a baggage scan event to the associated flight.",
        synonyms = ["flight", "for", "loaded", "leg"]
      ) NO PROPERTIES
      LABEL EVENT_FOR_FLIGHT NO PROPERTIES,

    BagEvents AS BagEventHasTypeEdge
      SOURCE KEY (BagEventId) REFERENCES BagEvents (BagEventId)
      DESTINATION KEY (BagEventTypeScheme, BagEventTypeCode) REFERENCES Concepts (SchemeCode, ConceptCode)
      DEFAULT LABEL OPTIONS (
        description = "Classifies a baggage scan event by its bag event type concept.",
        synonyms = ["type", "scan", "stage", "milestone"]
      ) NO PROPERTIES
      LABEL HAS_BAG_EVENT_TYPE NO PROPERTIES,

    MishandledBagCaseBags
      SOURCE KEY (CaseFileReference) REFERENCES MishandledBagCases (CaseFileReference)
      DESTINATION KEY (BagTagNumber) REFERENCES Bags (BagTagNumber)
      DEFAULT LABEL OPTIONS (
        description = "Links a mishandled bag case to the affected bag.",
        synonyms = ["covers", "bag", "claim", "affects"]
      ) NO PROPERTIES
      LABEL CASE_COVERS_BAG NO PROPERTIES,

    MishandledBagCaseReflights
      SOURCE KEY (CaseFileReference) REFERENCES MishandledBagCases (CaseFileReference)
      DESTINATION KEY (FlightKey) REFERENCES Flights (FlightKey)
      DEFAULT LABEL OPTIONS (
        description = "Links a mishandled bag case to a recovery reflight.",
        synonyms = ["reflighted", "recovered", "forwarded", "flight"]
      ) NO PROPERTIES
      LABEL REFLIGHTED_ON NO PROPERTIES,

    -- Crew & Voyage Intelligence Edges
    CrewMembers AS CrewMemberBasedAtAirportEdge
      SOURCE KEY (CrewMemberId) REFERENCES CrewMembers (CrewMemberId)
      DESTINATION KEY (BasedAtAirportCode) REFERENCES Airports (IataAirportCode)
      DEFAULT LABEL OPTIONS (
        description = "Links a crew member to their home base airport.",
        synonyms = ["based", "home", "station", "airport"]
      ) NO PROPERTIES
      LABEL BASED_AT_AIRPORT NO PROPERTIES,

    CrewAssignments AS CrewAssignmentAssignedCrewEdge
      SOURCE KEY (AssignmentId) REFERENCES CrewAssignments (AssignmentId)
      DESTINATION KEY (AssignedCrewMemberId) REFERENCES CrewMembers (CrewMemberId)
      DEFAULT LABEL OPTIONS (
        description = "Links a crew assignment to the assigned crew member.",
        synonyms = ["crew", "member", "assigned", "person"]
      ) NO PROPERTIES
      LABEL ASSIGNED_CREW NO PROPERTIES,

    CrewAssignments AS CrewAssignmentToFlightEdge
      SOURCE KEY (AssignmentId) REFERENCES CrewAssignments (AssignmentId)
      DESTINATION KEY (AssignedToFlightKey) REFERENCES Flights (FlightKey)
      DEFAULT LABEL OPTIONS (
        description = "Links a crew assignment to the operating flight.",
        synonyms = ["flight", "operates", "assigned", "leg"]
      ) NO PROPERTIES
      LABEL ASSIGNED_TO_FLIGHT NO PROPERTIES,

    VoyageReports AS VoyageReportForFlightEdge
      SOURCE KEY (VoyageReportId) REFERENCES VoyageReports (VoyageReportId)
      DESTINATION KEY (ReportForFlightKey) REFERENCES Flights (FlightKey)
      DEFAULT LABEL OPTIONS (
        description = "Links a voyage report to the operating flight.",
        synonyms = ["flight", "for", "sector", "leg"]
      ) NO PROPERTIES
      LABEL REPORT_FOR_FLIGHT NO PROPERTIES,

    VoyageReports AS VoyageReportSubmittedByCrewEdge
      SOURCE KEY (VoyageReportId) REFERENCES VoyageReports (VoyageReportId)
      DESTINATION KEY (SubmittedByCrewMemberId) REFERENCES CrewMembers (CrewMemberId)
      DEFAULT LABEL OPTIONS (
        description = "Links a voyage report to the submitting crew member.",
        synonyms = ["submitted", "author", "crew", "by"]
      ) NO PROPERTIES
      LABEL SUBMITTED_BY_CREW NO PROPERTIES,

    VoyageReportObservations
      SOURCE KEY (VoyageReportId) REFERENCES VoyageReports (VoyageReportId)
      DESTINATION KEY (ObservationId) REFERENCES Observations (ObservationId)
      DEFAULT LABEL OPTIONS (
        description = "Links a voyage report to its extracted structured observations.",
        synonyms = ["contains", "observation", "finding", "extracted"]
      ) NO PROPERTIES
      LABEL CONTAINS_OBSERVATION NO PROPERTIES,

    Observations AS ObservationPrimaryCategoryEdge
      SOURCE KEY (ObservationId) REFERENCES Observations (ObservationId)
      DESTINATION KEY (PrimaryCategoryScheme, PrimaryCategoryCode) REFERENCES Concepts (SchemeCode, ConceptCode)
      DEFAULT LABEL OPTIONS (
        description = "Classifies an observation by its primary voyage observation category.",
        synonyms = ["category", "topic", "theme", "classification"]
      ) NO PROPERTIES
      LABEL PRIMARY_CATEGORY NO PROPERTIES,

    Observations AS ObservationHasPolarityEdge
      SOURCE KEY (ObservationId) REFERENCES Observations (ObservationId)
      DESTINATION KEY (PolarityScheme, PolarityCode) REFERENCES Concepts (SchemeCode, ConceptCode)
      DEFAULT LABEL OPTIONS (
        description = "Classifies an observation by its sentiment polarity.",
        synonyms = ["polarity", "sentiment", "tone", "valence"]
      ) NO PROPERTIES
      LABEL HAS_POLARITY NO PROPERTIES,

    Observations AS ObservationHasReviewStatusEdge
      SOURCE KEY (ObservationId) REFERENCES Observations (ObservationId)
      DESTINATION KEY (ReviewStatusScheme, ReviewStatusCode) REFERENCES Concepts (SchemeCode, ConceptCode)
      DEFAULT LABEL OPTIONS (
        description = "Classifies an observation by its human review status.",
        synonyms = ["status", "review", "approval", "state"]
      ) NO PROPERTIES
      LABEL HAS_REVIEW_STATUS NO PROPERTIES,

    Observations AS ObservationAttributedToEdge
      SOURCE KEY (ObservationId) REFERENCES Observations (ObservationId)
      DESTINATION KEY (AttributedToOrganisationId) REFERENCES Organisations (OrganisationId)
      DEFAULT LABEL OPTIONS (
        description = "Links an observation to the responsible organisation.",
        synonyms = ["attributed", "responsible", "vendor", "organisation"]
      ) NO PROPERTIES
      LABEL ATTRIBUTED_TO NO PROPERTIES,

    Observations AS ObservationObservedAtStationEdge
      SOURCE KEY (ObservationId) REFERENCES Observations (ObservationId)
      DESTINATION KEY (ObservedAtStationAirportCode) REFERENCES Airports (IataAirportCode)
      DEFAULT LABEL OPTIONS (
        description = "Links an observation to the airport station where it was observed.",
        synonyms = ["station", "airport", "observed", "at"]
      ) NO PROPERTIES
      LABEL OBSERVED_AT_STATION NO PROPERTIES,

    Observations AS ObservationSupersededByEdge
      SOURCE KEY (ObservationId) REFERENCES Observations (ObservationId)
      DESTINATION KEY (SupersededByObservationId) REFERENCES Observations (ObservationId)
      DEFAULT LABEL OPTIONS (
        description = "Links an observation to a newer superseding observation.",
        synonyms = ["superseded", "replaced", "updated", "by"]
      ) NO PROPERTIES
      LABEL SUPERSEDED_BY NO PROPERTIES,

    BriefingPacks AS BriefingPackForFlightEdge
      SOURCE KEY (BriefingPackId) REFERENCES BriefingPacks (BriefingPackId)
      DESTINATION KEY (BriefingForFlightKey) REFERENCES Flights (FlightKey)
      DEFAULT LABEL OPTIONS (
        description = "Links a pre-departure briefing pack to the operating flight.",
        synonyms = ["briefing", "flight", "for", "leg"]
      ) NO PROPERTIES
      LABEL BRIEFING_FOR_FLIGHT NO PROPERTIES,

    -- Airport Duty-Free Retail Edges
    RetailOutlets AS RetailOutletAtAirportEdge
      SOURCE KEY (OutletCode) REFERENCES RetailOutlets (OutletCode)
      DESTINATION KEY (OutletAtAirportCode) REFERENCES Airports (IataAirportCode)
      DEFAULT LABEL OPTIONS (
        description = "Links a retail outlet to the airport where it is located.",
        synonyms = ["airport", "located", "at", "terminal"]
      ) NO PROPERTIES
      LABEL OUTLET_AT_AIRPORT NO PROPERTIES,

    RetailProducts AS RetailProductInCategoryEdge
      SOURCE KEY (SkuCode) REFERENCES RetailProducts (SkuCode)
      DESTINATION KEY (CategoryScheme, CategoryCode) REFERENCES Concepts (SchemeCode, ConceptCode)
      DEFAULT LABEL OPTIONS (
        description = "Classifies a retail product by its retail product category.",
        synonyms = ["category", "department", "type", "in"]
      ) NO PROPERTIES
      LABEL IN_CATEGORY NO PROPERTIES,

    RetailSales AS RetailSaleAtOutletEdge
      SOURCE KEY (SaleId) REFERENCES RetailSales (SaleId)
      DESTINATION KEY (AtOutletCode) REFERENCES RetailOutlets (OutletCode)
      DEFAULT LABEL OPTIONS (
        description = "Links a retail sale to the airport outlet where it occurred.",
        synonyms = ["outlet", "store", "at", "shop"]
      ) NO PROPERTIES
      LABEL AT_OUTLET NO PROPERTIES,

    RetailSales AS RetailSaleEarnsAccrualEdge
      SOURCE KEY (SaleId) REFERENCES RetailSales (SaleId)
      DESTINATION KEY (EarnsAccrualId) REFERENCES Accruals (AccrualId)
      DEFAULT LABEL OPTIONS (
        description = "Links a retail sale to the loyalty accrual it earned.",
        synonyms = ["earns", "accrual", "miles", "points"]
      ) NO PROPERTIES
      LABEL EARNS_ACCRUAL NO PROPERTIES,

    RetailSales AS RetailSalePaidWithRedemptionEdge
      SOURCE KEY (SaleId) REFERENCES RetailSales (SaleId)
      DESTINATION KEY (PaidWithRedemptionId) REFERENCES Redemptions (RedemptionId)
      DEFAULT LABEL OPTIONS (
        description = "Links a retail sale to the loyalty redemption used for payment.",
        synonyms = ["paid", "redemption", "burned", "points"]
      ) NO PROPERTIES
      LABEL PAID_WITH_REDEMPTION NO PROPERTIES,

    RetailSales AS RetailSaleBoardingPassFlightEdge
      SOURCE KEY (SaleId) REFERENCES RetailSales (SaleId)
      DESTINATION KEY (BoardingPassFlightKey) REFERENCES Flights (FlightKey)
      DEFAULT LABEL OPTIONS (
        description = "Links a duty-free retail sale to the passenger's boarding pass flight.",
        synonyms = ["flight", "boarding", "pass", "traveller"]
      ) NO PROPERTIES
      LABEL BOARDING_PASS_FLIGHT NO PROPERTIES,

    RetailSaleHasLines
      SOURCE KEY (SaleId) REFERENCES RetailSales (SaleId)
      DESTINATION KEY (SaleLineId) REFERENCES RetailSaleLines (SaleLineId)
      DEFAULT LABEL OPTIONS (
        description = "Links a retail sale to its individual product line items.",
        synonyms = ["has", "line", "item", "contains"]
      ) NO PROPERTIES
      LABEL HAS_LINE NO PROPERTIES,

    RetailSaleLines AS RetailSaleLineForProductEdge
      SOURCE KEY (SaleLineId) REFERENCES RetailSaleLines (SaleLineId)
      DESTINATION KEY (ForProductSkuCode) REFERENCES RetailProducts (SkuCode)
      DEFAULT LABEL OPTIONS (
        description = "Links a retail sale line item to the purchased product.",
        synonyms = ["product", "sku", "item", "for"]
      ) NO PROPERTIES
      LABEL FOR_PRODUCT NO PROPERTIES
  );