-- ============================================================================
-- Google Cloud Spanner Physical Relational Schema
-- Table-Per-Concrete-Class Pattern with Flattened Class Hierarchies
-- ============================================================================

-- 1. IP Addresses Table
CREATE TABLE IPAddresses (
  IPAddressId STRING(36) NOT NULL,
  IpString STRING(MAX),
) PRIMARY KEY (IPAddressId);

-- 2. Vulnerabilities Table
CREATE TABLE Vulnerabilities (
  VulnerabilityId STRING(36) NOT NULL,
  CveId STRING(MAX),
  CvssScore NUMERIC,
) PRIMARY KEY (VulnerabilityId);

-- 3. Threat Actors Table
CREATE TABLE ThreatActors (
  ThreatActorId STRING(36) NOT NULL,
  ActorName STRING(MAX),
  VulnerabilityId STRING(36),
  CONSTRAINT FK_ThreatActors_Vulnerabilities FOREIGN KEY (VulnerabilityId) REFERENCES Vulnerabilities (VulnerabilityId)
) PRIMARY KEY (ThreatActorId);

-- 4. Security Alerts Table (includes Stored Generated Column for CriticalSeverityAlert)
CREATE TABLE SecurityAlerts (
  AlertId STRING(36) NOT NULL,
  SeverityScore INT64,
  IsCriticalSeverity BOOL AS (SeverityScore >= 9) STORED,
) PRIMARY KEY (AlertId);

-- 5. Gateways Table (Concrete subclass of NetworkNode)
CREATE TABLE Gateways (
  GatewayId STRING(36) NOT NULL,
) PRIMARY KEY (GatewayId);

-- 6. Servers Table (Concrete subclass of Endpoint -> NetworkNode)
CREATE TABLE Servers (
  ServerId STRING(36) NOT NULL,
  MacAddress STRING(MAX) NOT NULL,
  IPAddressId STRING(36) NOT NULL,
  VulnerabilityId STRING(36),
  ThreatActorId STRING(36),
  AlertId STRING(36),
  CONSTRAINT FK_Servers_IPAddresses FOREIGN KEY (IPAddressId) REFERENCES IPAddresses (IPAddressId),
  CONSTRAINT FK_Servers_Vulnerabilities FOREIGN KEY (VulnerabilityId) REFERENCES Vulnerabilities (VulnerabilityId),
  CONSTRAINT FK_Servers_ThreatActors FOREIGN KEY (ThreatActorId) REFERENCES ThreatActors (ThreatActorId),
  CONSTRAINT FK_Servers_SecurityAlerts FOREIGN KEY (AlertId) REFERENCES SecurityAlerts (AlertId)
) PRIMARY KEY (ServerId);

-- 7. Workstations Table (Concrete subclass of Endpoint -> NetworkNode)
CREATE TABLE Workstations (
  WorkstationId STRING(36) NOT NULL,
  MacAddress STRING(MAX) NOT NULL,
  IPAddressId STRING(36),
  VulnerabilityId STRING(36),
  ThreatActorId STRING(36),
  AlertId STRING(36),
  CONSTRAINT FK_Workstations_IPAddresses FOREIGN KEY (IPAddressId) REFERENCES IPAddresses (IPAddressId),
  CONSTRAINT FK_Workstations_Vulnerabilities FOREIGN KEY (VulnerabilityId) REFERENCES Vulnerabilities (VulnerabilityId),
  CONSTRAINT FK_Workstations_ThreatActors FOREIGN KEY (ThreatActorId) REFERENCES ThreatActors (ThreatActorId),
  CONSTRAINT FK_Workstations_SecurityAlerts FOREIGN KEY (AlertId) REFERENCES SecurityAlerts (AlertId)
) PRIMARY KEY (WorkstationId);

-- 8. User Accounts Table
CREATE TABLE UserAccounts (
  UserAccountId STRING(36) NOT NULL,
  Username STRING(MAX),
  ServerEndpointId STRING(36),
  WorkstationEndpointId STRING(36),
  CONSTRAINT FK_UserAccounts_Servers FOREIGN KEY (ServerEndpointId) REFERENCES Servers (ServerId),
  CONSTRAINT FK_UserAccounts_Workstations FOREIGN KEY (WorkstationEndpointId) REFERENCES Workstations (WorkstationId)
) PRIMARY KEY (UserAccountId);

-- 9. System Processes Table (Supports parent-child process tree hierarchies)
CREATE TABLE SystemProcesses (
  ProcessId STRING(36) NOT NULL,
  OsProcessId INT64,
  ParentProcessId STRING(36),
  CONSTRAINT FK_SystemProcesses_Parent FOREIGN KEY (ParentProcessId) REFERENCES SystemProcesses (ProcessId)
) PRIMARY KEY (ProcessId);

-- 10. Endpoint Communications Table (Symmetric Network Connections)
CREATE TABLE EndpointCommunications (
  ConnectionId STRING(36) NOT NULL,
  SourceServerId STRING(36),
  DestinationServerId STRING(36),
  SourceWorkstationId STRING(36),
  DestinationWorkstationId STRING(36),
  CONSTRAINT FK_Comm_SrcServer FOREIGN KEY (SourceServerId) REFERENCES Servers (ServerId),
  CONSTRAINT FK_Comm_DstServer FOREIGN KEY (DestinationServerId) REFERENCES Servers (ServerId),
  CONSTRAINT FK_Comm_SrcWorkstation FOREIGN KEY (SourceWorkstationId) REFERENCES Workstations (WorkstationId),
  CONSTRAINT FK_Comm_DstWorkstation FOREIGN KEY (DestinationWorkstationId) REFERENCES Workstations (WorkstationId)
) PRIMARY KEY (ConnectionId);

-- ============================================================================
-- Google Cloud Spanner Property Graph Schema
-- GQL-Compliant Property Graph with Multi-Label Inheritance & Inverse Mappings
-- ============================================================================

CREATE OR REPLACE PROPERTY GRAPH CybersecurityGraph
  NODE TABLES (
    -- Gateways Node Mapping
    Gateways
      KEY (GatewayId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a network gateway routing traffic across boundaries.",
        synonyms = ["gateway", "router", "bridge"]
      ) NO PROPERTIES
      LABEL Gateway PROPERTIES (GatewayId)
      LABEL NetworkNode NO PROPERTIES,

    -- Servers Node Mapping
    Servers
      KEY (ServerId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a physical or virtual server host endpoint in the network.",
        synonyms = ["server", "host", "machine"]
      ) NO PROPERTIES
      LABEL Server PROPERTIES (ServerId, MacAddress)
      LABEL Endpoint PROPERTIES (ServerId AS EndpointId, MacAddress)
      LABEL NetworkNode NO PROPERTIES,

    -- Workstations Node Mapping
    Workstations
      KEY (WorkstationId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a client workstation or user terminal endpoint.",
        synonyms = ["workstation", "desktop", "laptop", "client"]
      ) NO PROPERTIES
      LABEL Workstation PROPERTIES (WorkstationId, MacAddress)
      LABEL Endpoint PROPERTIES (WorkstationId AS EndpointId, MacAddress)
      LABEL NetworkNode NO PROPERTIES,

    -- IP Addresses Node Mapping
    IPAddresses
      KEY (IPAddressId)
      DEFAULT LABEL OPTIONS (
        description = "Represents an IPv4 or IPv6 network address.",
        synonyms = ["ip", "address", "subnet"]
      ) NO PROPERTIES
      LABEL IPAddress PROPERTIES (IPAddressId, IpString),

    -- Vulnerabilities Node Mapping
    Vulnerabilities
      KEY (VulnerabilityId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a known software vulnerability or security flaw.",
        synonyms = ["vulnerability", "cve", "flaw", "weakness"]
      ) NO PROPERTIES
      LABEL Vulnerability PROPERTIES (VulnerabilityId, CveId, CvssScore),

    -- Threat Actors Node Mapping
    ThreatActors
      KEY (ThreatActorId)
      DEFAULT LABEL OPTIONS (
        description = "Represents an adversary, hacker group, or malicious entity.",
        synonyms = ["actor", "adversary", "attacker", "threat"]
      ) NO PROPERTIES
      LABEL ThreatActor PROPERTIES (ThreatActorId, ActorName),

    -- Security Alerts Node Mapping
    SecurityAlerts
      KEY (AlertId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a security notification or incident alert.",
        synonyms = ["alert", "incident", "alarm", "warning"]
      ) NO PROPERTIES
      LABEL SecurityAlert PROPERTIES (AlertId, SeverityScore, IsCriticalSeverity)
      LABEL CriticalSeverityAlert PROPERTIES (AlertId, SeverityScore),

    -- System Processes Node Mapping
    SystemProcesses
      KEY (ProcessId)
      DEFAULT LABEL OPTIONS (
        description = "Represents an operating system execution thread or process.",
        synonyms = ["process", "task", "daemon", "service"]
      ) NO PROPERTIES
      LABEL SystemProcess PROPERTIES (ProcessId, OsProcessId),

    -- User Accounts Node Mapping
    UserAccounts
      KEY (UserAccountId)
      DEFAULT LABEL OPTIONS (
        description = "Represents an authorized user credential or identity profile.",
        synonyms = ["account", "user", "identity", "login"]
      ) NO PROPERTIES
      LABEL UserAccount PROPERTIES (UserAccountId, Username)
  )
  EDGE TABLES (
    -- Forward & Inverse Edge: Server <-> IPAddress (hasIPAddress / ipBelongsTo)
    Servers AS ServerHasIPAddress
      KEY (ServerId)
      SOURCE KEY (ServerId) REFERENCES Servers (ServerId)
      DESTINATION KEY (IPAddressId) REFERENCES IPAddresses (IPAddressId)
      DEFAULT LABEL OPTIONS (
        description = "Links a server endpoint to its assigned IP address.",
        synonyms = ["assigned", "routes", "binds"]
      ) NO PROPERTIES
      LABEL HAS_IP_ADDRESS NO PROPERTIES,

    Servers AS IPBelongsToServer
      KEY (ServerId)
      SOURCE KEY (IPAddressId) REFERENCES IPAddresses (IPAddressId)
      DESTINATION KEY (ServerId) REFERENCES Servers (ServerId)
      DEFAULT LABEL OPTIONS (
        description = "Links an IP address back to its hosting server endpoint.",
        synonyms = ["belongs", "resolves", "targets"]
      ) NO PROPERTIES
      LABEL IP_BELONGS_TO NO PROPERTIES,

    -- Forward & Inverse Edge: Workstation <-> IPAddress (hasIPAddress / ipBelongsTo)
    Workstations AS WorkstationHasIPAddress
      KEY (WorkstationId)
      SOURCE KEY (WorkstationId) REFERENCES Workstations (WorkstationId)
      DESTINATION KEY (IPAddressId) REFERENCES IPAddresses (IPAddressId)
      DEFAULT LABEL OPTIONS (
        description = "Links a workstation endpoint to its assigned IP address.",
        synonyms = ["assigned", "routes", "binds"]
      ) NO PROPERTIES
      LABEL HAS_IP_ADDRESS NO PROPERTIES,

    Workstations AS IPBelongsToWorkstation
      KEY (WorkstationId)
      SOURCE KEY (IPAddressId) REFERENCES IPAddresses (IPAddressId)
      DESTINATION KEY (WorkstationId) REFERENCES Workstations (WorkstationId)
      DEFAULT LABEL OPTIONS (
        description = "Links an IP address back to its hosting workstation endpoint.",
        synonyms = ["belongs", "resolves", "targets"]
      ) NO PROPERTIES
      LABEL IP_BELONGS_TO NO PROPERTIES,

    -- Endpoint hasVulnerability Vulnerability
    Servers AS ServerHasVulnerability
      KEY (ServerId)
      SOURCE KEY (ServerId) REFERENCES Servers (ServerId)
      DESTINATION KEY (VulnerabilityId) REFERENCES Vulnerabilities (VulnerabilityId)
      DEFAULT LABEL OPTIONS (
        description = "Connects a server endpoint to an active vulnerability.",
        synonyms = ["affects", "exposes", "vulnerable"]
      ) NO PROPERTIES
      LABEL HAS_VULNERABILITY NO PROPERTIES,

    Workstations AS WorkstationHasVulnerability
      KEY (WorkstationId)
      SOURCE KEY (WorkstationId) REFERENCES Workstations (WorkstationId)
      DESTINATION KEY (VulnerabilityId) REFERENCES Vulnerabilities (VulnerabilityId)
      DEFAULT LABEL OPTIONS (
        description = "Connects a workstation endpoint to an active vulnerability.",
        synonyms = ["affects", "exposes", "vulnerable"]
      ) NO PROPERTIES
      LABEL HAS_VULNERABILITY NO PROPERTIES,

    -- ThreatActor exploits Vulnerability
    ThreatActors AS ThreatActorExploitsVulnerability
      KEY (ThreatActorId)
      SOURCE KEY (ThreatActorId) REFERENCES ThreatActors (ThreatActorId)
      DESTINATION KEY (VulnerabilityId) REFERENCES Vulnerabilities (VulnerabilityId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates a threat actor exploiting a specific vulnerability.",
        synonyms = ["exploits", "targets", "abuses", "weaponizes"]
      ) NO PROPERTIES
      LABEL EXPLOITS NO PROPERTIES,

    -- Endpoint compromisedBy ThreatActor
    Servers AS ServerCompromisedByThreatActor
      KEY (ServerId)
      SOURCE KEY (ServerId) REFERENCES Servers (ServerId)
      DESTINATION KEY (ThreatActorId) REFERENCES ThreatActors (ThreatActorId)
      DEFAULT LABEL OPTIONS (
        description = "Identifies the threat actor that breached the server.",
        synonyms = ["breached", "compromised", "attacked", "infiltrated"]
      ) NO PROPERTIES
      LABEL COMPROMISED_BY NO PROPERTIES,

    Workstations AS WorkstationCompromisedByThreatActor
      KEY (WorkstationId)
      SOURCE KEY (WorkstationId) REFERENCES Workstations (WorkstationId)
      DESTINATION KEY (ThreatActorId) REFERENCES ThreatActors (ThreatActorId)
      DEFAULT LABEL OPTIONS (
        description = "Identifies the threat actor that breached the workstation.",
        synonyms = ["breached", "compromised", "attacked", "infiltrated"]
      ) NO PROPERTIES
      LABEL COMPROMISED_BY NO PROPERTIES,

    -- Endpoint triggeredAlert SecurityAlert
    Servers AS ServerTriggeredAlert
      KEY (ServerId)
      SOURCE KEY (ServerId) REFERENCES Servers (ServerId)
      DESTINATION KEY (AlertId) REFERENCES SecurityAlerts (AlertId)
      DEFAULT LABEL OPTIONS (
        description = "Associates an endpoint activity with a triggered security alert.",
        synonyms = ["triggered", "emitted", "raised", "flagged"]
      ) NO PROPERTIES
      LABEL TRIGGERED_ALERT NO PROPERTIES,

    Workstations AS WorkstationTriggeredAlert
      KEY (WorkstationId)
      SOURCE KEY (WorkstationId) REFERENCES Workstations (WorkstationId)
      DESTINATION KEY (AlertId) REFERENCES SecurityAlerts (AlertId)
      DEFAULT LABEL OPTIONS (
        description = "Associates an endpoint activity with a triggered security alert.",
        synonyms = ["triggered", "emitted", "raised", "flagged"]
      ) NO PROPERTIES
      LABEL TRIGGERED_ALERT NO PROPERTIES,

    -- UserAccount loggedInFrom Endpoint
    UserAccounts AS UserLoggedInFromServer
      KEY (UserAccountId)
      SOURCE KEY (UserAccountId) REFERENCES UserAccounts (UserAccountId)
      DESTINATION KEY (ServerEndpointId) REFERENCES Servers (ServerId)
      DEFAULT LABEL OPTIONS (
        description = "Records a user session initiated on a server host.",
        synonyms = ["accessed", "authenticated", "entered"]
      ) NO PROPERTIES
      LABEL LOGGED_IN_FROM NO PROPERTIES,

    UserAccounts AS UserLoggedInFromWorkstation
      KEY (UserAccountId)
      SOURCE KEY (UserAccountId) REFERENCES UserAccounts (UserAccountId)
      DESTINATION KEY (WorkstationEndpointId) REFERENCES Workstations (WorkstationId)
      DEFAULT LABEL OPTIONS (
        description = "Records a user session initiated on a workstation terminal.",
        synonyms = ["accessed", "authenticated", "entered"]
      ) NO PROPERTIES
      LABEL LOGGED_IN_FROM NO PROPERTIES,

    -- Process Hierarchy: parentProcessOf & childProcessOf
    SystemProcesses AS SystemProcessParentOf
      KEY (ProcessId)
      SOURCE KEY (ParentProcessId) REFERENCES SystemProcesses (ProcessId)
      DESTINATION KEY (ProcessId) REFERENCES SystemProcesses (ProcessId)
      DEFAULT LABEL OPTIONS (
        description = "Tracks parent-to-child operating system process lineage.",
        synonyms = ["spawns", "forks", "generates", "executes"]
      ) NO PROPERTIES
      LABEL PARENT_PROCESS_OF NO PROPERTIES,

    SystemProcesses AS SystemProcessChildOf
      KEY (ProcessId)
      SOURCE KEY (ProcessId) REFERENCES SystemProcesses (ProcessId)
      DESTINATION KEY (ParentProcessId) REFERENCES SystemProcesses (ProcessId)
      DEFAULT LABEL OPTIONS (
        description = "Tracks child-to-parent operating system process lineage.",
        synonyms = ["originates", "inherits"]
      ) NO PROPERTIES
      LABEL CHILD_PROCESS_OF NO PROPERTIES,

    -- Symmetric Network Connections: Endpoint communicatedWith Endpoint
    EndpointCommunications AS ServerCommunicatedWithServer
      KEY (ConnectionId)
      SOURCE KEY (SourceServerId) REFERENCES Servers (ServerId)
      DESTINATION KEY (DestinationServerId) REFERENCES Servers (ServerId)
      DEFAULT LABEL OPTIONS (
        description = "Represents bi-directional network communication between servers.",
        synonyms = ["connected", "transmitted", "contacted"]
      ) NO PROPERTIES
      LABEL COMMUNICATED_WITH NO PROPERTIES,

    EndpointCommunications AS WorkstationCommunicatedWithWorkstation
      KEY (ConnectionId)
      SOURCE KEY (SourceWorkstationId) REFERENCES Workstations (WorkstationId)
      DESTINATION KEY (DestinationWorkstationId) REFERENCES Workstations (WorkstationId)
      DEFAULT LABEL OPTIONS (
        description = "Represents bi-directional network communication between workstations.",
        synonyms = ["connected", "transmitted", "contacted"]
      ) NO PROPERTIES
      LABEL COMMUNICATED_WITH NO PROPERTIES,

    EndpointCommunications AS WorkstationCommunicatedWithServer
      KEY (ConnectionId)
      SOURCE KEY (SourceWorkstationId) REFERENCES Workstations (WorkstationId)
      DESTINATION KEY (DestinationServerId) REFERENCES Servers (ServerId)
      DEFAULT LABEL OPTIONS (
        description = "Represents bi-directional network communication between a workstation and a server.",
        synonyms = ["connected", "transmitted", "contacted"]
      ) NO PROPERTIES
      LABEL COMMUNICATED_WITH NO PROPERTIES
  );