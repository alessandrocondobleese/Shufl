"""Typed application settings loaded from environment variables / `.env`."""

from __future__ import annotations

from functools import lru_cache
from pathlib import Path
from typing import Literal

from pydantic import Field
from pydantic_settings import BaseSettings, SettingsConfigDict

PROJECT_ROOT = Path(__file__).resolve().parents[2]


class Settings(BaseSettings):
    model_config = SettingsConfigDict(
        env_file=PROJECT_ROOT / ".env",
        env_file_encoding="utf-8",
        extra="ignore",
    )

    # Neo4j
    neo4j_uri: str = "bolt://localhost:7687"
    neo4j_user: str = "neo4j"
    neo4j_password: str = "shufl_dev_password"
    neo4j_database: str = "neo4j"

    # Admin API & CORS
    admin_api_key: str = "change_me_local_dev_key"
    cors_origins: str = "*"

    # Provider-agnostic AI
    llm_provider: Literal["gemini", "openai_compat", "anthropic"] = "gemini"
    llm_model: str = "gemini-3.5-flash-lite"

    embedding_provider: Literal["gemini", "openai_compat"] = "gemini"
    embedding_model: str = "gemini-embedding-001"
    embedding_dimensions: int = Field(default=768, ge=64, le=4096)

    gemini_api_key: str = ""
    openai_api_key: str = ""
    openai_base_url: str = "https://api.openai.com/v1"
    anthropic_api_key: str = ""

    # Paths (resolved relative to ShuflApi/ root when not absolute)
    data_dir: Path = Path("data")
    raw_cards_path: Path = Path("data/raw_cards.json")
    catalog_enriched_path: Path = Path("data/catalog_enriched.json")
    images_cache_dir: Path = Path("data/images")
    distillation_cache_path: Path = Path("data/distillation_cache.sqlite")
    golden_set_path: Path = Path("data/golden_set.json")

    def resolve_path(self, path: Path) -> Path:
        return path if path.is_absolute() else (PROJECT_ROOT / path)

    @property
    def resolved_data_dir(self) -> Path:
        return self.resolve_path(self.data_dir)

    @property
    def resolved_raw_cards_path(self) -> Path:
        return self.resolve_path(self.raw_cards_path)

    @property
    def resolved_catalog_enriched_path(self) -> Path:
        return self.resolve_path(self.catalog_enriched_path)

    @property
    def resolved_images_cache_dir(self) -> Path:
        return self.resolve_path(self.images_cache_dir)

    @property
    def resolved_distillation_cache_path(self) -> Path:
        return self.resolve_path(self.distillation_cache_path)

    @property
    def resolved_golden_set_path(self) -> Path:
        return self.resolve_path(self.golden_set_path)

    @property
    def parsed_cors_origins(self) -> list[str]:
        raw = self.cors_origins.strip()
        if not raw or raw == "*":
            return ["*"]
        return [o.strip().rstrip("/") for o in raw.split(",") if o.strip()]

    @property
    def schema_dir(self) -> Path:
        return PROJECT_ROOT / "schema"


@lru_cache(maxsize=1)
def get_settings() -> Settings:
    return Settings()
