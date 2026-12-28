"""Zero-cost embedding migration tool: copy Card & Effect vectors from local Neo4j to AuraDB."""

from __future__ import annotations

import logging
from dataclasses import dataclass

from neo4j import GraphDatabase

logger = logging.getLogger("shufl_api.pipeline.migrate_aura")


@dataclass
class TransferStats:
    cards_transferred: int
    effects_transferred: int


def transfer_embeddings(
    *,
    source_uri: str,
    source_user: str,
    source_password: str,
    source_database: str,
    target_uri: str,
    target_user: str,
    target_password: str,
    target_database: str,
) -> TransferStats:
    """
    Copy existing `embedding`, `embeddingModel`, and `embeddingHash` properties from a source
    Neo4j instance (e.g. local Docker) into a target Neo4j instance (e.g. AuraDB `neo4j+s://`)
    without re-calling the Gemini/OpenAI Embeddings API ($0 cost, 0 quota used).
    """
    src = GraphDatabase.driver(source_uri, auth=(source_user, source_password))
    dst = GraphDatabase.driver(target_uri, auth=(target_user, target_password))
    try:
        src.verify_connectivity()
        dst.verify_connectivity()

        with src.session(database=source_database) as s_sess:
            card_rows = [
                dict(r)
                for r in s_sess.run(
                    """
                    MATCH (c:Card)
                    WHERE c.embedding IS NOT NULL
                    RETURN c.code AS id, c.embedding AS vec,
                           c.embeddingModel AS model, c.embeddingHash AS hash
                    """
                )
            ]
            eff_rows = [
                dict(r)
                for r in s_sess.run(
                    """
                    MATCH (e:Effect)
                    WHERE e.embedding IS NOT NULL
                    RETURN e.id AS id, e.embedding AS vec,
                           e.embeddingModel AS model, e.embeddingHash AS hash
                    """
                )
            ]

        logger.info(
            "Found %d embedded cards and %d embedded effects in source Neo4j.",
            len(card_rows),
            len(eff_rows),
        )

        with dst.session(database=target_database) as d_sess:
            for start in range(0, len(card_rows), 200):
                d_sess.run(
                    """
                    UNWIND $rows AS row
                    MATCH (c:Card {code: row.id})
                    SET c.embedding = row.vec,
                        c.embeddingModel = row.model,
                        c.embeddingHash = row.hash
                    """,
                    rows=card_rows[start : start + 200],
                ).consume()

            for start in range(0, len(eff_rows), 200):
                d_sess.run(
                    """
                    UNWIND $rows AS row
                    MATCH (e:Effect {id: row.id})
                    SET e.embedding = row.vec,
                        e.embeddingModel = row.model,
                        e.embeddingHash = row.hash
                    """,
                    rows=eff_rows[start : start + 200],
                ).consume()

        logger.info(
            "Transferred %d card embeddings and %d effect embeddings to target Neo4j.",
            len(card_rows),
            len(eff_rows),
        )
        return TransferStats(
            cards_transferred=len(card_rows),
            effects_transferred=len(eff_rows),
        )
    finally:
        src.close()
        dst.close()
