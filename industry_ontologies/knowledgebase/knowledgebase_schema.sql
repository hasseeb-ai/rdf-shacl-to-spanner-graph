-- =============================================================================
-- Google Cloud Spanner Physical Relational Schema
-- Architecture: Table-Per-Concrete-Class with Flattened Inheritance
-- =============================================================================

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
  CONSTRAINT FK_Articles_ReferencedArticle FOREIGN KEY (ReferencedArticleId) REFERENCES Articles (ArticleId),
  CONSTRAINT FK_Articles_LinkedArticle FOREIGN KEY (LinkedArticleId) REFERENCES Articles (ArticleId)
) PRIMARY KEY (ArticleId);

-- =============================================================================
-- Google Cloud Spanner Logical Property Graph Schema
-- =============================================================================

CREATE PROPERTY GRAPH KnowledgebaseGraph
  NODE TABLES (
    Authors
      KEY (AuthorId)
      DEFAULT LABEL OPTIONS (
        description = "Represents content contributors and authors of articles.",
        synonyms = ["author", "writer", "creator", "contributor"]
      ) NO PROPERTIES
      LABEL Author PROPERTIES (AuthorId, Username),

    Categories
      KEY (CategoryId)
      DEFAULT LABEL OPTIONS (
        description = "Represents taxonomy categories used to organize articles and hierarchical topic groups.",
        synonyms = ["category", "topic", "section", "taxonomy"]
      ) NO PROPERTIES
      LABEL Category PROPERTIES (CategoryId, CategoryName)
      LABEL Entity NO PROPERTIES,

    Articles
      KEY (ArticleId)
      DEFAULT LABEL OPTIONS (
        description = "Represents knowledgebase articles, informational pages, and wiki entries.",
        synonyms = ["article", "entry", "document", "page"]
      ) NO PROPERTIES
      LABEL Article PROPERTIES (ArticleId, Title, WordCount)
      LABEL Entity NO PROPERTIES
  )
  EDGE TABLES (
    Articles AS ArticleAuthors
      KEY (ArticleId)
      SOURCE KEY (ArticleId) REFERENCES Articles (ArticleId)
      DESTINATION KEY (AuthorId) REFERENCES Authors (AuthorId)
      DEFAULT LABEL OPTIONS (
        description = "Relates an article to the author who created or penned it.",
        synonyms = ["wrote", "created", "authored", "penned"]
      ) NO PROPERTIES
      LABEL HAS_AUTHOR NO PROPERTIES,

    Articles AS ArticleCategorizedUnder
      KEY (ArticleId)
      SOURCE KEY (ArticleId) REFERENCES Articles (ArticleId)
      DESTINATION KEY (CategoryId) REFERENCES Categories (CategoryId)
      DEFAULT LABEL OPTIONS (
        description = "Connects an article to its classification category.",
        synonyms = ["classified", "grouped", "filed", "categorized"]
      ) NO PROPERTIES
      LABEL CATEGORIZED_UNDER NO PROPERTIES,

    Articles AS ArticleReferences
      KEY (ArticleId)
      SOURCE KEY (ArticleId) REFERENCES Articles (ArticleId)
      DESTINATION KEY (ReferencedArticleId) REFERENCES Articles (ArticleId)
      DEFAULT LABEL OPTIONS (
        description = "Expresses a citation or directional reference from one article to another.",
        synonyms = ["cites", "mentions", "refers", "links"]
      ) NO PROPERTIES
      LABEL `REFERENCES` NO PROPERTIES,

    Articles AS ArticleLinkedWith
      KEY (ArticleId)
      SOURCE KEY (ArticleId) REFERENCES Articles (ArticleId)
      DESTINATION KEY (LinkedArticleId) REFERENCES Articles (ArticleId)
      DEFAULT LABEL OPTIONS (
        description = "Represents a bidirectional cross-link association between two related articles.",
        synonyms = ["connected", "associated", "related", "paired"]
      ) NO PROPERTIES
      LABEL LINKED_WITH NO PROPERTIES,

    Categories AS CategorySubCategoryOf
      KEY (CategoryId)
      SOURCE KEY (CategoryId) REFERENCES Categories (CategoryId)
      DESTINATION KEY (ParentCategoryId) REFERENCES Categories (CategoryId)
      DEFAULT LABEL OPTIONS (
        description = "Represents hierarchical parent-child category relationships.",
        synonyms = ["parent", "ancestor", "broader", "supercategory"]
      ) NO PROPERTIES
      LABEL SUB_CATEGORY_OF NO PROPERTIES
  );