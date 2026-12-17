#!/usr/bin/env python3
"""
Shufl Gundam TCG Catalog Sync & Normalization Pipeline (Ultra-Fast Pure HTTP).

Zero-Playwright, zero-Chromium high-concurrency sync pipeline using persistent
HTTP/1.1 Keep-Alive TLS sockets + gzip compression + pure Python HTMLParser.
Scrapes all official packages & alt-art variants from gundam-gcg.com ~25-40x
faster than headless browser scraping, downloads every unique artwork without
filename collisions, normalizes all text & rules metadata, audits data integrity,
and writes atomically into Shufl's app bundle:
  - shufl/Resources/catalog.json
  - shufl/Resources/CardImages.bundle/{code}-{variantIndex}.webp

Zero external pip packages are required (100% Python 3 standard library).
Optional extras in `scripts/requirements.txt`: `tqdm` (fancy progress bar),
`Pillow` (only needed if Bandai ever serves non-WebP PNG/JPEG card images).

Usage:
  # Full end-to-end sync (extract -> download -> build -> audit):
  python3 scripts/sync_catalog.py --all

  # Fast incremental update when a new set releases (skips cached pages & images):
  python3 scripts/sync_catalog.py --all --only-new

  # Individual phases:
  python3 scripts/sync_catalog.py --extract [--only-new] [--concurrency 24]
  python3 scripts/sync_catalog.py --download [--concurrency 24]
  python3 scripts/sync_catalog.py --build

  # Re-normalize existing shufl/Resources/catalog.json in place & audit (offline):
  python3 scripts/sync_catalog.py --in-place

  # Run integrity audit only on shufl/Resources/catalog.json + CardImages.bundle:
  python3 scripts/sync_catalog.py --audit
"""

from __future__ import annotations

import argparse
import concurrent.futures
import gzip
import hashlib
import html as html_lib
import http.client
import json
import logging
import os
import re
import shutil
import ssl
import subprocess
import sys
import tempfile
import threading
import time
import urllib.parse
import zlib
from datetime import datetime, timezone
from html.parser import HTMLParser
from pathlib import Path
from typing import Any, Callable, Iterable, TypeVar

logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s - %(levelname)s - %(message)s",
    datefmt="%Y-%m-%d %H:%M:%S",
)
logger = logging.getLogger("shufl.sync_catalog")

BASE_URL = "https://www.gundam-gcg.com/en/cards/index.php"
DETAIL_BASE_URL = "https://www.gundam-gcg.com/en/cards/"

DEFAULT_CACHE_DIR = Path(".cache/gundam_scraper")
DEFAULT_OUTPUT_JSON = Path("shufl/Resources/catalog.json")
DEFAULT_OUTPUT_BUNDLE = Path("shufl/Resources/CardImages.bundle")

USER_AGENT = (
    "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
    "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
)

T = TypeVar("T")
R = TypeVar("R")

# ---------------------------------------------------------------------------
# Canonical Rules & Text Cleaning Constants
# ---------------------------------------------------------------------------

KNOWN_KEYWORDS = {
    "Blocker",
    "High-Maneuver",
    "Breach",
    "First Strike",
    "Repair",
    "Suppression",
    "Support",
}

CANONICAL_CARD_TYPES = {
    "UNIT",
    "PILOT",
    "COMMAND",
    "BASE",
    "RESOURCE",
    "UNIT TOKEN",
    "BASE TOKEN",
    "EX BASE",
    "EX RESOURCE",
}

CIRCLED_COSTS = {
    "①": 1,
    "②": 2,
    "③": 3,
    "④": 4,
    "⑤": 5,
    "⑥": 6,
    "⑦": 7,
    "⑧": 8,
    "⑨": 9,
    "⑩": 10,
}

INVISIBLE_UNICODE_PATTERN = re.compile(r"[\u200b-\u200d\ufeff]")
LEADING_TRIGGER_PREFIX_PATTERN = re.compile(r"^(?:\s*/?\s*【([^】]+)】)+")
SINGLE_TRIGGER_PATTERN = re.compile(r"【([^】]+)】")
LEADING_COST_PATTERN = re.compile(r"^\s*([①②③④⑤⑥⑦⑧⑨⑩])")
KEYWORD_PATTERN = re.compile(r"<([A-Za-z][A-Za-z\- ]+?)(?:\s+(\d+))?>")
LEADING_KEYWORDS_PATTERN = re.compile(r"^(?:\s*<([A-Za-z][A-Za-z\- ]+?)(?:\s+(\d+))?>)+")
SELF_GAIN_KEYWORD_PATTERN = re.compile(
    r"(?:this Unit(?:\s+also)?\s+gains|it\s+gains)\s+<([A-Za-z][A-Za-z\- ]+?)(?:\s+(\d+))?>",
    re.IGNORECASE,
)
BRACKET_NAME_PATTERN = re.compile(r"\[([^\]]+)\]")
PAREN_TRAIT_PATTERN = re.compile(r"\(([^()]+)\)")
DUAL_PILOT_LINE_PATTERN = re.compile(r"【Pilot】\s*\[([^\]]+)\]")
TOKEN_DEPLOY_PATTERN = re.compile(
    r"\[([^\]]+)\]\((?:[^()]|\([^()]*\))*\)\s*(?:Unit|Base)\s*tokens?",
    re.IGNORECASE,
)
ENEMY_PREFIX_PATTERN = re.compile(r"\b(?:enemy|opponent(?:'s)?)\b[^.;]*$", re.IGNORECASE)
URL_ALT_SUFFIX_PATTERN = re.compile(
    r"_(?:p|r|sp|alt|c|e)(\d+)(?:_|\.[a-z0-9]+|$)", re.IGNORECASE
)
PACKAGE_LINK_PATTERN = re.compile(
    r'class="[^"]*js-selectBtn-package[^"]*"[^>]*data-val="([^"]*)"[^>]*>\s*([^<]+?)\s*</a>',
    re.S,
)
CARD_DETAIL_SRC_PATTERN = re.compile(r'data-src="(detail\.php\?[^"]+)"')


# ---------------------------------------------------------------------------
# High-Throughput Keep-Alive HTTP Client Pool (Pure Python Stdlib)
# ---------------------------------------------------------------------------


class KeepAliveHTTPClient:
    """
    Thread-local persistent HTTP/1.1 Keep-Alive + gzip client.
    Reuses TLS sockets across requests per worker thread (eliminating thousands
    of TLS handshakes) and automatically retries transient errors / reconnects.
    """

    def __init__(self, timeout: float = 25.0) -> None:
        self._timeout = timeout
        self._local = threading.local()
        self._ssl_context = ssl.create_default_context()
        self._lock = threading.Lock()
        self._all_conns: list[http.client.HTTPConnection] = []

    def _get_connection(self, scheme: str, host: str, port: int | None) -> http.client.HTTPConnection:
        conns: dict[tuple[str, str, int | None], http.client.HTTPConnection] = getattr(
            self._local, "conns", None
        )
        if conns is None:
            conns = {}
            self._local.conns = conns

        key = (scheme, host, port)
        conn = conns.get(key)
        if conn is None:
            if scheme == "https":
                conn = http.client.HTTPSConnection(
                    host, port=port, timeout=self._timeout, context=self._ssl_context
                )
            else:
                conn = http.client.HTTPConnection(host, port=port, timeout=self._timeout)
            conns[key] = conn
            with self._lock:
                self._all_conns.append(conn)
        return conn

    def _reset_connection(self, scheme: str, host: str, port: int | None) -> None:
        conns = getattr(self._local, "conns", None)
        if not conns:
            return
        conn = conns.pop((scheme, host, port), None)
        if conn is not None:
            try:
                conn.close()
            except Exception:
                pass

    def get_bytes(
        self,
        url: str,
        *,
        referer: str | None = BASE_URL,
        accept_gzip: bool = True,
        retries: int = 3,
    ) -> bytes:
        current_url = url
        for attempt in range(1, retries + 1):
            redirects = 0
            try:
                while redirects < 5:
                    parsed = urllib.parse.urlsplit(current_url)
                    scheme = parsed.scheme or "https"
                    host = parsed.hostname or ""
                    port = parsed.port
                    path = parsed.path or "/"
                    if parsed.query:
                        path = f"{path}?{parsed.query}"

                    headers = {
                        "User-Agent": USER_AGENT,
                        "Connection": "keep-alive",
                        "Accept": "*/*",
                    }
                    if accept_gzip:
                        headers["Accept-Encoding"] = "gzip, deflate"
                    if referer:
                        headers["Referer"] = referer

                    conn = self._get_connection(scheme, host, port)
                    conn.request("GET", path, headers=headers)
                    resp = conn.getresponse()
                    raw = resp.read()
                    status = resp.status
                    encoding = (resp.getheader("Content-Encoding") or "").lower()
                    location = resp.getheader("Location")
                    conn_hdr = (resp.getheader("Connection") or "").lower()

                    if conn_hdr == "close":
                        self._reset_connection(scheme, host, port)

                    if status in (301, 302, 303, 307, 308) and location:
                        current_url = urllib.parse.urljoin(current_url, location)
                        redirects += 1
                        continue

                    if status == 200:
                        if encoding == "gzip":
                            return gzip.decompress(raw)
                        if encoding == "deflate":
                            return zlib.decompress(raw)
                        return raw

                    if status in (429, 500, 502, 503, 504):
                        raise http.client.HTTPException(f"HTTP {status}")
                    raise ValueError(f"Non-retryable HTTP {status} for {current_url}")
                raise ValueError(f"Too many redirects for {url}")
            except ValueError:
                raise
            except Exception as exc:
                parsed = urllib.parse.urlsplit(current_url)
                self._reset_connection(parsed.scheme or "https", parsed.hostname or "", parsed.port)
                if attempt == retries:
                    raise RuntimeError(f"GET {current_url} failed after {retries} attempts: {exc}") from exc
                time.sleep(0.5 * attempt)

        raise RuntimeError(f"GET {url} failed")

    def get_text(self, url: str, *, referer: str | None = BASE_URL, retries: int = 3) -> str:
        raw = self.get_bytes(url, referer=referer, accept_gzip=True, retries=retries)
        return raw.decode("utf-8", errors="replace")

    def close(self) -> None:
        with self._lock:
            for conn in self._all_conns:
                try:
                    conn.close()
                except Exception:
                    pass
            self._all_conns.clear()


def run_parallel_with_progress(
    items: list[T],
    worker: Callable[[T], R],
    *,
    max_workers: int,
    desc: str,
    unit: str,
) -> list[R]:
    """Execute `worker` across `items` using ThreadPoolExecutor with tqdm or stdlib progress."""
    total = len(items)
    if total == 0:
        return []

    results: list[R | None] = [None] * total
    start = time.monotonic()

    try:
        from tqdm import tqdm  # type: ignore

        pbar = tqdm(total=total, desc=desc, unit=unit)
    except ImportError:
        pbar = None

    completed = 0
    step = max(1, total // 20)

    with concurrent.futures.ThreadPoolExecutor(max_workers=max(1, max_workers)) as pool:
        future_to_idx = {pool.submit(worker, item): idx for idx, item in enumerate(items)}
        for fut in concurrent.futures.as_completed(future_to_idx):
            idx = future_to_idx[fut]
            results[idx] = fut.result()
            completed += 1
            if pbar is not None:
                pbar.update(1)
            elif completed == total or completed % step == 0:
                elapsed = max(0.001, time.monotonic() - start)
                rate = completed / elapsed
                logger.info(
                    "%s: %d/%d (%.0f%%) · %.1f %s/s",
                    desc,
                    completed,
                    total,
                    (completed / total) * 100.0,
                    rate,
                    unit,
                )

    if pbar is not None:
        pbar.close()

    return results  # type: ignore[return-value]


# ---------------------------------------------------------------------------
# Fast Pure-Python HTML Parser for gundam-gcg.com detail.php
# ---------------------------------------------------------------------------


class CardDetailHTMLParser(HTMLParser):
    """
    Zero-dependency HTML parser matching gundam-gcg.com's `.cardDetailPageContent`
    structure exactly, converting `<br>` inside effect descriptions into `\n`.
    """

    def __init__(self) -> None:
        super().__init__(convert_charrefs=True)
        self.in_detail = False
        self.detail_depth = 0

        self.card_no: str | None = None
        self.name: str | None = None
        self.rarity: str | None = None
        self.image_src: str | None = None
        self.description: str | None = None
        self.dl_fields: dict[str, str] = {}

        # Active capture stack
        self._capture_target: str | None = None
        self._capture_depth = 0
        self._capture_buf: list[str] = []

        self._in_card_image = False
        self._card_image_depth = 0
        self._in_overview = False
        self._overview_depth = 0
        self._in_dl = False
        self._current_dt: str | None = None

    def _begin_capture(self, target: str) -> None:
        self._capture_target = target
        self._capture_depth = 1
        self._capture_buf = []

    def _finish_capture(self) -> None:
        raw = "".join(self._capture_buf)
        target = self._capture_target
        self._capture_target = None
        self._capture_depth = 0
        self._capture_buf = []

        if target == "description":
            lines = [clean_text(line) for line in raw.splitlines()]
            joined = "\n".join(line for line in lines if line)
            self.description = joined or None
        elif target == "card_no":
            self.card_no = clean_text(raw) or None
        elif target == "name":
            self.name = clean_text(raw) or None
        elif target == "rarity":
            self.rarity = clean_text(raw) or None
        elif target == "dt":
            self._current_dt = clean_text(raw)
        elif target == "dd" and self._current_dt:
            val = clean_text(raw)
            if self._current_dt not in self.dl_fields:
                self.dl_fields[self._current_dt] = val
            self._current_dt = None

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        attr_map = dict(attrs)
        classes = set((attr_map.get("class") or "").split())

        if not self.in_detail:
            if "cardDetailPageContent" in classes:
                self.in_detail = True
                self.detail_depth = 1
            return

        is_void = tag in ("br", "img", "input", "meta", "link", "hr")
        if not is_void:
            self.detail_depth += 1

        if self._capture_target is not None:
            if tag == "br" and self._capture_target == "description":
                self._capture_buf.append("\n")
            elif not is_void:
                self._capture_depth += 1
            return

        if "cardImage" in classes:
            self._in_card_image = True
            self._card_image_depth = 1
            return
        if self._in_card_image:
            if tag == "img" and self.image_src is None and attr_map.get("src"):
                self.image_src = attr_map["src"].strip()
            if not is_void:
                self._card_image_depth += 1
            return

        if "overview" in classes and "cardDataRow" in classes:
            self._in_overview = True
            self._overview_depth = 1
            return
        if self._in_overview:
            if "dataTxt" in classes and self.description is None:
                self._begin_capture("description")
                return
            if not is_void:
                self._overview_depth += 1
            return

        if "cardNo" in classes and self.card_no is None:
            self._begin_capture("card_no")
        elif "cardName" in classes and self.name is None:
            self._begin_capture("name")
        elif "rarity" in classes and self.rarity is None:
            self._begin_capture("rarity")
        elif tag == "dl":
            self._in_dl = True
            self._current_dt = None
        elif self._in_dl and tag == "dt":
            self._begin_capture("dt")
        elif self._in_dl and tag == "dd":
            self._begin_capture("dd")

    def handle_startendtag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        self.handle_starttag(tag, attrs)

    def handle_endtag(self, tag: str) -> None:
        if not self.in_detail:
            return
        if tag in ("br", "img", "input", "meta", "link", "hr"):
            return

        if self._capture_target is not None:
            self._capture_depth -= 1
            if self._capture_depth <= 0:
                self._finish_capture()
        elif self._in_card_image:
            self._card_image_depth -= 1
            if self._card_image_depth <= 0:
                self._in_card_image = False
        elif self._in_overview:
            self._overview_depth -= 1
            if self._overview_depth <= 0:
                self._in_overview = False
        elif tag == "dl" and self._in_dl:
            self._in_dl = False
            self._current_dt = None

        self.detail_depth -= 1
        if self.detail_depth <= 0:
            self.in_detail = False

    def handle_data(self, data: str) -> None:
        if self._capture_target is not None:
            self._capture_buf.append(data)


def parse_detail_html(html_text: str, card_url: str, categories: list[str]) -> dict[str, Any]:
    parser = CardDetailHTMLParser()
    parser.feed(html_text)
    parser.close()

    if not parser.card_no or not parser.name:
        raise ValueError(f"Missing cardNo or cardName in HTML for {card_url}")

    image_link = (
        urllib.parse.urljoin(DETAIL_BASE_URL, parser.image_src)
        if parser.image_src
        else None
    )

    fields = parser.dl_fields
    return {
        "card_no": parser.card_no,
        "name": parser.name,
        "rarity": parser.rarity or "",
        "image_link": image_link,
        "cost": fields.get("COST"),
        "level": fields.get("Lv."),
        "color": fields.get("COLOR"),
        "type": fields.get("TYPE"),
        "ap": fields.get("AP"),
        "hp": fields.get("HP"),
        "trait": fields.get("Trait"),
        "zone": fields.get("Zone"),
        "link": fields.get("Link"),
        "description": parser.description,
        "source_title": fields.get("Source Title"),
        "where_to_get": fields.get("Where to get it"),
        "categories": categories,
        "source_url": card_url,
    }


def parse_packages_from_index(index_html: str) -> list[tuple[str, str]]:
    """Extract unique `(package_id, package_name)` pairs from `index.php`."""
    seen: set[str] = set()
    packages: list[tuple[str, str]] = []
    for pkg_id, raw_name in PACKAGE_LINK_PATTERN.findall(index_html):
        pid = clean_text(pkg_id)
        pname = clean_text(html_lib.unescape(raw_name))
        if not pid or pid in seen:
            continue
        seen.add(pid)
        packages.append((pid, pname))
    return packages


def parse_detail_links_from_package(package_html: str) -> list[str]:
    """Extract all unique `detail.php?detailSearch=...` URLs in a package page."""
    seen: set[str] = set()
    urls: list[str] = []
    for rel in CARD_DETAIL_SRC_PATTERN.findall(package_html):
        full = urllib.parse.urljoin(DETAIL_BASE_URL, html_lib.unescape(rel))
        if full not in seen:
            seen.add(full)
            urls.append(full)
    return urls


# ---------------------------------------------------------------------------
# Text & Rule Normalization Helpers
# ---------------------------------------------------------------------------


def clean_text(text: str | None) -> str:
    if not text:
        return ""
    cleaned = INVISIBLE_UNICODE_PATTERN.sub("", str(text))
    cleaned = cleaned.replace("\u00a0", " ")
    cleaned = re.sub(r"[ \t]+", " ", cleaned)
    return cleaned.strip()


def clean_optional_field(text: str | None) -> str | None:
    cleaned = clean_text(text)
    if not cleaned or cleaned == "-":
        return None
    return cleaned


def parse_int(value: Any, default: int = 0) -> int:
    if value is None or isinstance(value, bool):
        return default
    if isinstance(value, int):
        return value
    cleaned = clean_text(str(value))
    if not cleaned or cleaned == "-":
        return default
    if cleaned.startswith("+") and cleaned[1:].isdigit():
        return int(cleaned[1:])
    if cleaned.isdigit():
        return int(cleaned)
    match = re.search(r"-?\d+", cleaned)
    return int(match.group(0)) if match else default


def normalize_key(text: str) -> str:
    return re.sub(r"\s+", " ", clean_text(text)).casefold()


def clean_effect_description(text: str, cost: int) -> str:
    cleaned = clean_text(text)
    if cost > 0:
        cleaned = re.sub(r"^[：:]\s*", "", cleaned)
    else:
        cleaned = re.sub(r"^：\s*", "", cleaned)
    return cleaned


def parse_types(raw_type: str | None, raw_description: str | None) -> list[str]:
    types: list[str] = []
    desc = clean_text(raw_description)
    if desc and DUAL_PILOT_LINE_PATTERN.search(desc):
        types.append("PILOT")

    base_type = clean_text(raw_type).replace("・", " ").replace("･", " ").upper()
    base_type = re.sub(r"\s+", " ", base_type).strip()
    if base_type and base_type not in types:
        types.append(base_type)
    return types


def parse_traits(raw_trait: str | list[str] | None) -> list[str]:
    if not raw_trait:
        return []
    if isinstance(raw_trait, list):
        return [clean_text(t) for t in raw_trait if clean_text(t)]
    cleaned = clean_text(raw_trait)
    if not cleaned or cleaned == "-":
        return []
    found = [clean_text(m) for m in PAREN_TRAIT_PATTERN.findall(cleaned)]
    return [t for t in found if t]


def parse_link(raw_link: str | dict | None, known_traits: set[str] | None = None) -> dict[str, list[str]]:
    """
    Parse Gundam TCG Link conditions cleanly.
    Strips `[Pilot Name]` brackets BEFORE scanning `(Trait)` so pilot subtitles
    like `[Amate Yuzuriha (Machu)]` never become bogus link traits.
    """
    if not raw_link:
        return {"pilots": [], "traits": []}

    if isinstance(raw_link, dict):
        pilots = [clean_text(p) for p in (raw_link.get("pilots") or []) if clean_text(p)]
        raw_traits = [clean_text(t) for t in (raw_link.get("traits") or []) if clean_text(t)]
    else:
        text = clean_text(raw_link)
        if not text or text == "-":
            return {"pilots": [], "traits": []}
        pilots = [clean_text(p) for p in BRACKET_NAME_PATTERN.findall(text) if clean_text(p)]
        without_pilots = BRACKET_NAME_PATTERN.sub(" ", text)
        raw_traits = [clean_text(t) for t in PAREN_TRAIT_PATTERN.findall(without_pilots) if clean_text(t)]

    if known_traits is not None:
        traits = [t for t in raw_traits if t in known_traits]
    else:
        traits = raw_traits

    return {
        "pilots": list(dict.fromkeys(pilots)),
        "traits": list(dict.fromkeys(traits)),
    }


def parse_effects_from_description(description_text: str | None) -> list[dict[str, Any]]:
    if not description_text:
        return []

    raw_text = INVISIBLE_UNICODE_PATTERN.sub("", description_text).replace("\u00a0", " ")
    if raw_text.strip() in ("", "-"):
        return []

    effects: list[dict[str, Any]] = []
    for raw_line in raw_text.splitlines():
        line = clean_text(raw_line)
        if not line or line == "-":
            continue

        triggers: list[str] = []
        remainder = line

        prefix_match = LEADING_TRIGGER_PREFIX_PATTERN.match(remainder)
        if prefix_match:
            prefix_text = prefix_match.group(0)
            for trig in SINGLE_TRIGGER_PATTERN.findall(prefix_text):
                cleaned_trig = clean_text(trig.replace("･", " ").replace("・", " "))
                if cleaned_trig:
                    triggers.append(cleaned_trig)
            remainder = remainder[prefix_match.end():].lstrip()

        cost = 0
        cost_match = LEADING_COST_PATTERN.match(remainder)
        if cost_match:
            cost = CIRCLED_COSTS.get(cost_match.group(1), 0)
            remainder = remainder[cost_match.end():].lstrip()

        desc = clean_effect_description(remainder, cost)
        effects.append({"triggers": triggers, "cost": cost, "description": desc})
    return effects


def infer_section(code: str, types: list[str]) -> str:
    type_set = set(types)
    if "RESOURCE" in type_set:
        return "resource"
    if code.startswith("T-") or (type_set & {"UNIT TOKEN", "BASE TOKEN", "EX BASE", "EX RESOURCE"}):
        return "tokenEX"
    return "main"


def extract_pilot_name(name: str, types: list[str], effects: list[dict[str, Any]]) -> str | None:
    if "PILOT" not in types:
        return None
    if types == ["PILOT"]:
        return clean_text(name) or None
    for effect in effects:
        if "Pilot" in (effect.get("triggers") or []):
            match = BRACKET_NAME_PATTERN.search(effect.get("description") or "")
            if match:
                return clean_text(match.group(1)) or None
    return None


def extract_keywords(types: list[str], effects: list[dict[str, Any]]) -> tuple[list[dict[str, Any]], set[str]]:
    found: dict[str, int | None] = {}
    unknown: set[str] = set()
    if not (set(types) & {"UNIT", "UNIT TOKEN"}):
        return [], unknown

    def record(kw_name: str, val_str: str | None) -> None:
        kw_name = clean_text(kw_name)
        value = int(val_str) if val_str is not None else None
        if kw_name not in KNOWN_KEYWORDS:
            unknown.add(kw_name)
            return
        existing = found.get(kw_name)
        if kw_name not in found or (value is not None and (existing is None or value > existing)):
            found[kw_name] = value

    for effect in effects:
        desc = effect.get("description") or ""
        lead = LEADING_KEYWORDS_PATTERN.match(desc)
        if lead:
            for match in KEYWORD_PATTERN.finditer(lead.group(0)):
                record(match.group(1), match.group(2))
        if not re.search(r"Choose\s+\d+\s+(?:of your|friendly|other)", desc, re.IGNORECASE):
            for match in SELF_GAIN_KEYWORD_PATTERN.finditer(desc):
                record(match.group(1), match.group(2))

    return [{"name": k, "value": found[k]} for k in sorted(found.keys())], unknown


def extract_triggers(effects: list[dict[str, Any]]) -> list[str]:
    seen: list[str] = []
    for effect in effects:
        for trig in effect.get("triggers") or []:
            cleaned = clean_text(trig)
            if cleaned and cleaned not in seen:
                seen.append(cleaned)
    return seen


def extract_token_codes(effects: list[dict[str, Any]], token_by_name: dict[str, list[str]]) -> list[str]:
    codes: list[str] = []
    for effect in effects:
        desc = effect.get("description") or ""
        if "token" not in desc.lower():
            continue
        for match in TOKEN_DEPLOY_PATTERN.finditer(desc):
            token_name = normalize_key(match.group(1))
            for code in token_by_name.get(token_name, []):
                if code not in codes:
                    codes.append(code)
    return codes


def extract_referenced_traits(effects: list[dict[str, Any]], known_traits: set[str]) -> list[str]:
    seen: list[str] = []
    for effect in effects:
        for trig in effect.get("triggers") or []:
            for match in PAREN_TRAIT_PATTERN.finditer(trig):
                candidate = clean_text(match.group(1))
                if candidate in known_traits and candidate not in seen:
                    seen.append(candidate)

        desc = TOKEN_DEPLOY_PATTERN.sub("", effect.get("description") or "")
        for match in PAREN_TRAIT_PATTERN.finditer(desc):
            candidate = clean_text(match.group(1))
            if candidate not in known_traits:
                continue
            prefix = desc[max(0, match.start() - 55):match.start()]
            if ENEMY_PREFIX_PATTERN.search(prefix):
                continue
            if candidate not in seen:
                seen.append(candidate)
    return seen


def rarity_sort_key(
    rarity: str, image_link: str = "", source_url: str = ""
) -> tuple[int, int, int, int, str, str]:
    cleaned = clean_text(rarity).upper()
    if cleaned == "-":
        cleaned = ""
    plus_count = cleaned.count("+")
    is_promo = cleaned.startswith("P")
    is_link_special = cleaned.startswith("LK")

    if plus_count == 0 and not is_promo and not is_link_special:
        tier = 0
    elif plus_count > 0 and not is_promo and not is_link_special:
        tier = 1
    elif is_link_special:
        tier = 2
    else:
        tier = 3

    url_path = urllib.parse.urlparse(image_link).path
    url_basename = os.path.basename(url_path)
    alt_match = URL_ALT_SUFFIX_PATTERN.search(url_basename)
    has_alt_suffix = 1 if alt_match else 0
    alt_num = int(alt_match.group(1)) if alt_match else 0

    return (tier, plus_count, has_alt_suffix, alt_num, cleaned, image_link or source_url)


def canonical_image_url(image_link: str) -> str:
    """Strip cache-buster query string (`?261016`) for stable hashing & deduplication."""
    parsed = urllib.parse.urlsplit(image_link)
    return urllib.parse.urlunsplit((parsed.scheme, parsed.netloc, parsed.path, "", ""))


def stable_image_cache_filename(card_code: str, image_link: str) -> str:
    """
    Generate a collision-free cache filename from card code + URL slug + short SHA-1.
    Guarantees multiple promos (`P`), multiple alt-arts (`C+`, `LR+`), or multiple
    Resources (`R-001`) NEVER collide.
    """
    canon = canonical_image_url(image_link)
    parsed = urllib.parse.urlparse(canon)
    base = os.path.basename(parsed.path)
    stem, ext = os.path.splitext(base)
    ext = ext.lstrip(".").lower()
    if not ext or len(ext) > 5 or not ext.isalnum():
        ext = "webp"
    safe_code = re.sub(r"[^A-Za-z0-9_-]", "_", card_code)
    safe_stem = re.sub(r"[^A-Za-z0-9_-]", "_", stem)[:48] or "art"
    url_hash = hashlib.sha1(canon.encode("utf-8")).hexdigest()[:8]
    return f"{safe_code}__{safe_stem}__{url_hash}.{ext}"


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
    if data[:3] == b"\xff\xd8\xff":
        return True
    return False


def ensure_webp(src_path: Path, dest_path: Path) -> bool:
    data = src_path.read_bytes()
    if not is_valid_image_bytes(data):
        return False
    if data[:4] == b"RIFF" and data[8:12] == b"WEBP":
        shutil.copy2(src_path, dest_path)
        return True

    try:
        from PIL import Image  # type: ignore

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
        "Non-WebP image %s requires Pillow (`pip install Pillow`) or `cwebp`.",
        src_path,
    )
    return False


# ---------------------------------------------------------------------------
# Phase 1: Pure HTTP Fast Extractor (--extract)
# ---------------------------------------------------------------------------


def run_extract(cache_dir: Path, only_new: bool, concurrency: int) -> Path:
    t0 = time.monotonic()
    cache_dir.mkdir(parents=True, exist_ok=True)
    raw_file = cache_dir / "raw_cards.json"

    existing_by_url: dict[str, dict[str, Any]] = {}
    if only_new and raw_file.exists():
        try:
            prev = json.loads(raw_file.read_text(encoding="utf-8"))
            for item in prev.get("cards") or []:
                if item and item.get("source_url"):
                    existing_by_url[item["source_url"]] = item
            logger.info("Incremental mode: loaded %d cached card pages", len(existing_by_url))
        except Exception as exc:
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
            except Exception as exc:
                logger.error("Failed to fetch package %s (%s): %s", pname, pid, exc)
                return pname, []

        pkg_results = run_parallel_with_progress(
            packages,
            fetch_pkg,
            max_workers=min(12, max(1, concurrency)),
            desc="Collecting package lists",
            unit="pkg",
        )

        # Deduplicate card/variant URLs globally while preserving all source packages
        url_categories: dict[str, list[str]] = {}
        for pname, links in pkg_results:
            for url in links:
                cats = url_categories.setdefault(url, [])
                if pname not in cats:
                    cats.append(pname)

        all_urls = sorted(url_categories.keys())
        logger.info(
            "Found %d unique card/variant pages across %d packages (%.1fs)",
            len(all_urls),
            len(packages),
            time.monotonic() - t0,
        )

        urls_to_fetch = [u for u in all_urls if u not in existing_by_url] if only_new else all_urls
        logger.info(
            "Fetching %d card detail pages via HTTP Keep-Alive (%d cached) ...",
            len(urls_to_fetch),
            len(all_urls) - len(urls_to_fetch),
        )

        def fetch_detail(url: str) -> dict[str, Any] | None:
            try:
                dhtml = http_client.get_text(url, referer=BASE_URL)
                return parse_detail_html(dhtml, url, url_categories[url])
            except Exception as exc:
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
            "timestamp": datetime.now(timezone.utc).isoformat(),
        },
        "cards": cards_out,
    }
    raw_file.write_text(json.dumps(payload, indent=2, ensure_ascii=False), encoding="utf-8")
    logger.info(
        "Extract finished in %.1fs: %d pages saved to %s (failed: %d)",
        time.monotonic() - t0,
        len(cards_out),
        raw_file,
        failed_count,
    )
    return raw_file


# ---------------------------------------------------------------------------
# Phase 2: High-Concurrency Keep-Alive Image Downloader (--download)
# ---------------------------------------------------------------------------


def run_download(cache_dir: Path, raw_file: Path, concurrency: int) -> Path:
    t0 = time.monotonic()
    if not raw_file.exists():
        raise FileNotFoundError(f"Raw scrape file not found: {raw_file}. Run --extract first.")

    images_dir = cache_dir / "images"
    images_dir.mkdir(parents=True, exist_ok=True)

    doc = json.loads(raw_file.read_text(encoding="utf-8"))
    raw_entries: list[dict[str, Any]] = [c for c in (doc.get("cards") or []) if isinstance(c, dict)]

    # Deduplicate download jobs by canonical image URL (ignoring ?timestamp query string)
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
        if dest_path.exists() and dest_path.stat().st_size > 12:
            if is_valid_image_bytes(dest_path.read_bytes()[:16]):
                cached_hits += 1
                continue
        pending.append((fetch_url, dest_path))

    logger.info(
        "Artworks: %d unique total (%d already cached, %d to download)",
        len(jobs),
        cached_hits,
        len(pending),
    )

    if not pending:
        return images_dir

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
            except Exception as exc:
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
    if fail_count > 0:
        logger.warning("Re-run --download to retry the %d failed artworks.", fail_count)
    return images_dir


# ---------------------------------------------------------------------------
# Phase 3: Canonical Bundle Builder (--build / --in-place)
# ---------------------------------------------------------------------------


def derive_variant_label(entry: dict[str, Any]) -> str | None:
    where = clean_optional_field(entry.get("where_to_get"))
    if where:
        return where
    cats = entry.get("categories") or []
    if cats:
        first = clean_text(cats[0])
        if first:
            return first
    return None


def build_catalog_from_raw(
    raw_file: Path,
    images_dir: Path,
    output_json: Path,
    output_bundle: Path,
) -> int:
    if not raw_file.exists():
        logger.error("Raw cards file not found: %s (run --extract first)", raw_file)
        return 1
    if not images_dir.is_dir():
        logger.error("Images cache directory not found: %s (run --download first)", images_dir)
        return 1

    prev_summary = load_catalog_summary(output_json)

    raw_doc = json.loads(raw_file.read_text(encoding="utf-8"))
    raw_entries: list[dict[str, Any]] = [
        c for c in (raw_doc.get("cards") or []) if isinstance(c, dict) and clean_text(c.get("card_no"))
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

    output_json.parent.mkdir(parents=True, exist_ok=True)
    tmp_bundle = Path(tempfile.mkdtemp(prefix="CardImages_tmp_", dir=str(output_bundle.parent)))

    normalized_cards: list[dict[str, Any]] = []
    unknown_keywords: set[str] = set()
    missing_images: list[str] = []
    deduped_identical_bytes = 0
    total_variants = 0

    try:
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
            traits = parse_traits(primary.get("trait"))
            link = parse_link(primary.get("link"), known_traits=known_traits)
            effects = parse_effects_from_description(primary.get("description"))
            triggers = extract_triggers(effects)
            has_burst = "Burst" in triggers
            keywords, unk = extract_keywords(types, effects)
            unknown_keywords.update(unk)
            pilot_name = extract_pilot_name(name, types, effects)
            token_codes = extract_token_codes(effects, token_by_name)
            referenced_traits = extract_referenced_traits(effects, known_traits)

            seen_urls: set[str] = set()
            seen_hashes: set[str] = set()
            variants: list[dict[str, Any]] = []

            for raw_var in variants_raw:
                image_link = clean_text(raw_var.get("image_link"))
                if not image_link:
                    continue
                canon_url = canonical_image_url(image_link)
                if canon_url in seen_urls:
                    continue
                seen_urls.add(canon_url)

                cached_file = images_dir / stable_image_cache_filename(code, image_link)
                if not cached_file.exists():
                    missing_images.append(f"{code}: {cached_file.name} ({image_link})")
                    continue

                digest = sha256_file(cached_file)
                if digest in seen_hashes:
                    deduped_identical_bytes += 1
                    continue
                seen_hashes.add(digest)

                variant_index = len(variants)
                variant_id = f"{code}-{variant_index}"
                dest_filename = f"{variant_id}.webp"
                if not ensure_webp(cached_file, tmp_bundle / dest_filename):
                    missing_images.append(f"{code}: invalid/unconvertible image {cached_file.name}")
                    continue

                rarity_clean = clean_text(raw_var.get("rarity"))
                if rarity_clean == "-":
                    rarity_clean = ""

                variant_obj: dict[str, Any] = {
                    "id": variant_id,
                    "rarity": rarity_clean,
                    "imageName": dest_filename,
                }
                label = derive_variant_label(raw_var)
                if label:
                    variant_obj["label"] = label
                source_url = clean_optional_field(raw_var.get("source_url"))
                if source_url:
                    variant_obj["sourceURL"] = source_url

                variants.append(variant_obj)
                total_variants += 1

            if not variants:
                missing_images.append(f"{code}: 0 valid variants")
                continue

            normalized_cards.append(
                {
                    "code": code,
                    "setCode": set_code,
                    "name": name,
                    "section": section,
                    "cost": cost,
                    "level": level,
                    "color": color,
                    "types": types,
                    "ap": ap,
                    "hp": hp,
                    "traits": traits,
                    "zone": zone,
                    "pilotName": pilot_name,
                    "link": link,
                    "triggers": triggers,
                    "hasBurst": has_burst,
                    "keywords": keywords,
                    "tokenCodes": token_codes,
                    "referencedTraits": referenced_traits,
                    "effects": effects,
                    "variants": variants,
                }
            )

        if missing_images:
            logger.error("%d missing or invalid artwork images:", len(missing_images))
            for item in missing_images[:20]:
                logger.error("  - %s", item)
            shutil.rmtree(tmp_bundle, ignore_errors=True)
            return 1

        document = {"schemaVersion": 1, "cards": normalized_cards}
        tmp_json = output_json.with_suffix(".json.tmp")
        tmp_json.write_text(json.dumps(document, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")

        if output_bundle.exists():
            shutil.rmtree(output_bundle)
        tmp_bundle.rename(output_bundle)
        tmp_json.replace(output_json)
    except Exception:
        shutil.rmtree(tmp_bundle, ignore_errors=True)
        raise

    json_kb = output_json.stat().st_size / 1024
    bundle_mb = sum(p.stat().st_size for p in output_bundle.iterdir() if p.is_file()) / (1024 * 1024)
    logger.info(
        "Generated %s (%d cards, %.1f KB) + %s (%d unique variants, %.1f MB; deduped %d identical-byte duplicates)",
        output_json,
        len(normalized_cards),
        json_kb,
        output_bundle,
        total_variants,
        bundle_mb,
        deduped_identical_bytes,
    )
    if unknown_keywords:
        logger.info("Ignored unknown <...> tags: %s", sorted(unknown_keywords))

    print_catalog_diff(prev_summary, load_catalog_summary(output_json))
    return audit_catalog(output_json, output_bundle)


def normalize_in_place(catalog_path: Path, bundle_path: Path) -> int:
    if not catalog_path.exists():
        logger.error("Catalog file not found: %s", catalog_path)
        return 1

    doc = json.loads(catalog_path.read_text(encoding="utf-8"))
    cards: list[dict[str, Any]] = doc["cards"]

    token_by_name: dict[str, list[str]] = {}
    known_traits: set[str] = set()
    for card in cards:
        for tr in card.get("traits") or []:
            cleaned = clean_text(tr)
            if cleaned:
                known_traits.add(cleaned)
        code = clean_text(card["code"])
        types = card.get("types") or []
        if code.startswith("T-") or "UNIT TOKEN" in types or "BASE TOKEN" in types:
            token_by_name.setdefault(normalize_key(card["name"]), []).append(code)

    unknown_keywords: set[str] = set()
    for card in cards:
        code = clean_text(card["code"])
        types = [clean_text(t).upper() for t in (card.get("types") or []) if clean_text(t)]
        card["code"] = code
        card["setCode"] = code.split("-")[0]
        card["name"] = clean_text(card["name"])
        card["types"] = types
        card["section"] = infer_section(code, types)
        card["cost"] = parse_int(card.get("cost"), 0)
        card["level"] = parse_int(card.get("level"), 0)
        card["ap"] = parse_int(card.get("ap"), 0)
        card["hp"] = parse_int(card.get("hp"), 0)
        card["traits"] = [clean_text(t) for t in (card.get("traits") or []) if clean_text(t)]
        card["link"] = parse_link(card.get("link"), known_traits=known_traits)

        cleaned_effects = []
        for eff in card.get("effects") or []:
            cost = parse_int(eff.get("cost"), 0)
            cleaned_effects.append(
                {
                    "triggers": [clean_text(t) for t in (eff.get("triggers") or []) if clean_text(t)],
                    "cost": cost,
                    "description": clean_effect_description(eff.get("description") or "", cost),
                }
            )
        card["effects"] = cleaned_effects
        card["triggers"] = extract_triggers(cleaned_effects)
        card["hasBurst"] = "Burst" in card["triggers"]
        kws, unk = extract_keywords(types, cleaned_effects)
        unknown_keywords.update(unk)
        card["keywords"] = kws
        card["pilotName"] = extract_pilot_name(card["name"], types, cleaned_effects) or (
            clean_text(card["pilotName"]) if card.get("pilotName") else None
        )
        card["tokenCodes"] = extract_token_codes(cleaned_effects, token_by_name)
        card["referencedTraits"] = extract_referenced_traits(cleaned_effects, known_traits)

    cards.sort(key=lambda c: c["code"])
    catalog_path.write_text(json.dumps(doc, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")
    logger.info("Normalized %s in-place (%d cards)", catalog_path, len(cards))
    if unknown_keywords:
        logger.info("Ignored unknown <...> tags: %s", sorted(unknown_keywords))
    return audit_catalog(catalog_path, bundle_path)


# ---------------------------------------------------------------------------
# Phase 4: Integrity Auditor & Diff Reporting (--audit)
# ---------------------------------------------------------------------------


def load_catalog_summary(path: Path) -> dict[str, int] | None:
    if not path.exists():
        return None
    try:
        doc = json.loads(path.read_text(encoding="utf-8"))
        return {c["code"]: len(c.get("variants") or []) for c in doc.get("cards") or []}
    except Exception:
        return None


def print_catalog_diff(before: dict[str, int] | None, after: dict[str, int] | None) -> None:
    if before is None or after is None:
        return
    added_cards = sorted(set(after.keys()) - set(before.keys()))
    removed_cards = sorted(set(before.keys()) - set(after.keys()))
    added_variants = sum(max(0, after[c] - before.get(c, 0)) for c in after)
    logger.info(
        "Catalog diff vs previous: +%d new cards, -%d removed cards, +%d new artwork variants",
        len(added_cards),
        len(removed_cards),
        added_variants,
    )
    if added_cards:
        preview = ", ".join(added_cards[:15])
        suffix = f" (+{len(added_cards) - 15} more)" if len(added_cards) > 15 else ""
        logger.info("  New card codes: %s%s", preview, suffix)


def audit_catalog(catalog_path: Path, bundle_path: Path) -> int:
    errors: list[str] = []
    if not catalog_path.exists():
        logger.error("Audit failed: missing %s", catalog_path)
        return 1
    if not bundle_path.is_dir():
        logger.error("Audit failed: missing %s", bundle_path)
        return 1

    doc = json.loads(catalog_path.read_text(encoding="utf-8"))
    cards: list[dict[str, Any]] = doc.get("cards") or []
    known_traits = {tr for c in cards for tr in (c.get("traits") or [])}
    seen_codes: set[str] = set()
    referenced_images: set[str] = set()

    for card in cards:
        code = card.get("code", "")
        if not code or code in seen_codes:
            errors.append(f"Duplicate or empty card code: {code!r}")
        seen_codes.add(code)

        name = card.get("name", "")
        if INVISIBLE_UNICODE_PATTERN.search(name):
            errors.append(f"{code}: invisible Unicode character in name {name!r}")

        if not isinstance(card.get("level"), int) or not isinstance(card.get("cost"), int):
            errors.append(f"{code}: level/cost must be integers")

        types = card.get("types") or []
        unknown_types = [t for t in types if t not in CANONICAL_CARD_TYPES]
        if unknown_types:
            errors.append(f"{code}: unknown card types {unknown_types}")

        if code.startswith("T-") and card.get("section") != "tokenEX":
            errors.append(f"{code}: T-* token card must be in section 'tokenEX'")

        if card.get("keywords") and not (set(types) & {"UNIT", "UNIT TOKEN"}):
            errors.append(f"{code}: non-Unit card carries combat keywords {card['keywords']}")

        for tr in (card.get("link") or {}).get("traits") or []:
            if tr not in known_traits:
                errors.append(f"{code}: bogus link trait {tr!r} not in catalog traits")

        for eff in card.get("effects") or []:
            desc = eff.get("description") or ""
            if INVISIBLE_UNICODE_PATTERN.search(desc):
                errors.append(f"{code}: invisible Unicode character in effect description")
            if desc.startswith("："):
                errors.append(f"{code}: effect description still starts with full-width colon")

        variants = card.get("variants") or []
        if not variants:
            errors.append(f"{code}: card has 0 variants")
        else:
            first_tier = rarity_sort_key(variants[0].get("rarity") or "")[0]
            min_tier = min(rarity_sort_key(v.get("rarity") or "")[0] for v in variants)
            if first_tier != min_tier:
                errors.append(
                    f"{code}: base variant is not first ({[v.get('rarity') for v in variants]})"
                )
            for v in variants:
                img_name = v.get("imageName") or ""
                referenced_images.add(img_name)
                img_path = bundle_path / img_name
                if not img_path.exists():
                    errors.append(f"{code}: missing image {img_name}")
                elif not is_valid_image_bytes(img_path.read_bytes()[:16]):
                    errors.append(f"{code}: corrupt image header in {img_name}")

    orphan_bundle_files = [
        p.name for p in bundle_path.iterdir() if p.is_file() and p.name not in referenced_images
    ]
    if orphan_bundle_files:
        logger.warning(
            "Bundle contains %d unreferenced image files (e.g. %s)",
            len(orphan_bundle_files),
            orphan_bundle_files[:5],
        )

    if errors:
        logger.error("Catalog audit FAILED with %d issue(s):", len(errors))
        for err in errors[:25]:
            logger.error("  - %s", err)
        return 1

    logger.info(
        "Catalog audit PASSED: %d cards, %d verified WebP variants, 0 integrity issues.",
        len(cards),
        len(referenced_images),
    )
    return 0


# ---------------------------------------------------------------------------
# CLI Entry Point
# ---------------------------------------------------------------------------


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Ultra-fast pure-HTTP Gundam TCG catalog sync, normalization & audit for Shufl."
    )
    parser.add_argument("--all", action="store_true", help="Run extract -> download -> build -> audit.")
    parser.add_argument("--extract", action="store_true", help="Scrape card metadata from gundam-gcg.com.")
    parser.add_argument("--only-new", action="store_true", help="Incremental extract: skip already cached card URLs.")
    parser.add_argument("--download", action="store_true", help="Download all unique variant artworks into cache.")
    parser.add_argument("--build", action="store_true", help="Normalize cached scrape + images into Shufl bundle.")
    parser.add_argument("--in-place", action="store_true", help="Re-normalize existing catalog.json in place & audit.")
    parser.add_argument("--audit", action="store_true", help="Run integrity audit on catalog.json + CardImages.bundle.")
    parser.add_argument("--cache-dir", default=str(DEFAULT_CACHE_DIR), help="Cache directory for raw scrape & images.")
    parser.add_argument("--raw-json", default=None, help="Override path to raw_cards.json.")
    parser.add_argument("--images-dir", default=None, help="Override path to cached source images.")
    parser.add_argument("--output-json", default=str(DEFAULT_OUTPUT_JSON))
    parser.add_argument("--output-bundle", default=str(DEFAULT_OUTPUT_BUNDLE))
    parser.add_argument(
        "--concurrency",
        type=int,
        default=24,
        help="Concurrent Keep-Alive HTTP worker threads (default: 24).",
    )
    return parser.parse_args()


def main() -> int:
    args = parse_args()
    cache_dir = Path(args.cache_dir)
    raw_file = Path(args.raw_json) if args.raw_json else (cache_dir / "raw_cards.json")
    images_dir = Path(args.images_dir) if args.images_dir else (cache_dir / "images")
    output_json = Path(args.output_json)
    output_bundle = Path(args.output_bundle)

    if args.audit:
        return audit_catalog(output_json, output_bundle)

    if args.in_place:
        return normalize_in_place(output_json, output_bundle)

    run_all = args.all
    if not any([run_all, args.extract, args.download, args.build]):
        logger.error("Specify one of: --all, --extract, --download, --build, --in-place, or --audit")
        return 1

    if run_all or args.extract:
        run_extract(cache_dir=cache_dir, only_new=args.only_new, concurrency=args.concurrency)

    if run_all or args.download:
        run_download(cache_dir=cache_dir, raw_file=raw_file, concurrency=args.concurrency)

    if run_all or args.build:
        return build_catalog_from_raw(
            raw_file=raw_file,
            images_dir=images_dir,
            output_json=output_json,
            output_bundle=output_bundle,
        )

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
