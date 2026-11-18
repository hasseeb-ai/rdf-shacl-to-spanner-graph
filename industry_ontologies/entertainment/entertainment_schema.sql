-- ============================================================================
-- GOOGLE CLOUD SPANNER RELATIONAL DDL (Table-Per-Concrete-Class Pattern)
-- ============================================================================

-- Concrete Subclass: Movie (inherits from CreativeWork)
CREATE TABLE Movies (
  MovieId STRING(36) NOT NULL,
  Title STRING(MAX),
  ReleaseDate DATE
) PRIMARY KEY (MovieId);

-- Concrete Subclass: TVSeries (inherits from CreativeWork)
CREATE TABLE TVSeriesItems (
  TVSeriesId STRING(36) NOT NULL,
  Title STRING(MAX),
  ReleaseDate DATE
) PRIMARY KEY (TVSeriesId);

-- Concrete Subclass: Actor (inherits from RolePlayer)
CREATE TABLE Actors (
  ActorId STRING(36) NOT NULL,
  Name STRING(MAX)
) PRIMARY KEY (ActorId);

-- Concrete Subclass: Director (inherits from RolePlayer)
CREATE TABLE Directors (
  DirectorId STRING(36) NOT NULL,
  Name STRING(MAX)
) PRIMARY KEY (DirectorId);

-- Edge Table: Actor actedIn Movie (with reified relationship properties)
CREATE TABLE ActorActedInMovies (
  ActorId STRING(36) NOT NULL,
  MovieId STRING(36) NOT NULL,
  CharacterName STRING(MAX),
  BillingOrder INT64,
  CONSTRAINT FK_ActedIn_Actor_Movie FOREIGN KEY (ActorId) REFERENCES Actors (ActorId),
  CONSTRAINT FK_ActedIn_Movie FOREIGN KEY (MovieId) REFERENCES Movies (MovieId)
) PRIMARY KEY (ActorId, MovieId);

-- Edge Table: Actor actedIn TVSeries (with reified relationship properties)
CREATE TABLE ActorActedInTVSeries (
  ActorId STRING(36) NOT NULL,
  TVSeriesId STRING(36) NOT NULL,
  CharacterName STRING(MAX),
  BillingOrder INT64,
  CONSTRAINT FK_ActedIn_Actor_TVSeries FOREIGN KEY (ActorId) REFERENCES Actors (ActorId),
  CONSTRAINT FK_ActedIn_TVSeries FOREIGN KEY (TVSeriesId) REFERENCES TVSeriesItems (TVSeriesId)
) PRIMARY KEY (ActorId, TVSeriesId);

-- Edge Table: Director directed Movie
CREATE TABLE DirectorDirectedMovies (
  DirectorId STRING(36) NOT NULL,
  MovieId STRING(36) NOT NULL,
  CONSTRAINT FK_Directed_Director_Movie FOREIGN KEY (DirectorId) REFERENCES Directors (DirectorId),
  CONSTRAINT FK_Directed_Movie FOREIGN KEY (MovieId) REFERENCES Movies (MovieId)
) PRIMARY KEY (DirectorId, MovieId);

-- Edge Table: Director directed TVSeries
CREATE TABLE DirectorDirectedTVSeries (
  DirectorId STRING(36) NOT NULL,
  TVSeriesId STRING(36) NOT NULL,
  CONSTRAINT FK_Directed_Director_TVSeries FOREIGN KEY (DirectorId) REFERENCES Directors (DirectorId),
  CONSTRAINT FK_Directed_TVSeries FOREIGN KEY (TVSeriesId) REFERENCES TVSeriesItems (TVSeriesId)
) PRIMARY KEY (DirectorId, TVSeriesId);

-- ============================================================================
-- GOOGLE CLOUD SPANNER PROPERTY GRAPH DDL
-- ============================================================================

CREATE OR REPLACE PROPERTY GRAPH EntertainmentGraph
  NODE TABLES (
    -- Movie Node Mapping
    Movies
      DEFAULT LABEL OPTIONS (
        description = "Represents a feature-length film or motion picture creative work.",
        synonyms = ["movie", "film", "motionpicture", "feature", "cinema"]
      ) NO PROPERTIES
      LABEL Movie PROPERTIES (MovieId, Title, ReleaseDate)
      LABEL CreativeWork PROPERTIES (MovieId AS WorkId, Title, ReleaseDate),

    -- TVSeries Node Mapping
    TVSeriesItems
      DEFAULT LABEL OPTIONS (
        description = "Represents a serialized television show or multi-episode broadcast series.",
        synonyms = ["series", "tvseries", "show", "telecast", "broadcast"]
      ) NO PROPERTIES
      LABEL TVSeries PROPERTIES (TVSeriesId, Title, ReleaseDate)
      LABEL CreativeWork PROPERTIES (TVSeriesId AS WorkId, Title, ReleaseDate),

    -- Actor Node Mapping
    Actors
      DEFAULT LABEL OPTIONS (
        description = "Represents a performer or cast member portraying roles in creative works.",
        synonyms = ["actor", "performer", "cast", "star", "artist"]
      ) NO PROPERTIES
      LABEL Actor PROPERTIES (ActorId, Name)
      LABEL RolePlayer PROPERTIES (ActorId AS RolePlayerId, Name),

    -- Director Node Mapping
    Directors
      DEFAULT LABEL OPTIONS (
        description = "Represents a filmmaker or creative lead directing cinematic works.",
        synonyms = ["director", "filmmaker", "creator", "producer", "supervisor"]
      ) NO PROPERTIES
      LABEL Director PROPERTIES (DirectorId, Name)
      LABEL RolePlayer PROPERTIES (DirectorId AS RolePlayerId, Name)
  )
  EDGE TABLES (
    -- Actor actedIn Movie Edge
    ActorActedInMovies
      SOURCE KEY (ActorId) REFERENCES Actors (ActorId)
      DESTINATION KEY (MovieId) REFERENCES Movies (MovieId)
      DEFAULT LABEL OPTIONS (
        description = "Connects an actor to a movie in which they performed a character role.",
        synonyms = ["performed", "starred", "played", "acted", "participated"]
      ) NO PROPERTIES
      LABEL ACTED_IN PROPERTIES (CharacterName, BillingOrder),

    -- Actor actedIn TVSeries Edge
    ActorActedInTVSeries
      SOURCE KEY (ActorId) REFERENCES Actors (ActorId)
      DESTINATION KEY (TVSeriesId) REFERENCES TVSeriesItems (TVSeriesId)
      DEFAULT LABEL OPTIONS (
        description = "Connects an actor to a television series in which they performed a character role.",
        synonyms = ["performed", "starred", "played", "acted", "featured"]
      ) NO PROPERTIES
      LABEL ACTED_IN PROPERTIES (CharacterName, BillingOrder),

    -- Director directed Movie Edge
    DirectorDirectedMovies
      SOURCE KEY (DirectorId) REFERENCES Directors (DirectorId)
      DESTINATION KEY (MovieId) REFERENCES Movies (MovieId)
      DEFAULT LABEL OPTIONS (
        description = "Connects a director to a movie they oversaw and directed.",
        synonyms = ["directed", "guided", "conducted", "produced", "created"]
      ) NO PROPERTIES
      LABEL DIRECTED NO PROPERTIES,

    -- Director directed TVSeries Edge
    DirectorDirectedTVSeries
      SOURCE KEY (DirectorId) REFERENCES Directors (DirectorId)
      DESTINATION KEY (TVSeriesId) REFERENCES TVSeriesItems (TVSeriesId)
      DEFAULT LABEL OPTIONS (
        description = "Connects a director to a television series they oversaw and directed.",
        synonyms = ["directed", "guided", "conducted", "produced", "created"]
      ) NO PROPERTIES
      LABEL DIRECTED NO PROPERTIES
  );