-- ============================================================================
-- Physical Relational Schema (Table-Per-Concrete-Class)
-- ============================================================================

CREATE TABLE Authors (
  AuthorId STRING(36) NOT NULL,
  Username STRING(MAX)
) PRIMARY KEY (AuthorId);

CREATE TABLE Categories (
  CategoryId STRING(36) NOT NULL,
  CategoryName STRING(MAX),
  ParentCategoryId STRING(36),
  CONSTRAINT FK_Categories_ParentCategory FOREIGN KEY (ParentCategoryId) REFERENCES Categories (CategoryId)
) PRIMARY KEY (CategoryId);

CREATE TABLE Articles (
  ArticleId STRING(36) NOT NULL,
  Title STRING(MAX),
  WordCount INT64,
  AuthorId STRING(36) NOT NULL,
  CategoryId STRING(36) NOT NULL,
  ReferencedArticleId STRING(36),
  LinkedArticleId STRING(36),
  CONSTRAINT FK_Articles_Author FOREIGN KEY (AuthorId) REFERENCES Authors (AuthorId),
  CONSTRAINT FK_Articles_Category FOREIGN KEY (CategoryId) REFERENCES Categories (CategoryId),
  CONSTRAINT FK_Articles_References FOREIGN KEY (ReferencedArticleId) REFERENCES Articles (ArticleId),
  CONSTRAINT FK_Articles_LinkedWith FOREIGN KEY (LinkedArticleId) REFERENCES Articles (ArticleId)
) PRIMARY KEY (ArticleId);

-- ============================================================================
-- Logical Property Graph Schema
-- ============================================================================

CREATE OR REPLACE PROPERTY GRAPH KnowledgebaseGraph
  NODE TABLES (
    Authors
      DEFAULT LABEL OPTIONS (
        description = "Represents a writer or contributor who authors knowledgebase articles.",
        synonyms = ["writer", "contributor", "creator", "editor"]
      ) NO PROPERTIES
      LABEL Author PROPERTIES (AuthorId, Username),

    Categories
      DEFAULT LABEL OPTIONS (
        description = "Represents a hierarchical classification or topic for organizing articles.",
        synonyms = ["topic", "classification", "group", "subject"]
      ) NO PROPERTIES
      LABEL Category PROPERTIES (CategoryId, CategoryName)
      LABEL Entity NO PROPERTIES,

    Articles
      DEFAULT LABEL OPTIONS (
        description = "Represents a knowledgebase article containing content, metadata, and links.",
        synonyms = ["page", "document", "post", "entry"]
      ) NO PROPERTIES
      LABEL Article PROPERTIES (ArticleId, Title, WordCount)
      LABEL Entity NO PROPERTIES
  )
  EDGE TABLES (
    Articles AS ArticleAuthors
      SOURCE KEY (ArticleId) REFERENCES Articles (ArticleId)
      DESTINATION KEY (AuthorId) REFERENCES Authors (AuthorId)
      DEFAULT LABEL OPTIONS (
        description = "Links an article to the author who wrote it.",
        synonyms = ["written", "authored", "created"]
      ) NO PROPERTIES
      LABEL HAS_AUTHOR NO PROPERTIES,

    Articles AS ArticleCategories
      SOURCE KEY (ArticleId) REFERENCES Articles (ArticleId)
      DESTINATION KEY (CategoryId) REFERENCES Categories (CategoryId)
      DEFAULT LABEL OPTIONS (
        description = "Assigns an article to a knowledgebase category.",
        synonyms = ["classified", "grouped", "tagged", "filed"]
      ) NO PROPERTIES
      LABEL CATEGORIZED_UNDER NO PROPERTIES,

    Articles AS ArticleReferences
      SOURCE KEY (ArticleId) REFERENCES Articles (ArticleId)
      DESTINATION KEY (ReferencedArticleId) REFERENCES Articles (ArticleId)
      DEFAULT LABEL OPTIONS (
        description = "Connects an article to another article that it cites or references.",
        synonyms = ["cites", "mentions", "quotes", "refers"]
      ) NO PROPERTIES
      LABEL `REFERENCES` NO PROPERTIES,

    Articles AS ArticleLinks
      SOURCE KEY (ArticleId) REFERENCES Articles (ArticleId)
      DESTINATION KEY (LinkedArticleId) REFERENCES Articles (ArticleId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a symmetric association linking two related articles.",
        synonyms = ["connects", "relates", "associates", "links"]
      ) NO PROPERTIES
      LABEL LINKED_WITH NO PROPERTIES,

    Categories AS CategoryHierarchy
      SOURCE KEY (CategoryId) REFERENCES Categories (CategoryId)
      DESTINATION KEY (ParentCategoryId) REFERENCES Categories (CategoryId)
      DEFAULT LABEL OPTIONS (
        description = "Defines a transitive parent-child hierarchy between categories.",
        synonyms = ["parent", "broader", "supercategory"]
      ) NO PROPERTIES
      LABEL SUB_CATEGORY_OF NO PROPERTIES
  );