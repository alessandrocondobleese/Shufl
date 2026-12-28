"""Google Gemini REST API implementation of `LLMProvider` and `EmbeddingProvider`."""

from __future__ import annotations

import asyncio
import json
import logging
import re
from typing import Any, Literal, TypeVar

import httpx
from pydantic import BaseModel, ValidationError

logger = logging.getLogger("shufl_api.providers.gemini")

GEMINI_API_BASE = "https://generativelanguage.googleapis.com/v1beta"
JSON_FENCE_RE = re.compile(r"^```(?:json)?\s*|\s*```$", re.IGNORECASE)
RETRY_IN_RE = re.compile(r"retry in (\d+(?:\.\d+)?)s", re.IGNORECASE)

T = TypeVar("T", bound=BaseModel)


def _compute_retry_wait(status_code: int, body_text: str, attempt: int) -> float:
    """Respect Gemini's explicit retry delay on 429s to avoid hammering rate-limit windows."""
    if status_code == 429:
        match = RETRY_IN_RE.search(body_text)
        if match:
            return min(75.0, float(match.group(1)) + 2.0)
        return min(65.0, 22.0 * attempt)
    return min(20.0, 2.0 * (2 ** (attempt - 1)))


def _strip_json_fences(raw: str) -> str:
    cleaned = raw.strip()
    if cleaned.startswith("```"):
        cleaned = JSON_FENCE_RE.sub("", cleaned).strip()
    return cleaned


class GeminiLLMProvider:
    def __init__(
        self, *, api_key: str, model: str = "gemini-3.5-flash-lite", timeout: float = 120.0
    ) -> None:
        if not api_key:
            raise ValueError("GEMINI_API_KEY is required when LLM_PROVIDER=gemini.")
        self._model = model
        self._client = httpx.AsyncClient(
            timeout=timeout,
            headers={"x-goog-api-key": api_key},
        )

    @property
    def model_name(self) -> str:
        return f"gemini/{self._model}"

    async def _post_with_retry(self, url: str, payload: dict[str, Any], retries: int = 4) -> dict[str, Any]:
        for attempt in range(1, retries + 1):
            resp = await self._client.post(url, json=payload)
            if resp.status_code == 200:
                return resp.json()
            if resp.status_code in (429, 500, 502, 503, 504) and attempt < retries:
                backoff = _compute_retry_wait(resp.status_code, resp.text, attempt)
                logger.warning(
                    "Gemini HTTP %d (attempt %d/%d), waiting %.1fs before retry...",
                    resp.status_code,
                    attempt,
                    retries,
                    backoff,
                )
                await asyncio.sleep(backoff)
                continue
            raise RuntimeError(f"Gemini API error HTTP {resp.status_code}: {resp.text[:500]}")
        raise RuntimeError("Gemini API retries exhausted")

    async def generate_text(
        self,
        *,
        system_prompt: str,
        user_prompt: str,
        temperature: float = 0.2,
    ) -> str:
        url = f"{GEMINI_API_BASE}/models/{self._model}:generateContent"
        payload: dict[str, Any] = {
            "systemInstruction": {"parts": [{"text": system_prompt}]},
            "contents": [{"role": "user", "parts": [{"text": user_prompt}]}],
            "generationConfig": {"temperature": temperature},
        }
        data = await self._post_with_retry(url, payload)
        candidates = data.get("candidates") or []
        if not candidates:
            raise RuntimeError(f"Gemini returned no candidates: {data}")
        parts = (candidates[0].get("content") or {}).get("parts") or []
        return "".join(p.get("text", "") for p in parts).strip()

    async def generate_structured(
        self,
        *,
        system_prompt: str,
        user_prompt: str,
        schema: type[T],
        temperature: float = 0.0,
    ) -> T:
        url = f"{GEMINI_API_BASE}/models/{self._model}:generateContent"
        schema_json = json.dumps(schema.model_json_schema(), ensure_ascii=False)
        augmented_system = (
            f"{system_prompt}\n\n"
            "Return ONLY valid JSON conforming strictly to this JSON Schema:\n"
            f"{schema_json}"
        )

        last_err: Exception | None = None
        current_prompt = user_prompt
        for attempt in range(1, 3):
            payload: dict[str, Any] = {
                "systemInstruction": {"parts": [{"text": augmented_system}]},
                "contents": [{"role": "user", "parts": [{"text": current_prompt}]}],
                "generationConfig": {
                    "temperature": temperature,
                    "responseMimeType": "application/json",
                },
            }
            data = await self._post_with_retry(url, payload)
            candidates = data.get("candidates") or []
            if not candidates:
                raise RuntimeError(f"Gemini returned no candidates: {data}")
            parts = (candidates[0].get("content") or {}).get("parts") or []
            raw_text = _strip_json_fences("".join(p.get("text", "") for p in parts))
            try:
                return schema.model_validate_json(raw_text)
            except ValidationError as exc:
                last_err = exc
                logger.warning("Gemini schema validation failed (attempt %d): %s", attempt, exc)
                current_prompt = (
                    f"{user_prompt}\n\n"
                    f"Your previous JSON failed Pydantic validation with:\n{exc}\n"
                    "Fix ONLY the invalid fields and return strict valid JSON."
                )

        raise RuntimeError(f"Structured output validation failed: {last_err}") from last_err

    async def aclose(self) -> None:
        await self._client.aclose()


class GeminiEmbeddingProvider:
    def __init__(
        self,
        *,
        api_key: str,
        model: str = "gemini-embedding-001",
        dimensions: int = 768,
        timeout: float = 60.0,
    ) -> None:
        if not api_key:
            raise ValueError("GEMINI_API_KEY is required when EMBEDDING_PROVIDER=gemini.")
        self._model = model
        self._dimensions = dimensions
        self._client = httpx.AsyncClient(
            timeout=timeout,
            headers={"x-goog-api-key": api_key},
        )

    @property
    def model_name(self) -> str:
        return f"gemini/{self._model}"

    @property
    def dimensions(self) -> int:
        return self._dimensions

    async def embed_texts(
        self,
        texts: list[str],
        *,
        task_type: Literal["RETRIEVAL_DOCUMENT", "RETRIEVAL_QUERY"] = "RETRIEVAL_DOCUMENT",
    ) -> list[list[float]]:
        if not texts:
            return []

        url = f"{GEMINI_API_BASE}/models/{self._model}:batchEmbedContents"
        all_vectors: list[list[float]] = []

        # Gemini batchEmbedContents supports up to 100 requests per batch
        for start in range(0, len(texts), 100):
            chunk = texts[start : start + 100]
            requests_body = [
                {
                    "model": f"models/{self._model}",
                    "content": {"parts": [{"text": text}]},
                    "taskType": task_type,
                    "outputDimensionality": self._dimensions,
                }
                for text in chunk
            ]
            for attempt in range(1, 5):
                resp = await self._client.post(
                    url,
                    json={"requests": requests_body},
                )
                if resp.status_code == 200:
                    data = resp.json()
                    embeddings = data.get("embeddings") or []
                    if len(embeddings) != len(chunk):
                        raise RuntimeError(
                            f"Expected {len(chunk)} embeddings, got {len(embeddings)}"
                        )
                    all_vectors.extend(item["values"] for item in embeddings)
                    break
                if resp.status_code in (429, 500, 502, 503, 504) and attempt < 4:
                    backoff = _compute_retry_wait(resp.status_code, resp.text, attempt)
                    logger.warning(
                        "Gemini embeddings HTTP %d (attempt %d/4), waiting %.1fs before retry...",
                        resp.status_code,
                        attempt,
                        backoff,
                    )
                    await asyncio.sleep(backoff)
                    continue
                raise RuntimeError(
                    f"Gemini batchEmbedContents HTTP {resp.status_code}: {resp.text[:500]}"
                )

        return all_vectors

    async def aclose(self) -> None:
        await self._client.aclose()
