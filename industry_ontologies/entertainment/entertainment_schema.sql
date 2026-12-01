-- ============================================================================
-- Physical Relational Schema (GoogleSQL for Cloud Spanner)
-- Pattern: Table-Per-Concrete-Class with Flattened Inheritance Properties
-- ============================================================================

CREATE TABLE Movies (
  MovieId STRING(36) NOT NULL,
  Title STRING(MAX),
  ReleaseDate DATE
) PRIMARY KEY (MovieId);

CREATE TABLE TVSeriesShows (
  TVSeriesId STRING(36) NOT NULL,
  Title STRING(MAX),
  ReleaseDate DATE
) PRIMARY KEY (TVSeriesId);

CREATE TABLE Actors (
  ActorId STRING(36) NOT NULL,
  Name STRING(MAX)
) PRIMARY KEY (ActorId);

CREATE TABLE Directors (
  DirectorId STRING(36) NOT NULL,
  Name STRING(MAX),
  DirectedCreativeWorkId STRING(36) NOT NULL
) PRIMARY KEY (DirectorId);

CREATE TABLE ActorActedIn (
  ActorId STRING(36) NOT NULL,
  CreativeWorkId STRING(36) NOT NULL,
  CharacterName STRING(MAX),
  BillingOrder INT64,
  CONSTRAINT FK_ActorActedIn_Actor FOREIGN KEY (ActorId) REFERENCES Actors (ActorId)
) PRIMARY KEY (ActorId, CreativeWorkId);

-- ============================================================================
-- Logical Property Graph Schema (Spanner Graph DDL)
-- ============================================================================

CREATE OR REPLACE PROPERTY GRAPH EntertainmentGraph
  NODE TABLES (
    Movies
      KEY (MovieId)
      DEFAULT LABEL OPTIONS (
        description = "A feature film or motion picture.",
        synonyms = ["film", "cinema", "motionpicture", "feature"]
      ) NO PROPERTIES
      LABEL Movie PROPERTIES (MovieId, Title, ReleaseDate)
      LABEL CreativeWork PROPERTIES (MovieId AS CreativeWorkId, Title, ReleaseDate),

    TVSeriesShows
      KEY (TVSeriesId)
      DEFAULT LABEL OPTIONS (
        description = "An episodic television series.",
        synonyms = ["show", "series", "program", "television"]
      ) NO PROPERTIES
      LABEL TVSeries PROPERTIES (TVSeriesId, Title, ReleaseDate)
      LABEL CreativeWork PROPERTIES (TVSeriesId AS CreativeWorkId, Title, ReleaseDate),

    Actors
      KEY (ActorId)
      DEFAULT LABEL OPTIONS (
        description = "A performer who portrays a character in a creative work.",
        synonyms = ["performer", "cast", "star", "thespian"]
      ) NO PROPERTIES
      LABEL Actor PROPERTIES (ActorId, Name)
      LABEL RolePlayer PROPERTIES (ActorId AS RolePlayerId, Name),

    Directors
      KEY (DirectorId)
      DEFAULT LABEL OPTIONS (
        description = "A person who directs the creative and dramatic aspects of a creative work.",
        synonyms = ["filmmaker", "helmer", "auteur", "creator"]
      ) NO PROPERTIES
      LABEL Director PROPERTIES (DirectorId, Name)
      LABEL RolePlayer PROPERTIES (DirectorId AS RolePlayerId, Name)
  )
  EDGE TABLES (
    ActorActedIn AS ActorActedInMovie
      KEY (ActorId, CreativeWorkId)
      SOURCE KEY (ActorId) REFERENCES Actors (ActorId)
      DESTINATION KEY (CreativeWorkId) REFERENCES Movies (MovieId)
      DEFAULT LABEL OPTIONS (
        description = "Links an actor to a movie in which they performed.",
        synonyms = ["starred", "performed", "played", "portrayed"]
      ) NO PROPERTIES
      LABEL ACTED_IN PROPERTIES (CharacterName, BillingOrder),

    ActorActedIn AS ActorActedInTVSeries
      KEY (ActorId, CreativeWorkId)
      SOURCE KEY (ActorId) REFERENCES Actors (ActorId)
      DESTINATION KEY (CreativeWorkId) REFERENCES TVSeriesShows (TVSeriesId)
      DEFAULT LABEL OPTIONS (
        description = "Links an actor to a TV series in which they performed.",
        synonyms = ["starred", "performed", "played", "portrayed"]
      ) NO PROPERTIES
      LABEL ACTED_IN PROPERTIES (CharacterName, BillingOrder),

    Directors AS DirectorDirectedMovie
      KEY (DirectorId)
      SOURCE KEY (DirectorId) REFERENCES Directors (DirectorId)
      DESTINATION KEY (DirectedCreativeWorkId) REFERENCES Movies (MovieId)
      DEFAULT LABEL OPTIONS (
        description = "Links a director to a movie they directed.",
        synonyms = ["helmed", "filmed", "created", "produced"]
      ) NO PROPERTIES
      LABEL DIRECTED NO PROPERTIES,

    Directors AS DirectorDirectedTVSeries
      KEY (DirectorId)
      SOURCE KEY (DirectorId) REFERENCES Directors (DirectorId)
      DESTINATION KEY (DirectedCreativeWorkId) REFERENCES TVSeriesShows (TVSeriesId)
      DEFAULT LABEL OPTIONS (
        description = "Links a director to a TV series they directed.",
        synonyms = ["helmed", "filmed", "created", "produced"]
      ) NO PROPERTIES
      LABEL DIRECTED NO PROPERTIES
  );