# Industry Domain Ontologies, SHACL Shapes, and Schemas

This directory contains real-world enterprise domain ontologies (in Turtle `.ttl` syntax), accompanying SHACL shapes (`shacl.ttl`), and generated/corrected Google Cloud Spanner SQL schemas used to test and verify the RDF-SHACL-to-Spanner Graph DDL translation pipeline across diverse industry verticals.

> [!IMPORTANT]
> **Viewing Generated HTML Validation Reports:**
> GitHub's file viewer displays raw HTML source text and does not render JavaScript or embedded styles.
> * **Local Viewing (Recommended):** Open any `.html` report directly in a browser (e.g. Google Chrome, Safari, Firefox, Edge) or run `open industry_ontologies/<domain>/<domain>_validation_report.html` from your terminal to view interactive Mermaid.js graph diagrams, scorecard KPIs, and developer guides.
> * **Browsing on GitHub:** Download the raw `.html` file from the repository and open it locally in your browser.

---

## Files Guide

Click on any domain name to jump directly to its visualization and SHACL rules section.

| Domain / Schema | SHACL Shapes | Description |
| :--- | :--- | :--- |
| **[1. Fintech](#1-fintech)** | [`fintech/shacl.ttl`](fintech/shacl.ttl) | Financial technology domain modeling accounts, parties, and relationships designed to exercise all translation rules. |
| **[2. Pharma](#2-pharma)** | [`pharma/shacl.ttl`](pharma/shacl.ttl) | Drug discovery ontology modeling chemical compounds, protein targets, and diseases, testing drug indications and binding affinities. |
| **[3. Entertainment](#3-entertainment)** | [`entertainment/shacl.ttl`](entertainment/shacl.ttl) | IMDb-like ontology modeling creative works, movies, actors, and directors, designed to test attributes on edge relations. |
| **[4. Knowledgebase](#4-knowledgebase)** | [`knowledgebase/shacl.ttl`](knowledgebase/shacl.ttl) | Wikipedia-style ontology modeling articles, category hierarchies, and linkages, testing transitive category relations and symmetric links. |
| **[5. Social Fraud](#5-social-fraud)** | [`social_fraud/shacl.ttl`](social_fraud/shacl.ttl) | Social network and fraud detection ontology modeling transactions, device sharing, phone, and IP linking. |
| **[6. Supply Chain](#6-supply-chain)** | [`supply_chain/shacl.ttl`](supply_chain/shacl.ttl) | Manufacturing inventory ontology tracking raw materials, sub-assemblies, and finished products, featuring transitive part hierarchies and symmetric routes. |
| **[7. E-Commerce & Recommendations](#7-e-commerce--recommendations)** | [`ecommerce_recommendations/shacl.ttl`](ecommerce_recommendations/shacl.ttl) | E-commerce purchase and behavior ontology modeling customer shopping patterns, symmetric co-purchasing, and transitive hierarchies. |
| **[8. Cybersecurity Threat](#8-cybersecurity-threat)** | [`cybersecurity_threat/shacl.ttl`](cybersecurity_threat/shacl.ttl) | Network threat intelligence ontology tracking servers, vulnerabilities, threat actors, symmetric network communication, and transitive process trees. |
| **[9. Healthcare Records](#9-healthcare-records)** | [`healthcare_records/shacl.ttl`](healthcare_records/shacl.ttl) | Clinical EHR ontology modeling patient encounters, practitioners, procedures, symmetric referral networks, and transitive etiology paths. |
| **[10. Smart City IoT](#10-smart-city-iot)** | [`smart_city_iot/shacl.ttl`](smart_city_iot/shacl.ttl) | Smart building and IoT sensor network ontology featuring transitive spatial containment, symmetric power grids, and telemetry equivalent classes. |
| **[11. DCSA Shipping](#11-dcsa-shipping)** | [`dcsa_shipping/shacl.ttl`](dcsa_shipping/shacl.ttl) | DCSA standard-aligned logistics ontology modeling bookings, transport calls, containers, transitive voyage legs, and symmetric alliance vessel sharing. |
| **[12. FIBO Financial](#12-fibo-financial)** | [`fibo_financial/shacl.ttl`](fibo_financial/shacl.ttl) | Financial Industry Business Ontology (FIBO) modeling legal entities, shares, loans, contractual parties, symmetric guarantor risk, and transitive corporate control. |
| **[13. Telco: TM Forum SID / ODA](#13-telco-tm-forum-sid--oda)** | [`telco_tmforum_oda/shacl.ttl`](telco_tmforum_oda/shacl.ttl) | TM Forum Open Digital Architecture (ODA) & SID information framework modeling Product Offerings, Catalog Specs, Customer Accounts, Party hierarchies, and transitive bundling. |
| **[14. Telco: 3GPP 5G NRM](#14-telco-3gpp-5g-nrm)** | [`telco_3gpp_nrm/shacl.ttl`](telco_3gpp_nrm/shacl.ttl) | 3GPP TS 28.541/28.622 5G Network Resource Model modeling 5G RAN (gNodeB CU-CP/UP, DU), 5G Core (AMF, SMF, UPF), Network Slicing (S-NSSAI), and symmetric Xn interfaces. |
| **[15. Aviation Enterprise](#15-aviation-enterprise)** | [`aviation_enterprise/shacl.ttl`](aviation_enterprise/shacl.ttl) · [`taxonomy.ttl`](aviation_enterprise/taxonomy.ttl) | Multi-domain enterprise airline ontology (Core Reference, Flight Ops, Reservations & Ticketing, Loyalty, Baggage, Crew Voyage Intelligence, Airport Duty-Free Retail) with **12 Unified SKOS taxonomies**, SHACL leaf-only assignability enforcement, and `owl:deprecated` exclusion. |

---

## Domain Concepts Covered

The ontologies and SHACL shapes test the translation logic against key semantics:

1. **Class Inheritance & Hierarchies:**
   - Account/Subclass mappings (Table-Per-Concrete-Class pattern), with inheritance preserved dynamically via `LABEL` declarations in the logical property graph.
2. **Symmetric Relationships:**
   - The relationship `isPartnerOf` (Organization) and `linkedWith` (Article) are symmetric. The generated SQL uses constraints to store only one direction, while GQL pattern queries traverse it bidirectionally.
3. **Transitive Relationships:**
   - `subCategoryOf` (Wikipedia Category) and `subAccountOf` (Fintech Account) are transitive.
4. **Properties on Edges:**
   - Properties like `affinityKi` on `bindsTo` (Pharma) and `characterName`/`billingOrder` on `actedIn` (Entertainment) map directly to edge properties.
5. **SHACL Property Constraints & Deprecation Hygiene:**
   - `sh:datatype` maps to physical SQL data types; `sh:minCount 1` translates to `NOT NULL`; `sh:in`, `sh:pattern`, `sh:minInclusive`/`sh:maxInclusive`, and `sh:lessThanOrEquals` map to native Cloud Spanner `CHECK` constraints.
   - Properties marked `owl:deprecated true` are cleanly omitted from physical tables and logical graph definitions.
6. **Unified SKOS Controlled Vocabularies (`--taxonomy`):**
   - Multi-scheme SKOS taxonomies (`ConceptSchemes`, `Concepts`, `ConceptBroaderEdges`, `ConceptRelatedEdges`) with scheme-pinned `STORED` generated columns, composite `FOREIGN KEY` constraints (including 3-column `IsAssignable` leaf-only enforcement derived from SHACL `NotDelayCodeGroup` and `sh:SPARQLConstraint`), and `SkosConcept` / `BROADER` / `NARROWER` / `RELATED` graph elements.

---

## Domain Walkthroughs & Visualizations

These sections show the logical entities, properties, and relationships (symmetric and transitive) modeled by the ontologies, along with their matching SHACL rules.

### 1. Fintech

* **Files:** [Ontology](fintech/fintech.ttl) | [SHACL Rules](fintech/shacl.ttl)
* **Description:** Models banking structures, personal/corporate accounts, ownership links, and partner networks.

#### Logical Class Diagram
The diagram below represents the classes, datatype attributes, and object relationships. Cardinality notations (e.g., `0..3` on signatories) match constraints defined in the SHACL shapes.

```mermaid
classDiagram
  direction TD
  class Party {
    PartyId: INT64
    PartyType: STRING
  }
  class Person {
    Name: STRING
  }
  class Organization {
    Name: STRING
  }
  class Account {
    AccountId: INT64
    Balance: NUMERIC
    IsHighRisk: BOOL
  }
  class PersonalAccount {
    OwnerPersonId: INT64
  }
  class CorporateAccount {
    OwnerOrganizationId: INT64
  }

  Party <|-- Person
  Party <|-- Organization
  Account <|-- PersonalAccount
  Account <|-- CorporateAccount

  PersonalAccount --> Person : hasOwner
  CorporateAccount --> Organization : hasOwner
  PersonalAccount --> Person : "hasSignatory (0..3)"
  Organization --> Organization : "isPartnerOf (Symmetric)"
  Account --> Account : "subAccountOf (Transitive)"
```

#### Key SHACL Constraints Mapped
* **Node Shapes (`sh:NodeShape`):** `ex:AccountShape`, `ex:PersonalAccountShape`, `ex:CorporateAccountShape`, `ex:PersonShape`, `ex:OrganizationShape`, `ex:PartyShape`.
* **Cardinality constraints:**
  * `ex:PersonalAccountShape` enforces `sh:maxCount 3` on `ex:hasSignatory`.
  * `ex:CorporateAccountShape` enforces `sh:minCount 1` and `sh:maxCount 1` on `ex:hasOwner` (representing `owl:cardinality 1`).

---

### 2. Pharma

* **Files:** [Ontology](pharma/pharma.ttl) | [SHACL Rules](pharma/shacl.ttl)
* **Description:** Models chemical compounds, protein targets, diseases, drug indications, and binding affinities.

#### Logical Class Diagram

```mermaid
classDiagram
  direction TD
  class Compound {
    molecularWeight: DOUBLE
    chemicalFormula: STRING
  }
  class Drug {
    approvalYear: INTEGER
  }
  class Target
  class Disease

  Compound <|-- Drug
  Compound --> Target : "bindsTo (affinityKi DOUBLE)"
  Drug --> Disease : indicatedFor
  Target --> Disease : associatedWith
```

#### Key SHACL Constraints Mapped
* **Node Shapes:** `ex:CompoundShape`, `ex:DrugShape`, `ex:TargetShape`, `ex:DiseaseShape`.
* **Property Datatypes:** `molecularWeight` (`xsd:double`), `chemicalFormula` (`xsd:string`), `approvalYear` (`xsd:integer`).
* **Object Properties:** `Compound.bindsTo` targets `ex:TargetShape` (`sh:class ex:Target`).

---

### 3. Entertainment

* **Files:** [Ontology](entertainment/entertainment.ttl) | [SHACL Rules](entertainment/shacl.ttl)
* **Description:** IMDb-like creative works ontology, modeling movies, TV series, actors, and directors, with properties on edges.

#### Logical Class Diagram

```mermaid
classDiagram
  direction TD
  class RolePlayer {
    name: STRING
  }
  class Actor
  class Director
  class CreativeWork {
    title: STRING
    releaseDate: DATE
  }
  class Movie
  class TVSeries

  RolePlayer <|-- Actor
  RolePlayer <|-- Director
  CreativeWork <|-- Movie
  CreativeWork <|-- TVSeries

  Actor --> CreativeWork : "actedIn (characterName STRING & billingOrder INTEGER)"
  Director --> CreativeWork : directed
```

#### Key SHACL Constraints Mapped
* **Node Shapes:** `ex:ActorShape`, `ex:DirectorShape`, `ex:MovieShape`, `ex:TVSeriesShape`, `ex:CreativeWorkShape`, `ex:RolePlayerShape`.
* **Property Datatypes:** `characterName` (`xsd:string`), `billingOrder` (`xsd:integer`), `releaseDate` (`xsd:date`).

---

### 4. Knowledgebase

* **Files:** [Ontology](knowledgebase/knowledgebase.ttl) | [SHACL Rules](knowledgebase/shacl.ttl)
* **Description:** Wikipedia articles, category hierarchies, symmetric linkage networks, and transitive category links.

#### Logical Class Diagram

```mermaid
classDiagram
  direction TD
  class Entity
  class Article {
    title: STRING
    wordCount: INTEGER
  }
  class Category {
    categoryName: STRING
  }
  class Author {
    username: STRING
  }

  Entity <|-- Article
  Entity <|-- Category

  Article --> Author : hasAuthor
  Article --> Category : categorizedUnder
  Article --> Article : references
  Article --> Article : "linkedWith (Symmetric)"
  Category --> Category : "subCategoryOf (Transitive)"
```

#### Key SHACL Constraints Mapped
* **Node Shapes:** `ex:ArticleShape`, `ex:CategoryShape`, `ex:AuthorShape`, `ex:EntityShape`.
* **Cardinality constraints:**
  * `ex:ArticleShape` enforces `sh:minCount 1` on `ex:hasAuthor` and `ex:categorizedUnder`.

---

### 5. Social Fraud

* **Files:** [Ontology](social_fraud/social_fraud.ttl) | [SHACL Rules](social_fraud/shacl.ttl)
* **Description:** Social network transaction flows, device sharing, phone, and IP subnet sharing.

#### Logical Class Diagram

```mermaid
classDiagram
  direction TD
  class Entity
  class Account {
    accountId: STRING
    accountStatus: STRING
  }
  class Device {
    deviceId: STRING
    deviceType: STRING
  }
  class IPAddress {
    ipValue: STRING
  }
  class PhoneNumber {
    phoneValue: STRING
  }

  Entity <|-- Account
  Entity <|-- Device
  Entity <|-- IPAddress
  Entity <|-- PhoneNumber

  Account --> Account : "transferredTo (amount DECIMAL & timestamp DATETIME)"
  Account --> Device : "usedDevice (firstUsed DATETIME & lastUsed DATETIME)"
  Account --> IPAddress : usedIP
  Account --> PhoneNumber : usedPhone
  IPAddress --> IPAddress : "linkedToIP (Symmetric)"
```

#### Key SHACL Constraints Mapped
* **Node Shapes:** `ex:AccountShape`, `ex:DeviceShape`, `ex:IPAddressShape`, `ex:PhoneNumberShape`, `ex:EntityShape`.
* **Cardinality constraints:**
  * `ex:AccountShape` enforces `sh:minCount 1` on `ex:usedDevice`, `ex:usedIP`, and `ex:usedPhone`.

---

### 6. Supply Chain

* **Files:** [Ontology](supply_chain/supply_chain.ttl) | [SHACL Rules](supply_chain/shacl.ttl)
* **Description:** Bill-of-materials, warehousing, supplier routes, transitive part hierarchies, and symmetric transit routes.

#### Logical Class Diagram

```mermaid
classDiagram
  direction TD
  class Location
  class Warehouse
  class ManufacturingPlant
  class SupplierFacility
  class Item {
    unitCost: DECIMAL
    quantityInStock: INTEGER
  }
  class RawMaterial
  class SubAssembly
  class FinishedProduct
  class Shipment {
    shipmentTrackingNumber: STRING
    shipmentDate: DATETIME
  }
  class Carrier {
    carrierName: STRING
  }

  Location <|-- Warehouse
  Location <|-- ManufacturingPlant
  Location <|-- SupplierFacility
  Item <|-- RawMaterial
  Item <|-- SubAssembly
  Item <|-- FinishedProduct

  Item --> Item : "partOf (Transitive)"
  RawMaterial --> SupplierFacility : suppliedBy
  FinishedProduct --> ManufacturingPlant : manufacturedAt
  Item --> Warehouse : storedIn
  Shipment --> Carrier : shippedVia
  Shipment --> Location : origin
  Shipment --> Location : destination
  Location --> Location : "connectedTo (Symmetric)"
```

#### Key SHACL Constraints Mapped
* **Node Shapes:** `ex:LocationShape`, `ex:ItemShape`, `ex:ShipmentShape`, `ex:CarrierShape`, `ex:WarehouseShape`, `ex:ManufacturingPlantShape`, `ex:SupplierFacilityShape`, `ex:RawMaterialShape`, `ex:SubAssemblyShape`, `ex:FinishedProductShape`.

---

### 7. E-Commerce & Recommendations

* **Files:** [Ontology](ecommerce_recommendations/ecommerce_recommendations.ttl) | [SHACL Rules](ecommerce_recommendations/shacl.ttl)
* **Description:** Customer purchasing history, reviews, symmetric co-purchasing, and transitive category hierarchies.

#### Logical Class Diagram

```mermaid
classDiagram
  direction TD
  class Customer {
    userId: STRING
    userName: STRING
  }
  class Order {
    orderId: STRING
    orderDate: DATETIME
  }
  class Product {
    productPrice: DECIMAL
  }
  class Review {
    ratingValue: INTEGER
    reviewText: STRING
  }
  class Category {
    categoryName: STRING
  }

  Customer --> Order : placedOrder
  Order --> Product : orderContains
  Review --> Customer : reviewedBy
  Review --> Product : reviewFor
  Product --> Category : hasCategory
  Category --> Category : "subCategoryOf (Transitive)"
  Product --> Product : "frequentlyBoughtWith (Symmetric)"
```

#### Key SHACL Constraints Mapped
* **Node Shapes:** `ex:CustomerShape`, `ex:OrderShape`, `ex:ProductShape`, `ex:ReviewShape`, `ex:CategoryShape`.
* **Property Datatypes:** `productPrice` (`xsd:decimal`), `ratingValue` (`xsd:integer`), `orderDate` (`xsd:dateTime`).

---

### 8. Cybersecurity Threat

* **Files:** [Ontology](cybersecurity_threat/cybersecurity_threat.ttl) | [SHACL Rules](cybersecurity_threat/shacl.ttl)
* **Description:** Vulnerability scanning, servers, workstations, threat actors, symmetric network communication, and transitive process trees.

#### Logical Class Diagram

```mermaid
classDiagram
  direction TD
  class NetworkNode
  class Endpoint {
    macAddress: STRING
  }
  class Gateway
  class Server
  class Workstation
  class IPAddress {
    ipString: STRING
  }
  class Vulnerability {
    cveId: STRING
    cvssScore: DECIMAL
  }
  class ThreatActor {
    actorName: STRING
  }
  class SecurityAlert {
    severityScore: INTEGER
  }
  class UserAccount {
    username: STRING
  }
  class SystemProcess {
    processId: INTEGER
  }

  NetworkNode <|-- Endpoint
  NetworkNode <|-- Gateway
  Endpoint <|-- Server
  Endpoint <|-- Workstation

  Endpoint --> IPAddress : hasIPAddress
  Endpoint --> Vulnerability : hasVulnerability
  ThreatActor --> Vulnerability : exploits
  Endpoint --> ThreatActor : compromisedBy
  UserAccount --> Endpoint : loggedInFrom
  Endpoint --> SecurityAlert : triggeredAlert
  Endpoint --> Endpoint : "communicatedWith (Symmetric)"
  SystemProcess --> SystemProcess : "parentProcessOf (Transitive)"
```

#### Key SHACL Constraints Mapped
* **Node Shapes:** `ex:NetworkNodeShape`, `ex:EndpointShape`, `ex:ServerShape`, `ex:WorkstationShape`, `ex:IPAddressShape`, `ex:VulnerabilityShape`, `ex:ThreatActorShape`, `ex:SecurityAlertShape`, `ex:UserAccountShape`, `ex:SystemProcessShape`.

---

### 9. Healthcare Records

* **Files:** [Ontology](healthcare_records/healthcare_records.ttl) | [SHACL Rules](healthcare_records/shacl.ttl)
* **Description:** Clinical encounters, EHR records, practitioners, procedures, symmetric referral networks, and transitive etiology paths.

#### Logical Class Diagram

```mermaid
classDiagram
  direction TD
  class Person
  class Patient {
    mrn: STRING
    activeConditionsCount: INTEGER
  }
  class Practitioner {
    npi: STRING
    practitionerSpecialty: STRING
  }
  class Encounter {
    encounterTimestamp: DATETIME
  }
  class Diagnosis {
    icd10Code: STRING
  }
  class Medication {
    rxNormId: STRING
  }
  class Prescription {
    dosageInstruction: STRING
  }
  class Procedure {
    cptCode: STRING
  }

  Person <|-- Patient
  Person <|-- Practitioner

  Patient --> Encounter : participatedIn
  Encounter --> Practitioner : attendedBy
  Encounter --> Diagnosis : encounterDiagnosis
  Encounter --> Prescription : orderedPrescription
  Prescription --> Medication : hasMedication
  Encounter --> Procedure : performedProcedure
  Practitioner --> Practitioner : "referredTo (Symmetric)"
  Diagnosis --> Diagnosis : "leadsToCondition (Transitive)"
```

#### Key SHACL Constraints Mapped
* **Node Shapes:** `ex:PersonShape`, `ex:PatientShape`, `ex:PractitionerShape`, `ex:EncounterShape`, `ex:DiagnosisShape`, `ex:MedicationShape`, `ex:PrescriptionShape`, `ex:ProcedureShape`.

---

### 10. Smart City IoT

* **Files:** [Ontology](smart_city_iot/smart_city_iot.ttl) | [SHACL Rules](smart_city_iot/shacl.ttl)
* **Description:** IoT sensor networks, microgrid sharing, city zones, transitive spatial containment, and symmetric power sharing.

#### Logical Class Diagram

```mermaid
classDiagram
  direction TD
  class SpatialEntity
  class CityZone
  class SmartBuilding
  class IotDevice {
    macAddress: STRING
  }
  class GatewayNode
  class Sensor
  class TemperatureSensor
  class EnergySensor
  class TelemetryObservation {
    readingValue: DECIMAL
    readingTimestamp: DATETIME
  }
  class MaintenanceJob {
    jobId: STRING
    jobStatus: STRING
  }

  SpatialEntity <|-- CityZone
  SpatialEntity <|-- SmartBuilding
  IotDevice <|-- GatewayNode
  IotDevice <|-- Sensor
  Sensor <|-- TemperatureSensor
  Sensor <|-- EnergySensor

  SpatialEntity --> SpatialEntity : "containedIn (Transitive)"
  Sensor --> GatewayNode : registeredToGateway
  IotDevice --> SmartBuilding : installedInBuilding
  Sensor --> TelemetryObservation : recordedObservation
  IotDevice --> MaintenanceJob : hasMaintenanceJob
  SmartBuilding --> SmartBuilding : "sharesMicrogridWith (Symmetric)"
```

#### Key SHACL Constraints Mapped
* **Node Shapes:** `ex:SpatialEntityShape`, `ex:CityZoneShape`, `ex:SmartBuildingShape`, `ex:IotDeviceShape`, `ex:GatewayNodeShape`, `ex:SensorShape`, `ex:TemperatureSensorShape`, `ex:EnergySensorShape`, `ex:TelemetryObservationShape`, `ex:MaintenanceJobShape`.

---

### 11. DCSA Shipping

* **Files:** [Ontology](dcsa_shipping/dcsa_shipping.ttl) | [SHACL Rules](dcsa_shipping/shacl.ttl)
* **Description:** Booking references, bills of lading, containers, transport calls, transitive transport legs, and symmetric alliances.

#### Logical Class Diagram

```mermaid
classDiagram
  direction TD
  class Booking {
    bookingReference: STRING
  }
  class BillOfLading {
    bolNumber: STRING
  }
  class Container {
    containerNumber: STRING
  }
  class Vessel {
    vesselImo: INTEGER
    vesselName: STRING
  }
  class Location {
    unLocode: STRING
  }
  class TransportCall
  class Event {
    eventClassifier: STRING
    eventDateTime: DATETIME
  }

  Booking --> BillOfLading : associatedWithBL
  Booking --> Container : bookingHasContainer
  Event --> Location : eventAtLocation
  EquipmentEvent --|> Event
  EquipmentEvent --> Container : containerInEvent
  TransportCall --> Location : callLocation
  TransportCall --> Vessel : callVessel
  Vessel --> Vessel : "sharesAllianceWith (Symmetric)"
  TransportCall --> TransportCall : "followedByLeg (Transitive)"
```

#### Key SHACL Constraints Mapped
* **Node Shapes:** `ex:BookingShape`, `ex:BillOfLadingShape`, `ex:ContainerShape`, `ex:VesselShape`, `ex:LocationShape`, `ex:TransportCallShape`, `ex:EventShape`.
* **Cardinality constraints:**
  * `ex:ContainerShape` enforces `sh:minCount 1` and `sh:maxCount 1` on `ex:containerNumber` (representing `owl:cardinality 1`).

---

### 12. FIBO Financial

* **Files:** [Ontology](fibo_financial/fibo_financial.ttl) | [SHACL Rules](fibo_financial/shacl.ttl)
* **Description:** Legal entities, shares, loans, contract parties, debt instruments, and transitive parent corporate control chains.

#### Logical Class Diagram

```mermaid
classDiagram
  direction TD
  class AutonomousAgent
  class LegalEntity {
    leiCode: STRING
    legalName: STRING
  }
  class Corporation
  class Partnership
  class ContractualParty
  class FinancialInstrument
  class Security {
    isinCode: STRING
  }
  class Share {
    sharesOutstanding: INTEGER
  }
  class DebtInstrument
  class Loan {
    loanAmount: DECIMAL
    interestRate: DECIMAL
  }

  AutonomousAgent <|-- LegalEntity
  LegalEntity <|-- Corporation
  LegalEntity <|-- Partnership
  AutonomousAgent <|-- ContractualParty
  FinancialInstrument <|-- Security
  Security <|-- Share
  Security <|-- DebtInstrument
  FinancialInstrument <|-- Loan

  Loan --> ContractualParty : hasLender
  Loan --> ContractualParty : hasBorrower
  Security --> LegalEntity : issuedBy
  Share --> LegalEntity : ownedBy
  Loan --> LegalEntity : guaranteedBy
  LegalEntity --> LegalEntity : "sharesGuarantorRiskWith (Symmetric)"
  LegalEntity --> LegalEntity : "controlledBy (Transitive)"
```

#### Key SHACL Constraints Mapped
* **Node Shapes:** `ex:AutonomousAgentShape`, `ex:LegalEntityShape`, `ex:CorporationShape`, `ex:PartnershipShape`, `ex:ContractualPartyShape`, `ex:FinancialInstrumentShape`, `ex:SecurityShape`, `ex:ShareShape`, `ex:DebtInstrumentShape`, `ex:LoanShape`.

---

### 15. Aviation Enterprise

* **Files:** [Ontology](aviation_enterprise/aviation_enterprise.ttl) | [SHACL Rules](aviation_enterprise/shacl.ttl) | [SKOS Taxonomies](aviation_enterprise/taxonomy.ttl) | [Sample Triples](aviation_enterprise/triples.ttl) | [Spanner DDL](aviation_enterprise/aviation_enterprise_schema.sql) | [Taxonomy Seed SQL](aviation_enterprise/aviation_enterprise_taxonomy_seed.sql) | [Validation Report](aviation_enterprise/aviation_enterprise_validation_report.html)
* **Description:** Enterprise airline knowledge graph spanning **8 domains** (Upper Ontology, Core Reference, Flight Operations, Loyalty, Reservations & Ticketing, Baggage Tracking, Crew & Voyage Intelligence, Airport Duty-Free Retail) with **46 concrete classes**, **12 Unified SKOS controlled vocabularies** (78 concepts), SHACL leaf-only assignability constraints, and **13 `owl:deprecated true` properties** verified for clean exclusion.

#### Logical Domain Overview

```mermaid
classDiagram
  direction LR
  class Person
  class LoyaltyAccount {
    membershipNumber: STRING
    rewardMilesBalance: INT64
  }
  class Booking {
    recordLocator: STRING
    bookingStatus: STRING
  }
  class Passenger
  class BookedSegment
  class Flight {
    flightKey: STRING
    flightStatus: STRING
  }
  class Delay {
    delayMinutes: INT64
  }
  class SpecialServiceRequest {
    ssrCode: STRING
  }
  class Bag {
    bagTagNumber: STRING
  }
  class VoyageReport
  class Observation {
    confidence: FLOAT64
  }
  class RetailSale
  class SkosConcept {
    SchemeCode: STRING
    ConceptCode: STRING
    IsAssignable: BOOL
  }

  Person --> LoyaltyAccount : holdsAccount
  Booking --> Passenger : includesPassenger
  Passenger --> Person : playedBy
  Booking --> BookedSegment : hasSegment
  BookedSegment --> Flight : operatedAs/Via
  Flight --> Delay : hasDelay
  SpecialServiceRequest --> Passenger : ssrForPassenger
  Bag --> Passenger : checkedByPassenger
  VoyageReport --> Flight : reportForFlight
  VoyageReport --> Observation : containsObservation
  RetailSale --> Flight : boardingPassFlight

  Delay --> SkosConcept : "hasDelayCode (delay-code, leaf-only)"
  SpecialServiceRequest --> SkosConcept : "hasSsrType (ssr-type, leaf-only + OTHER)"
  Observation --> SkosConcept : "primaryCategory / polarity / reviewStatus"
  LoyaltyAccount --> SkosConcept : "hasTier (loyalty-tier)"
  SkosConcept --> SkosConcept : "BROADER / NARROWER / RELATED"
```

#### Key SHACL & Unified SKOS Constraints Mapped
* **12 Unified SKOS Schemes:** `delay-code` (3-level hierarchy, multi-notation `"41"/"TD"`, `ExtraAttributes` JSON), `ssr-type` (2-level hierarchy + cross-scheme `RELATED` link to `observation-category`), `observation-category`, `observation-polarity`, `observation-review-status`, `loyalty-tier`, `accrual-source-type`, `redemption-type`, `bag-event-type`, `booking-class`, `transport-mode`, and `retail-product-category`.
* **Composite 3-Column Assignability FKs:** `avsh:NotDelayCodeGroup` (`skos:broader minCount 1`) on `avops:hasDelayCode` and `sh:SPARQLConstraint` (`topConceptOf txsr:scheme`, `FILTER (?c != txsr:OTHER)`) on `avres:SpecialServiceRequestShape` compile to `(SchemeCode, ConceptCode, IsAssignable)` foreign keys referencing `Concepts(SchemeCode, ConceptCode, IsAssignable)`.
* **SHACL Native `CHECK`s & Deprecation Hygiene:** Enforces ISO/IATA/ICAO regex patterns (`REGEXP_CONTAINS`), closed `sh:in` enums, numeric bounds (`confidence` in `[0, 1]`, UTC offsets in `[-720, 840]`), date ordering (`effectiveFrom <= effectiveTo`), and cleanly drops all **13 `owl:deprecated true`** properties plus universal root `avup:Thing` label bloat.


