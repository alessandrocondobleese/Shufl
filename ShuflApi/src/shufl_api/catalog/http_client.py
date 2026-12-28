"""High-throughput Keep-Alive HTTP/1.1 TLS client & thread-pool runner (zero Playwright)."""

from __future__ import annotations

import concurrent.futures
import contextlib
import gzip
import http.client
import logging
import ssl
import threading
import time
import urllib.parse
import zlib
from collections.abc import Callable
from typing import TypeVar

logger = logging.getLogger("shufl_api.catalog.http")

BASE_URL = "https://www.gundam-gcg.com/en/cards/index.php"
DETAIL_BASE_URL = "https://www.gundam-gcg.com/en/cards/"

USER_AGENT = (
    "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
    "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
)

T = TypeVar("T")
R = TypeVar("R")


class KeepAliveHTTPClient:
    """Thread-local persistent HTTP/1.1 Keep-Alive + gzip client."""

    def __init__(self, timeout: float = 25.0) -> None:
        self._timeout = timeout
        self._local = threading.local()
        self._ssl_context = ssl.create_default_context()
        self._lock = threading.Lock()
        self._all_conns: list[http.client.HTTPConnection] = []

    def _get_connection(
        self, scheme: str, host: str, port: int | None
    ) -> http.client.HTTPConnection:
        conns: dict[tuple[str, str, int | None], http.client.HTTPConnection] | None = getattr(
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
            with contextlib.suppress(OSError, http.client.HTTPException):
                conn.close()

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
                self._reset_connection(
                    parsed.scheme or "https", parsed.hostname or "", parsed.port
                )
                if attempt == retries:
                    raise RuntimeError(
                        f"GET {current_url} failed after {retries} attempts: {exc}"
                    ) from exc
                time.sleep(0.5 * attempt)

        raise RuntimeError(f"GET {url} failed")

    def get_text(self, url: str, *, referer: str | None = BASE_URL, retries: int = 3) -> str:
        raw = self.get_bytes(url, referer=referer, accept_gzip=True, retries=retries)
        return raw.decode("utf-8", errors="replace")

    def close(self) -> None:
        with self._lock:
            for conn in self._all_conns:
                with contextlib.suppress(OSError, http.client.HTTPException):
                    conn.close()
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
        from tqdm import tqdm  # type: ignore[import-untyped]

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
