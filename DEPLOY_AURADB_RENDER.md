# Guía de Despliegue — Neo4j AuraDB Free + Render (ShuflApi & ShuflWeb)

> Todo el stack (`ShuflApi` + `ShuflWeb`) está preparado para correr en **$0/mes** sobre **Neo4j AuraDB Free** + **Render Free**, con fallback automático sin GDS para clustering de arquetipos y migración de cero costo de tus efectos destilados y embeddings locales.

---

## Paso 1: Crear tu instancia gratuita en Neo4j AuraDB

1. Entra a [console.neo4j.io](https://console.neo4j.io) y crea una instancia **AuraDB Free**.
2. Guarda las credenciales que te entrega AuraDB:
   - **Connection URI:** `neo4j+s://<tu-instancia>.databases.neo4j.io`
   - **Username:** `neo4j`
   - **Password:** `<tu-password-aura>`
   - **Database:** `neo4j`

> **Nota de capacidad:** AuraDB Free permite hasta `200,000` nodos y `400,000` relaciones. El grafo completo de Shufl (1,300 cartas + variantes + efectos + 30,688 sinergias) ocupa ~5,900 nodos (~3%) y ~51,000 relaciones (~13%).

---

## Paso 2: Poblar AuraDB desde tu Mac en ~20 segundos ($0 en llamadas a Gemini)

Como ya tienes los **1,436 efectos 100% destilados** en `ShuflApi/data/distillation_cache.sqlite` y **840+ embeddings** en tu Docker local `shufl-neo4j`, puedes poblar AuraDB sin volver a gastar cuota de Gemini:

```bash
cd /Users/alessandro/Documents/ShuflApp/ShuflApi

# Exporta temporalmente las credenciales de tu nueva instancia AuraDB
export NEO4J_URI="neo4j+s://<tu-instancia>.databases.neo4j.io"
export NEO4J_USER="neo4j"
export NEO4J_PASSWORD="<tu-password-aura>"
export NEO4J_DATABASE="neo4j"

# 1. Crear constraints + índices (escalares, Full-Text, Vector y Capa v2) en AuraDB
.venv/bin/shufl-pipeline init-schema

# 2. Cargar 1,300 cartas, variantes, series, productos, Links CR 3-2-6-4 y triggers
.venv/bin/shufl-pipeline ingest

# 3. Cargar los 1,436 efectos destilados directo desde tu caché SQLite (0 llamadas LLM!)
.venv/bin/shufl-pipeline distill

# 4. Materializar las 30,688 sinergias y 1,300 counters en AuraDB
.venv/bin/shufl-pipeline derive

# 5. Copiar tus 840+ embeddings locales directo de Docker -> AuraDB (0 llamadas Embeddings!)
.venv/bin/shufl-pipeline transfer-embeddings \
  --source-uri bolt://localhost:7687 \
  --source-user neo4j \
  --source-password shufl_dev_password

# 6. Verificar integridad en AuraDB
.venv/bin/shufl-pipeline audit-graph
```

*(Opcional: cuando se reinicie tu cuota diaria de Gemini o uses otro proveedor, puedes terminar los embeddings faltantes directamente en AuraDB corriendo `.venv/bin/shufl-pipeline embed --chunk-size 40 --delay 30` con las mismas variables `NEO4J_*` apuntando a AuraDB).*

---

## Paso 3: Subir a GitHub y desplegar en Render con `render.yaml`

El archivo [render.yaml](file:///Users/alessandro/documents/ShuflApp/render.yaml) en la raíz de `ShuflApp/` define ambos servicios automáticamente:
- **`shufl-api`** (Web Service Docker desde `ShuflApi/Dockerfile`, healthcheck `/health`, `ADMIN_API_KEY` autogenerado).
- **`shufl-web`** (Static Site gratuito desde `ShuflWeb/`, conectado automáticamente a la URL pública HTTPS de `shufl-api` vía `VITE_API_BASE_URL`).

1. Sube `ShuflApp/` a un repositorio de GitHub (asegúrate de **NO** subir `.env` — ya está en `.gitignore`).
2. En [dashboard.render.com](https://dashboard.render.com): **New + → Blueprint** y selecciona tu repositorio.
3. Render detectará `render.yaml` y te pedirá únicamente los 3 secretos marcados con `sync: false`:
   - `NEO4J_URI` → `neo4j+s://<tu-instancia>.databases.neo4j.io`
   - `NEO4J_PASSWORD` → `<tu-password-aura>`
   - `GEMINI_API_KEY` → `<tu-gemini-api-key>`
4. Haz clic en **Apply**. En ~3 minutos tendrás:
   - API: `https://shufl-api.onrender.com` (prueba `https://shufl-api.onrender.com/health` y `/docs`)
   - Web: `https://shufl-web.onrender.com`

*(Opcional — endurecimiento CORS: una vez creado `shufl-web`, puedes cambiar `CORS_ORIGINS` en el dashboard de `shufl-api` de `*` a `https://shufl-web.onrender.com` — la app nativa de iOS no usa CORS, así que seguirá funcionando igual).*

---

## Paso 4: Conectar la App iOS (`Shufl/`) a Producción en 1 toque

1. Abre **Shufl** en tu iPhone o Simulador.
2. En la pestaña **Decks**, toca el botón superior izquierdo **Ajustes del servidor** (`⚙️` / antena).
3. Cambia el selector **Entorno** de **Simulador local** a **Producción (Render)**.
4. Verifica o pega tu URL de Render (por defecto `https://shufl-api.onrender.com`) y toca **Probar conexión**.

> **Nota sobre Render Free:** Las instancias gratuitas de Render entran en reposo tras 15 minutos sin tráfico; la primera petición puede tardar ~25–40 segundos en despertar el contenedor. La app iOS se mantiene 100% funcional offline mientras tanto.
