// ============================================================================
// ShuflApi Neo4j Knowledge Graph — Stage 1 Constraints (v1 + v2/v3 ready)
// Idempotent (IF NOT EXISTS). Compatible with Neo4j 5.x & AuraDB.
// ============================================================================

// Core Catalog Entities (v1)
CREATE CONSTRAINT card_code_unique IF NOT EXISTS
FOR (c:Card) REQUIRE c.code IS UNIQUE;

CREATE CONSTRAINT card_variant_id_unique IF NOT EXISTS
FOR (v:CardVariant) REQUIRE v.id IS UNIQUE;

CREATE CONSTRAINT set_code_unique IF NOT EXISTS
FOR (s:Set) REQUIRE s.code IS UNIQUE;

CREATE CONSTRAINT series_name_unique IF NOT EXISTS
FOR (sr:Series) REQUIRE sr.name IS UNIQUE;

CREATE CONSTRAINT product_name_unique IF NOT EXISTS
FOR (p:Product) REQUIRE p.name IS UNIQUE;

CREATE CONSTRAINT color_name_unique IF NOT EXISTS
FOR (col:Color) REQUIRE col.name IS UNIQUE;

CREATE CONSTRAINT trait_name_unique IF NOT EXISTS
FOR (t:Trait) REQUIRE t.name IS UNIQUE;

CREATE CONSTRAINT zone_name_unique IF NOT EXISTS
FOR (z:Zone) REQUIRE z.name IS UNIQUE;

CREATE CONSTRAINT keyword_name_unique IF NOT EXISTS
FOR (k:Keyword) REQUIRE k.name IS UNIQUE;

CREATE CONSTRAINT pilot_identity_norm_unique IF NOT EXISTS
FOR (pi:PilotIdentity) REQUIRE pi.normalizedName IS UNIQUE;

// Semantic & Distilled Knowledge Entities (v1)
CREATE CONSTRAINT effect_id_unique IF NOT EXISTS
FOR (e:Effect) REQUIRE e.id IS UNIQUE;

CREATE CONSTRAINT trigger_name_unique IF NOT EXISTS
FOR (tr:Trigger) REQUIRE tr.name IS UNIQUE;

CREATE CONSTRAINT mechanic_code_unique IF NOT EXISTS
FOR (m:Mechanic) REQUIRE m.code IS UNIQUE;

CREATE CONSTRAINT gamestate_code_unique IF NOT EXISTS
FOR (gs:GameState) REQUIRE gs.code IS UNIQUE;

// Operational & Pipeline Metadata
CREATE CONSTRAINT sync_run_id_unique IF NOT EXISTS
FOR (r:SyncRun) REQUIRE r.runId IS UNIQUE;

CREATE CONSTRAINT graph_metadata_key_unique IF NOT EXISTS
FOR (gm:GraphMetadata) REQUIRE gm.key IS UNIQUE;
