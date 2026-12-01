-- ============================================================================
-- 1. PHYSICAL RELATIONAL SCHEMA (GoogleSQL / Cloud Spanner)
-- ============================================================================

CREATE TABLE Gateways (
  GatewayId STRING(36) NOT NULL
) PRIMARY KEY (GatewayId);

CREATE TABLE IPAddresses (
  IPAddressId STRING(36) NOT NULL,
  IpString STRING(MAX)
) PRIMARY KEY (IPAddressId);

CREATE TABLE Vulnerabilities (
  VulnerabilityId STRING(36) NOT NULL,
  CveId STRING(MAX),
  CvssScore NUMERIC
) PRIMARY KEY (VulnerabilityId);

CREATE TABLE ThreatActors (
  ThreatActorId STRING(36) NOT NULL,
  ActorName STRING(MAX),
  VulnerabilityId STRING(36),
  CONSTRAINT FK_ThreatActor_Vulnerability FOREIGN KEY (VulnerabilityId) REFERENCES Vulnerabilities (VulnerabilityId)
) PRIMARY KEY (ThreatActorId);

CREATE TABLE SecurityAlerts (
  SecurityAlertId STRING(36) NOT NULL,
  SeverityScore INT64,
  IsCriticalSeverityAlert BOOL AS (SeverityScore >= 9) STORED
) PRIMARY KEY (SecurityAlertId);

CREATE TABLE SystemProcesses (
  SystemProcessId STRING(36) NOT NULL,
  ProcessId INT64,
  ChildProcessId STRING(36),
  CONSTRAINT FK_SystemProcess_ChildProcess FOREIGN KEY (ChildProcessId) REFERENCES SystemProcesses (SystemProcessId)
) PRIMARY KEY (SystemProcessId);

CREATE TABLE Servers (
  ServerId STRING(36) NOT NULL,
  MacAddress STRING(MAX) NOT NULL,
  IPAddressId STRING(36) NOT NULL,
  VulnerabilityId STRING(36),
  ThreatActorId STRING(36),
  SecurityAlertId STRING(36),
  CommunicatedWithEndpointId STRING(36),
  CONSTRAINT FK_Server_IPAddress FOREIGN KEY (IPAddressId) REFERENCES IPAddresses (IPAddressId),
  CONSTRAINT FK_Server_Vulnerability FOREIGN KEY (VulnerabilityId) REFERENCES Vulnerabilities (VulnerabilityId),
  CONSTRAINT FK_Server_ThreatActor FOREIGN KEY (ThreatActorId) REFERENCES ThreatActors (ThreatActorId),
  CONSTRAINT FK_Server_SecurityAlert FOREIGN KEY (SecurityAlertId) REFERENCES SecurityAlerts (SecurityAlertId)
) PRIMARY KEY (ServerId);

CREATE TABLE Workstations (
  WorkstationId STRING(36) NOT NULL,
  MacAddress STRING(MAX) NOT NULL,
  IPAddressId STRING(36),
  VulnerabilityId STRING(36),
  ThreatActorId STRING(36),
  SecurityAlertId STRING(36),
  CommunicatedWithEndpointId STRING(36),
  CONSTRAINT FK_Workstation_IPAddress FOREIGN KEY (IPAddressId) REFERENCES IPAddresses (IPAddressId),
  CONSTRAINT FK_Workstation_Vulnerability FOREIGN KEY (VulnerabilityId) REFERENCES Vulnerabilities (VulnerabilityId),
  CONSTRAINT FK_Workstation_ThreatActor FOREIGN KEY (ThreatActorId) REFERENCES ThreatActors (ThreatActorId),
  CONSTRAINT FK_Workstation_SecurityAlert FOREIGN KEY (SecurityAlertId) REFERENCES SecurityAlerts (SecurityAlertId)
) PRIMARY KEY (WorkstationId);

CREATE TABLE UserAccounts (
  UserAccountId STRING(36) NOT NULL,
  Username STRING(MAX),
  LoggedInFromEndpointId STRING(36)
) PRIMARY KEY (UserAccountId);

-- ============================================================================
-- 2. LOGICAL PROPERTY GRAPH SCHEMA (Spanner Graph DDL)
-- ============================================================================

CREATE OR REPLACE PROPERTY GRAPH CybersecurityGraph
  NODE TABLES (
    Gateways
      DEFAULT LABEL OPTIONS (
        description = "Represents a network gateway node.",
        synonyms = ["gateway", "router", "firewall", "node"]
      ) NO PROPERTIES
      LABEL Gateway PROPERTIES (GatewayId)
      LABEL NetworkNode NO PROPERTIES,

    Servers
      DEFAULT LABEL OPTIONS (
        description = "Represents a server endpoint on the network.",
        synonyms = ["server", "host", "machine", "endpoint"]
      ) NO PROPERTIES
      LABEL Server PROPERTIES (ServerId, MacAddress)
      LABEL Endpoint PROPERTIES (MacAddress)
      LABEL NetworkNode NO PROPERTIES,

    Workstations
      DEFAULT LABEL OPTIONS (
        description = "Represents a user workstation endpoint on the network.",
        synonyms = ["workstation", "desktop", "laptop", "client"]
      ) NO PROPERTIES
      LABEL Workstation PROPERTIES (WorkstationId, MacAddress)
      LABEL Endpoint PROPERTIES (MacAddress)
      LABEL NetworkNode NO PROPERTIES,

    IPAddresses
      DEFAULT LABEL OPTIONS (
        description = "Represents an IP address assigned to an endpoint.",
        synonyms = ["ip", "address", "network"]
      ) NO PROPERTIES
      LABEL IPAddress PROPERTIES (IPAddressId, IpString),

    Vulnerabilities
      DEFAULT LABEL OPTIONS (
        description = "Represents a software or system vulnerability.",
        synonyms = ["vulnerability", "cve", "flaw", "weakness"]
      ) NO PROPERTIES
      LABEL Vulnerability PROPERTIES (VulnerabilityId, CveId, CvssScore),

    ThreatActors
      DEFAULT LABEL OPTIONS (
        description = "Represents a malicious threat actor or adversary.",
        synonyms = ["attacker", "adversary", "hacker", "threat"]
      ) NO PROPERTIES
      LABEL ThreatActor PROPERTIES (ThreatActorId, ActorName),

    SecurityAlerts
      DEFAULT LABEL OPTIONS (
        description = "Represents a security alert triggered by an endpoint.",
        synonyms = ["alert", "incident", "warning", "alarm"]
      ) NO PROPERTIES
      LABEL SecurityAlert PROPERTIES (SecurityAlertId, SeverityScore, IsCriticalSeverityAlert),

    SystemProcesses
      DEFAULT LABEL OPTIONS (
        description = "Represents a running system process.",
        synonyms = ["process", "task", "executable", "daemon"]
      ) NO PROPERTIES
      LABEL SystemProcess PROPERTIES (SystemProcessId, ProcessId),

    UserAccounts
      DEFAULT LABEL OPTIONS (
        description = "Represents a user account.",
        synonyms = ["user", "account", "login", "principal"]
      ) NO PROPERTIES
      LABEL UserAccount PROPERTIES (UserAccountId, Username)
  )
  EDGE TABLES (
    -- Server -> IPAddress (and inverse)
    Servers AS ServerHasIPAddressEdge
      SOURCE KEY (ServerId) REFERENCES Servers (ServerId)
      DESTINATION KEY (IPAddressId) REFERENCES IPAddresses (IPAddressId)
      DEFAULT LABEL OPTIONS (
        description = "Links a server to its assigned IP address.",
        synonyms = ["uses", "assigned", "binds"]
      ) NO PROPERTIES
      LABEL HAS_IP_ADDRESS NO PROPERTIES,

    Servers AS IPBelongsToServerEdge
      SOURCE KEY (IPAddressId) REFERENCES IPAddresses (IPAddressId)
      DESTINATION KEY (ServerId) REFERENCES Servers (ServerId)
      DEFAULT LABEL OPTIONS (
        description = "Links an IP address to the server it belongs to.",
        synonyms = ["belongs", "assigned"]
      ) NO PROPERTIES
      LABEL IP_BELONGS_TO NO PROPERTIES,

    -- Workstation -> IPAddress (and inverse)
    Workstations AS WorkstationHasIPAddressEdge
      SOURCE KEY (WorkstationId) REFERENCES Workstations (WorkstationId)
      DESTINATION KEY (IPAddressId) REFERENCES IPAddresses (IPAddressId)
      DEFAULT LABEL OPTIONS (
        description = "Links a workstation to its assigned IP address.",
        synonyms = ["uses", "assigned", "binds"]
      ) NO PROPERTIES
      LABEL HAS_IP_ADDRESS NO PROPERTIES,

    Workstations AS IPBelongsToWorkstationEdge
      SOURCE KEY (IPAddressId) REFERENCES IPAddresses (IPAddressId)
      DESTINATION KEY (WorkstationId) REFERENCES Workstations (WorkstationId)
      DEFAULT LABEL OPTIONS (
        description = "Links an IP address to the workstation it belongs to.",
        synonyms = ["belongs", "assigned"]
      ) NO PROPERTIES
      LABEL IP_BELONGS_TO NO PROPERTIES,

    -- Endpoint -> Vulnerability
    Servers AS ServerHasVulnerabilityEdge
      SOURCE KEY (ServerId) REFERENCES Servers (ServerId)
      DESTINATION KEY (VulnerabilityId) REFERENCES Vulnerabilities (VulnerabilityId)
      DEFAULT LABEL OPTIONS (
        description = "Links a server to a known vulnerability.",
        synonyms = ["contains", "exposes", "affected"]
      ) NO PROPERTIES
      LABEL HAS_VULNERABILITY NO PROPERTIES,

    Workstations AS WorkstationHasVulnerabilityEdge
      SOURCE KEY (WorkstationId) REFERENCES Workstations (WorkstationId)
      DESTINATION KEY (VulnerabilityId) REFERENCES Vulnerabilities (VulnerabilityId)
      DEFAULT LABEL OPTIONS (
        description = "Links a workstation to a known vulnerability.",
        synonyms = ["contains", "exposes", "affected"]
      ) NO PROPERTIES
      LABEL HAS_VULNERABILITY NO PROPERTIES,

    -- ThreatActor -> Vulnerability
    ThreatActors AS ThreatActorExploitsEdge
      SOURCE KEY (ThreatActorId) REFERENCES ThreatActors (ThreatActorId)
      DESTINATION KEY (VulnerabilityId) REFERENCES Vulnerabilities (VulnerabilityId)
      DEFAULT LABEL OPTIONS (
        description = "Links a threat actor to a vulnerability they exploit.",
        synonyms = ["exploits", "abuses", "targets"]
      ) NO PROPERTIES
      LABEL EXPLOITS NO PROPERTIES,

    -- Endpoint -> ThreatActor
    Servers AS ServerCompromisedByEdge
      SOURCE KEY (ServerId) REFERENCES Servers (ServerId)
      DESTINATION KEY (ThreatActorId) REFERENCES ThreatActors (ThreatActorId)
      DEFAULT LABEL OPTIONS (
        description = "Links a server to the threat actor that compromised it.",
        synonyms = ["compromised", "breached", "hacked"]
      ) NO PROPERTIES
      LABEL COMPROMISED_BY NO PROPERTIES,

    Workstations AS WorkstationCompromisedByEdge
      SOURCE KEY (WorkstationId) REFERENCES Workstations (WorkstationId)
      DESTINATION KEY (ThreatActorId) REFERENCES ThreatActors (ThreatActorId)
      DEFAULT LABEL OPTIONS (
        description = "Links a workstation to the threat actor that compromised it.",
        synonyms = ["compromised", "breached", "hacked"]
      ) NO PROPERTIES
      LABEL COMPROMISED_BY NO PROPERTIES,

    -- Endpoint -> SecurityAlert
    Servers AS ServerTriggeredAlertEdge
      SOURCE KEY (ServerId) REFERENCES Servers (ServerId)
      DESTINATION KEY (SecurityAlertId) REFERENCES SecurityAlerts (SecurityAlertId)
      DEFAULT LABEL OPTIONS (
        description = "Links a server to a security alert it triggered.",
        synonyms = ["triggered", "raised", "generated"]
      ) NO PROPERTIES
      LABEL TRIGGERED_ALERT NO PROPERTIES,

    Workstations AS WorkstationTriggeredAlertEdge
      SOURCE KEY (WorkstationId) REFERENCES Workstations (WorkstationId)
      DESTINATION KEY (SecurityAlertId) REFERENCES SecurityAlerts (SecurityAlertId)
      DEFAULT LABEL OPTIONS (
        description = "Links a workstation to a security alert it triggered.",
        synonyms = ["triggered", "raised", "generated"]
      ) NO PROPERTIES
      LABEL TRIGGERED_ALERT NO PROPERTIES,

    -- UserAccount -> Endpoint (Polymorphic)
    UserAccounts AS UserLoggedInFromServerEdge
      SOURCE KEY (UserAccountId) REFERENCES UserAccounts (UserAccountId)
      DESTINATION KEY (LoggedInFromEndpointId) REFERENCES Servers (ServerId)
      DEFAULT LABEL OPTIONS (
        description = "Links a user account to a server it logged in from.",
        synonyms = ["logged", "authenticated", "accessed"]
      ) NO PROPERTIES
      LABEL LOGGED_IN_FROM NO PROPERTIES,

    UserAccounts AS UserLoggedInFromWorkstationEdge
      SOURCE KEY (UserAccountId) REFERENCES UserAccounts (UserAccountId)
      DESTINATION KEY (LoggedInFromEndpointId) REFERENCES Workstations (WorkstationId)
      DEFAULT LABEL OPTIONS (
        description = "Links a user account to a workstation it logged in from.",
        synonyms = ["logged", "authenticated", "accessed"]
      ) NO PROPERTIES
      LABEL LOGGED_IN_FROM NO PROPERTIES,

    -- Endpoint -> Endpoint (Symmetric, Polymorphic)
    Servers AS ServerCommunicatedWithServerEdge
      SOURCE KEY (ServerId) REFERENCES Servers (ServerId)
      DESTINATION KEY (CommunicatedWithEndpointId) REFERENCES Servers (ServerId)
      DEFAULT LABEL OPTIONS (
        description = "Represents network communication between two servers.",
        synonyms = ["communicated", "connected", "talked"]
      ) NO PROPERTIES
      LABEL COMMUNICATED_WITH NO PROPERTIES,

    Servers AS ServerCommunicatedWithWorkstationEdge
      SOURCE KEY (ServerId) REFERENCES Servers (ServerId)
      DESTINATION KEY (CommunicatedWithEndpointId) REFERENCES Workstations (WorkstationId)
      DEFAULT LABEL OPTIONS (
        description = "Represents network communication from a server to a workstation.",
        synonyms = ["communicated", "connected", "talked"]
      ) NO PROPERTIES
      LABEL COMMUNICATED_WITH NO PROPERTIES,

    Workstations AS WorkstationCommunicatedWithServerEdge
      SOURCE KEY (WorkstationId) REFERENCES Workstations (WorkstationId)
      DESTINATION KEY (CommunicatedWithEndpointId) REFERENCES Servers (ServerId)
      DEFAULT LABEL OPTIONS (
        description = "Represents network communication from a workstation to a server.",
        synonyms = ["communicated", "connected", "talked"]
      ) NO PROPERTIES
      LABEL COMMUNICATED_WITH NO PROPERTIES,

    Workstations AS WorkstationCommunicatedWithWorkstationEdge
      SOURCE KEY (WorkstationId) REFERENCES Workstations (WorkstationId)
      DESTINATION KEY (CommunicatedWithEndpointId) REFERENCES Workstations (WorkstationId)
      DEFAULT LABEL OPTIONS (
        description = "Represents network communication between two workstations.",
        synonyms = ["communicated", "connected", "talked"]
      ) NO PROPERTIES
      LABEL COMMUNICATED_WITH NO PROPERTIES,

    -- SystemProcess -> SystemProcess (Transitive & Inverse)
    SystemProcesses AS ParentProcessOfEdge
      SOURCE KEY (SystemProcessId) REFERENCES SystemProcesses (SystemProcessId)
      DESTINATION KEY (ChildProcessId) REFERENCES SystemProcesses (SystemProcessId)
      DEFAULT LABEL OPTIONS (
        description = "Links a parent system process to its child process.",
        synonyms = ["spawned", "forked", "parent"]
      ) NO PROPERTIES
      LABEL PARENT_PROCESS_OF NO PROPERTIES,

    SystemProcesses AS ChildProcessOfEdge
      SOURCE KEY (ChildProcessId) REFERENCES SystemProcesses (SystemProcessId)
      DESTINATION KEY (SystemProcessId) REFERENCES SystemProcesses (SystemProcessId)
      DEFAULT LABEL OPTIONS (
        description = "Links a child system process to its parent process.",
        synonyms = ["child", "spawned"]
      ) NO PROPERTIES
      LABEL CHILD_PROCESS_OF NO PROPERTIES
  );