#!/usr/bin/env bash
# Zero-API-cost migration from local ShuflApi cache + Docker Neo4j -> Neo4j AuraDB Free
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
API_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
ENV_AURA="${API_DIR}/.env.aura"

if [[ ! -f "${ENV_AURA}" ]]; then
  echo "ERROR: Missing ${ENV_AURA}. Fill in your AuraDB NEO4J_URI and NEO4J_PASSWORD first."
  exit 1
fi

set -a
# Load base .env first (for GEMINI_API_KEY / provider defaults), then override with .env.aura
[[ -f "${API_DIR}/.env" ]] && source "${API_DIR}/.env"
source "${ENV_AURA}"
set +a

if [[ "${NEO4J_URI}" == *"REPLACE_WITH_YOUR"* ]] || [[ "${NEO4J_PASSWORD}" == *"REPLACE_WITH_YOUR"* ]]; then
  echo "ERROR: Please replace placeholder values in ${ENV_AURA} with your real AuraDB credentials."
  exit 1
fi

PIPELINE="${API_DIR}/.venv/bin/shufl-pipeline"

echo "==> 1/6 Applying constraints & indexes to AuraDB (${NEO4J_URI})..."
"${PIPELINE}" init-schema

echo "==> 2/6 Ingesting deterministic catalog (1,300 cards, 2,219 variants, CR 3-2-6-4 Links)..."
"${PIPELINE}" ingest

echo "==> 3/6 Loading 1,436 distilled effects from local SQLite cache (0 LLM calls)..."
"${PIPELINE}" distill

echo "==> 4/6 Materializing 30,688 synergies & 1,300 counters..."
"${PIPELINE}" derive

echo "==> 5/6 Copying existing embeddings from local Docker Neo4j -> AuraDB (0 Embedding API calls)..."
"${PIPELINE}" transfer-embeddings \
  --source-uri bolt://localhost:7687 \
  --source-user neo4j \
  --source-password shufl_dev_password \
  --source-db neo4j

echo "==> 6/6 Running AuraDB graph integrity audit..."
"${PIPELINE}" audit-graph

echo ""
echo "✅ AuraDB migration complete!"
