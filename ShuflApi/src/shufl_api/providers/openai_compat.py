"""OpenAI-compatible REST provider (works with OpenAI API, Ollama `/v1`, OpenRouter, vLLM)."""

from __future__ import annotations

import asyncio
import json
import logging
import re
from typing import Any, Literal, TypeVar

import httpx
from pydantic import BaseModel, ValidationError

logger = logging.getLogger("shufl_api.providers.openai_compat")
JSON_FENCE_RE = re.compile(r"^```(?:json)?\s*|\s*```$", re.IGNORECASE)

T = TypeVar("T", bound=BaseModel)


class OpenAICompatLLMProvider:
    def __init__(
        self,
        *,
        api_key: str,
        base_url: str = "https://api.openai.com/v1",
        model: str = "gpt-4o-mini",
        timeout: float = 60.0,
    ) -> None:
        self._api_key = api_key or "ollama"
        self._base_url = base_url.rstrip("/")
        self._model = model
        self._client = httpx.AsyncClient(
            timeout=timeout,
            headers={"Authorization": f"Bearer {self._api_key}"},
        )

    @property
    def model_name(self) -> str:
        return f"openai_compat/{self._model}"

    async def _post(self, path: str, payload: dict[str, Any], retries: int = 4) -> dict[str, Any]:
        url = f"{self._base_url}{path}"
        for attempt in range(1, retries + 1):
            resp = await self._client.post(url, json=payload)
            if resp.status_code == 200:
                return resp.json()
            if resp.status_code in (429, 500, 502, 503, 504) and attempt < retries:
                await asyncio.sleep(1.5 * (2 ** (attempt - 1)))
                continue
            raise RuntimeError(f"OpenAI-compat HTTP {resp.status_code}: {resp.text[:500]}")
        raise RuntimeError("OpenAI-compat retries exhausted")

    async def generate_text(
        self,
        *,
        system_prompt: str,
        user_prompt: str,
        temperature: float = 0.2,
    ) -> str:
        data = await self._post(
            "/chat/completions",
            {
                "model": self._model,
                "temperature": temperature,
                "messages": [
                    {"role": "system", "content": system_prompt},
                    {"role": "user", "content": user_prompt},
                ],
            },
        )
        return (data["choices"][0]["message"]["content"] or "").strip()

    async def generate_structured(
        self,
        *,
        system_prompt: str,
        user_prompt: str,
        schema: type[T],
        temperature: float = 0.0,
    ) -> T:
        schema_json = json.dumps(schema.model_json_schema(), ensure_ascii=False)
        augmented_system = (
            f"{system_prompt}\n\n"
            "Return ONLY valid JSON conforming strictly to this JSON Schema:\n"
            f"{schema_json}"
        )
        current_prompt = user_prompt
        last_err: Exception | None = None
        for _ in range(2):
            data = await self._post(
                "/chat/completions",
                {
                    "model": self._model,
                    "temperature": temperature,
                    "response_format": {"type": "json_object"},
                    "messages": [
                        {"role": "system", "content": augmented_system},
                        {"role": "user", "content": current_prompt},
                    ],
                },
            )
            raw = (data["choices"][0]["message"]["content"] or "").strip()
            if raw.startswith("```"):
                raw = JSON_FENCE_RE.sub("", raw).strip()
            try:
                return schema.model_validate_json(raw)
            except ValidationError as exc:
                last_err = exc
                current_prompt = (
                    f"{user_prompt}\n\nPrevious JSON failed validation:\n{exc}\n"
                    "Return corrected strict valid JSON."
                )
        raise RuntimeError(f"Structured output validation failed: {last_err}") from last_err

    async def aclose(self) -> None:
        await self._client.aclose()


class OpenAICompatEmbeddingProvider:
    def __init__(
        self,
        *,
        api_key: str,
        base_url: str = "https://api.openai.com/v1",
        model: str = "text-embedding-3-small",
        dimensions: int = 768,
        timeout: float = 60.0,
    ) -> None:
        self._api_key = api_key or "ollama"
        self._base_url = base_url.rstrip("/")
        self._model = model
        self._dimensions = dimensions
        self._client = httpx.AsyncClient(
            timeout=timeout,
            headers={"Authorization": f"Bearer {self._api_key}"},
        )

    @property
    def model_name(self) -> str:
        return f"openai_compat/{self._model}"

    @property
    def dimensions(self) -> int:
        return self._dimensions

    async def embed_texts(
        self,
        texts: list[str],
        *,
        task_type: Literal["RETRIEVAL_DOCUMENT", "RETRIEVAL_QUERY"] = "RETRIEVAL_DOCUMENT",
    ) -> list[list[float]]:
        _ = task_type
        if not texts:
            return []
        vectors: list[list[float]] = []
        for start in range(0, len(texts), 64):
            chunk = texts[start : start + 64]
            payload: dict[str, Any] = {"model": self._model, "input": chunk}
            if "text-embedding-3" in self._model:
                payload["dimensions"] = self._dimensions
            resp = await self._client.post(f"{self._base_url}/embeddings", json=payload)
            if resp.status_code != 200:
                raise RuntimeError(f"Embeddings HTTP {resp.status_code}: {resp.text[:500]}")
            data = resp.json()
            ordered = sorted(data["data"], key=lambda item: item["index"])
            vectors.extend(item["embedding"] for item in ordered)
        return vectors

    async def aclose(self) -> None:
        await self._client.aclose()
