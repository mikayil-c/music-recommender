"""Safe preview download and preview audio-feature analysis for v1.4.

The downloader only fetches HTTPS preview URLs from the observed Apple and
Deezer preview hosts, never follows redirects, enforces an 8-second timeout
and a 3 MB body limit, and keeps audio bytes in memory only. Nothing in this
module logs URLs or audio bytes.
"""

from __future__ import annotations

import math
import re
import time
from dataclasses import dataclass
from typing import Any, Callable
from urllib.parse import urlparse

import httpx

PREVIEW_TIMEOUT_SECONDS = 8.0
MAX_PREVIEW_BYTES = 3 * 1024 * 1024
RECCOBEATS_ANALYSIS_URL = "https://api.reccobeats.com/v1/analysis/audio-features"
MAX_RETRY_AFTER_SECONDS = 5.0

# Final allowlist verified live on 2026-12-23: iTunes preview URLs were served
# by audio-ssl.itunes.apple.com and Deezer preview URLs by
# cdnt-preview.dzcdn.net (matching cdn*-preview*.dzcdn.net).
APPLE_PREVIEW_HOSTS = frozenset({"audio-ssl.itunes.apple.com"})
DEEZER_PREVIEW_HOST_PATTERN = re.compile(
    r"^cdn[a-z0-9-]*-preview[a-z0-9-]*\.dzcdn\.net$"
)
REQUIRED_AUDIO_FEATURES = (
    "danceability",
    "energy",
    "valence",
    "acousticness",
    "instrumentalness",
    "loudness",
)


class PreviewUrlError(ValueError):
    """Raised when a preview URL or response fails validation (HTTP 422)."""


class AnalysisError(RuntimeError):
    """Raised when download or analysis fails and the endpoint should fall back."""


@dataclass(frozen=True)
class PreviewAudio:
    """In-memory audio bytes downloaded for one analysis request."""

    data: bytes
    content_type: str


def validate_preview_url(url: str) -> str:
    """Validate an external preview URL against the host allowlist and SSRF rules."""
    if not isinstance(url, str) or not url or url != url.strip():
        raise PreviewUrlError("Invalid preview URL")
    parsed = urlparse(url)
    if parsed.scheme.lower() != "https":
        raise PreviewUrlError("Preview URL must use HTTPS")
    if parsed.username is not None or parsed.password is not None:
        raise PreviewUrlError("Preview URL must not contain credentials")
    if "@" in parsed.netloc:
        raise PreviewUrlError("Preview URL must not contain credentials")
    host = (parsed.hostname or "").lower()
    if not host:
        raise PreviewUrlError("Preview URL must have a host")
    if host not in APPLE_PREVIEW_HOSTS and not DEEZER_PREVIEW_HOST_PATTERN.match(
        host
    ):
        raise PreviewUrlError("Preview URL host is not allowed")
    try:
        port = parsed.port
    except ValueError as exc:
        raise PreviewUrlError("Preview URL has an invalid port") from exc
    if port not in (None, 443):
        raise PreviewUrlError("Preview URL must use the default HTTPS port")
    if not parsed.path or parsed.path == "/":
        raise PreviewUrlError("Preview URL must point to an audio file")
    return url


class PreviewFetcher:
    """Download allowlisted preview audio into memory only."""

    def __init__(
        self,
        client: httpx.Client | None = None,
        *,
        timeout: float = PREVIEW_TIMEOUT_SECONDS,
        max_bytes: int = MAX_PREVIEW_BYTES,
    ) -> None:
        self._owns_client = client is None
        self._client = client or httpx.Client(
            timeout=httpx.Timeout(timeout),
            follow_redirects=False,
            headers={"User-Agent": "music-recommender-v1.4/1.0"},
        )
        self._max_bytes = max_bytes

    def fetch(self, url: str) -> PreviewAudio:
        """Validate and download one preview URL; keep bytes only in memory."""
        validated = validate_preview_url(url)
        try:
            with self._client.stream(
                "GET", validated, follow_redirects=False
            ) as response:
                status = response.status_code
                if 300 <= status < 400:
                    raise PreviewUrlError("Preview redirects are not allowed")
                if status != 200:
                    raise AnalysisError(
                        f"Preview download failed (HTTP {status})"
                    )
                content_type = (
                    (response.headers.get("content-type") or "")
                    .split(";")[0]
                    .strip()
                    .lower()
                )
                if not content_type.startswith("audio/"):
                    raise PreviewUrlError("Preview must be audio content")
                declared = response.headers.get("content-length")
                if declared is not None:
                    try:
                        if int(declared) > self._max_bytes:
                            raise PreviewUrlError("Preview exceeds 3 MB limit")
                    except ValueError:
                        pass
                chunks: list[bytes] = []
                total = 0
                for chunk in response.iter_bytes():
                    total += len(chunk)
                    if total > self._max_bytes:
                        raise PreviewUrlError("Preview exceeds 3 MB limit")
                    chunks.append(chunk)
        except PreviewUrlError:
            raise
        except (httpx.TimeoutException, httpx.HTTPError) as exc:
            raise AnalysisError("Preview download failed") from exc
        data = b"".join(chunks)
        if not data:
            raise AnalysisError("Preview download was empty")
        return PreviewAudio(data=data, content_type=content_type)

    def close(self) -> None:
        """Close the owned HTTP client, if any."""
        if self._owns_client:
            self._client.close()


def parse_audio_features(payload: Any) -> dict[str, float]:
    """Validate the ReccoBeats analysis response fields used by similarity."""
    if not isinstance(payload, dict):
        raise AnalysisError("Audio analysis returned an invalid response")
    features: dict[str, float] = {}
    for name in REQUIRED_AUDIO_FEATURES:
        value = payload.get(name)
        if not isinstance(value, (int, float)) or isinstance(value, bool):
            raise AnalysisError("Audio analysis response is missing features")
        number = float(value)
        if not math.isfinite(number):
            raise AnalysisError("Audio analysis returned non-finite features")
        features[name] = number
    return features


def retry_after_seconds(response: httpx.Response) -> float:
    """Honor Retry-After or ReccoBeats' retry message, capped at 5 seconds."""
    delay = 1.0
    header = response.headers.get("Retry-After")
    if header:
        try:
            delay = float(header)
        except ValueError:
            pass
    match = re.search(
        r"retry after\s+(\d+(?:\.\d+)?)\s*seconds?",
        response.text,
        re.IGNORECASE,
    )
    if match:
        delay = max(delay, float(match.group(1)))
    return min(max(delay, 0.0), MAX_RETRY_AFTER_SECONDS)


class ReccoBeatsAnalyzer:
    """Analyze preview audio with ReccoBeats, retrying HTTP 429 once."""

    def __init__(
        self,
        client: httpx.Client | None = None,
        *,
        timeout: float = PREVIEW_TIMEOUT_SECONDS,
        sleep: Callable[[float], None] = time.sleep,
        url: str = RECCOBEATS_ANALYSIS_URL,
    ) -> None:
        self._owns_client = client is None
        self._client = client or httpx.Client(
            timeout=httpx.Timeout(timeout),
            follow_redirects=False,
            headers={"User-Agent": "music-recommender-v1.4/1.0"},
        )
        self._sleep = sleep
        self._url = url

    def analyze(self, audio: bytes, content_type: str) -> dict[str, float]:
        """Upload preview bytes as multipart `audioFile` and return features."""
        if not audio:
            raise AnalysisError("Preview audio is empty")
        mime = content_type if content_type.startswith("audio/") else "audio/mp4"
        extension = (
            ".m4a" if ("mp4" in mime or "m4a" in mime) else ".mp3"
        )
        response: httpx.Response | None = None
        for attempt in range(2):
            try:
                response = self._client.post(
                    self._url,
                    files={
                        "audioFile": (
                            f"preview{extension}",
                            audio,
                            mime,
                        )
                    },
                    follow_redirects=False,
                )
            except httpx.TimeoutException as exc:
                raise AnalysisError("Audio analysis timed out") from exc
            except httpx.HTTPError as exc:
                raise AnalysisError("Audio analysis unavailable") from exc
            if response.status_code == 429 and attempt == 0:
                self._sleep(retry_after_seconds(response))
                continue
            break
        assert response is not None
        if response.status_code != 200:
            raise AnalysisError(
                f"Audio analysis failed (HTTP {response.status_code})"
            )
        try:
            payload = response.json()
        except ValueError as exc:
            raise AnalysisError(
                "Audio analysis returned an invalid response"
            ) from exc
        return parse_audio_features(payload)

    def close(self) -> None:
        """Close the owned HTTP client, if any."""
        if self._owns_client:
            self._client.close()
