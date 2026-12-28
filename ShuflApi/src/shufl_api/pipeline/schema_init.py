"""Neo4j schema bootstrapper: applies constraints, scalar/fulltext/vector indexes & GraphMetadata."""

from __future__ import annotations

import logging
import re
from pathlib import Path

from neo4j import Driver, GraphDatabase

from shufl_api.config import Settings

logger = logging.getLogger("shufl_api.pipeline.schema_init")


def split_cypher_statements(script_text: str) -> list[str]:
    """Split a `.cypher` file into executable single statements, stripping `//` comments."""
    cleaned_lines: list[str] = []
    for line in script_text.splitlines():
        stripped = line.strip()
        if stripped.startswith("//"):
            continue
        cleaned_lines.append(line)
    joined = "\n".join(cleaned_lines)
    return [stmt.strip() for stmt in joined.split(";") if stmt.strip()]


def render_indexes_cypher(script_text: str, embedding_dimensions: int) -> str:
    """Substitute configured `vector.dimensions` into the vector index DDL."""
    return re.sub(
        r"(`vector\.dimensions`:\s*)\d+",
        rf"\g<1>{embedding_dimensions}",
        script_text,
    )


def apply_schema(driver: Driver, settings: Settings) -> int:
    """Apply `01_constraints.cypher` and `02_indexes.cypher` idempotently and record GraphMetadata."""
    schema_dir: Path = settings.schema_dir
    files = [
        schema_dir / "01_constraints.cypher",
        schema_dir / "02_indexes.cypher",
        schema_dir / "04_v2_constraints_indexes.cypher",
    ]
    executed = 0
    with driver.session(database=settings.neo4j_database) as session:
        for path in files:
            text = path.read_text(encoding="utf-8")
            if path.name == "02_indexes.cypher":
                text = render_indexes_cypher(text, settings.embedding_dimensions)
            for stmt in split_cypher_statements(text):
                session.run(stmt).consume()
                executed += 1
            logger.info("Applied schema file: %s", path.name)

        session.run(
            """
            MERGE (m:GraphMetadata {key: 'singleton'})
            SET m.schemaVersion = 1,
                m.taxonomyVersion = 'v1',
                m.embeddingProvider = $provider,
                m.embeddingModel = $model,
                m.embeddingDimensions = $dims,
                m.updatedAt = datetime()
            """,
            provider=settings.embedding_provider,
            model=settings.embedding_model,
            dims=settings.embedding_dimensions,
        ).consume()

    logger.info("Neo4j schema initialized (%d DDL statements executed).", executed)
    return executed


def init_schema_from_settings(settings: Settings) -> int:
    driver = GraphDatabase.driver(
        settings.neo4j_uri,
        auth=(settings.neo4j_user, settings.neo4j_password),
    )
    try:
        driver.verify_connectivity()
        return apply_schema(driver, settings)
    finally:
        driver.close()
