# ShuflApi

Servicio backend independiente para **Gundam TCG**: extractor oficial de catálogo (`gundam-gcg.com`), base de datos en grafos (**Neo4j 5 + APOC + GDS**), destilación semántica con IA (capa agnóstica Gemini / OpenAI-compatible / Anthropic) y motor **GraphRAG** con **FastAPI**.

## Inicio rápido local

```bash
# 1. Configurar entorno (.env)
cp .env.example .env
# Ajustar NEO4J_PASSWORD y GEMINI_API_KEY (o el proveedor elegido)

# 2. Levantar Neo4j 5 local (o conectar a tu instancia local/AuraDB en NEO4J_URI)
docker compose up -d

# 3. Instalar dependencias con uv
uv sync --extra dev

# 4. Pipeline completo por etapas (o todo en uno con `run`)
uv run shufl-pipeline init-schema
uv run shufl-pipeline build
uv run shufl-pipeline ingest
uv run shufl-pipeline distill --golden-only   # validación rápida sobre Golden Set
uv run shufl-pipeline distill                 # corrida completa con caché SQLite incremental
uv run shufl-pipeline embed                   # embeddings multilingües (:Card y :Effect)
uv run shufl-pipeline derive                  # materializar SYNERGIZES_WITH y COUNTERS
uv run shufl-pipeline audit-graph             # auditoría Cypher + regresión Golden Set

# O correr todo el delta de una vez:
uv run shufl-pipeline run --only-new

# 5. Levantar API FastAPI
uv run shufl-pipeline serve --port 8000
```

## Endpoints principales
### Capa v1 (Catálogo, Grafo Semántico y GraphRAG)
- `GET /health` — estado de Neo4j, conteo de cartas y proveedores activos.
- `GET /cards/{code}/graph` — ficha completa de la carta, Links CR 3-2-6-4, sinergias, counters, serie y variantes.
- `GET /synergies/search` — búsqueda filtrada de sinergias por carta, estado o colores.
- `POST /decks/analyze-graph` — análisis de mazo contra el grafo v1 (Links activos, sinergias internas y sugerencias).
- `POST /ask` — motor **GraphRAG híbrido v1 + v2** (ES LatAm con glosario Shufl o EN) con citas verificadas `[CODE]`.
- `POST /admin/pipeline/sync` & `GET /admin/pipeline/runs/{run_id}` — disparo protegido (`X-Admin-Key`) de sincronización delta en segundo plano.

### Capa v2 (Mazos, Meta, GDS Arquetipos, Co-ocurrencia PMI y Telemetría)
- `POST /v2/decks/import` — parser tolerante (TCG+/Exburst/Discord/JSON), validación legal Gundam TCG, deduplicación por `signature` y clasificación de arquetipo en tiempo real.
- `POST /v2/tournaments/import` — ingesta batch de torneos y standings (`X-Admin-Key`).
- `POST /v2/telemetry/matches` — telemetría pseudónima compatible 1:1 con `MatchSession` / `MatchRecord` de iOS (excluyendo `isRulesDispute` del meta global).
- `GET /v2/meta/archetypes` & `GET /v2/meta/archetypes/{slug}` — arquetipos descubiertos por **Neo4j GDS Leiden**, perfiles **Core / Staple / Flex / Tech** y winrates `1°` vs `2° (EX)`.
- `GET /v2/cards/{code}/cooccurrence` — pares `CO_OCCURS_WITH` ordenados por `NPMI` y soporte.
- `POST /v2/decks/recommend` — recomendador híbrido **v1 (sinergias/Links) + v2 (co-ocurrencia NPMI + slots faltantes del arquetipo)**.
- `POST /admin/meta/recompute` (o CLI `uv run shufl-pipeline recompute-meta`) — recalcula `CO_OCCURS_WITH`, GDS `Node Similarity` + `Leiden` y `SLOT_PROFILE`.

## Exportación opcional a la app iOS (`Shufl/`)

```bash
uv run shufl-pipeline download-images
uv run shufl-pipeline export-ios --target ../Shufl/shufl/Resources
```

## Pruebas y linting

```bash
uv run ruff check src tests
uv run pytest -v
```
