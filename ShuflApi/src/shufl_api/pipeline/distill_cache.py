"""SQLite incremental cache for LLM effect distillation keyed by (effectHash, promptVersion)."""

from __future__ import annotations

import sqlite3
from datetime import UTC, datetime
from pathlib import Path

from shufl_api.taxonomy.gundam_tcg import DistilledEffectSchema


class DistillationCache:
    def __init__(self, db_path: Path) -> None:
        self._db_path = db_path
        self._db_path.parent.mkdir(parents=True, exist_ok=True)
        self._conn = sqlite3.connect(str(db_path))
        self._conn.execute(
            """
            CREATE TABLE IF NOT EXISTS distilled_effects (
                effect_hash TEXT NOT NULL,
                prompt_version TEXT NOT NULL,
                model_name TEXT NOT NULL,
                payload_json TEXT NOT NULL,
                created_at TEXT NOT NULL,
                PRIMARY KEY (effect_hash, prompt_version)
            )
            """
        )
        self._conn.commit()

    def get(self, effect_hash: str, prompt_version: str) -> tuple[str, DistilledEffectSchema] | None:
        row = self._conn.execute(
            """
            SELECT model_name, payload_json
            FROM distilled_effects
            WHERE effect_hash = ? AND prompt_version = ?
            """,
            (effect_hash, prompt_version),
        ).fetchone()
        if row is None:
            return None
        model_name, payload_json = row
        return model_name, DistilledEffectSchema.model_validate_json(payload_json)

    def put(
        self,
        *,
        effect_hash: str,
        prompt_version: str,
        model_name: str,
        result: DistilledEffectSchema,
    ) -> None:
        self._conn.execute(
            """
            INSERT OR REPLACE INTO distilled_effects
                (effect_hash, prompt_version, model_name, payload_json, created_at)
            VALUES (?, ?, ?, ?, ?)
            """,
            (
                effect_hash,
                prompt_version,
                model_name,
                result.model_dump_json(),
                datetime.now(UTC).isoformat(),
            ),
        )
        self._conn.commit()

    def count(self, prompt_version: str | None = None) -> int:
        if prompt_version:
            row = self._conn.execute(
                "SELECT COUNT(*) FROM distilled_effects WHERE prompt_version = ?",
                (prompt_version,),
            ).fetchone()
        else:
            row = self._conn.execute("SELECT COUNT(*) FROM distilled_effects").fetchone()
        return int(row[0]) if row else 0

    def close(self) -> None:
        self._conn.close()
