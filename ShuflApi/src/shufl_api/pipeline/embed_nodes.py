"""Stage 4a: Delta-aware, checkpointed multilingual embeddings for `:Card` and `:Effect` in Neo4j."""

from __future__ import annotations

import asyncio
import logging
from dataclasses import dataclass

from neo4j import Driver, GraphDatabase

from shufl_api.config import Settings
from shufl_api.providers.base import EmbeddingProvider
from shufl_api.providers.factory import create_embedding_provider

logger = logging.getLogger("shufl_api.pipeline.embed")


@dataclass
class EmbeddingStats:
    cards_embedded: int
    effects_embedded: int
    model_name: str
    dimensions: int


async def embed_graph_nodes(
    driver: Driver,
    settings: Settings,
    provider: EmbeddingProvider,
    *,
    force_all: bool = False,
    chunk_size: int = 40,
    delay_seconds: float = 0.0,
    limit: int | None = None,
    set_code_filter: str | None = None,
) -> EmbeddingStats:
    """
    Embed `:Card` and `:Effect` nodes whose embedding is missing or stale.
    Writes each chunk immediately to Neo4j so interrupted runs resume cleanly with zero lost work.
    """
    model_name = provider.model_name
    dims = provider.dimensions
    eff_chunk = max(1, min(chunk_size, 100))

    with driver.session(database=settings.neo4j_database) as session:
        card_query = """
            MATCH (c:Card)
            WHERE ($setCode IS NULL OR c.setCode = $setCode)
              AND (
                $forceAll
                OR c.embedding IS NULL
                OR c.embeddingModel <> $model
                OR c.embeddingHash <> c.contentHash
              )
            RETURN c.code AS id, c.rawText AS text, c.contentHash AS hash
            ORDER BY c.code
        """
        card_rows = [
            dict(r)
            for r in session.run(
                card_query,
                forceAll=force_all,
                model=model_name,
                setCode=set_code_filter,
            )
        ]

        eff_query = """
            MATCH (c:Card)-[:HAS_EFFECT]->(e:Effect)
            WHERE ($setCode IS NULL OR c.setCode = $setCode)
              AND (
                $forceAll
                OR e.embedding IS NULL
                OR e.embeddingModel <> $model
                OR e.embeddingHash <> e.effectHash
              )
            RETURN e.id AS id,
                   e.effectHash AS hash,
                   '[' + c.code + '] ' + c.name + ' (' + coalesce(c.color, 'Colorless') + ', Lv.' +
                   toString(c.level) + ', Cost ' + toString(c.cost) + '): ' +
                   e.rawDescription +
                   CASE WHEN e.summary IS NOT NULL THEN ' | Summary: ' + e.summary ELSE '' END AS text
            ORDER BY e.id
        """
        eff_rows = [
            dict(r)
            for r in session.run(
                eff_query,
                forceAll=force_all,
                model=model_name,
                setCode=set_code_filter,
            )
        ]

    if limit is not None:
        card_rows = card_rows[:limit]
        eff_rows = eff_rows[:limit]

    logger.info(
        "Embedding delta: %d cards, %d effects (provider=%s, dims=%d, chunk=%d)",
        len(card_rows),
        len(eff_rows),
        model_name,
        dims,
        eff_chunk,
    )

    cards_done = 0
    for start in range(0, len(card_rows), eff_chunk):
        batch = card_rows[start : start + eff_chunk]
        vectors = await provider.embed_texts(
            [r["text"] for r in batch],
            task_type="RETRIEVAL_DOCUMENT",
        )
        updates = [
            {"id": row["id"], "hash": row["hash"], "vec": vec, "model": model_name}
            for row, vec in zip(batch, vectors, strict=True)
        ]
        with driver.session(database=settings.neo4j_database) as session:
            session.run(
                """
                UNWIND $rows AS row
                MATCH (c:Card {code: row.id})
                SET c.embedding = row.vec,
                    c.embeddingModel = row.model,
                    c.embeddingHash = row.hash
                """,
                rows=updates,
            ).consume()
        cards_done += len(updates)
        logger.info("Embedded cards: %d/%d", cards_done, len(card_rows))
        if delay_seconds > 0 and cards_done < len(card_rows):
            await asyncio.sleep(delay_seconds)

    effects_done = 0
    for start in range(0, len(eff_rows), eff_chunk):
        batch = eff_rows[start : start + eff_chunk]
        if delay_seconds > 0 and (start > 0 or cards_done > 0):
            await asyncio.sleep(delay_seconds)
        vectors = await provider.embed_texts(
            [r["text"] for r in batch],
            task_type="RETRIEVAL_DOCUMENT",
        )
        updates = [
            {"id": row["id"], "hash": row["hash"], "vec": vec, "model": model_name}
            for row, vec in zip(batch, vectors, strict=True)
        ]
        with driver.session(database=settings.neo4j_database) as session:
            session.run(
                """
                UNWIND $rows AS row
                MATCH (e:Effect {id: row.id})
                SET e.embedding = row.vec,
                    e.embeddingModel = row.model,
                    e.embeddingHash = row.hash
                """,
                rows=updates,
            ).consume()
        effects_done += len(updates)
        logger.info("Embedded effects: %d/%d", effects_done, len(eff_rows))

    with driver.session(database=settings.neo4j_database) as session:
        session.run(
            """
            MERGE (m:GraphMetadata {key: 'singleton'})
            SET m.embeddingProvider = $provider,
                m.embeddingModel = $model,
                m.embeddingDimensions = $dims,
                m.lastEmbeddedAt = datetime()
            """,
            provider=settings.embedding_provider,
            model=model_name,
            dims=dims,
        ).consume()

    logger.info(
        "Embedded %d cards and %d effects into Neo4j vector indexes.",
        cards_done,
        effects_done,
    )
    return EmbeddingStats(
        cards_embedded=cards_done,
        effects_embedded=effects_done,
        model_name=model_name,
        dimensions=dims,
    )


async def run_embedding_stage(
    settings: Settings,
    *,
    force_all: bool = False,
    chunk_size: int = 40,
    delay_seconds: float = 0.0,
    limit: int | None = None,
    set_code_filter: str | None = None,
) -> EmbeddingStats:
    provider = create_embedding_provider(settings)
    driver = GraphDatabase.driver(
        settings.neo4j_uri,
        auth=(settings.neo4j_user, settings.neo4j_password),
    )
    try:
        driver.verify_connectivity()
        return await embed_graph_nodes(
            driver,
            settings,
            provider,
            force_all=force_all,
            chunk_size=chunk_size,
            delay_seconds=delay_seconds,
            limit=limit,
            set_code_filter=set_code_filter,
        )
    finally:
        driver.close()
        await provider.aclose()
