-- =============================================================================
-- 1. PHYSICAL RELATIONAL SCHEMA (Table-Per-Concrete-Class)
-- =============================================================================

CREATE TABLE SubNetworks (
  SubNetworkId STRING(36) NOT NULL,
  ParentSubNetworkId STRING(36),
  SubNetworkIdValue STRING(MAX),
  Dn STRING(MAX) NOT NULL,
  AdministrativeState STRING(32) NOT NULL,
  OperationalState STRING(32) NOT NULL,
  CONSTRAINT CK_SubNetworks_AdminState CHECK (AdministrativeState IN ('LOCKED', 'UNLOCKED', 'SHUTTING_DOWN')),
  CONSTRAINT CK_SubNetworks_OperState CHECK (OperationalState IN ('ENABLED', 'DISABLED')),
  CONSTRAINT FK_SubNetworks_Parent FOREIGN KEY (ParentSubNetworkId) REFERENCES SubNetworks (SubNetworkId)
) PRIMARY KEY (SubNetworkId);

CREATE TABLE ManagedElements (
  ManagedElementId STRING(36) NOT NULL,
  SubNetworkId STRING(36),
  ElementName STRING(MAX),
  Dn STRING(MAX) NOT NULL,
  AdministrativeState STRING(32) NOT NULL,
  OperationalState STRING(32) NOT NULL,
  CONSTRAINT CK_ManagedElements_AdminState CHECK (AdministrativeState IN ('LOCKED', 'UNLOCKED', 'SHUTTING_DOWN')),
  CONSTRAINT CK_ManagedElements_OperState CHECK (OperationalState IN ('ENABLED', 'DISABLED')),
  CONSTRAINT FK_ManagedElements_SubNetwork FOREIGN KEY (SubNetworkId) REFERENCES SubNetworks (SubNetworkId)
) PRIMARY KEY (ManagedElementId);

CREATE TABLE GNBCUCPFunctions (
  GNBCUCPFunctionId STRING(36) NOT NULL,
  ManagedElementId STRING(36),
  GNBId INT64 NOT NULL,
  Mcc STRING(MAX) NOT NULL,
  Mnc STRING(MAX) NOT NULL,
  Dn STRING(MAX) NOT NULL,
  AdministrativeState STRING(32) NOT NULL,
  OperationalState STRING(32) NOT NULL,
  CONSTRAINT CK_GNBCUCPFunctions_AdminState CHECK (AdministrativeState IN ('LOCKED', 'UNLOCKED', 'SHUTTING_DOWN')),
  CONSTRAINT CK_GNBCUCPFunctions_OperState CHECK (OperationalState IN ('ENABLED', 'DISABLED')),
  CONSTRAINT FK_GNBCUCPFunctions_ManagedElement FOREIGN KEY (ManagedElementId) REFERENCES ManagedElements (ManagedElementId)
) PRIMARY KEY (GNBCUCPFunctionId);

CREATE TABLE GNBCUUPFunctions (
  GNBCUUPFunctionId STRING(36) NOT NULL,
  ManagedElementId STRING(36),
  MaxThroughputGbps FLOAT64,
  Dn STRING(MAX) NOT NULL,
  AdministrativeState STRING(32) NOT NULL,
  OperationalState STRING(32) NOT NULL,
  CONSTRAINT CK_GNBCUUPFunctions_AdminState CHECK (AdministrativeState IN ('LOCKED', 'UNLOCKED', 'SHUTTING_DOWN')),
  CONSTRAINT CK_GNBCUUPFunctions_OperState CHECK (OperationalState IN ('ENABLED', 'DISABLED')),
  CONSTRAINT FK_GNBCUUPFunctions_ManagedElement FOREIGN KEY (ManagedElementId) REFERENCES ManagedElements (ManagedElementId)
) PRIMARY KEY (GNBCUUPFunctionId);

CREATE TABLE GNBDUFunctions (
  GNBDUFunctionId STRING(36) NOT NULL,
  ManagedElementId STRING(36),
  CellCount INT64,
  Dn STRING(MAX) NOT NULL,
  AdministrativeState STRING(32) NOT NULL,
  OperationalState STRING(32) NOT NULL,
  CONSTRAINT CK_GNBDUFunctions_AdminState CHECK (AdministrativeState IN ('LOCKED', 'UNLOCKED', 'SHUTTING_DOWN')),
  CONSTRAINT CK_GNBDUFunctions_OperState CHECK (OperationalState IN ('ENABLED', 'DISABLED')),
  CONSTRAINT FK_GNBDUFunctions_ManagedElement FOREIGN KEY (ManagedElementId) REFERENCES ManagedElements (ManagedElementId)
) PRIMARY KEY (GNBDUFunctionId);

CREATE TABLE AMFFunctions (
  AMFFunctionId STRING(36) NOT NULL,
  ManagedElementId STRING(36),
  Dn STRING(MAX) NOT NULL,
  AdministrativeState STRING(32) NOT NULL,
  OperationalState STRING(32) NOT NULL,
  CONSTRAINT CK_AMFFunctions_AdminState CHECK (AdministrativeState IN ('LOCKED', 'UNLOCKED', 'SHUTTING_DOWN')),
  CONSTRAINT CK_AMFFunctions_OperState CHECK (OperationalState IN ('ENABLED', 'DISABLED')),
  CONSTRAINT FK_AMFFunctions_ManagedElement FOREIGN KEY (ManagedElementId) REFERENCES ManagedElements (ManagedElementId)
) PRIMARY KEY (AMFFunctionId);

CREATE TABLE SMFFunctions (
  SMFFunctionId STRING(36) NOT NULL,
  ManagedElementId STRING(36),
  Dn STRING(MAX) NOT NULL,
  AdministrativeState STRING(32) NOT NULL,
  OperationalState STRING(32) NOT NULL,
  CONSTRAINT CK_SMFFunctions_AdminState CHECK (AdministrativeState IN ('LOCKED', 'UNLOCKED', 'SHUTTING_DOWN')),
  CONSTRAINT CK_SMFFunctions_OperState CHECK (OperationalState IN ('ENABLED', 'DISABLED')),
  CONSTRAINT FK_SMFFunctions_ManagedElement FOREIGN KEY (ManagedElementId) REFERENCES ManagedElements (ManagedElementId)
) PRIMARY KEY (SMFFunctionId);

CREATE TABLE UPFFunctions (
  UPFFunctionId STRING(36) NOT NULL,
  ManagedElementId STRING(36),
  Dn STRING(MAX) NOT NULL,
  AdministrativeState STRING(32) NOT NULL,
  OperationalState STRING(32) NOT NULL,
  CONSTRAINT CK_UPFFunctions_AdminState CHECK (AdministrativeState IN ('LOCKED', 'UNLOCKED', 'SHUTTING_DOWN')),
  CONSTRAINT CK_UPFFunctions_OperState CHECK (OperationalState IN ('ENABLED', 'DISABLED')),
  CONSTRAINT FK_UPFFunctions_ManagedElement FOREIGN KEY (ManagedElementId) REFERENCES ManagedElements (ManagedElementId)
) PRIMARY KEY (UPFFunctionId);

CREATE TABLE NetworkSlices (
  NetworkSliceId STRING(36) NOT NULL,
  SliceId STRING(MAX) NOT NULL,
  Sst INT64 NOT NULL,
  Sd STRING(MAX),
  GuaranteedLatencyMs FLOAT64 NOT NULL
) PRIMARY KEY (NetworkSliceId);

CREATE TABLE NetworkSliceSubnets (
  NetworkSliceSubnetId STRING(36) NOT NULL
) PRIMARY KEY (NetworkSliceSubnetId);

-- =============================================================================
-- 2. MANY-TO-MANY & INTERFACE EDGE TABLES
-- =============================================================================

CREATE TABLE GNBCUCPControlsDUs (
  GNBCUCPFunctionId STRING(36) NOT NULL,
  GNBDUFunctionId STRING(36) NOT NULL,
  CONSTRAINT FK_ControlsDU_CUCP FOREIGN KEY (GNBCUCPFunctionId) REFERENCES GNBCUCPFunctions (GNBCUCPFunctionId),
  CONSTRAINT FK_ControlsDU_DU FOREIGN KEY (GNBDUFunctionId) REFERENCES GNBDUFunctions (GNBDUFunctionId)
) PRIMARY KEY (GNBCUCPFunctionId, GNBDUFunctionId);

CREATE TABLE GNBCUCPControlsCUUPs (
  GNBCUCPFunctionId STRING(36) NOT NULL,
  GNBCUUPFunctionId STRING(36) NOT NULL,
  CONSTRAINT FK_ControlsCUUP_CUCP FOREIGN KEY (GNBCUCPFunctionId) REFERENCES GNBCUCPFunctions (GNBCUCPFunctionId),
  CONSTRAINT FK_ControlsCUUP_CUUP FOREIGN KEY (GNBCUUPFunctionId) REFERENCES GNBCUUPFunctions (GNBCUUPFunctionId)
) PRIMARY KEY (GNBCUCPFunctionId, GNBCUUPFunctionId);

CREATE TABLE GNBCUCPXnInterfaces (
  SourceGNBCUCPFunctionId STRING(36) NOT NULL,
  TargetGNBCUCPFunctionId STRING(36) NOT NULL,
  CONSTRAINT FK_Xn_Source FOREIGN KEY (SourceGNBCUCPFunctionId) REFERENCES GNBCUCPFunctions (GNBCUCPFunctionId),
  CONSTRAINT FK_Xn_Target FOREIGN KEY (TargetGNBCUCPFunctionId) REFERENCES GNBCUCPFunctions (GNBCUCPFunctionId)
) PRIMARY KEY (SourceGNBCUCPFunctionId, TargetGNBCUCPFunctionId);

CREATE TABLE GNBCUCPConnectsToAMFs (
  GNBCUCPFunctionId STRING(36) NOT NULL,
  AMFFunctionId STRING(36) NOT NULL,
  CONSTRAINT FK_ConnectsAMF_CUCP FOREIGN KEY (GNBCUCPFunctionId) REFERENCES GNBCUCPFunctions (GNBCUCPFunctionId),
  CONSTRAINT FK_ConnectsAMF_AMF FOREIGN KEY (AMFFunctionId) REFERENCES AMFFunctions (AMFFunctionId)
) PRIMARY KEY (GNBCUCPFunctionId, AMFFunctionId);

CREATE TABLE GNBCUUPConnectsToUPFs (
  GNBCUUPFunctionId STRING(36) NOT NULL,
  UPFFunctionId STRING(36) NOT NULL,
  CONSTRAINT FK_ConnectsUPF_CUUP FOREIGN KEY (GNBCUUPFunctionId) REFERENCES GNBCUUPFunctions (GNBCUUPFunctionId),
  CONSTRAINT FK_ConnectsUPF_UPF FOREIGN KEY (UPFFunctionId) REFERENCES UPFFunctions (UPFFunctionId)
) PRIMARY KEY (GNBCUUPFunctionId, UPFFunctionId);

CREATE TABLE NetworkSliceAllocatesSubnets (
  NetworkSliceId STRING(36) NOT NULL,
  NetworkSliceSubnetId STRING(36) NOT NULL,
  CONSTRAINT FK_AllocatesSubnet_Slice FOREIGN KEY (NetworkSliceId) REFERENCES NetworkSlices (NetworkSliceId),
  CONSTRAINT FK_AllocatesSubnet_Subnet FOREIGN KEY (NetworkSliceSubnetId) REFERENCES NetworkSliceSubnets (NetworkSliceSubnetId)
) PRIMARY KEY (NetworkSliceId, NetworkSliceSubnetId);

CREATE TABLE GNBCUCPServesSlices (
  GNBCUCPFunctionId STRING(36) NOT NULL,
  NetworkSliceId STRING(36) NOT NULL,
  CONSTRAINT FK_CUCPServes_Func FOREIGN KEY (GNBCUCPFunctionId) REFERENCES GNBCUCPFunctions (GNBCUCPFunctionId),
  CONSTRAINT FK_CUCPServes_Slice FOREIGN KEY (NetworkSliceId) REFERENCES NetworkSlices (NetworkSliceId)
) PRIMARY KEY (GNBCUCPFunctionId, NetworkSliceId);

CREATE TABLE GNBCUUPServesSlices (
  GNBCUUPFunctionId STRING(36) NOT NULL,
  NetworkSliceId STRING(36) NOT NULL,
  CONSTRAINT FK_CUUPServes_Func FOREIGN KEY (GNBCUUPFunctionId) REFERENCES GNBCUUPFunctions (GNBCUUPFunctionId),
  CONSTRAINT FK_CUUPServes_Slice FOREIGN KEY (NetworkSliceId) REFERENCES NetworkSlices (NetworkSliceId)
) PRIMARY KEY (GNBCUUPFunctionId, NetworkSliceId);

CREATE TABLE GNBDUServesSlices (
  GNBDUFunctionId STRING(36) NOT NULL,
  NetworkSliceId STRING(36) NOT NULL,
  CONSTRAINT FK_DUServes_Func FOREIGN KEY (GNBDUFunctionId) REFERENCES GNBDUFunctions (GNBDUFunctionId),
  CONSTRAINT FK_DUServes_Slice FOREIGN KEY (NetworkSliceId) REFERENCES NetworkSlices (NetworkSliceId)
) PRIMARY KEY (GNBDUFunctionId, NetworkSliceId);

CREATE TABLE AMFServesSlices (
  AMFFunctionId STRING(36) NOT NULL,
  NetworkSliceId STRING(36) NOT NULL,
  CONSTRAINT FK_AMFServes_Func FOREIGN KEY (AMFFunctionId) REFERENCES AMFFunctions (AMFFunctionId),
  CONSTRAINT FK_AMFServes_Slice FOREIGN KEY (NetworkSliceId) REFERENCES NetworkSlices (NetworkSliceId)
) PRIMARY KEY (AMFFunctionId, NetworkSliceId);

CREATE TABLE SMFServesSlices (
  SMFFunctionId STRING(36) NOT NULL,
  NetworkSliceId STRING(36) NOT NULL,
  CONSTRAINT FK_SMFServes_Func FOREIGN KEY (SMFFunctionId) REFERENCES SMFFunctions (SMFFunctionId),
  CONSTRAINT FK_SMFServes_Slice FOREIGN KEY (NetworkSliceId) REFERENCES NetworkSlices (NetworkSliceId)
) PRIMARY KEY (SMFFunctionId, NetworkSliceId);

CREATE TABLE UPFServesSlices (
  UPFFunctionId STRING(36) NOT NULL,
  NetworkSliceId STRING(36) NOT NULL,
  CONSTRAINT FK_UPFServes_Func FOREIGN KEY (UPFFunctionId) REFERENCES UPFFunctions (UPFFunctionId),
  CONSTRAINT FK_UPFServes_Slice FOREIGN KEY (NetworkSliceId) REFERENCES NetworkSlices (NetworkSliceId)
) PRIMARY KEY (UPFFunctionId, NetworkSliceId);

-- =============================================================================
-- 3. LOGICAL PROPERTY GRAPH SCHEMA
-- =============================================================================

CREATE OR REPLACE PROPERTY GRAPH FiveGNRMGraph
  NODE TABLES (
    SubNetworks
      DEFAULT LABEL OPTIONS (
        description = "5G SubNetwork administrative domain scope.",
        synonyms = ["subnetwork", "domain", "scope", "region"]
      ) NO PROPERTIES
      LABEL SubNetwork PROPERTIES (SubNetworkId, SubNetworkIdValue, Dn, AdministrativeState, OperationalState)
      LABEL ManagedEntity PROPERTIES (Dn, AdministrativeState, OperationalState),

    ManagedElements
      DEFAULT LABEL OPTIONS (
        description = "Base physical or virtual chassis hosting gNodeB or 5G Core network functions.",
        synonyms = ["chassis", "node", "host", "hardware"]
      ) NO PROPERTIES
      LABEL ManagedElement PROPERTIES (ManagedElementId, ElementName, Dn, AdministrativeState, OperationalState)
      LABEL ManagedEntity PROPERTIES (Dn, AdministrativeState, OperationalState),

    GNBCUCPFunctions
      DEFAULT LABEL OPTIONS (
        description = "gNodeB Central Unit Control Plane (gNB-CU-CP) network function.",
        synonyms = ["cucp", "control", "gnodeb", "ran"]
      ) NO PROPERTIES
      LABEL GNBCUCPFunction PROPERTIES (GNBCUCPFunctionId, GNBId, Mcc, Mnc, Dn, AdministrativeState, OperationalState)
      LABEL ManagedFunction NO PROPERTIES
      LABEL ManagedEntity PROPERTIES (Dn, AdministrativeState, OperationalState),

    GNBCUUPFunctions
      DEFAULT LABEL OPTIONS (
        description = "gNodeB Central Unit User Plane (gNB-CU-UP) network function.",
        synonyms = ["cuup", "userplane", "gnodeb", "ran"]
      ) NO PROPERTIES
      LABEL GNBCUUPFunction PROPERTIES (GNBCUUPFunctionId, MaxThroughputGbps, Dn, AdministrativeState, OperationalState)
      LABEL ManagedFunction NO PROPERTIES
      LABEL ManagedEntity PROPERTIES (Dn, AdministrativeState, OperationalState),

    GNBDUFunctions
      DEFAULT LABEL OPTIONS (
        description = "gNodeB Distributed Unit (gNB-DU) network function.",
        synonyms = ["du", "distributed", "gnodeb", "cell"]
      ) NO PROPERTIES
      LABEL GNBDUFunction PROPERTIES (GNBDUFunctionId, CellCount, Dn, AdministrativeState, OperationalState)
      LABEL ManagedFunction NO PROPERTIES
      LABEL ManagedEntity PROPERTIES (Dn, AdministrativeState, OperationalState),

    AMFFunctions
      DEFAULT LABEL OPTIONS (
        description = "5G Core Access and Mobility Management Function (AMF).",
        synonyms = ["amf", "mobility", "access", "core"]
      ) NO PROPERTIES
      LABEL AMFFunction PROPERTIES (AMFFunctionId, Dn, AdministrativeState, OperationalState)
      LABEL ManagedFunction NO PROPERTIES
      LABEL ManagedEntity PROPERTIES (Dn, AdministrativeState, OperationalState),

    SMFFunctions
      DEFAULT LABEL OPTIONS (
        description = "5G Core Session Management Function (SMF).",
        synonyms = ["smf", "session", "core"]
      ) NO PROPERTIES
      LABEL SMFFunction PROPERTIES (SMFFunctionId, Dn, AdministrativeState, OperationalState)
      LABEL ManagedFunction NO PROPERTIES
      LABEL ManagedEntity PROPERTIES (Dn, AdministrativeState, OperationalState),

    UPFFunctions
      DEFAULT LABEL OPTIONS (
        description = "5G Core User Plane Function (UPF).",
        synonyms = ["upf", "userplane", "gateway", "core"]
      ) NO PROPERTIES
      LABEL UPFFunction PROPERTIES (UPFFunctionId, Dn, AdministrativeState, OperationalState)
      LABEL ManagedFunction NO PROPERTIES
      LABEL ManagedEntity PROPERTIES (Dn, AdministrativeState, OperationalState),

    NetworkSlices
      DEFAULT LABEL OPTIONS (
        description = "End-to-End 5G Network Slice identified by S-NSSAI (SST and SD).",
        synonyms = ["slice", "snssai", "sla", "service"]
      ) NO PROPERTIES
      LABEL NetworkSlice PROPERTIES (NetworkSliceId, SliceId, Sst, Sd, GuaranteedLatencyMs),

    NetworkSliceSubnets
      DEFAULT LABEL OPTIONS (
        description = "Network Slice Subnet Instance (NSSI) for RAN, Core, or Transport.",
        synonyms = ["subnet", "nssi", "segment"]
      ) NO PROPERTIES
      LABEL NetworkSliceSubnet PROPERTIES (NetworkSliceSubnetId)
  )
  EDGE TABLES (
    SubNetworks AS SubNetworkParentSubNetworks
      SOURCE KEY (SubNetworkId) REFERENCES SubNetworks (SubNetworkId)
      DESTINATION KEY (ParentSubNetworkId) REFERENCES SubNetworks (SubNetworkId)
      DEFAULT LABEL OPTIONS (
        description = "Links a SubNetwork to its parent administrative SubNetwork.",
        synonyms = ["parent", "belongs", "hierarchy"]
      ) NO PROPERTIES
      LABEL PARENT_SUB_NETWORK NO PROPERTIES,

    ManagedElements AS SubNetworkContainsManagedElements
      SOURCE KEY (SubNetworkId) REFERENCES SubNetworks (SubNetworkId)
      DESTINATION KEY (ManagedElementId) REFERENCES ManagedElements (ManagedElementId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates that a SubNetwork contains a ManagedElement chassis.",
        synonyms = ["contains", "hosts", "includes"]
      ) NO PROPERTIES
      LABEL CONTAINS_MANAGED_ELEMENT NO PROPERTIES,

    GNBCUCPFunctions AS ManagedElementContainsGNBCUCPFunctions
      SOURCE KEY (ManagedElementId) REFERENCES ManagedElements (ManagedElementId)
      DESTINATION KEY (GNBCUCPFunctionId) REFERENCES GNBCUCPFunctions (GNBCUCPFunctionId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates that a ManagedElement hosts a gNB-CU-CP function.",
        synonyms = ["contains", "hosts", "runs"]
      ) NO PROPERTIES
      LABEL CONTAINS_MANAGED_FUNCTION NO PROPERTIES,

    GNBCUUPFunctions AS ManagedElementContainsGNBCUUPFunctions
      SOURCE KEY (ManagedElementId) REFERENCES ManagedElements (ManagedElementId)
      DESTINATION KEY (GNBCUUPFunctionId) REFERENCES GNBCUUPFunctions (GNBCUUPFunctionId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates that a ManagedElement hosts a gNB-CU-UP function.",
        synonyms = ["contains", "hosts", "runs"]
      ) NO PROPERTIES
      LABEL CONTAINS_MANAGED_FUNCTION NO PROPERTIES,

    GNBDUFunctions AS ManagedElementContainsGNBDUFunctions
      SOURCE KEY (ManagedElementId) REFERENCES ManagedElements (ManagedElementId)
      DESTINATION KEY (GNBDUFunctionId) REFERENCES GNBDUFunctions (GNBDUFunctionId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates that a ManagedElement hosts a gNB-DU function.",
        synonyms = ["contains", "hosts", "runs"]
      ) NO PROPERTIES
      LABEL CONTAINS_MANAGED_FUNCTION NO PROPERTIES,

    AMFFunctions AS ManagedElementContainsAMFFunctions
      SOURCE KEY (ManagedElementId) REFERENCES ManagedElements (ManagedElementId)
      DESTINATION KEY (AMFFunctionId) REFERENCES AMFFunctions (AMFFunctionId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates that a ManagedElement hosts an AMF function.",
        synonyms = ["contains", "hosts", "runs"]
      ) NO PROPERTIES
      LABEL CONTAINS_MANAGED_FUNCTION NO PROPERTIES,

    SMFFunctions AS ManagedElementContainsSMFFunctions
      SOURCE KEY (ManagedElementId) REFERENCES ManagedElements (ManagedElementId)
      DESTINATION KEY (SMFFunctionId) REFERENCES SMFFunctions (SMFFunctionId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates that a ManagedElement hosts an SMF function.",
        synonyms = ["contains", "hosts", "runs"]
      ) NO PROPERTIES
      LABEL CONTAINS_MANAGED_FUNCTION NO PROPERTIES,

    UPFFunctions AS ManagedElementContainsUPFFunctions
      SOURCE KEY (ManagedElementId) REFERENCES ManagedElements (ManagedElementId)
      DESTINATION KEY (UPFFunctionId) REFERENCES UPFFunctions (UPFFunctionId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates that a ManagedElement hosts a UPF function.",
        synonyms = ["contains", "hosts", "runs"]
      ) NO PROPERTIES
      LABEL CONTAINS_MANAGED_FUNCTION NO PROPERTIES,

    GNBCUCPControlsDUs
      SOURCE KEY (GNBCUCPFunctionId) REFERENCES GNBCUCPFunctions (GNBCUCPFunctionId)
      DESTINATION KEY (GNBDUFunctionId) REFERENCES GNBDUFunctions (GNBDUFunctionId)
      DEFAULT LABEL OPTIONS (
        description = "Control plane F1-C interface between gNB-CU-CP and gNB-DU.",
        synonyms = ["controls", "manages", "f1c"]
      ) NO PROPERTIES
      LABEL CONTROLS_DU NO PROPERTIES,

    GNBCUCPControlsCUUPs
      SOURCE KEY (GNBCUCPFunctionId) REFERENCES GNBCUCPFunctions (GNBCUCPFunctionId)
      DESTINATION KEY (GNBCUUPFunctionId) REFERENCES GNBCUUPFunctions (GNBCUUPFunctionId)
      DEFAULT LABEL OPTIONS (
        description = "Control-to-user-plane E1 interface between gNB-CU-CP and gNB-CU-UP.",
        synonyms = ["controls", "manages", "e1"]
      ) NO PROPERTIES
      LABEL CONTROLS_CUUP NO PROPERTIES,

    GNBCUCPXnInterfaces
      SOURCE KEY (SourceGNBCUCPFunctionId) REFERENCES GNBCUCPFunctions (GNBCUCPFunctionId)
      DESTINATION KEY (TargetGNBCUCPFunctionId) REFERENCES GNBCUCPFunctions (GNBCUCPFunctionId)
      DEFAULT LABEL OPTIONS (
        description = "Symmetric Xn handover and interconnection interface between peer gNodeBs.",
        synonyms = ["neighbors", "handover", "xn"]
      ) NO PROPERTIES
      LABEL XN_INTERFACE_WITH NO PROPERTIES,

    GNBCUCPConnectsToAMFs
      SOURCE KEY (GNBCUCPFunctionId) REFERENCES GNBCUCPFunctions (GNBCUCPFunctionId)
      DESTINATION KEY (AMFFunctionId) REFERENCES AMFFunctions (AMFFunctionId)
      DEFAULT LABEL OPTIONS (
        description = "N2 control plane interface connecting gNB-CU-CP to 5G Core AMF.",
        synonyms = ["connects", "links", "n2"]
      ) NO PROPERTIES
      LABEL CONNECTS_TO_AMF NO PROPERTIES,

    GNBCUUPConnectsToUPFs
      SOURCE KEY (GNBCUUPFunctionId) REFERENCES GNBCUUPFunctions (GNBCUUPFunctionId)
      DESTINATION KEY (UPFFunctionId) REFERENCES UPFFunctions (UPFFunctionId)
      DEFAULT LABEL OPTIONS (
        description = "N3 user plane interface connecting gNB-CU-UP to 5G Core UPF.",
        synonyms = ["connects", "links", "n3"]
      ) NO PROPERTIES
      LABEL CONNECTS_TO_UPF NO PROPERTIES,

    NetworkSliceAllocatesSubnets
      SOURCE KEY (NetworkSliceId) REFERENCES NetworkSlices (NetworkSliceId)
      DESTINATION KEY (NetworkSliceSubnetId) REFERENCES NetworkSliceSubnets (NetworkSliceSubnetId)
      DEFAULT LABEL OPTIONS (
        description = "Allocates a Network Slice Subnet Instance (NSSI) to an end-to-end Network Slice.",
        synonyms = ["allocates", "assigns", "composes"]
      ) NO PROPERTIES
      LABEL ALLOCATES_SLICE_SUBNET NO PROPERTIES,

    GNBCUCPServesSlices
      SOURCE KEY (GNBCUCPFunctionId) REFERENCES GNBCUCPFunctions (GNBCUCPFunctionId)
      DESTINATION KEY (NetworkSliceId) REFERENCES NetworkSlices (NetworkSliceId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates that a gNB-CU-CP function serves a 5G Network Slice.",
        synonyms = ["serves", "supports", "carries"]
      ) NO PROPERTIES
      LABEL SERVES_SLICE NO PROPERTIES,

    GNBCUUPServesSlices
      SOURCE KEY (GNBCUUPFunctionId) REFERENCES GNBCUUPFunctions (GNBCUUPFunctionId)
      DESTINATION KEY (NetworkSliceId) REFERENCES NetworkSlices (NetworkSliceId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates that a gNB-CU-UP function serves a 5G Network Slice.",
        synonyms = ["serves", "supports", "carries"]
      ) NO PROPERTIES
      LABEL SERVES_SLICE NO PROPERTIES,

    GNBDUServesSlices
      SOURCE KEY (GNBDUFunctionId) REFERENCES GNBDUFunctions (GNBDUFunctionId)
      DESTINATION KEY (NetworkSliceId) REFERENCES NetworkSlices (NetworkSliceId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates that a gNB-DU function serves a 5G Network Slice.",
        synonyms = ["serves", "supports", "carries"]
      ) NO PROPERTIES
      LABEL SERVES_SLICE NO PROPERTIES,

    AMFServesSlices
      SOURCE KEY (AMFFunctionId) REFERENCES AMFFunctions (AMFFunctionId)
      DESTINATION KEY (NetworkSliceId) REFERENCES NetworkSlices (NetworkSliceId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates that an AMF function serves a 5G Network Slice.",
        synonyms = ["serves", "supports", "carries"]
      ) NO PROPERTIES
      LABEL SERVES_SLICE NO PROPERTIES,

    SMFServesSlices
      SOURCE KEY (SMFFunctionId) REFERENCES SMFFunctions (SMFFunctionId)
      DESTINATION KEY (NetworkSliceId) REFERENCES NetworkSlices (NetworkSliceId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates that an SMF function serves a 5G Network Slice.",
        synonyms = ["serves", "supports", "carries"]
      ) NO PROPERTIES
      LABEL SERVES_SLICE NO PROPERTIES,

    UPFServesSlices
      SOURCE KEY (UPFFunctionId) REFERENCES UPFFunctions (UPFFunctionId)
      DESTINATION KEY (NetworkSliceId) REFERENCES NetworkSlices (NetworkSliceId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates that a UPF function serves a 5G Network Slice.",
        synonyms = ["serves", "supports", "carries"]
      ) NO PROPERTIES
      LABEL SERVES_SLICE NO PROPERTIES
  );