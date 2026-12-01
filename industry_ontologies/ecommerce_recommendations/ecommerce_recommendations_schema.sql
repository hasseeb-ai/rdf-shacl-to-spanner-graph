-- ============================================================================
-- Google Cloud Spanner Relational Schema (Table-Per-Concrete-Class)
-- ============================================================================

CREATE TABLE Categories (
  CategoryId STRING(36) NOT NULL,
  CategoryName STRING(MAX),
  SubCategoryOfCategoryId STRING(36),
  CONSTRAINT FK_Categories_SubCategoryOf FOREIGN KEY (SubCategoryOfCategoryId) REFERENCES Categories (CategoryId)
) PRIMARY KEY (CategoryId);

CREATE TABLE Orders (
  OrderId STRING(36) NOT NULL,
  OrderDate TIMESTAMP,
  OrderContainsProductId STRING(36) NOT NULL
) PRIMARY KEY (OrderId);

CREATE TABLE Customers (
  UserId STRING(36) NOT NULL,
  UserName STRING(MAX),
  PlacedOrderId STRING(36) NOT NULL,
  CONSTRAINT FK_Customers_PlacedOrder FOREIGN KEY (PlacedOrderId) REFERENCES Orders (OrderId)
) PRIMARY KEY (UserId);

CREATE TABLE Merchants (
  UserId STRING(36) NOT NULL,
  UserName STRING(MAX)
) PRIMARY KEY (UserId);

CREATE TABLE Books (
  ProductId STRING(36) NOT NULL,
  ProductPrice NUMERIC,
  CategoryId STRING(36),
  FrequentlyBoughtWithProductId STRING(36),
  CONSTRAINT FK_Books_Category FOREIGN KEY (CategoryId) REFERENCES Categories (CategoryId)
) PRIMARY KEY (ProductId);

CREATE TABLE ElectronicsItems (
  ProductId STRING(36) NOT NULL,
  ProductPrice NUMERIC,
  CategoryId STRING(36),
  FrequentlyBoughtWithProductId STRING(36),
  CONSTRAINT FK_ElectronicsItems_Category FOREIGN KEY (CategoryId) REFERENCES Categories (CategoryId)
) PRIMARY KEY (ProductId);

CREATE TABLE ClothingItems (
  ProductId STRING(36) NOT NULL,
  ProductPrice NUMERIC,
  CategoryId STRING(36),
  FrequentlyBoughtWithProductId STRING(36),
  CONSTRAINT FK_ClothingItems_Category FOREIGN KEY (CategoryId) REFERENCES Categories (CategoryId)
) PRIMARY KEY (ProductId);

CREATE TABLE Reviews (
  ReviewId STRING(36) NOT NULL,
  RatingValue INT64,
  ReviewText STRING(MAX),
  IsHighRatingReview BOOL AS (RatingValue >= 4) STORED,
  ReviewedByCustomerId STRING(36),
  ReviewForProductId STRING(36),
  CONSTRAINT FK_Reviews_Customer FOREIGN KEY (ReviewedByCustomerId) REFERENCES Customers (UserId)
) PRIMARY KEY (ReviewId);

-- ============================================================================
-- Google Cloud Spanner Property Graph Schema
-- ============================================================================

CREATE OR REPLACE PROPERTY GRAPH EcommerceGraph
  NODE TABLES (
    Customers
      KEY (UserId)
      DEFAULT LABEL OPTIONS (
        description = "A customer user who places orders and writes product reviews.",
        synonyms = ["buyer", "shopper", "client", "consumer"]
      ) NO PROPERTIES
      LABEL Customer PROPERTIES (UserId, UserName, PlacedOrderId)
      LABEL User PROPERTIES (UserId, UserName),

    Merchants
      KEY (UserId)
      DEFAULT LABEL OPTIONS (
        description = "A merchant user on the e-commerce platform.",
        synonyms = ["seller", "vendor", "retailer", "store"]
      ) NO PROPERTIES
      LABEL Merchant PROPERTIES (UserId, UserName)
      LABEL User PROPERTIES (UserId, UserName),

    Books
      KEY (ProductId)
      DEFAULT LABEL OPTIONS (
        description = "A book product available for purchase.",
        synonyms = ["book", "publication", "volume", "text"]
      ) NO PROPERTIES
      LABEL Book PROPERTIES (ProductId, ProductPrice, CategoryId)
      LABEL Product PROPERTIES (ProductId, ProductPrice, CategoryId),

    ElectronicsItems
      KEY (ProductId)
      DEFAULT LABEL OPTIONS (
        description = "An electronics product available for purchase.",
        synonyms = ["device", "gadget", "hardware", "appliance"]
      ) NO PROPERTIES
      LABEL Electronics PROPERTIES (ProductId, ProductPrice, CategoryId)
      LABEL Product PROPERTIES (ProductId, ProductPrice, CategoryId),

    ClothingItems
      KEY (ProductId)
      DEFAULT LABEL OPTIONS (
        description = "A clothing or apparel product available for purchase.",
        synonyms = ["apparel", "garment", "attire", "wear"]
      ) NO PROPERTIES
      LABEL Clothing PROPERTIES (ProductId, ProductPrice, CategoryId)
      LABEL Product PROPERTIES (ProductId, ProductPrice, CategoryId),

    Orders
      KEY (OrderId)
      DEFAULT LABEL OPTIONS (
        description = "An e-commerce order placed by a customer containing products.",
        synonyms = ["purchase", "transaction", "checkout", "basket"]
      ) NO PROPERTIES
      LABEL `Order` PROPERTIES (OrderId, OrderDate, OrderContainsProductId),

    Reviews
      KEY (ReviewId)
      DEFAULT LABEL OPTIONS (
        description = "A customer review and rating for a product.",
        synonyms = ["feedback", "rating", "critique", "comment"]
      ) NO PROPERTIES
      LABEL Review PROPERTIES (ReviewId, RatingValue, ReviewText, IsHighRatingReview),

    Categories
      KEY (CategoryId)
      DEFAULT LABEL OPTIONS (
        description = "A hierarchical product category.",
        synonyms = ["department", "classification", "group", "section"]
      ) NO PROPERTIES
      LABEL Category PROPERTIES (CategoryId, CategoryName)
  )
  EDGE TABLES (
    Customers AS CustomerPlacedOrder
      KEY (UserId)
      SOURCE KEY (UserId) REFERENCES Customers (UserId)
      DESTINATION KEY (PlacedOrderId) REFERENCES Orders (OrderId)
      DEFAULT LABEL OPTIONS (
        description = "Links a customer to an order they placed.",
        synonyms = ["ordered", "purchased", "submitted", "bought"]
      ) NO PROPERTIES
      LABEL PLACED_ORDER NO PROPERTIES,

    Orders AS OrderContainsBook
      KEY (OrderId)
      SOURCE KEY (OrderId) REFERENCES Orders (OrderId)
      DESTINATION KEY (OrderContainsProductId) REFERENCES Books (ProductId)
      DEFAULT LABEL OPTIONS (
        description = "Links an order to a book product it contains.",
        synonyms = ["includes", "contains", "has", "holds"]
      ) NO PROPERTIES
      LABEL ORDER_CONTAINS NO PROPERTIES,

    Orders AS OrderContainsElectronics
      KEY (OrderId)
      SOURCE KEY (OrderId) REFERENCES Orders (OrderId)
      DESTINATION KEY (OrderContainsProductId) REFERENCES ElectronicsItems (ProductId)
      DEFAULT LABEL OPTIONS (
        description = "Links an order to an electronics product it contains.",
        synonyms = ["includes", "contains", "has", "holds"]
      ) NO PROPERTIES
      LABEL ORDER_CONTAINS NO PROPERTIES,

    Orders AS OrderContainsClothing
      KEY (OrderId)
      SOURCE KEY (OrderId) REFERENCES Orders (OrderId)
      DESTINATION KEY (OrderContainsProductId) REFERENCES ClothingItems (ProductId)
      DEFAULT LABEL OPTIONS (
        description = "Links an order to a clothing product it contains.",
        synonyms = ["includes", "contains", "has", "holds"]
      ) NO PROPERTIES
      LABEL ORDER_CONTAINS NO PROPERTIES,

    Reviews AS ReviewReviewedBy
      KEY (ReviewId)
      SOURCE KEY (ReviewId) REFERENCES Reviews (ReviewId)
      DESTINATION KEY (ReviewedByCustomerId) REFERENCES Customers (UserId)
      DEFAULT LABEL OPTIONS (
        description = "Links a review to the customer who authored it.",
        synonyms = ["authored", "written", "submitted", "posted"]
      ) NO PROPERTIES
      LABEL REVIEWED_BY NO PROPERTIES,

    Reviews AS ReviewForBook
      KEY (ReviewId)
      SOURCE KEY (ReviewId) REFERENCES Reviews (ReviewId)
      DESTINATION KEY (ReviewForProductId) REFERENCES Books (ProductId)
      DEFAULT LABEL OPTIONS (
        description = "Links a review to the book product being reviewed.",
        synonyms = ["evaluates", "rates", "assesses", "covers"]
      ) NO PROPERTIES
      LABEL REVIEW_FOR NO PROPERTIES,

    Reviews AS ReviewForElectronics
      KEY (ReviewId)
      SOURCE KEY (ReviewId) REFERENCES Reviews (ReviewId)
      DESTINATION KEY (ReviewForProductId) REFERENCES ElectronicsItems (ProductId)
      DEFAULT LABEL OPTIONS (
        description = "Links a review to the electronics product being reviewed.",
        synonyms = ["evaluates", "rates", "assesses", "covers"]
      ) NO PROPERTIES
      LABEL REVIEW_FOR NO PROPERTIES,

    Reviews AS ReviewForClothing
      KEY (ReviewId)
      SOURCE KEY (ReviewId) REFERENCES Reviews (ReviewId)
      DESTINATION KEY (ReviewForProductId) REFERENCES ClothingItems (ProductId)
      DEFAULT LABEL OPTIONS (
        description = "Links a review to the clothing product being reviewed.",
        synonyms = ["evaluates", "rates", "assesses", "covers"]
      ) NO PROPERTIES
      LABEL REVIEW_FOR NO PROPERTIES,

    Books AS BookHasCategory
      KEY (ProductId)
      SOURCE KEY (ProductId) REFERENCES Books (ProductId)
      DESTINATION KEY (CategoryId) REFERENCES Categories (CategoryId)
      DEFAULT LABEL OPTIONS (
        description = "Assigns a book product to its category.",
        synonyms = ["categorized", "classified", "grouped", "tagged"]
      ) NO PROPERTIES
      LABEL HAS_CATEGORY NO PROPERTIES,

    ElectronicsItems AS ElectronicsHasCategory
      KEY (ProductId)
      SOURCE KEY (ProductId) REFERENCES ElectronicsItems (ProductId)
      DESTINATION KEY (CategoryId) REFERENCES Categories (CategoryId)
      DEFAULT LABEL OPTIONS (
        description = "Assigns an electronics product to its category.",
        synonyms = ["categorized", "classified", "grouped", "tagged"]
      ) NO PROPERTIES
      LABEL HAS_CATEGORY NO PROPERTIES,

    ClothingItems AS ClothingHasCategory
      KEY (ProductId)
      SOURCE KEY (ProductId) REFERENCES ClothingItems (ProductId)
      DESTINATION KEY (CategoryId) REFERENCES Categories (CategoryId)
      DEFAULT LABEL OPTIONS (
        description = "Assigns a clothing product to its category.",
        synonyms = ["categorized", "classified", "grouped", "tagged"]
      ) NO PROPERTIES
      LABEL HAS_CATEGORY NO PROPERTIES,

    Categories AS CategorySubCategoryOf
      KEY (CategoryId)
      SOURCE KEY (CategoryId) REFERENCES Categories (CategoryId)
      DESTINATION KEY (SubCategoryOfCategoryId) REFERENCES Categories (CategoryId)
      DEFAULT LABEL OPTIONS (
        description = "Links a subcategory to its parent category.",
        synonyms = ["child", "under", "belongs", "nested"]
      ) NO PROPERTIES
      LABEL SUB_CATEGORY_OF NO PROPERTIES,

    Categories AS CategoryParentCategoryOf
      KEY (CategoryId)
      SOURCE KEY (SubCategoryOfCategoryId) REFERENCES Categories (CategoryId)
      DESTINATION KEY (CategoryId) REFERENCES Categories (CategoryId)
      DEFAULT LABEL OPTIONS (
        description = "Links a parent category to its subcategory.",
        synonyms = ["parent", "contains", "encompasses", "owns"]
      ) NO PROPERTIES
      LABEL PARENT_CATEGORY_OF NO PROPERTIES,

    Books AS BookFrequentlyBoughtWithBook
      KEY (ProductId)
      SOURCE KEY (ProductId) REFERENCES Books (ProductId)
      DESTINATION KEY (FrequentlyBoughtWithProductId) REFERENCES Books (ProductId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates a book frequently bought together with another book.",
        synonyms = ["recommended", "paired", "bundled", "related"]
      ) NO PROPERTIES
      LABEL FREQUENTLY_BOUGHT_WITH NO PROPERTIES,

    Books AS BookFrequentlyBoughtWithElectronics
      KEY (ProductId)
      SOURCE KEY (ProductId) REFERENCES Books (ProductId)
      DESTINATION KEY (FrequentlyBoughtWithProductId) REFERENCES ElectronicsItems (ProductId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates a book frequently bought together with an electronics item.",
        synonyms = ["recommended", "paired", "bundled", "related"]
      ) NO PROPERTIES
      LABEL FREQUENTLY_BOUGHT_WITH NO PROPERTIES,

    Books AS BookFrequentlyBoughtWithClothing
      KEY (ProductId)
      SOURCE KEY (ProductId) REFERENCES Books (ProductId)
      DESTINATION KEY (FrequentlyBoughtWithProductId) REFERENCES ClothingItems (ProductId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates a book frequently bought together with a clothing item.",
        synonyms = ["recommended", "paired", "bundled", "related"]
      ) NO PROPERTIES
      LABEL FREQUENTLY_BOUGHT_WITH NO PROPERTIES,

    ElectronicsItems AS ElectronicsFrequentlyBoughtWithBook
      KEY (ProductId)
      SOURCE KEY (ProductId) REFERENCES ElectronicsItems (ProductId)
      DESTINATION KEY (FrequentlyBoughtWithProductId) REFERENCES Books (ProductId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates an electronics item frequently bought together with a book.",
        synonyms = ["recommended", "paired", "bundled", "related"]
      ) NO PROPERTIES
      LABEL FREQUENTLY_BOUGHT_WITH NO PROPERTIES,

    ElectronicsItems AS ElectronicsFrequentlyBoughtWithElectronics
      KEY (ProductId)
      SOURCE KEY (ProductId) REFERENCES ElectronicsItems (ProductId)
      DESTINATION KEY (FrequentlyBoughtWithProductId) REFERENCES ElectronicsItems (ProductId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates an electronics item frequently bought together with another electronics item.",
        synonyms = ["recommended", "paired", "bundled", "related"]
      ) NO PROPERTIES
      LABEL FREQUENTLY_BOUGHT_WITH NO PROPERTIES,

    ElectronicsItems AS ElectronicsFrequentlyBoughtWithClothing
      KEY (ProductId)
      SOURCE KEY (ProductId) REFERENCES ElectronicsItems (ProductId)
      DESTINATION KEY (FrequentlyBoughtWithProductId) REFERENCES ClothingItems (ProductId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates an electronics item frequently bought together with a clothing item.",
        synonyms = ["recommended", "paired", "bundled", "related"]
      ) NO PROPERTIES
      LABEL FREQUENTLY_BOUGHT_WITH NO PROPERTIES,

    ClothingItems AS ClothingFrequentlyBoughtWithBook
      KEY (ProductId)
      SOURCE KEY (ProductId) REFERENCES ClothingItems (ProductId)
      DESTINATION KEY (FrequentlyBoughtWithProductId) REFERENCES Books (ProductId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates a clothing item frequently bought together with a book.",
        synonyms = ["recommended", "paired", "bundled", "related"]
      ) NO PROPERTIES
      LABEL FREQUENTLY_BOUGHT_WITH NO PROPERTIES,

    ClothingItems AS ClothingFrequentlyBoughtWithElectronics
      KEY (ProductId)
      SOURCE KEY (ProductId) REFERENCES ClothingItems (ProductId)
      DESTINATION KEY (FrequentlyBoughtWithProductId) REFERENCES ElectronicsItems (ProductId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates a clothing item frequently bought together with an electronics item.",
        synonyms = ["recommended", "paired", "bundled", "related"]
      ) NO PROPERTIES
      LABEL FREQUENTLY_BOUGHT_WITH NO PROPERTIES,

    ClothingItems AS ClothingFrequentlyBoughtWithClothing
      KEY (ProductId)
      SOURCE KEY (ProductId) REFERENCES ClothingItems (ProductId)
      DESTINATION KEY (FrequentlyBoughtWithProductId) REFERENCES ClothingItems (ProductId)
      DEFAULT LABEL OPTIONS (
        description = "Indicates a clothing item frequently bought together with another clothing item.",
        synonyms = ["recommended", "paired", "bundled", "related"]
      ) NO PROPERTIES
      LABEL FREQUENTLY_BOUGHT_WITH NO PROPERTIES
  );