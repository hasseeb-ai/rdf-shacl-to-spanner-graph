-- =============================================================================
-- GOOGLE CLOUD SPANNER PHYSICAL RELATIONAL SCHEMA
-- Architecture: Table-Per-Concrete-Class Pattern with Flattened Inheritance
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. User Hierarchy (Concrete Leaf Tables)
-- -----------------------------------------------------------------------------

CREATE TABLE Customers (
  CustomerId STRING(36) NOT NULL,
  UserName STRING(MAX),
) PRIMARY KEY (CustomerId);

CREATE TABLE Merchants (
  MerchantId STRING(36) NOT NULL,
  UserName STRING(MAX),
) PRIMARY KEY (MerchantId);

-- -----------------------------------------------------------------------------
-- 2. Category Hierarchy
-- -----------------------------------------------------------------------------

CREATE TABLE Categories (
  CategoryId STRING(36) NOT NULL,
  CategoryName STRING(MAX),
  ParentCategoryId STRING(36),
  CONSTRAINT FK_Categories_Parent FOREIGN KEY (ParentCategoryId) REFERENCES Categories (CategoryId)
) PRIMARY KEY (CategoryId);

-- -----------------------------------------------------------------------------
-- 3. Product Taxonomy (Concrete Leaf Tables with Flattened Product Properties)
-- -----------------------------------------------------------------------------

CREATE TABLE Books (
  BookId STRING(36) NOT NULL,
  ProductPrice NUMERIC,
  CategoryId STRING(36),
  CONSTRAINT FK_Books_Category FOREIGN KEY (CategoryId) REFERENCES Categories (CategoryId)
) PRIMARY KEY (BookId);

CREATE TABLE ElectronicsItems (
  ElectronicsId STRING(36) NOT NULL,
  ProductPrice NUMERIC,
  CategoryId STRING(36),
  CONSTRAINT FK_ElectronicsItems_Category FOREIGN KEY (CategoryId) REFERENCES Categories (CategoryId)
) PRIMARY KEY (ElectronicsId);

CREATE TABLE ClothingItems (
  ClothingId STRING(36) NOT NULL,
  ProductPrice NUMERIC,
  CategoryId STRING(36),
  CONSTRAINT FK_ClothingItems_Category FOREIGN KEY (CategoryId) REFERENCES Categories (CategoryId)
) PRIMARY KEY (ClothingId);

-- -----------------------------------------------------------------------------
-- 4. Transactional & Interaction Tables
-- -----------------------------------------------------------------------------

CREATE TABLE Orders (
  OrderId STRING(36) NOT NULL,
  OrderDate TIMESTAMP,
  CustomerId STRING(36) NOT NULL,
  CONSTRAINT FK_Orders_Customer FOREIGN KEY (CustomerId) REFERENCES Customers (CustomerId)
) PRIMARY KEY (OrderId);

CREATE TABLE OrderProducts (
  OrderId STRING(36) NOT NULL,
  ProductId STRING(36) NOT NULL,
  CONSTRAINT FK_OrderProducts_Order FOREIGN KEY (OrderId) REFERENCES Orders (OrderId)
) PRIMARY KEY (OrderId, ProductId);

CREATE TABLE Reviews (
  ReviewId STRING(36) NOT NULL,
  RatingValue INT64,
  ReviewText STRING(MAX),
  CustomerId STRING(36),
  ProductId STRING(36),
  IsHighRatingReview BOOL AS (RatingValue >= 4) STORED,
  CONSTRAINT FK_Reviews_Customer FOREIGN KEY (CustomerId) REFERENCES Customers (CustomerId)
) PRIMARY KEY (ReviewId);

CREATE TABLE ProductRecommendations (
  SourceProductId STRING(36) NOT NULL,
  TargetProductId STRING(36) NOT NULL
) PRIMARY KEY (SourceProductId, TargetProductId);

-- =============================================================================
-- GOOGLE CLOUD SPANNER PROPERTY GRAPH SCHEMA
-- GQL-Compliant Property Graph with Multi-Label Class Inheritance
-- =============================================================================

CREATE PROPERTY GRAPH EcommerceGraph
  NODE TABLES (
    Customers
      DEFAULT LABEL OPTIONS (
        description = "Represents an individual customer who places orders and writes product reviews.",
        synonyms = ["buyer", "shopper", "consumer", "client"]
      ) NO PROPERTIES
      LABEL Customer PROPERTIES (CustomerId AS UserId, UserName)
      LABEL User PROPERTIES (CustomerId AS UserId, UserName),

    Merchants
      DEFAULT LABEL OPTIONS (
        description = "Represents a merchant or vendor entity in the e-commerce system.",
        synonyms = ["seller", "vendor", "retailer", "trader"]
      ) NO PROPERTIES
      LABEL Merchant PROPERTIES (MerchantId AS UserId, UserName)
      LABEL User PROPERTIES (MerchantId AS UserId, UserName),

    Categories
      DEFAULT LABEL OPTIONS (
        description = "Hierarchical taxonomy category for grouping and cataloging products.",
        synonyms = ["catalog", "department", "classification", "group"]
      ) NO PROPERTIES
      LABEL Category PROPERTIES (CategoryId, CategoryName),

    Books
      DEFAULT LABEL OPTIONS (
        description = "Represents published books available in the catalog.",
        synonyms = ["publication", "novel", "volume", "literature"]
      ) NO PROPERTIES
      LABEL Book PROPERTIES (BookId AS ProductId, ProductPrice)
      LABEL Product PROPERTIES (BookId AS ProductId, ProductPrice),

    ElectronicsItems
      DEFAULT LABEL OPTIONS (
        description = "Represents electronic gadgets, devices, and appliances.",
        synonyms = ["device", "gadget", "appliance", "hardware"]
      ) NO PROPERTIES
      LABEL Electronics PROPERTIES (ElectronicsId AS ProductId, ProductPrice)
      LABEL Product PROPERTIES (ElectronicsId AS ProductId, ProductPrice),

    ClothingItems
      DEFAULT LABEL OPTIONS (
        description = "Represents wearable apparel and garments.",
        synonyms = ["apparel", "garment", "outfit", "attire"]
      ) NO PROPERTIES
      LABEL Clothing PROPERTIES (ClothingId AS ProductId, ProductPrice)
      LABEL Product PROPERTIES (ClothingId AS ProductId, ProductPrice),

    Orders
      DEFAULT LABEL OPTIONS (
        description = "Represents purchase transactions placed by customers.",
        synonyms = ["purchase", "transaction", "checkout", "sale"]
      ) NO PROPERTIES
      LABEL `ORDER` PROPERTIES (OrderId, OrderDate),

    Reviews
      DEFAULT LABEL OPTIONS (
        description = "Represents customer evaluations and ratings submitted for products.",
        synonyms = ["feedback", "rating", "assessment", "testimonial"]
      ) NO PROPERTIES
      LABEL Review PROPERTIES (ReviewId, RatingValue, ReviewText, IsHighRatingReview)
      LABEL HighRatingReview PROPERTIES (ReviewId, RatingValue, ReviewText, IsHighRatingReview)
  )
  EDGE TABLES (
    -- Order Placement: Customer -> Order
    Orders AS CustomerPlacedOrders
      SOURCE KEY (CustomerId) REFERENCES Customers (CustomerId)
      DESTINATION KEY (OrderId) REFERENCES Orders (OrderId)
      DEFAULT LABEL OPTIONS (
        description = "Connects a customer to an order they placed.",
        synonyms = ["places", "creates", "purchases", "submits"]
      ) NO PROPERTIES
      LABEL PLACED_ORDER NO PROPERTIES,

    -- Order Contents (Polymorphic Edge Targets to Concrete Product Subclasses)
    OrderProducts AS OrderContainsBook
      SOURCE KEY (OrderId) REFERENCES Orders (OrderId)
      DESTINATION KEY (ProductId) REFERENCES Books (BookId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates that an order contains a book item.",
        synonyms = ["includes", "contains", "holds", "comprises"]
      ) NO PROPERTIES
      LABEL ORDER_CONTAINS NO PROPERTIES
      LABEL `CONTAINS` NO PROPERTIES,

    OrderProducts AS OrderContainsElectronics
      SOURCE KEY (OrderId) REFERENCES Orders (OrderId)
      DESTINATION KEY (ProductId) REFERENCES ElectronicsItems (ElectronicsId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates that an order contains an electronics item.",
        synonyms = ["includes", "contains", "holds", "comprises"]
      ) NO PROPERTIES
      LABEL ORDER_CONTAINS NO PROPERTIES
      LABEL `CONTAINS` NO PROPERTIES,

    OrderProducts AS OrderContainsClothing
      SOURCE KEY (OrderId) REFERENCES Orders (OrderId)
      DESTINATION KEY (ProductId) REFERENCES ClothingItems (ClothingId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates that an order contains a clothing item.",
        synonyms = ["includes", "contains", "holds", "comprises"]
      ) NO PROPERTIES
      LABEL ORDER_CONTAINS NO PROPERTIES
      LABEL `CONTAINS` NO PROPERTIES,

    -- Product Categorization
    Books AS BookCategory
      SOURCE KEY (BookId) REFERENCES Books (BookId)
      DESTINATION KEY (CategoryId) REFERENCES Categories (CategoryId)
      DEFAULT LABEL OPTIONS (
        description = "Associates a book with its catalog category.",
        synonyms = ["classified", "categorized", "assigned", "grouped"]
      ) NO PROPERTIES
      LABEL HAS_CATEGORY NO PROPERTIES,

    ElectronicsItems AS ElectronicsCategory
      SOURCE KEY (ElectronicsId) REFERENCES ElectronicsItems (ElectronicsId)
      DESTINATION KEY (CategoryId) REFERENCES Categories (CategoryId)
      DEFAULT LABEL OPTIONS (
        description = "Associates an electronics item with its catalog category.",
        synonyms = ["classified", "categorized", "assigned", "grouped"]
      ) NO PROPERTIES
      LABEL HAS_CATEGORY NO PROPERTIES,

    ClothingItems AS ClothingCategory
      SOURCE KEY (ClothingId) REFERENCES ClothingItems (ClothingId)
      DESTINATION KEY (CategoryId) REFERENCES Categories (CategoryId)
      DEFAULT LABEL OPTIONS (
        description = "Associates a clothing item with its catalog category.",
        synonyms = ["classified", "categorized", "assigned", "grouped"]
      ) NO PROPERTIES
      LABEL HAS_CATEGORY NO PROPERTIES,

    -- Category Hierarchy (Transitive and Inverse Relationship)
    Categories AS CategoryHierarchy
      SOURCE KEY (CategoryId) REFERENCES Categories (CategoryId)
      DESTINATION KEY (ParentCategoryId) REFERENCES Categories (CategoryId)
      DEFAULT LABEL OPTIONS (
        description = "Establishes a subcategory link to its parent category in the catalog hierarchy.",
        synonyms = ["belongs", "under", "child", "subsumed"]
      ) NO PROPERTIES
      LABEL SUB_CATEGORY_OF NO PROPERTIES,

    Categories AS ParentCategoryHierarchy
      SOURCE KEY (ParentCategoryId) REFERENCES Categories (CategoryId)
      DESTINATION KEY (CategoryId) REFERENCES Categories (CategoryId)
      DEFAULT LABEL OPTIONS (
        description = "Establishes an inverse parent category link to a child subcategory.",
        synonyms = ["encompasses", "includes", "parents", "expands"]
      ) NO PROPERTIES
      LABEL PARENT_CATEGORY_OF NO PROPERTIES,

    -- Reviews Associations
    Reviews AS ReviewAuthor
      SOURCE KEY (ReviewId) REFERENCES Reviews (ReviewId)
      DESTINATION KEY (CustomerId) REFERENCES Customers (CustomerId)
      DEFAULT LABEL OPTIONS (
        description = "Links a product review to the authoring customer.",
        synonyms = ["authored", "written", "penned", "submitted"]
      ) NO PROPERTIES
      LABEL REVIEWED_BY NO PROPERTIES,

    Reviews AS ReviewTargetBook
      SOURCE KEY (ReviewId) REFERENCES Reviews (ReviewId)
      DESTINATION KEY (ProductId) REFERENCES Books (BookId)
      DEFAULT LABEL OPTIONS (
        description = "Links a review to the reviewed book.",
        synonyms = ["evaluates", "critiques", "assesses", "rates"]
      ) NO PROPERTIES
      LABEL REVIEW_FOR NO PROPERTIES,

    Reviews AS ReviewTargetElectronics
      SOURCE KEY (ReviewId) REFERENCES Reviews (ReviewId)
      DESTINATION KEY (ProductId) REFERENCES ElectronicsItems (ElectronicsId)
      DEFAULT LABEL OPTIONS (
        description = "Links a review to the reviewed electronics item.",
        synonyms = ["evaluates", "critiques", "assesses", "rates"]
      ) NO PROPERTIES
      LABEL REVIEW_FOR NO PROPERTIES,

    Reviews AS ReviewTargetClothing
      SOURCE KEY (ReviewId) REFERENCES Reviews (ReviewId)
      DESTINATION KEY (ProductId) REFERENCES ClothingItems (ClothingId)
      DEFAULT LABEL OPTIONS (
        description = "Links a review to the reviewed clothing item.",
        synonyms = ["evaluates", "critiques", "assesses", "rates"]
      ) NO PROPERTIES
      LABEL REVIEW_FOR NO PROPERTIES,

    -- Symmetric Recommendation Graph (Frequently Bought Together across Product Subclasses)
    ProductRecommendations AS BookFrequentlyBoughtWithBook
      SOURCE KEY (SourceProductId) REFERENCES Books (BookId)
      DESTINATION KEY (TargetProductId) REFERENCES Books (BookId)
      DEFAULT LABEL OPTIONS (
        description = "Represents frequent co-purchasing patterns between pairs of books.",
        synonyms = ["recommended", "paired", "associated", "bundled"]
      ) NO PROPERTIES
      LABEL FREQUENTLY_BOUGHT_WITH NO PROPERTIES,

    ProductRecommendations AS BookFrequentlyBoughtWithElectronics
      SOURCE KEY (SourceProductId) REFERENCES Books (BookId)
      DESTINATION KEY (TargetProductId) REFERENCES ElectronicsItems (ElectronicsId)
      DEFAULT LABEL OPTIONS (
        description = "Represents frequent co-purchasing patterns between books and electronics.",
        synonyms = ["recommended", "paired", "associated", "bundled"]
      ) NO PROPERTIES
      LABEL FREQUENTLY_BOUGHT_WITH NO PROPERTIES,

    ProductRecommendations AS BookFrequentlyBoughtWithClothing
      SOURCE KEY (SourceProductId) REFERENCES Books (BookId)
      DESTINATION KEY (TargetProductId) REFERENCES ClothingItems (ClothingId)
      DEFAULT LABEL OPTIONS (
        description = "Represents frequent co-purchasing patterns between books and clothing.",
        synonyms = ["recommended", "paired", "associated", "bundled"]
      ) NO PROPERTIES
      LABEL FREQUENTLY_BOUGHT_WITH NO PROPERTIES,

    ProductRecommendations AS ElectronicsFrequentlyBoughtWithElectronics
      SOURCE KEY (SourceProductId) REFERENCES ElectronicsItems (ElectronicsId)
      DESTINATION KEY (TargetProductId) REFERENCES ElectronicsItems (ElectronicsId)
      DEFAULT LABEL OPTIONS (
        description = "Represents frequent co-purchasing patterns between pairs of electronics.",
        synonyms = ["recommended", "paired", "associated", "bundled"]
      ) NO PROPERTIES
      LABEL FREQUENTLY_BOUGHT_WITH NO PROPERTIES,

    ProductRecommendations AS ElectronicsFrequentlyBoughtWithClothing
      SOURCE KEY (SourceProductId) REFERENCES ElectronicsItems (ElectronicsId)
      DESTINATION KEY (TargetProductId) REFERENCES ClothingItems (ClothingId)
      DEFAULT LABEL OPTIONS (
        description = "Represents frequent co-purchasing patterns between electronics and clothing.",
        synonyms = ["recommended", "paired", "associated", "bundled"]
      ) NO PROPERTIES
      LABEL FREQUENTLY_BOUGHT_WITH NO PROPERTIES,

    ProductRecommendations AS ClothingFrequentlyBoughtWithClothing
      SOURCE KEY (SourceProductId) REFERENCES ClothingItems (ClothingId)
      DESTINATION KEY (TargetProductId) REFERENCES ClothingItems (ClothingId)
      DEFAULT LABEL OPTIONS (
        description = "Represents frequent co-purchasing patterns between pairs of clothing.",
        synonyms = ["recommended", "paired", "associated", "bundled"]
      ) NO PROPERTIES
      LABEL FREQUENTLY_BOUGHT_WITH NO PROPERTIES
  );