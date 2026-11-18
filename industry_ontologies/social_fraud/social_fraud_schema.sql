-- =============================================================================
-- Google Cloud Spanner Physical Relational Schema
-- Architecture: Table-Per-Concrete-Class with Flattened Inheritance
-- =============================================================================

CREATE TABLE Accounts (
  AccountId STRING(36) NOT NULL,
  AccountStatus STRING(MAX),
) PRIMARY KEY (AccountId);

CREATE TABLE Devices (
  DeviceId STRING(36) NOT NULL,
  DeviceType STRING(MAX),
) PRIMARY KEY (DeviceId);

CREATE TABLE IPAddresses (
  IPAddressId STRING(36) NOT NULL,
  IPValue STRING(MAX),
) PRIMARY KEY (IPAddressId);

CREATE TABLE PhoneNumbers (
  PhoneNumberId STRING(36) NOT NULL,
  PhoneValue STRING(MAX),
) PRIMARY KEY (PhoneNumberId);

-- Edge Relational Tables
CREATE TABLE AccountTransfers (
  TransferId STRING(36) NOT NULL,
  FromAccountId STRING(36) NOT NULL,
  ToAccountId STRING(36) NOT NULL,
  Amount NUMERIC,
  Timestamp TIMESTAMP,
  CONSTRAINT FK_AccountTransfers_FromAccount FOREIGN KEY (FromAccountId) REFERENCES Accounts (AccountId),
  CONSTRAINT FK_AccountTransfers_ToAccount FOREIGN KEY (ToAccountId) REFERENCES Accounts (AccountId)
) PRIMARY KEY (TransferId);

CREATE TABLE AccountUsedDevices (
  AccountId STRING(36) NOT NULL,
  DeviceId STRING(36) NOT NULL,
  FirstUsed TIMESTAMP,
  LastUsed TIMESTAMP,
  CONSTRAINT FK_AccountUsedDevices_Account FOREIGN KEY (AccountId) REFERENCES Accounts (AccountId),
  CONSTRAINT FK_AccountUsedDevices_Device FOREIGN KEY (DeviceId) REFERENCES Devices (DeviceId)
) PRIMARY KEY (AccountId, DeviceId);

CREATE TABLE AccountUsedIPs (
  AccountId STRING(36) NOT NULL,
  IPAddressId STRING(36) NOT NULL,
  CONSTRAINT FK_AccountUsedIPs_Account FOREIGN KEY (AccountId) REFERENCES Accounts (AccountId),
  CONSTRAINT FK_AccountUsedIPs_IPAddress FOREIGN KEY (IPAddressId) REFERENCES IPAddresses (IPAddressId)
) PRIMARY KEY (AccountId, IPAddressId);

CREATE TABLE AccountUsedPhones (
  AccountId STRING(36) NOT NULL,
  PhoneNumberId STRING(36) NOT NULL,
  CONSTRAINT FK_AccountUsedPhones_Account FOREIGN KEY (AccountId) REFERENCES Accounts (AccountId),
  CONSTRAINT FK_AccountUsedPhones_Phone FOREIGN KEY (PhoneNumberId) REFERENCES PhoneNumbers (PhoneNumberId)
) PRIMARY KEY (AccountId, PhoneNumberId);

CREATE TABLE IPLinkedIPs (
  FromIPAddressId STRING(36) NOT NULL,
  ToIPAddressId STRING(36) NOT NULL,
  CONSTRAINT FK_IPLinkedIPs_FromIP FOREIGN KEY (FromIPAddressId) REFERENCES IPAddresses (IPAddressId),
  CONSTRAINT FK_IPLinkedIPs_ToIP FOREIGN KEY (ToIPAddressId) REFERENCES IPAddresses (IPAddressId)
) PRIMARY KEY (FromIPAddressId, ToIPAddressId);

-- =============================================================================
-- Google Cloud Spanner Property Graph Schema
-- =============================================================================

CREATE OR REPLACE PROPERTY GRAPH SocialFraudGraph
  NODE TABLES (
    Accounts
      KEY (AccountId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a user account participating in financial transactions and network activity.",
        synonyms = ["account", "user", "profile", "member"]
      ) NO PROPERTIES
      LABEL Account PROPERTIES (AccountId, AccountStatus)
      LABEL Entity NO PROPERTIES,
    Devices
      KEY (DeviceId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a physical or virtual client device utilized by accounts.",
        synonyms = ["device", "machine", "terminal", "hardware"]
      ) NO PROPERTIES
      LABEL Device PROPERTIES (DeviceId, DeviceType)
      LABEL Entity NO PROPERTIES,
    IPAddresses
      KEY (IPAddressId)
      DEFAULT LABEL OPTIONS (
        description = "Represents an IP network address associated with account connectivity.",
        synonyms = ["ip", "address", "host", "subnet"]
      ) NO PROPERTIES
      LABEL IPAddress PROPERTIES (IPAddressId, IPValue)
      LABEL Entity NO PROPERTIES,
    PhoneNumbers
      KEY (PhoneNumberId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a telephone number linked to account authentication and contact records.",
        synonyms = ["phone", "mobile", "number", "telephone"]
      ) NO PROPERTIES
      LABEL PhoneNumber PROPERTIES (PhoneNumberId, PhoneValue)
      LABEL Entity NO PROPERTIES
  )
  EDGE TABLES (
    AccountTransfers
      KEY (TransferId)
      SOURCE KEY (FromAccountId) REFERENCES Accounts (AccountId)
      DESTINATION KEY (ToAccountId) REFERENCES Accounts (AccountId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a financial transfer between two accounts with associated amount and timestamp.",
        synonyms = ["transfers", "sends", "pays", "wires"]
      ) NO PROPERTIES
      LABEL TRANSFERRED_TO PROPERTIES (Amount, Timestamp),
    AccountUsedDevices
      KEY (AccountId, DeviceId)
      SOURCE KEY (AccountId) REFERENCES Accounts (AccountId)
      DESTINATION KEY (DeviceId) REFERENCES Devices (DeviceId)
      DEFAULT LABEL OPTIONS (
        description = "Tracks the usage of a hardware device by an account.",
        synonyms = ["uses", "accesses", "operates", "authorizes"]
      ) NO PROPERTIES
      LABEL USED_DEVICE PROPERTIES (FirstUsed, LastUsed),
    AccountUsedIPs
      KEY (AccountId, IPAddressId)
      SOURCE KEY (AccountId) REFERENCES Accounts (AccountId)
      DESTINATION KEY (IPAddressId) REFERENCES IPAddresses (IPAddressId)
      DEFAULT LABEL OPTIONS (
        description = "Associates an account session with an originating IP address.",
        synonyms = ["connects", "accesses", "originates", "routes"]
      ) NO PROPERTIES
      LABEL USED_IP NO PROPERTIES,
    AccountUsedPhones
      KEY (AccountId, PhoneNumberId)
      SOURCE KEY (AccountId) REFERENCES Accounts (AccountId)
      DESTINATION KEY (PhoneNumberId) REFERENCES PhoneNumbers (PhoneNumberId)
      DEFAULT LABEL OPTIONS (
        description = "Connects an account to its registered or verified phone number.",
        synonyms = ["registers", "contacts", "dials", "verifies"]
      ) NO PROPERTIES
      LABEL USED_PHONE NO PROPERTIES,
    IPLinkedIPs
      KEY (FromIPAddressId, ToIPAddressId)
      SOURCE KEY (FromIPAddressId) REFERENCES IPAddresses (IPAddressId)
      DESTINATION KEY (ToIPAddressId) REFERENCES IPAddresses (IPAddressId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a network or subnet link between two IP addresses.",
        synonyms = ["links", "peers", "bridges", "routes"]
      ) NO PROPERTIES
      LABEL LINKED_TO_IP NO PROPERTIES
  );