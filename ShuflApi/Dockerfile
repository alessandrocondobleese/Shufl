FROM python:3.13-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1

WORKDIR /app

# Install uv for fast, deterministic builds
COPY --from=ghcr.io/astral-sh/uv:latest /uv /usr/local/bin/uv

# Copy dependency definitions first for Docker layer caching
COPY pyproject.toml README.md ./
COPY src ./src
COPY schema ./schema

# Bake lightweight canonical metadata & golden set (no large local image cache)
COPY data/catalog_enriched.json ./data/catalog_enriched.json
COPY data/golden_set.json ./data/golden_set.json

RUN uv pip install --system --no-cache .

EXPOSE 8000

# Render injects $PORT automatically (default 8000 locally)
CMD ["sh", "-c", "uvicorn shufl_api.api.main:app --host 0.0.0.0 --port ${PORT:-8000}"]
