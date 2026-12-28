"""Optional iOS exporter (`--export-ios`): generates strict Shufl v1 `catalog.json` + `CardImages.bundle`."""

from __future__ import annotations

import json
import logging
import shutil
import tempfile
from pathlib import Path

from shufl_api.catalog.auditor import audit_enriched_catalog
from shufl_api.catalog.images import ensure_webp
from shufl_api.catalog.models import EnrichedCatalogDocument
from shufl_api.catalog.normalizer import stable_image_cache_filename

logger = logging.getLogger("shufl_api.catalog.ios_exporter")


def export_ios_bundle(
    enriched_catalog_path: Path,
    images_cache_dir: Path,
    target_resources_dir: Path,
) -> Path:
    """
    Atomically write strict schemaVersion=1 `catalog.json` and `CardImages.bundle/`
    into `target_resources_dir` (e.g. `../Shufl/shufl/Resources`).
    """
    if not enriched_catalog_path.exists():
        raise FileNotFoundError(f"Enriched catalog not found: {enriched_catalog_path}")
    if not images_cache_dir.is_dir():
        raise FileNotFoundError(
            f"Images cache directory not found: {images_cache_dir}. Run download-images first."
        )

    doc = EnrichedCatalogDocument.model_validate_json(
        enriched_catalog_path.read_text(encoding="utf-8")
    )

    target_resources_dir.mkdir(parents=True, exist_ok=True)
    output_json = target_resources_dir / "catalog.json"
    output_bundle = target_resources_dir / "CardImages.bundle"

    tmp_bundle = Path(
        tempfile.mkdtemp(prefix="CardImages_tmp_", dir=str(target_resources_dir))
    )
    missing: list[str] = []

    try:
        for card in doc.cards:
            for variant in card.variants:
                if not variant.image_url:
                    missing.append(f"{card.code}/{variant.id}: missing image_url")
                    continue
                cached = images_cache_dir / stable_image_cache_filename(
                    card.code, variant.image_url
                )
                if not cached.exists():
                    missing.append(f"{card.code}/{variant.id}: missing cached file {cached.name}")
                    continue
                dest = tmp_bundle / variant.image_name
                if not ensure_webp(cached, dest):
                    missing.append(f"{card.code}/{variant.id}: invalid/unconvertible {cached.name}")

        if missing:
            shutil.rmtree(tmp_bundle, ignore_errors=True)
            preview = "; ".join(missing[:10])
            raise RuntimeError(
                f"Cannot export iOS bundle: {len(missing)} missing/invalid artworks ({preview})"
            )

        v1_doc = doc.to_ios_v1_document()
        tmp_json = output_json.with_suffix(".json.tmp")
        tmp_json.write_text(
            json.dumps(v1_doc, ensure_ascii=False, separators=(",", ":")),
            encoding="utf-8",
        )

        if output_bundle.exists():
            shutil.rmtree(output_bundle)
        tmp_bundle.rename(output_bundle)
        tmp_json.replace(output_json)
    except Exception:
        shutil.rmtree(tmp_bundle, ignore_errors=True)
        raise

    report = audit_enriched_catalog(enriched_catalog_path, bundle_dir=output_bundle)
    if not report.passed:
        raise RuntimeError(f"iOS export audit failed with {len(report.errors)} error(s)")

    logger.info(
        "Exported iOS bundle to %s (%d cards, %d verified WebP variants)",
        target_resources_dir,
        report.total_cards,
        report.checked_images,
    )
    return output_json
