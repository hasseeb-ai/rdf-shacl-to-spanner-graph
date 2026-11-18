-- =============================================================================
-- GOOGLE CLOUD SPANNER RELATIONAL DDL (TABLE-PER-CONCRETE-CLASS)
-- 3GPP 5G Network Resource Model (NRM) & Network Slicing Schema
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Administrative Containment & Physical Chassis Tables
-- -----------------------------------------------------------------------------

CREATE TABLE SubNetworks (
  SubNetworkId STRING(36) NOT NULL,
  ParentSubNetworkId STRING(36),
  Dn STRING(MAX) NOT NULL,
  AdministrativeState STRING(50) NOT NULL,
  OperationalState STRING(50) NOT NULL,
  CONSTRAINT CK_SubNetworks_AdminState CHECK (AdministrativeState IN ('LOCKED', 'UNLOCKED', 'SHUTTING_DOWN')),
  CONSTRAINT CK_SubNetworks_OperState CHECK (OperationalState IN ('ENABLED', 'DISABLED')),
  CONSTRAINT FK_SubNetworks_Parent FOREIGN KEY (ParentSubNetworkId) REFERENCES SubNetworks (SubNetworkId)
) PRIMARY KEY (SubNetworkId);

CREATE TABLE ManagedElements (
  ManagedElementId STRING(36) NOT NULL,
  SubNetworkId STRING(36) NOT NULL,
  ElementName STRING(MAX),
  Dn STRING(MAX) NOT NULL,
  AdministrativeState STRING(50) NOT NULL,
  OperationalState STRING(50) NOT NULL,
  CONSTRAINT CK_ManagedElements_AdminState CHECK (AdministrativeState IN ('LOCKED', 'UNLOCKED', 'SHUTTING_DOWN')),
  CONSTRAINT CK_ManagedElements_OperState CHECK (OperationalState IN ('ENABLED', 'DISABLED')),
  CONSTRAINT FK_ManagedElements_SubNetwork FOREIGN KEY (SubNetworkId) REFERENCES SubNetworks (SubNetworkId)
) PRIMARY KEY (ManagedElementId);

-- -----------------------------------------------------------------------------
-- 2. 5G RAN Concrete Managed Network Functions
-- -----------------------------------------------------------------------------

CREATE TABLE GNBCUCPFunctions (
  GNBCUCPFunctionId STRING(36) NOT NULL,
  ManagedElementId STRING(36) NOT NULL,
  GNBId INT64 NOT NULL,
  Mcc STRING(MAX) NOT NULL,
  Mnc STRING(MAX) NOT NULL,
  Dn STRING(MAX) NOT NULL,
  AdministrativeState STRING(50) NOT NULL,
  OperationalState STRING(50) NOT NULL,
  CONSTRAINT CK_GNBCUCP_AdminState CHECK (AdministrativeState IN ('LOCKED', 'UNLOCKED', 'SHUTTING_DOWN')),
  CONSTRAINT CK_GNBCUCP_OperState CHECK (OperationalState IN ('ENABLED', 'DISABLED')),
  CONSTRAINT FK_GNBCUCP_ManagedElement FOREIGN KEY (ManagedElementId) REFERENCES ManagedElements (ManagedElementId)
) PRIMARY KEY (GNBCUCPFunctionId);

CREATE TABLE GNBCUUPFunctions (
  GNBCUUPFunctionId STRING(36) NOT NULL,
  ManagedElementId STRING(36) NOT NULL,
  MaxThroughputGbps FLOAT64,
  Dn STRING(MAX) NOT NULL,
  AdministrativeState STRING(50) NOT NULL,
  OperationalState STRING(50) NOT NULL,
  CONSTRAINT CK_GNBCUUP_AdminState CHECK (AdministrativeState IN ('LOCKED', 'UNLOCKED', 'SHUTTING_DOWN')),
  CONSTRAINT CK_GNBCUUP_OperState CHECK (OperationalState IN ('ENABLED', 'DISABLED')),
  CONSTRAINT FK_GNBCUUP_ManagedElement FOREIGN KEY (ManagedElementId) REFERENCES ManagedElements (ManagedElementId)
) PRIMARY KEY (GNBCUUPFunctionId);

CREATE TABLE GNBDUFunctions (
  GNBDUFunctionId STRING(36) NOT NULL,
  ManagedElementId STRING(36) NOT NULL,
  CellCount INT64,
  Dn STRING(MAX) NOT NULL,
  AdministrativeState STRING(50) NOT NULL,
  OperationalState STRING(50) NOT NULL,
  CONSTRAINT CK_GNBDU_AdminState CHECK (AdministrativeState IN ('LOCKED', 'UNLOCKED', 'SHUTTING_DOWN')),
  CONSTRAINT CK_GNBDU_OperState CHECK (OperationalState IN ('ENABLED', 'DISABLED')),
  CONSTRAINT FK_GNBDU_ManagedElement FOREIGN KEY (ManagedElementId) REFERENCES ManagedElements (ManagedElementId)
) PRIMARY KEY (GNBDUFunctionId);

-- -----------------------------------------------------------------------------
-- 3. 5G Core (5GC) Concrete Managed Network Functions
-- -----------------------------------------------------------------------------

CREATE TABLE AMFFunctions (
  AMFFunctionId STRING(36) NOT NULL,
  ManagedElementId STRING(36) NOT NULL,
  Dn STRING(MAX) NOT NULL,
  AdministrativeState STRING(50) NOT NULL,
  OperationalState STRING(50) NOT NULL,
  CONSTRAINT CK_AMF_AdminState CHECK (AdministrativeState IN ('LOCKED', 'UNLOCKED', 'SHUTTING_DOWN')),
  CONSTRAINT CK_AMF_OperState CHECK (OperationalState IN ('ENABLED', 'DISABLED')),
  CONSTRAINT FK_AMF_ManagedElement FOREIGN KEY (ManagedElementId) REFERENCES ManagedElements (ManagedElementId)
) PRIMARY KEY (AMFFunctionId);

CREATE TABLE SMFFunctions (
  SMFFunctionId STRING(36) NOT NULL,
  ManagedElementId STRING(36) NOT NULL,
  Dn STRING(MAX) NOT NULL,
  AdministrativeState STRING(50) NOT NULL,
  OperationalState STRING(50) NOT NULL,
  CONSTRAINT CK_SMF_AdminState CHECK (AdministrativeState IN ('LOCKED', 'UNLOCKED', 'SHUTTING_DOWN')),
  CONSTRAINT CK_SMF_OperState CHECK (OperationalState IN ('ENABLED', 'DISABLED')),
  CONSTRAINT FK_SMF_ManagedElement FOREIGN KEY (ManagedElementId) REFERENCES ManagedElements (ManagedElementId)
) PRIMARY KEY (SMFFunctionId);

CREATE TABLE UPFFunctions (
  UPFFunctionId STRING(36) NOT NULL,
  ManagedElementId STRING(36) NOT NULL,
  Dn STRING(MAX) NOT NULL,
  AdministrativeState STRING(50) NOT NULL,
  OperationalState STRING(50) NOT NULL,
  CONSTRAINT CK_UPF_AdminState CHECK (AdministrativeState IN ('LOCKED', 'UNLOCKED', 'SHUTTING_DOWN')),
  CONSTRAINT CK_UPF_OperState CHECK (OperationalState IN ('ENABLED', 'DISABLED')),
  CONSTRAINT FK_UPF_ManagedElement FOREIGN KEY (ManagedElementId) REFERENCES ManagedElements (ManagedElementId)
) PRIMARY KEY (UPFFunctionId);

-- -----------------------------------------------------------------------------
-- 4. 5G Network Slicing Infrastructure
-- -----------------------------------------------------------------------------

CREATE TABLE NetworkSlices (
  SliceId STRING(36) NOT NULL,
  Sst INT64 NOT NULL,
  Sd STRING(MAX),
  GuaranteedLatencyMs FLOAT64 NOT NULL,
  CONSTRAINT CK_NetworkSlices_SST CHECK (Sst IN (1, 2, 3, 4))
) PRIMARY KEY (SliceId);

CREATE TABLE NetworkSliceSubnets (
  NetworkSliceSubnetId STRING(36) NOT NULL
) PRIMARY KEY (NetworkSliceSubnetId);

-- -----------------------------------------------------------------------------
-- 5. Relational Association & Interface Tables (Graph Edges)
-- -----------------------------------------------------------------------------

CREATE TABLE GNBCUCPControlsDUs (
  GNBCUCPFunctionId STRING(36) NOT NULL,
  GNBDUFunctionId STRING(36) NOT NULL,
  CONSTRAINT FK_CuCpControlsDu_CuCp FOREIGN KEY (GNBCUCPFunctionId) REFERENCES GNBCUCPFunctions (GNBCUCPFunctionId),
  CONSTRAINT FK_CuCpControlsDu_Du FOREIGN KEY (GNBDUFunctionId) REFERENCES GNBDUFunctions (GNBDUFunctionId)
) PRIMARY KEY (GNBCUCPFunctionId, GNBDUFunctionId);

CREATE TABLE GNBCUCPControlsCUUPs (
  GNBCUCPFunctionId STRING(36) NOT NULL,
  GNBCUUPFunctionId STRING(36) NOT NULL,
  CONSTRAINT FK_CuCpControlsCuUp_CuCp FOREIGN KEY (GNBCUCPFunctionId) REFERENCES GNBCUCPFunctions (GNBCUCPFunctionId),
  CONSTRAINT FK_CuCpControlsCuUp_CuUp FOREIGN KEY (GNBCUUPFunctionId) REFERENCES GNBCUUPFunctions (GNBCUUPFunctionId)
) PRIMARY KEY (GNBCUCPFunctionId, GNBCUUPFunctionId);

CREATE TABLE XnInterfaces (
  SourceGNBCUCPFunctionId STRING(36) NOT NULL,
  TargetGNBCUCPFunctionId STRING(36) NOT NULL,
  CONSTRAINT FK_Xn_Src FOREIGN KEY (SourceGNBCUCPFunctionId) REFERENCES GNBCUCPFunctions (GNBCUCPFunctionId),
  CONSTRAINT FK_Xn_Dst FOREIGN KEY (TargetGNBCUCPFunctionId) REFERENCES GNBCUCPFunctions (GNBCUCPFunctionId)
) PRIMARY KEY (SourceGNBCUCPFunctionId, TargetGNBCUCPFunctionId);

CREATE TABLE GNBCUCPConnectsToAMFs (
  GNBCUCPFunctionId STRING(36) NOT NULL,
  AMFFunctionId STRING(36) NOT NULL,
  CONSTRAINT FK_N2_CuCp FOREIGN KEY (GNBCUCPFunctionId) REFERENCES GNBCUCPFunctions (GNBCUCPFunctionId),
  CONSTRAINT FK_N2_Amf FOREIGN KEY (AMFFunctionId) REFERENCES AMFFunctions (AMFFunctionId)
) PRIMARY KEY (GNBCUCPFunctionId, AMFFunctionId);

CREATE TABLE GNBCUUPConnectsToUPFs (
  GNBCUUPFunctionId STRING(36) NOT NULL,
  UPFFunctionId STRING(36) NOT NULL,
  CONSTRAINT FK_N3_CuUp FOREIGN KEY (GNBCUUPFunctionId) REFERENCES GNBCUUPFunctions (GNBCUUPFunctionId),
  CONSTRAINT FK_N3_Upf FOREIGN KEY (UPFFunctionId) REFERENCES UPFFunctions (UPFFunctionId)
) PRIMARY KEY (GNBCUUPFunctionId, UPFFunctionId);

CREATE TABLE SliceAllocatesSubnets (
  SliceId STRING(36) NOT NULL,
  NetworkSliceSubnetId STRING(36) NOT NULL,
  CONSTRAINT FK_SliceAlloc_Slice FOREIGN KEY (SliceId) REFERENCES NetworkSlices (SliceId),
  CONSTRAINT FK_SliceAlloc_Subnet FOREIGN KEY (NetworkSliceSubnetId) REFERENCES NetworkSliceSubnets (NetworkSliceSubnetId)
) PRIMARY KEY (SliceId, NetworkSliceSubnetId);

CREATE TABLE GNBCUCPServesSlices (
  GNBCUCPFunctionId STRING(36) NOT NULL,
  SliceId STRING(36) NOT NULL,
  CONSTRAINT FK_CuCpServes_CuCp FOREIGN KEY (GNBCUCPFunctionId) REFERENCES GNBCUCPFunctions (GNBCUCPFunctionId),
  CONSTRAINT FK_CuCpServes_Slice FOREIGN KEY (SliceId) REFERENCES NetworkSlices (SliceId)
) PRIMARY KEY (GNBCUCPFunctionId, SliceId);

CREATE TABLE GNBCUUPServesSlices (
  GNBCUUPFunctionId STRING(36) NOT NULL,
  SliceId STRING(36) NOT NULL,
  CONSTRAINT FK_CuUpServes_CuUp FOREIGN KEY (GNBCUUPFunctionId) REFERENCES GNBCUUPFunctions (GNBCUUPFunctionId),
  CONSTRAINT FK_CuUpServes_Slice FOREIGN KEY (SliceId) REFERENCES NetworkSlices (SliceId)
) PRIMARY KEY (GNBCUUPFunctionId, SliceId);

CREATE TABLE GNBDUServesSlices (
  GNBDUFunctionId STRING(36) NOT NULL,
  SliceId STRING(36) NOT NULL,
  CONSTRAINT FK_DuServes_Du FOREIGN KEY (GNBDUFunctionId) REFERENCES GNBDUFunctions (GNBDUFunctionId),
  CONSTRAINT FK_DuServes_Slice FOREIGN KEY (SliceId) REFERENCES NetworkSlices (SliceId)
) PRIMARY KEY (GNBDUFunctionId, SliceId);

CREATE TABLE AMFServesSlices (
  AMFFunctionId STRING(36) NOT NULL,
  SliceId STRING(36) NOT NULL,
  CONSTRAINT FK_AmfServes_Amf FOREIGN KEY (AMFFunctionId) REFERENCES AMFFunctions (AMFFunctionId),
  CONSTRAINT FK_AmfServes_Slice FOREIGN KEY (SliceId) REFERENCES NetworkSlices (SliceId)
) PRIMARY KEY (AMFFunctionId, SliceId);

CREATE TABLE SMFServesSlices (
  SMFFunctionId STRING(36) NOT NULL,
  SliceId STRING(36) NOT NULL,
  CONSTRAINT FK_SmfServes_Smf FOREIGN KEY (SMFFunctionId) REFERENCES SMFFunctions (SMFFunctionId),
  CONSTRAINT FK_SmfServes_Slice FOREIGN KEY (SliceId) REFERENCES NetworkSlices (SliceId)
) PRIMARY KEY (SMFFunctionId, SliceId);

CREATE TABLE UPFServesSlices (
  UPFFunctionId STRING(36) NOT NULL,
  SliceId STRING(36) NOT NULL,
  CONSTRAINT FK_UpfServes_Upf FOREIGN KEY (UPFFunctionId) REFERENCES UPFFunctions (UPFFunctionId),
  CONSTRAINT FK_UpfServes_Slice FOREIGN KEY (SliceId) REFERENCES NetworkSlices (SliceId)
) PRIMARY KEY (UPFFunctionId, SliceId);

-- =============================================================================
-- LOGICAL PROPERTY GRAPH SCHEMA
-- =============================================================================

CREATE OR REPLACE PROPERTY GRAPH NetworkResourceModelGraph
  NODE TABLES (
    SubNetworks
      KEY (SubNetworkId)
      DEFAULT LABEL OPTIONS (
        description = "Represents an administrative domain scope managing a set of network elements.",
        synonyms = ["subnetwork", "domain", "scope", "region"]
      ) NO PROPERTIES
      LABEL SubNetwork PROPERTIES (SubNetworkId, Dn, AdministrativeState, OperationalState)
      LABEL ManagedEntity PROPERTIES (Dn, AdministrativeState, OperationalState),

    ManagedElements
      KEY (ManagedElementId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a physical or virtual chassis hosting telecom network functions.",
        synonyms = ["chassis", "node", "host", "element"]
      ) NO PROPERTIES
      LABEL ManagedElement PROPERTIES (ManagedElementId, ElementName, Dn, AdministrativeState, OperationalState)
      LABEL ManagedEntity PROPERTIES (Dn, AdministrativeState, OperationalState),

    GNBCUCPFunctions
      KEY (GNBCUCPFunctionId)
      DEFAULT LABEL OPTIONS (
        description = "gNodeB Central Unit Control Plane hosting RRC and PDCP control plane protocols.",
        synonyms = ["cucp", "controller", "rrc", "gnodeb"]
      ) NO PROPERTIES
      LABEL GNBCUCPFunction PROPERTIES (GNBCUCPFunctionId, GNBId, Mcc, Mnc, Dn, AdministrativeState, OperationalState)
      LABEL ManagedFunction NO PROPERTIES
      LABEL ManagedEntity PROPERTIES (Dn, AdministrativeState, OperationalState),

    GNBCUUPFunctions
      KEY (GNBCUUPFunctionId)
      DEFAULT LABEL OPTIONS (
        description = "gNodeB Central Unit User Plane terminating user plane PDCP and SDAP protocols.",
        synonyms = ["cuup", "gateway", "dataplane", "forwarder"]
      ) NO PROPERTIES
      LABEL GNBCUUPFunction PROPERTIES (GNBCUUPFunctionId, MaxThroughputGbps, Dn, AdministrativeState, OperationalState)
      LABEL ManagedFunction NO PROPERTIES
      LABEL ManagedEntity PROPERTIES (Dn, AdministrativeState, OperationalState),

    GNBDUFunctions
      KEY (GNBDUFunctionId)
      DEFAULT LABEL OPTIONS (
        description = "gNodeB Distributed Unit hosting RLC, MAC, and physical lower layer protocol stacks.",
        synonyms = ["du", "radiounit", "basestation", "cellsite"]
      ) NO PROPERTIES
      LABEL GNBDUFunction PROPERTIES (GNBDUFunctionId, CellCount, Dn, AdministrativeState, OperationalState)
      LABEL ManagedFunction NO PROPERTIES
      LABEL ManagedEntity PROPERTIES (Dn, AdministrativeState, OperationalState),

    AMFFunctions
      KEY (AMFFunctionId)
      DEFAULT LABEL OPTIONS (
        description = "5G Core Access and Mobility Management Function handling registration and mobility.",
        synonyms = ["amf", "core", "mobility", "authenticator"]
      ) NO PROPERTIES
      LABEL AMFFunction PROPERTIES (AMFFunctionId, Dn, AdministrativeState, OperationalState)
      LABEL ManagedFunction NO PROPERTIES
      LABEL ManagedEntity PROPERTIES (Dn, AdministrativeState, OperationalState),

    SMFFunctions
      KEY (SMFFunctionId)
      DEFAULT LABEL OPTIONS (
        description = "5G Core Session Management Function controlling user plane sessions and IP allocation.",
        synonyms = ["smf", "session", "controller", "allocator"]
      ) NO PROPERTIES
      LABEL SMFFunction PROPERTIES (SMFFunctionId, Dn, AdministrativeState, OperationalState)
      LABEL ManagedFunction NO PROPERTIES
      LABEL ManagedEntity PROPERTIES (Dn, AdministrativeState, OperationalState),

    UPFFunctions
      KEY (UPFFunctionId)
      DEFAULT LABEL OPTIONS (
        description = "5G Core User Plane Function routing and forwarding packet traffic to external DN.",
        synonyms = ["upf", "dataplane", "router", "gateway"]
      ) NO PROPERTIES
      LABEL UPFFunction PROPERTIES (UPFFunctionId, Dn, AdministrativeState, OperationalState)
      LABEL ManagedFunction NO PROPERTIES
      LABEL ManagedEntity PROPERTIES (Dn, AdministrativeState, OperationalState),

    NetworkSlices
      KEY (SliceId)
      DEFAULT LABEL OPTIONS (
        description = "End-to-end logical network partition providing specific network capabilities and SLAs.",
        synonyms = ["slice", "partition", "service", "tenant"]
      ) NO PROPERTIES
      LABEL NetworkSlice PROPERTIES (SliceId, Sst, Sd, GuaranteedLatencyMs),

    NetworkSliceSubnets
      KEY (NetworkSliceSubnetId)
      DEFAULT LABEL OPTIONS (
        description = "Domain-specific segment of a network slice in RAN, Core, or Transport.",
        synonyms = ["nssi", "subnet", "segment", "slicesubnet"]
      ) NO PROPERTIES
      LABEL NetworkSliceSubnet PROPERTIES (NetworkSliceSubnetId)
  )
  EDGE TABLES (
    -- SubNetwork Containment & Hierarchy
    SubNetworks AS SubNetworkHierarchyEdge
      SOURCE KEY (SubNetworkId) REFERENCES SubNetworks (SubNetworkId)
      DESTINATION KEY (ParentSubNetworkId) REFERENCES SubNetworks (SubNetworkId)
      DEFAULT LABEL OPTIONS (
        description = "Relates a child administrative subnetwork to its parent administrative subnetwork.",
        synonyms = ["contained", "parent", "hierarchy", "belongs"]
      ) NO PROPERTIES
      LABEL PARENT_SUBNETWORK NO PROPERTIES,

    ManagedElements AS SubNetworkContainsElementEdge
      SOURCE KEY (SubNetworkId) REFERENCES SubNetworks (SubNetworkId)
      DESTINATION KEY (ManagedElementId) REFERENCES ManagedElements (ManagedElementId)
      DEFAULT LABEL OPTIONS (
        description = "Relates an administrative subnetwork to the physical/virtual chassis it contains.",
        synonyms = ["contains", "hosts", "manages", "encloses"]
      ) NO PROPERTIES
      LABEL CONTAINS_MANAGED_ELEMENT NO PROPERTIES,

    -- ManagedElement Containment of Functions
    GNBCUCPFunctions AS ElementContainsCuCpEdge
      SOURCE KEY (ManagedElementId) REFERENCES ManagedElements (ManagedElementId)
      DESTINATION KEY (GNBCUCPFunctionId) REFERENCES GNBCUCPFunctions (GNBCUCPFunctionId)
      DEFAULT LABEL OPTIONS (
        description = "Relates a managed element chassis to an instantiated CU-CP function.",
        synonyms = ["hosts", "contains", "executes", "houses"]
      ) NO PROPERTIES
      LABEL CONTAINS_MANAGED_FUNCTION NO PROPERTIES,

    GNBCUUPFunctions AS ElementContainsCuUpEdge
      SOURCE KEY (ManagedElementId) REFERENCES ManagedElements (ManagedElementId)
      DESTINATION KEY (GNBCUUPFunctionId) REFERENCES GNBCUUPFunctions (GNBCUUPFunctionId)
      DEFAULT LABEL OPTIONS (
        description = "Relates a managed element chassis to an instantiated CU-UP function.",
        synonyms = ["hosts", "contains", "executes", "houses"]
      ) NO PROPERTIES
      LABEL CONTAINS_MANAGED_FUNCTION NO PROPERTIES,

    GNBDUFunctions AS ElementContainsDuEdge
      SOURCE KEY (ManagedElementId) REFERENCES ManagedElements (ManagedElementId)
      DESTINATION KEY (GNBDUFunctionId) REFERENCES GNBDUFunctions (GNBDUFunctionId)
      DEFAULT LABEL OPTIONS (
        description = "Relates a managed element chassis to an instantiated DU function.",
        synonyms = ["hosts", "contains", "executes", "houses"]
      ) NO PROPERTIES
      LABEL CONTAINS_MANAGED_FUNCTION NO PROPERTIES,

    AMFFunctions AS ElementContainsAmfEdge
      SOURCE KEY (ManagedElementId) REFERENCES ManagedElements (ManagedElementId)
      DESTINATION KEY (AMFFunctionId) REFERENCES AMFFunctions (AMFFunctionId)
      DEFAULT LABEL OPTIONS (
        description = "Relates a managed element chassis to an instantiated AMF function.",
        synonyms = ["hosts", "contains", "executes", "houses"]
      ) NO PROPERTIES
      LABEL CONTAINS_MANAGED_FUNCTION NO PROPERTIES,

    SMFFunctions AS ElementContainsSmfEdge
      SOURCE KEY (ManagedElementId) REFERENCES ManagedElements (ManagedElementId)
      DESTINATION KEY (SMFFunctionId) REFERENCES SMFFunctions (SMFFunctionId)
      DEFAULT LABEL OPTIONS (
        description = "Relates a managed element chassis to an instantiated SMF function.",
        synonyms = ["hosts", "contains", "executes", "houses"]
      ) NO PROPERTIES
      LABEL CONTAINS_MANAGED_FUNCTION NO PROPERTIES,

    UPFFunctions AS ElementContainsUpfEdge
      SOURCE KEY (ManagedElementId) REFERENCES ManagedElements (ManagedElementId)
      DESTINATION KEY (UPFFunctionId) REFERENCES UPFFunctions (UPFFunctionId)
      DEFAULT LABEL OPTIONS (
        description = "Relates a managed element chassis to an instantiated UPF function.",
        synonyms = ["hosts", "contains", "executes", "houses"]
      ) NO PROPERTIES
      LABEL CONTAINS_MANAGED_FUNCTION NO PROPERTIES,

    -- 5G Control & User Plane Functional Interconnects
    GNBCUCPControlsDUs
      SOURCE KEY (GNBCUCPFunctionId) REFERENCES GNBCUCPFunctions (GNBCUCPFunctionId)
      DESTINATION KEY (GNBDUFunctionId) REFERENCES GNBDUFunctions (GNBDUFunctionId)
      DEFAULT LABEL OPTIONS (
        description = "F1-C control interface linking gNB-CU-CP to gNB-DU.",
        synonyms = ["controls", "commands", "configures", "supervises"]
      ) NO PROPERTIES
      LABEL CONTROLS_DU NO PROPERTIES,

    GNBCUCPControlsCUUPs
      SOURCE KEY (GNBCUCPFunctionId) REFERENCES GNBCUCPFunctions (GNBCUCPFunctionId)
      DESTINATION KEY (GNBCUUPFunctionId) REFERENCES GNBCUUPFunctions (GNBCUUPFunctionId)
      DEFAULT LABEL OPTIONS (
        description = "E1 control interface linking gNB-CU-CP to gNB-CU-UP.",
        synonyms = ["controls", "manages", "supervises", "instructs"]
      ) NO PROPERTIES
      LABEL CONTROLS_CUUP NO PROPERTIES,

    XnInterfaces
      SOURCE KEY (SourceGNBCUCPFunctionId) REFERENCES GNBCUCPFunctions (GNBCUCPFunctionId)
      DESTINATION KEY (TargetGNBCUCPFunctionId) REFERENCES GNBCUCPFunctions (GNBCUCPFunctionId)
      DEFAULT LABEL OPTIONS (
        description = "Xn neighbor handover interface connecting peer gNodeB instances.",
        synonyms = ["peers", "connects", "neighbors", "links"]
      ) NO PROPERTIES
      LABEL XN_INTERFACE_WITH NO PROPERTIES,

    GNBCUCPConnectsToAMFs
      SOURCE KEY (GNBCUCPFunctionId) REFERENCES GNBCUCPFunctions (GNBCUCPFunctionId)
      DESTINATION KEY (AMFFunctionId) REFERENCES AMFFunctions (AMFFunctionId)
      DEFAULT LABEL OPTIONS (
        description = "N2 signaling interface connecting gNB-CU-CP to 5G Core AMF.",
        synonyms = ["signals", "connects", "registers", "attaches"]
      ) NO PROPERTIES
      LABEL CONNECTS_TO_AMF NO PROPERTIES,

    GNBCUUPConnectsToUPFs
      SOURCE KEY (GNBCUUPFunctionId) REFERENCES GNBCUUPFunctions (GNBCUUPFunctionId)
      DESTINATION KEY (UPFFunctionId) REFERENCES UPFFunctions (UPFFunctionId)
      DEFAULT LABEL OPTIONS (
        description = "N3 user plane packet tunnel connecting gNB-CU-UP to 5G Core UPF.",
        synonyms = ["tunnels", "forwards", "connects", "routes"]
      ) NO PROPERTIES
      LABEL CONNECTS_TO_UPF NO PROPERTIES,

    -- Slicing Relationships
    SliceAllocatesSubnets
      SOURCE KEY (SliceId) REFERENCES NetworkSlices (SliceId)
      DESTINATION KEY (NetworkSliceSubnetId) REFERENCES NetworkSliceSubnets (NetworkSliceSubnetId)
      DEFAULT LABEL OPTIONS (
        description = "Allocates a network slice subnet instance to an end-to-end slice.",
        synonyms = ["allocates", "binds", "assigns", "partitions"]
      ) NO PROPERTIES
      LABEL ALLOCATES_SLICE_SUBNET NO PROPERTIES,

    GNBCUCPServesSlices
      SOURCE KEY (GNBCUCPFunctionId) REFERENCES GNBCUCPFunctions (GNBCUCPFunctionId)
      DESTINATION KEY (SliceId) REFERENCES NetworkSlices (SliceId)
      DEFAULT LABEL OPTIONS (
        description = "Relates a CU-CP network function to the slice it serves.",
        synonyms = ["serves", "allocates", "supports", "provisions"]
      ) NO PROPERTIES
      LABEL SERVES_SLICE NO PROPERTIES,

    GNBCUUPServesSlices
      SOURCE KEY (GNBCUUPFunctionId) REFERENCES GNBCUUPFunctions (GNBCUUPFunctionId)
      DESTINATION KEY (SliceId) REFERENCES NetworkSlices (SliceId)
      DEFAULT LABEL OPTIONS (
        description = "Relates a CU-UP network function to the slice it serves.",
        synonyms = ["serves", "allocates", "supports", "provisions"]
      ) NO PROPERTIES
      LABEL SERVES_SLICE NO PROPERTIES,

    GNBDUServesSlices
      SOURCE KEY (GNBDUFunctionId) REFERENCES GNBDUFunctions (GNBDUFunctionId)
      DESTINATION KEY (SliceId) REFERENCES NetworkSlices (SliceId)
      DEFAULT LABEL OPTIONS (
        description = "Relates a DU network function to the slice it serves.",
        synonyms = ["serves", "allocates", "supports", "provisions"]
      ) NO PROPERTIES
      LABEL SERVES_SLICE NO PROPERTIES,

    AMFServesSlices
      SOURCE KEY (AMFFunctionId) REFERENCES AMFFunctions (AMFFunctionId)
      DESTINATION KEY (SliceId) REFERENCES NetworkSlices (SliceId)
      DEFAULT LABEL OPTIONS (
        description = "Relates an AMF network function to the slice it serves.",
        synonyms = ["serves", "allocates", "supports", "provisions"]
      ) NO PROPERTIES
      LABEL SERVES_SLICE NO PROPERTIES,

    SMFServesSlices
      SOURCE KEY (SMFFunctionId) REFERENCES SMFFunctions (SMFFunctionId)
      DESTINATION KEY (SliceId) REFERENCES NetworkSlices (SliceId)
      DEFAULT LABEL OPTIONS (
        description = "Relates an SMF network function to the slice it serves.",
        synonyms = ["serves", "allocates", "supports", "provisions"]
      ) NO PROPERTIES
      LABEL SERVES_SLICE NO PROPERTIES,

    UPFServesSlices
      SOURCE KEY (UPFFunctionId) REFERENCES UPFFunctions (UPFFunctionId)
      DESTINATION KEY (SliceId) REFERENCES NetworkSlices (SliceId)
      DEFAULT LABEL OPTIONS (
        description = "Relates a UPF network function to the slice it serves.",
        synonyms = ["serves", "allocates", "supports", "provisions"]
      ) NO PROPERTIES
      LABEL SERVES_SLICE NO PROPERTIES
  );