"""Factory helpers selecting the active LLM and Embedding providers from Settings."""

from __future__ import annotations

from shufl_api.config import Settings
from shufl_api.providers.anthropic import AnthropicLLMProvider
from shufl_api.providers.base import EmbeddingProvider, LLMProvider
from shufl_api.providers.gemini import GeminiEmbeddingProvider, GeminiLLMProvider
from shufl_api.providers.openai_compat import (
    OpenAICompatEmbeddingProvider,
    OpenAICompatLLMProvider,
)


def create_llm_provider(settings: Settings) -> LLMProvider:
    if settings.llm_provider == "gemini":
        return GeminiLLMProvider(api_key=settings.gemini_api_key, model=settings.llm_model)
    if settings.llm_provider == "openai_compat":
        return OpenAICompatLLMProvider(
            api_key=settings.openai_api_key,
            base_url=settings.openai_base_url,
            model=settings.llm_model,
        )
    if settings.llm_provider == "anthropic":
        return AnthropicLLMProvider(api_key=settings.anthropic_api_key, model=settings.llm_model)
    raise ValueError(f"Unsupported LLM_PROVIDER: {settings.llm_provider}")


def create_embedding_provider(settings: Settings) -> EmbeddingProvider:
    if settings.embedding_provider == "gemini":
        return GeminiEmbeddingProvider(
            api_key=settings.gemini_api_key,
            model=settings.embedding_model,
            dimensions=settings.embedding_dimensions,
        )
    if settings.embedding_provider == "openai_compat":
        return OpenAICompatEmbeddingProvider(
            api_key=settings.openai_api_key,
            base_url=settings.openai_base_url,
            model=settings.embedding_model,
            dimensions=settings.embedding_dimensions,
        )
    raise ValueError(f"Unsupported EMBEDDING_PROVIDER: {settings.embedding_provider}")
