# Shufl — Project Handoff & Context Summary

> Documento autoportante para retomar el desarrollo de **Shufl** en una nueva carpeta o conversación sin perder contexto, decisiones de producto ni convenciones técnicas.

---

## 1. Estado Actual del Proyecto

- **App:** **Shufl** — companion nativo para **Gundam TCG** (iOS & iPadOS 26, iPhone / iPhone Duo / iPad) enfocado en dar al jugador la máxima información accionable: armado de mazos, estadísticas profundas, simulación en GPU y registro de partidas en vivo.
- **Versión actual:** **`v3.8.0`** (rama `main`, compilación limpia `BUILD SUCCEEDED` con **0 warnings de Swift** y **0 dependencias de terceros**).
- **Portabilidad verificada:** No existen rutas absolutas hardcodeadas en `shufl/`, `scripts/` ni `shufl.xcodeproj/project.pbxproj`. Mover la carpeta del proyecto es 100% seguro.

### Historial de Releases (`git tag`)
| Tag | Resumen |
|---|---|
| `v1.0.0` | Catálogo offline (`catalog.json` + `CardImages.bundle`), persistencia SwiftData CloudKit-ready, Deck Builder, validaciones, analíticas base, hypergeometric math, simulador de mano y Match/Session tracker. |
| `v2.0.0` | Estadísticas avanzadas (`SynergyAnalytics`, `DeckComparator`, `MetalMonteCarloEngine` en Apple Silicon Metal GPU, resumen táctico con Apple Intelligence `FoundationModels` + fallback determinista). |
| `v3.0.0` | **Live Match Companion** (`Solo Copilot` con Live Deck Tracker + probabilidades en vivo, y `Tabletop 2P` rotado 180°, reloj con overtime/tiebreak y registro en 1 toque). |
| `v3.3.0` | Endurecimiento de reglas Gundam TCG (CR 3-2-6-4 Links, CR 6-2-1 Mulligan, Going 1st/2nd con EX Resource), paridad bit-exacta GPU/CPU, SwiftData safety y UX para principiantes. |
| `v3.4.0` | Ícono iOS 26 (diseño minimalista H: light/dark/tinted), copiar/compartir arte de cartas, bandera de partidas irregulares (`isRulesDispute`), grids nítidos y `scripts/sync_catalog.py` paralelo. |
| `v3.6.0` | **Dual Mulligan Advisors** (`HandMulliganAdvisor` + `PersonalMulliganModel` on-device IRLS/LOO-CV/SHAP), **Quiz Mode** + **Smart Hands** y correcciones de auditoría de 6 especialistas. |
| `v3.7.0` | Localización completa al español neutro LatAm (`es`) en `Localizable.xcstrings`, auditada por Traductor TCG EN-ES y UX Copywriter ES. |
| `v3.8.0` | Paquete integral de **Quality of Life (P0 + P1 + P2)** de 7 especialistas: persistencia Live Match en segundo plano, caché LRU en Metal GPU y Briefings, parser tolerante + `PasteButton`, swipe actions/playset `4×`/Undo toast en Builder, `deckContext` propagado en `CardDetailSheet`, What-If Swap legal (≤4 copias) + caché dual `1°/2°` + Undo, gráficas interactivas (`chartXSelection`) y fix de eje X en Draw Odds, inspector/Undo de manos del Modelo Personal, edición y copia de reporte en sesiones, `Reduce Motion`, VoiceOver y fixes de localización EN/ES. |

---

## 2. Arquitectura y Mapa de Módulos

- **Patrón:** SwiftUI nativo **Model-View (MV)** (sin ViewModels innecesarios; `@Query`, `@Environment(\.modelContext)` y `@Observable`).
- **Build settings modernos:** `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`, `SWIFT_APPROACHABLE_CONCURRENCY = YES`, `SWIFT_UPCOMING_FEATURE_MEMBER_IMPORT_VISIBILITY = YES`.
- **Carpetas sincronizadas:** `shufl/` usa `PBXFileSystemSynchronizedRootGroup` — **nunca editar `project.pbxproj`** para agregar/mover/borrar archivos Swift.
- **Estructura en `shufl/`:**
  - `Catalog/`: `Card`, `CardEnums`, `CardFilter`, `CardCatalog` (1,300 cartas offline en `catalog.json`, carga e indexación fuera de `MainActor`).
  - `Models/`: `Deck`, `DeckEntry`, `DeckSnapshot`, `MatchSession`, `MatchRecord`, `MatchEnums`, `MulliganTrainingSample` (todos **CloudKit-compatible**: propiedades opcionales o con valor por defecto, relaciones opcionales con inversos explícitos, sin `@Attribute(.unique)`).
  - `Analytics/`: `DeckValidator`, `DeckAnalytics`, `SynergyAnalytics`, `HypergeometricMath`, `MetalMonteCarloEngine` (Metal GPU + CPU fallback bit-exacto + caché LRU por huella canónica), `MonteCarloModels`, `DeckComparator`, `DeckDiffEngine`, `MatchAnalytics`, `HandSimulator`, `HandMulliganAdvisor`, `PersonalMulliganModel` (IRLS + LOO-CV + Linear SHAP), `ResolvedDeckEntry`.
  - `LiveMatch/`: `LiveMatchModels` (`Codable`) y `LiveMatchEngine` (persistencia automática en `UserDefaults` ante cierre en segundo plano, timer anclado al reloj del sistema, Escudos 0–8, EX Resources 0–5, pila Undo lineal).
  - `Services/`: `CardImageLoader` (ImageIO off-MainActor, cola LIFO, purge en memory warning, tope 80 MB), `DeckListCodec` (export/import tolerante a TCG+/Exburst/Discord), `TacticalAnalystService` (Apple Intelligence `FoundationModels` con estado de disponibilidad detallado + caché + fallback determinista).
  - `Components/`: `GundamTheme`, `CardArtworkView`, `StatComponents` (`StatMetricTile`, `ShuflChipButton`, `WrappingChipLayout`, `KeywordGlossaryPill`, `withReducedMotionAwareAnimation`, `.accessibleNumericTransition()`).
  - `Views/`: `RootTabView`, `Decks/` (incl. `Analytics/` con 5 tabs), `Play/`, `Matches/`, `Cards/`.
  - `Resources/`: `catalog.json`, `CardImages.bundle/` (1,855 `.webp`), `Localizable.xcstrings` (1,257 claves EN/ES).
- **Pipeline de catálogo (migrado a `../ShuflApi/`):** La extracción, normalización y auditoría de cartas e imágenes desde `gundam-gcg.com` se trasladó al servicio backend `../ShuflApi/` (`shufl-pipeline extract|build|download-images|export-ios`). Para regenerar los recursos offline de iOS usar `shufl-pipeline export-ios --target ../Shufl/shufl/Resources`.

---

## 3. Reglas de Gundam TCG Ya Codificadas (No Romper)

- **Construcción de mazo:** 50 cartas en Main Deck, máx. 4 copias por `cardCode` (sumando variantes de arte), máx. 2 colores distintos (excluyendo incoloro), Resource Deck opcional (0 o exactamente 10).
- **Orden de turno:**
  - **Ir 1°:** abre con 5 cartas, inicia Turno 1 con 1 Resource activo y roba en Turno 1 (`5 + L` cartas vistas al nivel `L`).
  - **Ir 2° (EX):** inicia con 0 Resources regulares + 1 **EX Resource** de un solo uso (`+1` Level y `+1` Costo), gana su 1er Resource en su Turno 1 (`4 + L` cartas vistas al nivel `L`). Durante el Turno 1 rival solo `[Action]` Commands son jugables.
- **Tablero:** 6 Escudos iniciales (hasta 8 por efectos), **EX Base** (3 HP) absorbe daño antes de los Escudos; desplegar una Base del Main Deck normalmente pasa 1 Escudo a la mano.
- **Links (CR 3-2-6-4):** emparejamiento por límites de palabra en nombres de Pilot y Traits; soporta las 77 cartas duales `PILOT + COMMAND` sin doble conteo.
- **Mulligan (CR 6-2-1):** devolver las 5 iniciales al fondo, robar 5 nuevas y barajar antes de colocar los 6 Escudos. Ningún advisor/simulador hace trampa mirando qué cartas quedaron en los Escudos.

---

## 4. Decisiones de Producto e Ideas Descartadas Intencionalmente

Para evitar rehacer trabajo que el usuario ya evaluó y descartó:
1. **Descartado — Guías "How to Play" offline por plantillas (`DeckPlaybookEngine`):** Se probó y se removió porque los textos fijos por arquetipo se sentían genéricos y poco útiles sin generación realmente contextual. No reintroducir guías con prosa de plantilla.
2. **Descartado por ahora — Grafo de Sinergias + Recomendador + Auto-Tuner v4.0:** Se construyó como prototipo y el usuario pidió removerlo para priorizar mejoras prácticas de **Quality of Life** (que derivaron en `v3.8.0`). Solo retomar si el usuario lo pide explícitamente más adelante.
3. **Preferencia de trabajo del usuario:**
   - Responder siempre en **español**.
   - Preferir auditorías con **especialistas en paralelo con responsabilidades separadas** (`UI/UX`, `Gundam TCG Pro Player`, `New Player`, `Data Viz`, `UX Copywriter EN/ES`, `AI/ML`, `Swift Performance`).
   - Lenguaje claro, simple y de baja carga cognitiva (evitar jerga académica/ML en la UI).

---

## 5. Convenciones de Localización EN/ES (`Localizable.xcstrings`)

- **Español neutro LatAm** (`es`), trato cercano en `tú` sin adjetivos con género innecesario.
- **Glosario estricto:**
  - Usar siempre **`Costo`** (nunca `Coste`), **`Agregar / Agrega / Agregado`** (nunca `Añadir`), comillas rectas **`"..."`** (nunca `«...»`), **`1° / 2°`** e **`Ir 1° / Ir 2° (EX)`** (nunca `1.º/2.º` ni `Yendo `), **`Res`** / **`Resources`** (nunca `Rec`), **`Escudos`** con mayúscula.
  - Mantener en inglés los términos oficiales del juego: `Unit`, `Pilot`, `Command`, `Base`, `EX Resource`, `EX Base`, `Link`, `Link Unit`, `Burst`, `Mulligan`, `Keep`, `Blocker`, `Breach`, `Repair`, `Suppression`, `Support`, `First Strike`, `High-Maneuver`, `AP`, `HP`, `Lv.`, `Action`, `Main`, `Active`, `Rest`, `Refresh` (nunca `Untap`).
  - Evitar `% ` sin escapar antes de palabras que empiecen con `d/s/f` en cadenas con placeholders (`%1$@`, `%lld`) para evitar bugs de `printf`.
- **Sincronización tras cambios de UI:**
  ```bash
  xcodebuild -project shufl.xcodeproj -scheme shufl -configuration Debug \
    -destination 'generic/platform=iOS Simulator' -derivedDataPath /tmp/shufl-dd \
    CODE_SIGNING_ALLOWED=NO build

  /Applications/Xcode.app/Contents/Developer/usr/bin/xcstringstool sync \
    shufl/Resources/Localizable.xcstrings \
    --stringsdata /tmp/shufl-dd/Build/Intermediates.noindex/shufl.build/Debug-iphonesimulator/shufl.build/Objects-normal/arm64/*.stringsdata
  ```

---

## 6. Cómo Retomar en la Nueva Carpeta

Al abrir el proyecto en su nueva ubicación e iniciar una nueva conversación, basta con escribir:

> *"Lee `AGENTS.md` y `PROJECT_HANDOFF.md` para ponerte al día con Shufl (estamos en `v3.8.0`). Quiero trabajar en [tu siguiente objetivo]."*
