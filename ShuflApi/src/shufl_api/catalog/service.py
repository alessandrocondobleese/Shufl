"""High-level Stage 1 catalog orchestration: extract (`gundam-gcg.com`), normalize & build."""

from __future__ import annotations

import json
import logging
import time
import urllib.parse
from datetime import UTC, datetime
from pathlib import Path
from typing import Any

from shufl_api.catalog.auditor import (
    AuditReport,
    CatalogDiff,
    audit_enriched_catalog,
    compute_catalog_diff,
    load_catalog_fingerprints,
)
from shufl_api.catalog.html_parser import (
    parse_detail_html,
    parse_detail_links_from_package,
    parse_packages_from_index,
)
from shufl_api.catalog.http_client import BASE_URL, KeepAliveHTTPClient, run_parallel_with_progress
from shufl_api.catalog.images import sha256_file
from shufl_api.catalog.models import (
    CardEffect,
    CardKeyword,
    CardLink,
    EnrichedCard,
    EnrichedCatalogDocument,
    EnrichedVariant,
)
from shufl_api.catalog.normalizer import (
    canonical_image_url,
    clean_optional_field,
    clean_text,
    compute_card_content_hash,
    extract_keywords,
    extract_pilot_name,
    extract_referenced_traits,
    extract_token_codes,
    extract_triggers,
    infer_section,
    is_alt_art_rarity,
    normalize_key,
    parse_effects_from_description,
    parse_int,
    parse_link,
    parse_products,
    parse_series,
    parse_traits,
    parse_types,
    parse_zones,
    rarity_sort_key,
    stable_image_cache_filename,
)

logger = logging.getLogger("shufl_api.catalog.service")


def extract_raw_cards(
    raw_file: Path,
    *,
    only_new: bool = True,
    concurrency: int = 24,
) -> Path:
    """Stage 1a (scrape): fetch official packages & card detail HTML pages from `gundam-gcg.com`."""
    t0 = time.monotonic()
    raw_file.parent.mkdir(parents=True, exist_ok=True)

    existing_by_url: dict[str, dict[str, Any]] = {}
    if only_new and raw_file.exists():
        try:
            prev = json.loads(raw_file.read_text(encoding="utf-8"))
            for item in prev.get("cards") or []:
                if item and item.get("source_url"):
                    existing_by_url[item["source_url"]] = item
            logger.info("Incremental mode: loaded %d cached card pages", len(existing_by_url))
        except (OSError, ValueError, TypeError) as exc:
            logger.warning("Could not read existing cache %s: %s", raw_file, exc)

    http_client = KeepAliveHTTPClient(timeout=25.0)
    try:
        logger.info("Fetching official package list from %s ...", BASE_URL)
        index_html = http_client.get_text(BASE_URL, referer=None)
        packages = parse_packages_from_index(index_html)
        if not packages:
            raise RuntimeError("Could not parse any package IDs from gundam-gcg.com index.php")
        logger.info("Found %d official packages", len(packages))

        def fetch_pkg(pkg: tuple[str, str]) -> tuple[str, list[str]]:
            pid, pname = pkg
            url = f"{BASE_URL}?package={urllib.parse.quote(pid)}"
            try:
                page_html = http_client.get_text(url, referer=BASE_URL)
                return pname, parse_detail_links_from_package(page_html)
            except (OSError, RuntimeError, ValueError) as exc:
                logger.error("Failed to fetch package %s (%s): %s", pname, pid, exc)
                return pname, []

        pkg_results = run_parallel_with_progress(
            packages,
            fetch_pkg,
            max_workers=min(12, max(1, concurrency)),
            desc="Collecting package lists",
            unit="pkg",
        )

        url_categories: dict[str, list[str]] = {}
        for pname, links in pkg_results:
            for url in links:
                cats = url_categories.setdefault(url, [])
                if pname not in cats:
                    cats.append(pname)

        all_urls = sorted(url_categories.keys())
        urls_to_fetch = (
            [u for u in all_urls if u not in existing_by_url] if only_new else all_urls
        )
        logger.info(
            "Found %d unique pages across %d packages (%d to fetch, %d cached)",
            len(all_urls),
            len(packages),
            len(urls_to_fetch),
            len(all_urls) - len(urls_to_fetch),
        )

        def fetch_detail(url: str) -> dict[str, Any] | None:
            try:
                dhtml = http_client.get_text(url, referer=BASE_URL)
                return parse_detail_html(dhtml, url, url_categories[url])
            except (OSError, RuntimeError, ValueError) as exc:
                logger.error("Failed detail %s: %s", url, exc)
                return None

        fetched = run_parallel_with_progress(
            urls_to_fetch,
            fetch_detail,
            max_workers=max(1, concurrency),
            desc="Scraping card details",
            unit="card",
        )
    finally:
        http_client.close()

    failed_count = sum(1 for item in fetched if item is None)
    merged_by_url = dict(existing_by_url)
    for item in fetched:
        if item is not None and item.get("source_url"):
            merged_by_url[item["source_url"]] = item

    cards_out: list[dict[str, Any]] = []
    for url in sorted(merged_by_url.keys()):
        entry = merged_by_url[url]
        if url in url_categories:
            entry["categories"] = url_categories[url]
        cards_out.append(entry)

    payload = {
        "metadata": {
            "total_packages": len(packages),
            "unique_urls": len(all_urls),
            "collected_pages": len(cards_out),
            "failed_pages": failed_count,
            "elapsed_seconds": round(time.monotonic() - t0, 2),
            "timestamp": datetime.now(UTC).isoformat(),
        },
        "cards": cards_out,
    }
    tmp_raw = raw_file.with_suffix(".json.tmp")
    tmp_raw.write_text(json.dumps(payload, indent=2, ensure_ascii=False), encoding="utf-8")
    tmp_raw.replace(raw_file)
    logger.info(
        "Extract finished in %.1fs: %d pages saved to %s (failed: %d)",
        time.monotonic() - t0,
        len(cards_out),
        raw_file,
        failed_count,
    )
    return raw_file


def build_enriched_catalog(
    raw_file: Path,
    output_json: Path,
    *,
    images_dir: Path | None = None,
) -> tuple[EnrichedCatalogDocument, CatalogDiff | None, AuditReport]:
    """
    Stage 1a (normalize): build `catalog_enriched.json` from `raw_cards.json`.
    Does NOT require downloaded WebP files — when `images_dir` exists, opportunistically
    computes SHA-256 hashes to deduplicate identical-byte artworks.
    """
    if not raw_file.exists():
        raise FileNotFoundError(f"Raw cards file not found: {raw_file}. Run extract first.")

    prev_fingerprints = load_catalog_fingerprints(output_json)
    raw_doc = json.loads(raw_file.read_text(encoding="utf-8"))
    raw_entries: list[dict[str, Any]] = [
        c
        for c in (raw_doc.get("cards") or [])
        if isinstance(c, dict) and clean_text(c.get("card_no"))
    ]

    grouped: dict[str, list[dict[str, Any]]] = {}
    for entry in raw_entries:
        code = clean_text(entry["card_no"])
        grouped.setdefault(code, []).append(entry)

    # First pass: collect canonical traits & token lookup
    known_traits: set[str] = set()
    token_by_name: dict[str, list[str]] = {}
    for code, variants_raw in grouped.items():
        variants_sorted = sorted(
            variants_raw,
            key=lambda v: rarity_sort_key(
                v.get("rarity") or "",
                v.get("image_link") or "",
                v.get("source_url") or "",
            ),
        )
        primary = variants_sorted[0]
        for tr in parse_traits(primary.get("trait")):
            known_traits.add(tr)
        types = parse_types(primary.get("type"), primary.get("description"))
        if code.startswith("T-") or "UNIT TOKEN" in types or "BASE TOKEN" in types:
            key = normalize_key(primary.get("name") or "")
            if key:
                token_by_name.setdefault(key, []).append(code)

    normalized_cards: list[EnrichedCard] = []
    unknown_keywords: set[str] = set()
    deduped_identical_bytes = 0
    total_variants = 0
    use_images_dir = images_dir is not None and images_dir.is_dir()

    for code in sorted(grouped.keys()):
        variants_raw = sorted(
            grouped[code],
            key=lambda v: rarity_sort_key(
                v.get("rarity") or "",
                v.get("image_link") or "",
                v.get("source_url") or "",
            ),
        )
        primary = variants_raw[0]
        set_code = code.split("-")[0]
        name = clean_text(primary.get("name"))
        types = parse_types(primary.get("type"), primary.get("description"))
        section = infer_section(code, types)
        cost = parse_int(primary.get("cost"), 0)
        level = parse_int(primary.get("level"), 0)
        ap = parse_int(primary.get("ap"), 0)
        hp = parse_int(primary.get("hp"), 0)
        color = clean_optional_field(primary.get("color"))
        zone = clean_optional_field(primary.get("zone"))
        zones = parse_zones(zone)
        traits = parse_traits(primary.get("trait"))
        link_dict = parse_link(primary.get("link"), known_traits=known_traits)
        effects_raw = parse_effects_from_description(primary.get("description"))
        triggers = extract_triggers(effects_raw)
        has_burst = "Burst" in triggers
        keywords_raw, unk = extract_keywords(types, effects_raw)
        unknown_keywords.update(unk)
        pilot_name = extract_pilot_name(name, types, effects_raw)
        token_codes = extract_token_codes(effects_raw, token_by_name)
        referenced_traits = extract_referenced_traits(effects_raw, known_traits)

        # Merge series across variants in case alt-arts carry a populated Source Title
        series_list: list[str] = []
        for raw_var in variants_raw:
            for s in parse_series(raw_var.get("source_title")):
                if s not in series_list:
                    series_list.append(s)

        # Deduplicate variants by canonical image URL (and by image SHA-256 when cached locally)
        variants_by_url: dict[str, EnrichedVariant] = {}
        seen_hashes: dict[str, EnrichedVariant] = {}
        variants: list[EnrichedVariant] = []

        for raw_var in variants_raw:
            image_link = clean_text(raw_var.get("image_link"))
            label, products = parse_products(raw_var)
            canon_url = canonical_image_url(image_link) if image_link else ""

            if canon_url and canon_url in variants_by_url:
                existing_var = variants_by_url[canon_url]
                for prod in products:
                    if prod not in existing_var.products:
                        existing_var.products.append(prod)
                continue

            digest: str | None = None
            if use_images_dir and image_link:
                cached_file = images_dir / stable_image_cache_filename(code, image_link)  # type: ignore[operator]
                if cached_file.exists():
                    digest = sha256_file(cached_file)
                    if digest in seen_hashes:
                        deduped_identical_bytes += 1
                        existing_var = seen_hashes[digest]
                        for prod in products:
                            if prod not in existing_var.products:
                                existing_var.products.append(prod)
                        continue

            variant_index = len(variants)
            variant_id = f"{code}-{variant_index}"
            rarity_clean = clean_text(raw_var.get("rarity"))
            if rarity_clean == "-":
                rarity_clean = ""

            var_model = EnrichedVariant(
                id=variant_id,
                rarity=rarity_clean,
                is_alt_art=is_alt_art_rarity(rarity_clean, variant_index),
                image_name=f"{variant_id}.webp",
                image_url=canon_url or None,
                label=label,
                products=products,
                source_url=clean_optional_field(raw_var.get("source_url")),
                image_sha256=digest,
            )
            variants.append(var_model)
            if canon_url:
                variants_by_url[canon_url] = var_model
            if digest:
                seen_hashes[digest] = var_model
            total_variants += 1

        card_model = EnrichedCard(
            code=code,
            set_code=set_code,
            name=name,
            section=section,  # type: ignore[arg-type]
            cost=cost,
            level=level,
            color=color,
            types=types,
            ap=ap,
            hp=hp,
            traits=traits,
            zone=zone,
            zones=zones,
            series=series_list,
            pilot_name=pilot_name,
            link=CardLink(**link_dict),
            triggers=triggers,
            has_burst=has_burst,
            keywords=[CardKeyword(**k) for k in keywords_raw],
            token_codes=token_codes,
            referenced_traits=referenced_traits,
            effects=[CardEffect(**e) for e in effects_raw],
            variants=variants,
        )
        card_model.content_hash = compute_card_content_hash(card_model.model_dump())
        normalized_cards.append(card_model)

    doc = EnrichedCatalogDocument(
        schema_version=2,
        generated_at=datetime.now(UTC).isoformat(),
        total_cards=len(normalized_cards),
        total_variants=total_variants,
        cards=normalized_cards,
    )

    output_json.parent.mkdir(parents=True, exist_ok=True)
    tmp_json = output_json.with_suffix(".json.tmp")
    tmp_json.write_text(doc.model_dump_json(indent=None), encoding="utf-8")
    tmp_json.replace(output_json)

    logger.info(
        "Built %s: %d cards, %d variants (deduped %d identical-byte images)",
        output_json,
        doc.total_cards,
        doc.total_variants,
        deduped_identical_bytes,
    )
    if unknown_keywords:
        logger.info("Ignored unknown <...> tags: %s", sorted(unknown_keywords))

    diff = compute_catalog_diff(prev_fingerprints, load_catalog_fingerprints(output_json))
    if diff is not None:
        logger.info(
            "Catalog diff: +%d added, ~%d modified, -%d removed, +%d new variants",
            len(diff.added_cards),
            len(diff.modified_cards),
            len(diff.removed_cards),
            diff.added_variants,
        )

    report = audit_enriched_catalog(output_json)
    return doc, diff, report
