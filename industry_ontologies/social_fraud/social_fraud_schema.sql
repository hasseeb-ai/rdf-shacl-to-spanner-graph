-- ============================================================================
-- Physical Relational Schema (GoogleSQL / Cloud Spanner)
-- ============================================================================

CREATE TABLE IPAddresses (
  IPAddressId STRING(36) NOT NULL,
  IpValue STRING(MAX),
  LinkedToIPAddressId STRING(36),
  CONSTRAINT FK_IPAddresses_LinkedToIP FOREIGN KEY (LinkedToIPAddressId) REFERENCES IPAddresses (IPAddressId)
) PRIMARY KEY (IPAddressId);

CREATE TABLE PhoneNumbers (
  PhoneNumberId STRING(36) NOT NULL,
  PhoneValue STRING(MAX)
) PRIMARY KEY (PhoneNumberId);

CREATE TABLE Devices (
  DeviceId STRING(36) NOT NULL,
  DeviceType STRING(MAX)
) PRIMARY KEY (DeviceId);

CREATE TABLE Accounts (
  AccountId STRING(36) NOT NULL,
  AccountStatus STRING(MAX),
  UsedIPAddressId STRING(36) NOT NULL,
  UsedPhoneNumberId STRING(36) NOT NULL,
  CONSTRAINT FK_Accounts_UsedIP FOREIGN KEY (UsedIPAddressId) REFERENCES IPAddresses (IPAddressId),
  CONSTRAINT FK_Accounts_UsedPhone FOREIGN KEY (UsedPhoneNumberId) REFERENCES PhoneNumbers (PhoneNumberId)
) PRIMARY KEY (AccountId);

CREATE TABLE AccountTransfers (
  FromAccountId STRING(36) NOT NULL,
  ToAccountId STRING(36) NOT NULL,
  Amount NUMERIC,
  Timestamp TIMESTAMP,
  CONSTRAINT FK_AccountTransfers_From FOREIGN KEY (FromAccountId) REFERENCES Accounts (AccountId),
  CONSTRAINT FK_AccountTransfers_To FOREIGN KEY (ToAccountId) REFERENCES Accounts (AccountId)
) PRIMARY KEY (FromAccountId, ToAccountId);

CREATE TABLE AccountUsedDevices (
  AccountId STRING(36) NOT NULL,
  DeviceId STRING(36) NOT NULL,
  FirstUsed TIMESTAMP,
  LastUsed TIMESTAMP,
  CONSTRAINT FK_AccountUsedDevices_Account FOREIGN KEY (AccountId) REFERENCES Accounts (AccountId),
  CONSTRAINT FK_AccountUsedDevices_Device FOREIGN KEY (DeviceId) REFERENCES Devices (DeviceId)
) PRIMARY KEY (AccountId, DeviceId);

-- ============================================================================
-- Logical Property Graph Schema (Cloud Spanner Graph)
-- ============================================================================

CREATE OR REPLACE PROPERTY GRAPH SocialFraudGraph
  NODE TABLES (
    Accounts
      DEFAULT LABEL OPTIONS (
        description = "Represents a user or financial account participating in transactions and device/network interactions.",
        synonyms = ["account", "profile", "user", "wallet"]
      ) NO PROPERTIES
      LABEL Account PROPERTIES (AccountId, AccountStatus)
      LABEL Entity NO PROPERTIES,
    Devices
      DEFAULT LABEL OPTIONS (
        description = "Represents a physical or virtual device used to access an account.",
        synonyms = ["device", "hardware", "terminal", "endpoint"]
      ) NO PROPERTIES
      LABEL Device PROPERTIES (DeviceId, DeviceType)
      LABEL Entity NO PROPERTIES,
    IPAddresses
      DEFAULT LABEL OPTIONS (
        description = "Represents an IP network address associated with account activity.",
        synonyms = ["ip", "address", "host", "subnet"]
      ) NO PROPERTIES
      LABEL IPAddress PROPERTIES (IPAddressId, IpValue)
      LABEL Entity NO PROPERTIES,
    PhoneNumbers
      DEFAULT LABEL OPTIONS (
        description = "Represents a telephone number associated with an account.",
        synonyms = ["phone", "telephone", "mobile", "contact"]
      ) NO PROPERTIES
      LABEL PhoneNumber PROPERTIES (PhoneNumberId, PhoneValue)
      LABEL Entity NO PROPERTIES
  )
  EDGE TABLES (
    AccountTransfers
      SOURCE KEY (FromAccountId) REFERENCES Accounts (AccountId)
      DESTINATION KEY (ToAccountId) REFERENCES Accounts (AccountId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a financial or value transfer from one account to another.",
        synonyms = ["transfers", "sends", "pays", "remits"]
      ) NO PROPERTIES
      LABEL TRANSFERRED_TO PROPERTIES (Amount, Timestamp),
    AccountUsedDevices
      SOURCE KEY (AccountId) REFERENCES Accounts (AccountId)
      DESTINATION KEY (DeviceId) REFERENCES Devices (DeviceId)
      DEFAULT LABEL OPTIONS (
        description = "Connects an account to a device used to access it, with usage timestamps.",
        synonyms = ["uses", "accesses", "operates", "utilizes"]
      ) NO PROPERTIES
      LABEL USED_DEVICE PROPERTIES (FirstUsed, LastUsed),
    Accounts AS AccountUsedIPs
      SOURCE KEY (AccountId) REFERENCES Accounts (AccountId)
      DESTINATION KEY (UsedIPAddressId) REFERENCES IPAddresses (IPAddressId)
      DEFAULT LABEL OPTIONS (
        description = "Connects an account to an IP address used during access.",
        synonyms = ["connects", "originates", "accesses", "uses"]
      ) NO PROPERTIES
      LABEL USED_IP NO PROPERTIES,
    Accounts AS AccountUsedPhones
      SOURCE KEY (AccountId) REFERENCES Accounts (AccountId)
      DESTINATION KEY (UsedPhoneNumberId) REFERENCES PhoneNumbers (PhoneNumberId)
      DEFAULT LABEL OPTIONS (
        description = "Connects an account to a phone number associated with it.",
        synonyms = ["registers", "verifies", "uses", "links"]
      ) NO PROPERTIES
      LABEL USED_PHONE NO PROPERTIES,
    IPAddresses AS IPLinkedToIPs
      SOURCE KEY (IPAddressId) REFERENCES IPAddresses (IPAddressId)
      DESTINATION KEY (LinkedToIPAddressId) REFERENCES IPAddresses (IPAddressId)
      DEFAULT LABEL OPTIONS (
        description = "Symmetric relationship linking two related IP addresses.",
        synonyms = ["links", "associates", "relates", "connects"]
      ) NO PROPERTIES
      LABEL LINKED_TO_IP NO PROPERTIES
  );