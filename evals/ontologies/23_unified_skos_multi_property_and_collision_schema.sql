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
-- Section 1: Domain Concrete Class Tables (Table-Per-Concrete-Class)
-- =============================================================================

CREATE TABLE ProductFeatures (
  FeatureId STRING(36) NOT NULL,
  ConceptTitle STRING(MAX) NOT NULL
) PRIMARY KEY (FeatureId);

CREATE TABLE FeedbackItems (
  FeedbackId STRING(36) NOT NULL,
  CommentText STRING(MAX) NOT NULL,
  ConfidenceScore FLOAT64,
  FeatureId STRING(36) NOT NULL,
  SentimentCode STRING(64) NOT NULL,
  SentimentScheme STRING(64) AS (IF(SentimentCode IS NOT NULL, 'feedback-sentiment', NULL)) STORED,
  TopicCode STRING(64) NOT NULL,
  TopicScheme STRING(64) AS (IF(TopicCode IS NOT NULL, 'feedback-topic', NULL)) STORED,
  ReviewStatusCode STRING(64) NOT NULL,
  ReviewStatusScheme STRING(64) AS (IF(ReviewStatusCode IS NOT NULL, 'review-status', NULL)) STORED,
  CONSTRAINT CK_FeedbackItems_ConfidenceScore_Range CHECK (ConfidenceScore IS NULL OR (ConfidenceScore >= 0.0 AND ConfidenceScore <= 1.0)),
  CONSTRAINT FK_FeedbackItems_AboutFeature FOREIGN KEY (FeatureId) REFERENCES ProductFeatures (FeatureId),
  CONSTRAINT FK_FeedbackItems_Sentiment FOREIGN KEY (SentimentScheme, SentimentCode) REFERENCES Concepts (SchemeCode, ConceptCode),
  CONSTRAINT FK_FeedbackItems_Topic FOREIGN KEY (TopicScheme, TopicCode) REFERENCES Concepts (SchemeCode, ConceptCode),
  CONSTRAINT FK_FeedbackItems_ReviewStatus FOREIGN KEY (ReviewStatusScheme, ReviewStatusCode) REFERENCES Concepts (SchemeCode, ConceptCode)
) PRIMARY KEY (FeedbackId);

-- =============================================================================
-- Section 2: Property Graph Schema
-- =============================================================================

CREATE OR REPLACE PROPERTY GRAPH FeedbackGraph
  NODE TABLES (
    ConceptSchemes
      KEY (SchemeCode)
      DEFAULT LABEL OPTIONS (
        description = "Controlled vocabulary scheme grouping related SKOS concepts.",
        synonyms = ["vocabulary", "taxonomy", "scheme", "classification"]
      ) NO PROPERTIES
      LABEL ConceptScheme PROPERTIES (SchemeCode, SchemeIri, PrefLabel, Definition, Creator, ScopeNote, VersionInfo),
    Concepts
      KEY (SchemeCode, ConceptCode)
      DEFAULT LABEL OPTIONS (
        description = "Standardized SKOS taxonomy concept belonging to a controlled vocabulary scheme.",
        synonyms = ["term", "tag", "category", "code"]
      ) NO PROPERTIES
      LABEL SkosConcept PROPERTIES (SchemeCode, ConceptCode, ConceptIri, PrefLabel, Notations, Definition, ScopeNote, IsTopConcept, IsAssignable, ExtraAttributes),
    ProductFeatures
      KEY (FeatureId)
      DEFAULT LABEL OPTIONS (
        description = "Concrete product capability described by customer feedback.",
        synonyms = ["feature", "capability", "component", "function"]
      ) NO PROPERTIES
      LABEL ProductFeature PROPERTIES (FeatureId, ConceptTitle)
      LABEL Concept PROPERTIES (ConceptTitle),
    FeedbackItems
      KEY (FeedbackId)
      DEFAULT LABEL OPTIONS (
        description = "Customer comment tagged simultaneously across three SKOS controlled vocabularies.",
        synonyms = ["feedback", "comment", "review", "submission"]
      ) NO PROPERTIES
      LABEL FeedbackItem PROPERTIES (FeedbackId, CommentText, ConfidenceScore, FeatureId, SentimentCode, TopicCode, ReviewStatusCode)
  )
  EDGE TABLES (
    Concepts AS ConceptInSchemeEdge
      SOURCE KEY (SchemeCode, ConceptCode) REFERENCES Concepts (SchemeCode, ConceptCode)
      DESTINATION KEY (SchemeCode) REFERENCES ConceptSchemes (SchemeCode)
      DEFAULT LABEL OPTIONS (
        description = "Links a SKOS concept to its owning concept scheme.",
        synonyms = ["belongs", "member", "grouped", "classified"]
      ) NO PROPERTIES
      LABEL IN_SCHEME NO PROPERTIES,
    ConceptBroaderEdges AS ConceptBroaderEdge
      SOURCE KEY (SchemeCode, ConceptCode) REFERENCES Concepts (SchemeCode, ConceptCode)
      DESTINATION KEY (SchemeCode, BroaderConceptCode) REFERENCES Concepts (SchemeCode, ConceptCode)
      DEFAULT LABEL OPTIONS (
        description = "Links a narrower SKOS concept to its broader parent concept.",
        synonyms = ["parent", "broader", "generalizes", "superclass"]
      ) NO PROPERTIES
      LABEL BROADER NO PROPERTIES,
    ConceptBroaderEdges AS ConceptNarrowerEdge
      SOURCE KEY (SchemeCode, BroaderConceptCode) REFERENCES Concepts (SchemeCode, ConceptCode)
      DESTINATION KEY (SchemeCode, ConceptCode) REFERENCES Concepts (SchemeCode, ConceptCode)
      DEFAULT LABEL OPTIONS (
        description = "Links a broader SKOS concept to its narrower child concept.",
        synonyms = ["child", "narrower", "specializes", "subclass"]
      ) NO PROPERTIES
      LABEL NARROWER NO PROPERTIES,
    ConceptRelatedEdges AS ConceptRelatedEdge
      SOURCE KEY (FromSchemeCode, FromConceptCode) REFERENCES Concepts (SchemeCode, ConceptCode)
      DESTINATION KEY (ToSchemeCode, ToConceptCode) REFERENCES Concepts (SchemeCode, ConceptCode)
      DEFAULT LABEL OPTIONS (
        description = "Associates SKOS concepts across or within schemes.",
        synonyms = ["related", "mapped", "linked", "associated"]
      ) NO PROPERTIES
      LABEL RELATED PROPERTIES (RelationType),
    FeedbackItems AS FeedbackAboutFeatureEdge
      SOURCE KEY (FeedbackId) REFERENCES FeedbackItems (FeedbackId)
      DESTINATION KEY (FeatureId) REFERENCES ProductFeatures (FeatureId)
      DEFAULT LABEL OPTIONS (
        description = "Links a customer feedback item to the product feature it describes.",
        synonyms = ["about", "describes", "targets", "references"]
      ) NO PROPERTIES
      LABEL ABOUT_FEATURE NO PROPERTIES,
    FeedbackItems AS FeedbackHasSentimentEdge
      SOURCE KEY (FeedbackId) REFERENCES FeedbackItems (FeedbackId)
      DESTINATION KEY (SentimentScheme, SentimentCode) REFERENCES Concepts (SchemeCode, ConceptCode)
      DEFAULT LABEL OPTIONS (
        description = "Assigns a sentiment polarity SKOS concept to a feedback item.",
        synonyms = ["sentiment", "polarity", "tone", "feeling"]
      ) NO PROPERTIES
      LABEL HAS_SENTIMENT NO PROPERTIES,
    FeedbackItems AS FeedbackHasTopicEdge
      SOURCE KEY (FeedbackId) REFERENCES FeedbackItems (FeedbackId)
      DESTINATION KEY (TopicScheme, TopicCode) REFERENCES Concepts (SchemeCode, ConceptCode)
      DEFAULT LABEL OPTIONS (
        description = "Assigns a hierarchical topic SKOS concept to a feedback item.",
        synonyms = ["topic", "subject", "theme", "category"]
      ) NO PROPERTIES
      LABEL HAS_TOPIC NO PROPERTIES,
    FeedbackItems AS FeedbackHasReviewStatusEdge
      SOURCE KEY (FeedbackId) REFERENCES FeedbackItems (FeedbackId)
      DESTINATION KEY (ReviewStatusScheme, ReviewStatusCode) REFERENCES Concepts (SchemeCode, ConceptCode)
      DEFAULT LABEL OPTIONS (
        description = "Assigns an editorial review workflow state SKOS concept to a feedback item.",
        synonyms = ["status", "state", "workflow", "stage"]
      ) NO PROPERTIES
      LABEL HAS_REVIEW_STATUS NO PROPERTIES
  );