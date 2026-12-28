"""Stage 1b (optional): High-concurrency Keep-Alive artwork downloader & WebP validator."""

from __future__ import annotations

import hashlib
import json
import logging
import shutil
import subprocess
import time
from pathlib import Path
from typing import Any

from shufl_api.catalog.http_client import BASE_URL, KeepAliveHTTPClient, run_parallel_with_progress
from shufl_api.catalog.normalizer import (
    canonical_image_url,
    clean_text,
    stable_image_cache_filename,
)

logger = logging.getLogger("shufl_api.catalog.images")


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def is_valid_image_bytes(data: bytes) -> bool:
    if len(data) < 12:
        return False
    if data[:4] == b"RIFF" and data[8:12] == b"WEBP":
        return True
    if data[:8] == b"\x89PNG\r\n\x1a\n":
        return True
    return data[:3] == b"\xff\xd8\xff"


def ensure_webp(src_path: Path, dest_path: Path) -> bool:
    data = src_path.read_bytes()
    if not is_valid_image_bytes(data):
        return False
    if data[:4] == b"RIFF" and data[8:12] == b"WEBP":
        shutil.copy2(src_path, dest_path)
        return True

    try:
        from PIL import Image  # type: ignore[import-untyped]

        with Image.open(src_path) as img:
            img.save(dest_path, format="WEBP", quality=90, method=6)
        return dest_path.exists() and dest_path.stat().st_size > 0
    except ImportError:
        pass

    cwebp_bin = shutil.which("cwebp")
    if cwebp_bin:
        res = subprocess.run(
            [cwebp_bin, "-quiet", "-q", "90", str(src_path), "-o", str(dest_path)],
            check=False,
        )
        return res.returncode == 0 and dest_path.exists()

    logger.error(
        "Non-WebP image %s requires Pillow (`pip install shufl-api[images]`) or `cwebp`.",
        src_path,
    )
    return False


def download_artworks(
    raw_file: Path,
    images_dir: Path,
    *,
    concurrency: int = 24,
) -> dict[str, int]:
    """Download all unique variant artworks from `raw_cards.json` into `images_dir`."""
    t0 = time.monotonic()
    if not raw_file.exists():
        raise FileNotFoundError(f"Raw scrape file not found: {raw_file}. Run extract first.")

    images_dir.mkdir(parents=True, exist_ok=True)

    doc = json.loads(raw_file.read_text(encoding="utf-8"))
    raw_entries: list[dict[str, Any]] = [
        c for c in (doc.get("cards") or []) if isinstance(c, dict)
    ]

    jobs: dict[str, tuple[str, Path]] = {}
    for entry in raw_entries:
        code = clean_text(entry.get("card_no"))
        link = clean_text(entry.get("image_link"))
        if not code or not link:
            continue
        canon = canonical_image_url(link)
        if canon not in jobs:
            fname = stable_image_cache_filename(code, link)
            jobs[canon] = (link, images_dir / fname)

    pending: list[tuple[str, Path]] = []
    cached_hits = 0
    for fetch_url, dest_path in jobs.values():
        if (
            dest_path.exists()
            and dest_path.stat().st_size > 12
            and is_valid_image_bytes(dest_path.read_bytes()[:16])
        ):
            cached_hits += 1
            continue
        pending.append((fetch_url, dest_path))

    logger.info(
        "Artworks: %d unique total (%d cached, %d to download)",
        len(jobs),
        cached_hits,
        len(pending),
    )
    if not pending:
        return {"total": len(jobs), "cached": cached_hits, "downloaded": 0, "failed": 0}

    http_client = KeepAliveHTTPClient(timeout=25.0)
    try:

        def download_job(job: tuple[str, Path]) -> bool:
            img_url, dest = job
            try:
                data = http_client.get_bytes(img_url, referer=BASE_URL, accept_gzip=False)
                if not is_valid_image_bytes(data):
                    raise ValueError(f"Invalid image header ({len(data)} bytes)")
                tmp = dest.with_suffix(dest.suffix + ".part")
                tmp.write_bytes(data)
                tmp.replace(dest)
                return True
            except (OSError, RuntimeError, ValueError) as exc:
                logger.error("Failed image %s: %s", img_url, exc)
                return False

        outcomes = run_parallel_with_progress(
            pending,
            download_job,
            max_workers=max(1, concurrency),
            desc="Downloading artworks",
            unit="img",
        )
    finally:
        http_client.close()

    ok_count = sum(1 for o in outcomes if o)
    fail_count = len(outcomes) - ok_count
    logger.info(
        "Download finished in %.1fs: %d downloaded, %d cached, %d failed",
        time.monotonic() - t0,
        ok_count,
        cached_hits,
        fail_count,
    )
    return {
        "total": len(jobs),
        "cached": cached_hits,
        "downloaded": ok_count,
        "failed": fail_count,
    }
