"""Anthropic Messages API implementation of `LLMProvider`."""

from __future__ import annotations

import asyncio
import json
import re
from typing import Any, TypeVar

import httpx
from pydantic import BaseModel, ValidationError

JSON_FENCE_RE = re.compile(r"^```(?:json)?\s*|\s*```$", re.IGNORECASE)
T = TypeVar("T", bound=BaseModel)


class AnthropicLLMProvider:
    def __init__(
        self,
        *,
        api_key: str,
        model: str = "claude-3-5-haiku-latest",
        timeout: float = 60.0,
    ) -> None:
        if not api_key:
            raise ValueError("ANTHROPIC_API_KEY is required when LLM_PROVIDER=anthropic.")
        self._model = model
        self._client = httpx.AsyncClient(
            timeout=timeout,
            headers={
                "x-api-key": api_key,
                "anthropic-version": "2023-06-01",
                "content-type": "application/json",
            },
        )

    @property
    def model_name(self) -> str:
        return f"anthropic/{self._model}"

    async def _post(self, payload: dict[str, Any], retries: int = 4) -> dict[str, Any]:
        for attempt in range(1, retries + 1):
            resp = await self._client.post("https://api.anthropic.com/v1/messages", json=payload)
            if resp.status_code == 200:
                return resp.json()
            if resp.status_code in (429, 500, 502, 503, 529) and attempt < retries:
                await asyncio.sleep(1.5 * (2 ** (attempt - 1)))
                continue
            raise RuntimeError(f"Anthropic HTTP {resp.status_code}: {resp.text[:500]}")
        raise RuntimeError("Anthropic retries exhausted")

    async def generate_text(
        self,
        *,
        system_prompt: str,
        user_prompt: str,
        temperature: float = 0.2,
    ) -> str:
        data = await self._post(
            {
                "model": self._model,
                "max_tokens": 2048,
                "temperature": temperature,
                "system": system_prompt,
                "messages": [{"role": "user", "content": user_prompt}],
            }
        )
        return "".join(b.get("text", "") for b in data.get("content") or []).strip()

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
            "Return ONLY raw JSON (no markdown fences) matching this JSON Schema:\n"
            f"{schema_json}"
        )
        current_prompt = user_prompt
        last_err: Exception | None = None
        for _ in range(2):
            raw = await self.generate_text(
                system_prompt=augmented_system,
                user_prompt=current_prompt,
                temperature=temperature,
            )
            if raw.startswith("```"):
                raw = JSON_FENCE_RE.sub("", raw).strip()
            try:
                return schema.model_validate_json(raw)
            except ValidationError as exc:
                last_err = exc
                current_prompt = (
                    f"{user_prompt}\n\nPrevious JSON failed validation:\n{exc}\n"
                    "Return strict valid JSON only."
                )
        raise RuntimeError(f"Structured output validation failed: {last_err}") from last_err

    async def aclose(self) -> None:
        await self._client.aclose()
