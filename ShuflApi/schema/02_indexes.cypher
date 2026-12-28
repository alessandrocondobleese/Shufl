// ============================================================================
// ShuflApi Neo4j Knowledge Graph — Scalar, Full-Text & Vector Indexes
// Note: Vector indexes are parameterized by EMBEDDING_DIMENSIONS (default 768)
// and also created/verified programmatically by `shufl-pipeline init-schema`.
// ============================================================================

// Scalar Lookup Indexes
CREATE INDEX card_set_code_idx IF NOT EXISTS
FOR (c:Card) ON (c.setCode);

CREATE INDEX card_color_level_cost_idx IF NOT EXISTS
FOR (c:Card) ON (c.color, c.level, c.cost);

CREATE INDEX card_section_idx IF NOT EXISTS
FOR (c:Card) ON (c.section);

CREATE INDEX card_stats_idx IF NOT EXISTS
FOR (c:Card) ON (c.ap, c.hp);

CREATE INDEX card_has_burst_idx IF NOT EXISTS
FOR (c:Card) ON (c.hasBurst);

CREATE INDEX card_content_hash_idx IF NOT EXISTS
FOR (c:Card) ON (c.contentHash);

CREATE INDEX effect_hash_idx IF NOT EXISTS
FOR (e:Effect) ON (e.effectHash);

CREATE INDEX sync_run_started_idx IF NOT EXISTS
FOR (r:SyncRun) ON (r.startedAt);

// Full-Text Search Index for Exact/Fuzzy Card Resolution in GraphRAG
CREATE FULLTEXT INDEX card_fulltext IF NOT EXISTS
FOR (c:Card) ON EACH [c.code, c.name, c.pilotName, c.rawText];

// Native Vector Indexes (Cosine Similarity, default 768 dims for Gemini multilingual embeddings)
CREATE VECTOR INDEX card_embedding_idx IF NOT EXISTS
FOR (c:Card) ON (c.embedding)
OPTIONS {
  indexConfig: {
    `vector.dimensions`: 768,
    `vector.similarity_function`: 'cosine'
  }
};

CREATE VECTOR INDEX effect_embedding_idx IF NOT EXISTS
FOR (e:Effect) ON (e.embedding)
OPTIONS {
  indexConfig: {
    `vector.dimensions`: 768,
    `vector.similarity_function`: 'cosine'
  }
};
