-- =============================================================================
-- Section 0: Unified SKOS 4-Table Pattern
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
-- Section 1: Domain Physical Relational Tables
-- =============================================================================

CREATE TABLE Services (
  ServiceId STRING(36) NOT NULL,
  ServiceName STRING(MAX) NOT NULL
) PRIMARY KEY (ServiceId);

CREATE TABLE Incidents (
  IncidentId STRING(36) NOT NULL,
  Summary STRING(MAX) NOT NULL,
  OpenedTimeUtc TIMESTAMP NOT NULL,
  AffectsServiceId STRING(36) NOT NULL,
  Severity STRING(64) NOT NULL,
  SeverityScheme STRING(64) AS (IF(Severity IS NOT NULL, 'severity', NULL)) STORED,
  Category STRING(64) NOT NULL,
  CategoryScheme STRING(64) AS (IF(Category IS NOT NULL, 'incident-category', NULL)) STORED,
  CategoryAssignable BOOL AS (IF(Category IS NOT NULL, TRUE, NULL)) STORED,
  CONSTRAINT FK_Incidents_AffectsService FOREIGN KEY (AffectsServiceId) REFERENCES Services (ServiceId),
  CONSTRAINT FK_Incidents_Severity FOREIGN KEY (SeverityScheme, Severity) REFERENCES Concepts (SchemeCode, ConceptCode),
  CONSTRAINT FK_Incidents_Category FOREIGN KEY (CategoryScheme, Category, CategoryAssignable) REFERENCES Concepts (SchemeCode, ConceptCode, IsAssignable)
) PRIMARY KEY (IncidentId);

CREATE TABLE RemediationActions (
  ActionId STRING(36) NOT NULL,
  ExecutedTimeUtc TIMESTAMP NOT NULL,
  ActionType STRING(64) NOT NULL,
  ActionTypeScheme STRING(64) AS (IF(ActionType IS NOT NULL, 'remediation-action', NULL)) STORED,
  ActionTypeAssignable BOOL AS (IF(ActionType IS NOT NULL, TRUE, NULL)) STORED,
  CONSTRAINT FK_RemediationActions_ActionType FOREIGN KEY (ActionTypeScheme, ActionType, ActionTypeAssignable) REFERENCES Concepts (SchemeCode, ConceptCode, IsAssignable)
) PRIMARY KEY (ActionId);

CREATE TABLE IncidentRemediationActions (
  IncidentId STRING(36) NOT NULL,
  ActionId STRING(36) NOT NULL,
  CONSTRAINT FK_IncidentRemediationActions_Incident FOREIGN KEY (IncidentId) REFERENCES Incidents (IncidentId),
  CONSTRAINT FK_IncidentRemediationActions_Action FOREIGN KEY (ActionId) REFERENCES RemediationActions (ActionId)
) PRIMARY KEY (IncidentId, ActionId);

-- =============================================================================
-- Section 2: Property Graph Definition
-- =============================================================================

CREATE OR REPLACE PROPERTY GRAPH IncidentTaxonomyGraph
  NODE TABLES (
    ConceptSchemes
      KEY (SchemeCode)
      DEFAULT LABEL OPTIONS (
        description = "Controlled vocabulary or taxonomy scheme defining a set of SKOS concepts.",
        synonyms = ["scheme", "taxonomy", "vocabulary", "classification"]
      ) NO PROPERTIES
      LABEL ConceptScheme PROPERTIES (SchemeCode, SchemeIri, PrefLabel, Definition, Creator, ScopeNote, VersionInfo),

    Concepts
      KEY (SchemeCode, ConceptCode)
      DEFAULT LABEL OPTIONS (
        description = "Controlled SKOS concept within a taxonomy scheme, supporting hierarchical broader/narrower and cross-scheme relations.",
        synonyms = ["concept", "term", "category", "code"]
      ) NO PROPERTIES
      LABEL SkosConcept PROPERTIES (SchemeCode, ConceptCode, ConceptIri, PrefLabel, Notations, Definition, ScopeNote, IsTopConcept, IsAssignable, ExtraAttributes),

    Services
      KEY (ServiceId)
      DEFAULT LABEL OPTIONS (
        description = "Production cloud microservice or platform component.",
        synonyms = ["service", "microservice", "component", "application"]
      ) NO PROPERTIES
      LABEL Service PROPERTIES (ServiceId, ServiceName),

    Incidents
      KEY (IncidentId)
      DEFAULT LABEL OPTIONS (
        description = "Operational outage or degradation ticket classified via SKOS taxonomies.",
        synonyms = ["incident", "outage", "ticket", "issue"]
      ) NO PROPERTIES
      LABEL Incident PROPERTIES (IncidentId, Summary, OpenedTimeUtc, AffectsServiceId, Severity, Category),

    RemediationActions
      KEY (ActionId)
      DEFAULT LABEL OPTIONS (
        description = "Mitigation action taken to resolve an operational incident.",
        synonyms = ["action", "remediation", "mitigation", "fix"]
      ) NO PROPERTIES
      LABEL RemediationAction PROPERTIES (ActionId, ExecutedTimeUtc, ActionType)
  )
  EDGE TABLES (
    Concepts AS ConceptInSchemeEdge
      KEY (SchemeCode, ConceptCode)
      SOURCE KEY (SchemeCode, ConceptCode) REFERENCES Concepts (SchemeCode, ConceptCode)
      DESTINATION KEY (SchemeCode) REFERENCES ConceptSchemes (SchemeCode)
      DEFAULT LABEL OPTIONS (
        description = "Associates a SKOS concept with its containing concept scheme.",
        synonyms = ["belongs", "member", "grouped", "classified"]
      ) NO PROPERTIES
      LABEL IN_SCHEME NO PROPERTIES,

    ConceptBroaderEdges AS ConceptBroaderEdge
      KEY (SchemeCode, ConceptCode, BroaderConceptCode)
      SOURCE KEY (SchemeCode, ConceptCode) REFERENCES Concepts (SchemeCode, ConceptCode)
      DESTINATION KEY (SchemeCode, BroaderConceptCode) REFERENCES Concepts (SchemeCode, ConceptCode)
      DEFAULT LABEL OPTIONS (
        description = "Links a narrower SKOS concept to its broader parent concept within the same scheme.",
        synonyms = ["broader", "parent", "generalizes", "superclass"]
      ) NO PROPERTIES
      LABEL BROADER NO PROPERTIES,

    ConceptBroaderEdges AS ConceptNarrowerEdge
      KEY (SchemeCode, ConceptCode, BroaderConceptCode)
      SOURCE KEY (SchemeCode, BroaderConceptCode) REFERENCES Concepts (SchemeCode, ConceptCode)
      DESTINATION KEY (SchemeCode, ConceptCode) REFERENCES Concepts (SchemeCode, ConceptCode)
      DEFAULT LABEL OPTIONS (
        description = "Links a broader SKOS concept to its narrower child concept within the same scheme.",
        synonyms = ["narrower", "child", "specializes", "subclass"]
      ) NO PROPERTIES
      LABEL NARROWER NO PROPERTIES,

    ConceptRelatedEdges AS ConceptRelatedEdge
      KEY (FromSchemeCode, FromConceptCode, ToSchemeCode, ToConceptCode, RelationType)
      SOURCE KEY (FromSchemeCode, FromConceptCode) REFERENCES Concepts (SchemeCode, ConceptCode)
      DESTINATION KEY (ToSchemeCode, ToConceptCode) REFERENCES Concepts (SchemeCode, ConceptCode)
      DEFAULT LABEL OPTIONS (
        description = "Associates a SKOS concept with a related or matching concept across schemes.",
        synonyms = ["related", "matches", "linked", "associated"]
      ) NO PROPERTIES
      LABEL RELATED PROPERTIES (RelationType),

    Incidents AS IncidentAffectsServiceEdge
      KEY (IncidentId)
      SOURCE KEY (IncidentId) REFERENCES Incidents (IncidentId)
      DESTINATION KEY (AffectsServiceId) REFERENCES Services (ServiceId)
      DEFAULT LABEL OPTIONS (
        description = "Links an operational incident to the production service it affects.",
        synonyms = ["affects", "impacts", "disrupts", "targets"]
      ) NO PROPERTIES
      LABEL AFFECTS_SERVICE NO PROPERTIES,

    IncidentRemediationActions
      KEY (IncidentId, ActionId)
      SOURCE KEY (IncidentId) REFERENCES Incidents (IncidentId)
      DESTINATION KEY (ActionId) REFERENCES RemediationActions (ActionId)
      DEFAULT LABEL OPTIONS (
        description = "Links an operational incident to a remediation action taken to resolve it.",
        synonyms = ["resolved", "mitigated", "remediated", "fixed"]
      ) NO PROPERTIES
      LABEL RESOLVED_BY_ACTION NO PROPERTIES,

    Incidents AS IncidentHasSeverityEdge
      KEY (IncidentId)
      SOURCE KEY (IncidentId) REFERENCES Incidents (IncidentId)
      DESTINATION KEY (SeverityScheme, Severity) REFERENCES Concepts (SchemeCode, ConceptCode)
      DEFAULT LABEL OPTIONS (
        description = "Classifies an incident with a severity concept from the severity SKOS vocabulary.",
        synonyms = ["severity", "priority", "impact", "level"]
      ) NO PROPERTIES
      LABEL HAS_SEVERITY NO PROPERTIES,

    Incidents AS IncidentHasCategoryEdge
      KEY (IncidentId)
      SOURCE KEY (IncidentId) REFERENCES Incidents (IncidentId)
      DESTINATION KEY (CategoryScheme, Category) REFERENCES Concepts (SchemeCode, ConceptCode)
      DEFAULT LABEL OPTIONS (
        description = "Classifies an incident with a leaf root-cause category concept from the incident-category SKOS taxonomy.",
        synonyms = ["category", "cause", "classified", "type"]
      ) NO PROPERTIES
      LABEL HAS_CATEGORY NO PROPERTIES,

    RemediationActions AS RemediationActionHasTypeEdge
      KEY (ActionId)
      SOURCE KEY (ActionId) REFERENCES RemediationActions (ActionId)
      DESTINATION KEY (ActionTypeScheme, ActionType) REFERENCES Concepts (SchemeCode, ConceptCode)
      DEFAULT LABEL OPTIONS (
        description = "Classifies a remediation action with an action type concept from the remediation-action SKOS taxonomy.",
        synonyms = ["type", "kind", "classified", "category"]
      ) NO PROPERTIES
      LABEL HAS_ACTION_TYPE NO PROPERTIES
  );