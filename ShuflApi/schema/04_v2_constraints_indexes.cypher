// ============================================================================
// ShuflApi Neo4j Knowledge Graph — Layer v2 Constraints & Indexes
// Decks, Deduplicated DeckLists, Formats, Archetypes, Tournaments & Telemetry.
// Idempotent (IF NOT EXISTS). Compatible with Neo4j 5.x & AuraDB.
// ============================================================================

CREATE CONSTRAINT format_code_unique IF NOT EXISTS
FOR (f:Format) REQUIRE f.code IS UNIQUE;

CREATE CONSTRAINT player_id_unique IF NOT EXISTS
FOR (p:Player) REQUIRE p.playerId IS UNIQUE;

CREATE CONSTRAINT deck_id_unique IF NOT EXISTS
FOR (d:Deck) REQUIRE d.deckId IS UNIQUE;

CREATE CONSTRAINT deck_version_id_unique IF NOT EXISTS
FOR (dv:DeckVersion) REQUIRE dv.versionId IS UNIQUE;

CREATE CONSTRAINT deck_list_signature_unique IF NOT EXISTS
FOR (dl:DeckList) REQUIRE dl.signature IS UNIQUE;

CREATE CONSTRAINT archetype_slug_unique IF NOT EXISTS
FOR (a:Archetype) REQUIRE a.slug IS UNIQUE;

CREATE CONSTRAINT tournament_id_unique IF NOT EXISTS
FOR (t:Tournament) REQUIRE t.tournamentId IS UNIQUE;

CREATE CONSTRAINT match_session_id_unique IF NOT EXISTS
FOR (ms:MatchSession) REQUIRE ms.sessionId IS UNIQUE;

CREATE CONSTRAINT match_id_unique IF NOT EXISTS
FOR (m:Match) REQUIRE m.matchId IS UNIQUE;

// Scalar Lookup Indexes for Competitive Meta & Telemetry Aggregations
CREATE INDEX deck_list_legal_format_idx IF NOT EXISTS
FOR (dl:DeckList) ON (dl.isLegal, dl.formatCode);

CREATE INDEX deck_visibility_source_idx IF NOT EXISTS
FOR (d:Deck) ON (d.visibility, d.source);

CREATE INDEX archetype_format_playstyle_idx IF NOT EXISTS
FOR (a:Archetype) ON (a.formatCode, a.playstyle);

CREATE INDEX tournament_date_tier_idx IF NOT EXISTS
FOR (t:Tournament) ON (t.date, t.tier);

CREATE INDEX match_meta_filter_idx IF NOT EXISTS
FOR (m:Match) ON (m.isRulesDispute, m.shareForMeta, m.outcome, m.turnOrder);
