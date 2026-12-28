# AGENTS.md

Guidance for coding agents working in the `shufl` repository.

## Project Overview

- **Domain:** Companion app for **Gundam TCG** focused on giving players maximum actionable information—deck building, deep deck statistics, and per-deck match tracking.
- **Platform:** iOS & iPadOS (`IPHONEOS_DEPLOYMENT_TARGET = 26.0`, iPhone, iPhone Duo and iPad)
- **Stack:** SwiftUI, SwiftData, Swift Charts, Observation (`@Observable`)
- **Offline Card Data:** Canonical `shufl/Resources/catalog.json` + `shufl/Resources/CardImages.bundle/` (extraction, normalization, auditing, and optional `--export-ios` bundle generation are now owned by `../ShuflApi/` via `shufl-pipeline`), loaded as immutable in-memory structs. SwiftData stores only user data referencing `cardCode` and `variantID`.
- **Xcode Project:** `shufl.xcodeproj` (scheme & target: `shufl`, no test targets configured yet)
- **Synced Folders:** `shufl/` uses Xcode's `PBXFileSystemSynchronizedRootGroup`. Adding, renaming, moving, or deleting files/folders inside `shufl/` updates the target automatically—**do not edit `shufl.xcodeproj/project.pbxproj`** for routine file changes.

## Core Product Pillars

- **Deck Builder:** Build, edit, validate, and manage Gundam TCG decks and card lists.
- **Deck Statistics & Analytics:** Surface rich deck metrics (distributions, curves, ratios, draw/opening-hand probabilities, and deck-level insights). Keep statistical and rule calculations in pure, deterministic Swift types/functions so they are easy to test.
- **Match Tracking:** Log matches associated with a specific deck and compute per-deck performance statistics (win/loss records, matchups, trends, and session history).
- **Information-First UX:** Prioritize fast, scannable, high-signal presentation of game and deck data across compact (iPhone) and expanded (iPhone Duo, iPad) layouts.

## Build & Verification

Verify changes compile cleanly using `xcodebuild`:

```bash
xcodebuild -project shufl.xcodeproj \
  -scheme shufl \
  -configuration Debug \
  -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO \
  build
```

- Always run a build check after making Swift changes.
- No test target exists yet. If adding tests later, prefer Swift Testing (`import Testing`) over XCTest.

## Architecture (Native SwiftUI / MV)

Follow SwiftUI's native **Model-View (MV)** pattern:

- **Avoid unnecessary ViewModels.** Views should read and mutate persisted data directly with `@Query` and `@Environment(\.modelContext)`.
- **Use `@Observable`** (not `ObservableObject` / `@Published`) for shared or non-persisted state, injected via `@Environment` and owned locally with `@State`.
- **Keep views small and declarative.** Move reusable domain logic—especially deck rules, probability math, and match/deck analytics—into `@Model` methods, pure value types, or lightweight services rather than bloating view bodies.
- **SwiftData schema:** Register every new `@Model` type in `Schema([...])` inside `shufl/shuflApp.swift`. Keep all `@Model` types **CloudKit-compatible** (all stored properties optional or initialized with default values, all relationships optional with explicit inverses, no `@Attribute(.unique)`).
- **Previews:** Include `#Preview` for views. For views that depend on SwiftData, pass an in-memory container (`.modelContainer(for: ..., inMemory: true)`).

## Swift & Concurrency Conventions

This target enables modern Swift build settings—write code that respects them:

- **`SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`:** Declarations are isolated to `MainActor` by default. Do not sprinkle redundant `@MainActor` annotations; opt out explicitly (`nonisolated` / `@concurrent`) only for genuinely off-main-actor work.
- **`SWIFT_APPROACHABLE_CONCURRENCY = YES`:** Prefer structured concurrency (`async`/`await`, SwiftUI `.task`, `TaskGroup`) over callbacks or `DispatchQueue`.
- **`SWIFT_UPCOMING_FEATURE_MEMBER_IMPORT_VISIBILITY = YES`:** Explicitly `import` every module whose types or extensions a file uses; do not rely on transitive imports.

## Directory Structure & Resources

- Folder structure under `shufl/`: `Catalog/` (immutable card structs & `CardCatalog`), `Models/` (CloudKit-ready SwiftData models including `MulliganTrainingSample`), `Analytics/` (pure Swift validation, deck stats, Link analyzer, hypergeometric math, Metal GPU Monte Carlo engine with paired McNemar swaps, synergy & combat analytics, deck comparator, hand simulator, `HandMulliganAdvisor`, `PersonalMulliganModel` on-device IRLS/LOO-CV/SHAP trainer, diff & match stats), `LiveMatch/` (`LiveMatchModels` & `@Observable` `LiveMatchEngine` for Solo Copilot and Tabletop 2P), `Services/` (`CardImageLoader`, `DeckListCodec`, `TacticalAnalystService`), `Components/` (theme & reusable UI), `Views/` (`Decks/`, `Play/`, `Matches/`, `Cards/`), and `Resources/` (`catalog.json`, `CardImages.bundle`, `Localizable.xcstrings`).
- **Assets & Localization:** Generated asset symbol extensions and String Catalog symbol generation are enabled (`ASSETCATALOG_COMPILER_GENERATE_SWIFT_ASSET_SYMBOL_EXTENSIONS`, `LOCALIZATION_PREFERS_STRING_CATALOGS`, `STRING_CATALOG_GENERATE_SYMBOLS`). Prefer typed symbols over raw string lookups.
- **Bilingual EN/ES Rules:** Keep `shufl/Resources/Localizable.xcstrings` 100% synced (`xcstringstool sync`) and translated to neutral LatAm Spanish (`Costo`, `Agregar`, `1°/2°`, `Escudos`, straight quotes `"..."`, official English Gundam TCG terms — never `Coste`, `Añadir`, `«»`, or `Untap`). See `PROJECT_HANDOFF.md` for full release history, game rules invariants, and product decisions.
- **Info.plist:** `GENERATE_INFOPLIST_FILE = YES` is active; standard keys are configured via `INFOPLIST_KEY_*` build settings.

## Code Style & Guardrails

- Target iOS 26 SwiftUI APIs directly; avoid UIKit wrappers (`UIViewRepresentable`) unless SwiftUI has no native equivalent.
- Prefer value types (`struct`, `enum`) except where reference semantics are required (`@Model`, `@Observable`).
- Avoid force unwraps (`!`), `try!`, and `fatalError` outside unrecoverable app bootstrap.
- Do not add third-party dependencies or modify signing/team settings (`DEVELOPMENT_TEAM`, `PRODUCT_BUNDLE_IDENTIFIER`) unless explicitly requested.
- Keep `AGENTS.md` updated as the app's domain, modules, or test targets evolve.
