"""Pure-Python HTML parsers for `gundam-gcg.com` package listings and card detail pages."""

from __future__ import annotations

import html as html_lib
import re
import urllib.parse
from html.parser import HTMLParser
from typing import Any

from shufl_api.catalog.http_client import DETAIL_BASE_URL
from shufl_api.catalog.normalizer import clean_text

PACKAGE_LINK_PATTERN = re.compile(
    r'class="[^"]*js-selectBtn-package[^"]*"[^>]*data-val="([^"]*)"[^>]*>\s*([^<]+?)\s*</a>',
    re.DOTALL,
)
CARD_DETAIL_SRC_PATTERN = re.compile(r'data-src="(detail\.php\?[^"]+)"')


class CardDetailHTMLParser(HTMLParser):
    """HTML parser matching `gundam-gcg.com`'s `.cardDetailPageContent` structure."""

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
                self.image_src = (attr_map["src"] or "").strip()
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
