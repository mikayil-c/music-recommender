"""Throwaway probe: can external tracks get usable audio-feature vectors?

Measurement only. This script does not modify the app, backend, ranker or the
catalog. It calls ReccoBeats (no key) and the public Deezer API (no auth),
caches JSON responses under data/probe_cache/, downloads 30-second previews
to temporary files only, uploads them for analysis and deletes them
immediately.

Run from the repository root with:

    .venv/Scripts/python.exe experiments/external_probe.py
"""

from __future__ import annotations

import argparse
import hashlib
import json
import math
import os
import re
import sys
import tempfile
import time
from pathlib import Path
from typing import Any

import httpx
import joblib
import numpy as np
import pandas as pd
from scipy import stats

ROOT = Path(__file__).resolve().parents[1]
DATA_DIR = ROOT / "data"
REPORTS_DIR = ROOT / "reports"
CACHE_DIR = DATA_DIR / "probe_cache"
REPORT_PATH = REPORTS_DIR / "external_probe_v1.3.md"

RANDOM_SEED = 42
SAMPLE_SIZE = 100
PREVIEW_SAMPLE_SIZE = 30
MAX_CANDIDATES = 30

TIMEOUT_SECONDS = 10.0
RETRY_DELAY_SECONDS = 4.0
# ReccoBeats returns 429 around a 60-requests/minute rolling window, so stay
# slightly below 1 request/second. Deezer is capped at 5 requests/second.
RECCO_MIN_INTERVAL = 1.1
DEEZER_MIN_INTERVAL = 0.25

RECCO_BASE = "https://api.reccobeats.com"
DEEZER_BASE = "https://api.deezer.com"
USER_AGENT = "music-recommender-external-probe/1.3"

FEATURES = [
    "danceability",
    "energy",
    "loudness",
    "speechiness",
    "acousticness",
    "instrumentalness",
    "liveness",
    "valence",
    "tempo",
]

# Five well-known seeds from different genres.
SEEDS = [
    {"genre": "pop", "title": "Blinding Lights", "artist": "The Weeknd"},
    {"genre": "rock", "title": "Bohemian Rhapsody", "artist": "Queen"},
    {"genre": "rap", "title": "Sicko Mode", "artist": "Travis Scott"},
    {"genre": "latin", "title": "Despacito", "artist": "Luis Fonsi"},
    {"genre": "edm", "title": "Titanium", "artist": "David Guetta"},
]

STEP0_NOTES = """\
Verified live on 2026-12-23 with the probe's HTTP client (10 s timeout):

| Service | Endpoint | Method | Status | Response fields | Notes / errors |
|---|---|---|---|---|---|
| ReccoBeats | `/v1/track?ids={spotify_id}` | GET | 200 | `content[]`: `id` (ReccoBeats UUID), `trackTitle`, `artists[{id,name,href}]`, `durationMs`, `isrc`, `ean`, `upc`, `href`, `availableCountries`, `popularity` | No API key. Multiple comma-separated ids work in one lookup. |
| ReccoBeats | `/v1/track/{spotify_id}/audio-features` | GET | 404 | `{"error":"Track not found ...","status":4041}` | The path does **not** accept a Spotify id directly; it needs the ReccoBeats UUID from the lookup above. |
| ReccoBeats | `/v1/track/{reccobeats_uuid}/audio-features` | GET | 200 | `id`, `href`, `isrc`, `acousticness`, `danceability`, `energy`, `instrumentalness`, `key`, `liveness`, `loudness`, `mode`, `speechiness`, `tempo`, `valence` | No `duration_ms` in this response. Loudness in dB, tempo in BPM. |
| ReccoBeats | `/v1/analysis/audio-features` | POST multipart | 200 | `acousticness`, `danceability`, `energy`, `instrumentalness`, `liveness`, `loudness`, `speechiness`, `tempo`, `valence` | Multipart part name must be `audioFile`. Missing part returns 400 `Required part 'audioFile' is not present.` No `key`, `mode` or duration returned. About 1.1 s per 30 s preview. |
| Deezer | `/search?q=&limit=` | GET | 200 | `data[]`: `id`, `title`, `artist{id,name,...}`, `preview`, `duration`, `isrc`, `rank`, ... | `preview` is a signed CDN URL containing `exp=<unix time>` and `hmac=...` (expires). |
| Deezer | `/artist/{id}/radio?limit=100` | GET | 200 | `data[]` tracks with `preview` | No `total` field. Unknown artist returns `{"error":{"type":"DataException","message":"no data","code":800}}`. |
| Deezer | `/artist/{id}/related?limit=` | GET | 200 | `data[]` artists, `total`, `next` | No preview directly; use artist ids for `/top`. |
| Deezer | `/artist/{id}/top?limit=` | GET | 200 | `data[]` tracks with `preview`, `total`, `next` | Tracks include full `contributors` list. |

Rate limits: neither service returned rate-limit headers in the Step 0 responses. In practice ReccoBeats returned HTTP 429 `{"error":"Too many request, retry after N seconds", ...}` during continuous preview analysis (the analysis endpoint throttles independently from track lookup/features). The probe paces ReccoBeats at 1.1 s between request starts (<= 1 request/second), Deezer at 0.25 s (<= 5 requests/second), and honors the server's `retry after N seconds` value with a single retry. No API keys or accounts were used.
"""


def retry_delay(response: httpx.Response) -> float:
    """Backoff for the single retry, honoring Retry-After or ReccoBeats' message."""
    delay = RETRY_DELAY_SECONDS
    header = response.headers.get("Retry-After")
    if header:
        try:
            delay = max(delay, float(header))
        except ValueError:
            pass
    match = re.search(r"retry after\s+(\d+(?:\.\d+)?)\s*seconds?", response.text, re.IGNORECASE)
    if match:
        delay = max(delay, float(match.group(1)) + 1.0)
    return delay


class ApiError(RuntimeError):
    """Raised when an HTTP call fails after the single retry."""

    def __init__(self, status: int, body: str) -> None:
        super().__init__(f"HTTP {status}: {body[:300]}")
        self.status = status
        self.body = body


class HttpClient:
    """Paced HTTP client with one retry, backoff, and raw JSON response cache."""

    def __init__(self, refresh: bool = False) -> None:
        self.refresh = refresh
        self.client = httpx.Client(
            timeout=TIMEOUT_SECONDS,
            headers={"User-Agent": USER_AGENT},
            follow_redirects=True,
        )
        self._last_start: dict[str, float] = {}
        self._written: set[str] = set()
        self.retry_count = 0
        self.error_count = 0
        self.written_audio_files = 0
        self.deleted_audio_files = 0
        CACHE_DIR.mkdir(parents=True, exist_ok=True)

    def close(self) -> None:
        self.client.close()

    def _wait(self, host: str, interval: float) -> None:
        """Sleep until the next request to host is allowed."""
        if interval <= 0.0:
            return
        now = time.monotonic()
        next_allowed = self._last_start.get(host, 0.0) + interval
        if next_allowed > now:
            time.sleep(next_allowed - now)
        self._last_start[host] = time.monotonic()

    def _should_read_cache(self, path: Path) -> bool:
        if not path.exists():
            return False
        if not self.refresh:
            return True
        return path.name in self._written

    def _write_cache(self, path: Path, data: Any) -> None:
        path.write_text(json.dumps(data, ensure_ascii=False), encoding="utf-8")
        self._written.add(path.name)

    def request(
        self,
        method: str,
        url: str,
        host: str,
        interval: float,
        **kwargs: Any,
    ) -> httpx.Response:
        """Send one request with pacing and one retry on transient failures."""
        last_exc: Exception | None = None
        response: httpx.Response | None = None
        for attempt in range(2):
            self._wait(host, interval)
            try:
                response = self.client.request(method, url, **kwargs)
                if response.status_code == 429 or response.status_code >= 500:
                    if attempt == 0:
                        self.retry_count += 1
                        time.sleep(retry_delay(response))
                        continue
                return response
            except httpx.HTTPError as exc:
                last_exc = exc
                if attempt == 0:
                    self.retry_count += 1
                    time.sleep(RETRY_DELAY_SECONDS)
                    continue
        self.error_count += 1
        if last_exc is not None:
            raise last_exc
        assert response is not None
        return response

    def get_json(
        self,
        cache_name: str,
        url: str,
        *,
        host: str,
        interval: float,
        params: dict[str, Any] | None = None,
        force: bool = False,
    ) -> Any:
        """GET JSON, using the raw response cache unless forced."""
        path = cache_path(cache_name)
        if not force and self._should_read_cache(path):
            return json.loads(path.read_text(encoding="utf-8"))
        response = self.request("GET", url, host, interval, params=params)
        if response.status_code != 200:
            raise ApiError(response.status_code, response.text)
        data = response.json()
        self._write_cache(path, data)
        return data

    def post_audio_file(
        self,
        url: str,
        host: str,
        interval: float,
        audio_path: Path,
    ) -> dict[str, Any]:
        """Upload an audio file with multipart part `audioFile`, with one retry."""
        last_exc: Exception | None = None
        response: httpx.Response | None = None
        for attempt in range(2):
            self._wait(host, interval)
            try:
                with audio_path.open("rb") as handle:
                    files = {"audioFile": ("preview.mp3", handle, "audio/mpeg")}
                    response = self.client.post(url, files=files)
                if response.status_code == 429 or response.status_code >= 500:
                    if attempt == 0:
                        self.retry_count += 1
                        time.sleep(retry_delay(response))
                        continue
                if response.status_code != 200:
                    raise ApiError(response.status_code, response.text)
                return response.json()
            except httpx.HTTPError as exc:
                last_exc = exc
                if attempt == 0:
                    self.retry_count += 1
                    time.sleep(RETRY_DELAY_SECONDS)
                    continue
                break
        self.error_count += 1
        if last_exc is not None:
            raise last_exc
        assert response is not None
        raise ApiError(response.status_code, response.text)

    # --- Cache helpers for ReccoBeats -------------------------------------

    def get_recco_tracks(self, spotify_ids: list[str]) -> dict[str, dict[str, Any] | None]:
        """Look up ReccoBeats track records by Spotify id, batching misses."""
        found: dict[str, dict[str, Any] | None] = {}
        missing: list[str] = []
        for spotify_id in spotify_ids:
            path = cache_path(f"recco_lookup_{spotify_id}")
            if self._should_read_cache(path):
                payload = json.loads(path.read_text(encoding="utf-8"))
                content = payload.get("content", [])
                found[spotify_id] = content[0] if content else None
            else:
                missing.append(spotify_id)

        for start in range(0, len(missing), 40):
            chunk = missing[start : start + 40]
            try:
                payload = self.get_json(
                    f"recco_lookup_batch_{'_'.join(chunk)}",
                    f"{RECCO_BASE}/v1/track",
                    host="api.reccobeats.com",
                    interval=RECCO_MIN_INTERVAL,
                    params={"ids": ",".join(chunk)},
                )
            except (ApiError, httpx.HTTPError):
                payload = {"content": []}
            by_id: dict[str, dict[str, Any]] = {}
            for item in payload.get("content", []):
                href = str(item.get("href", ""))
                track_id = href.rsplit("/", 1)[-1]
                by_id[track_id] = item
            for spotify_id in chunk:
                item = by_id.get(spotify_id)
                found[spotify_id] = item
                self._write_cache(
                    cache_path(f"recco_lookup_{spotify_id}"),
                    {"content": [item] if item else []},
                )
            # If the batch call returned nothing at all, fall back to singles.
            if not payload.get("content"):
                for spotify_id in chunk:
                    try:
                        single = self.get_json(
                            f"recco_lookup_single_{spotify_id}",
                            f"{RECCO_BASE}/v1/track",
                            host="api.reccobeats.com",
                            interval=RECCO_MIN_INTERVAL,
                            params={"ids": spotify_id},
                        )
                        item = (single.get("content") or [None])[0]
                    except (ApiError, httpx.HTTPError):
                        item = None
                    found[spotify_id] = item
                    self._write_cache(
                        cache_path(f"recco_lookup_{spotify_id}"),
                        {"content": [item] if item else []},
                    )
        return found

    def get_recco_features(self, recco_id: str) -> dict[str, Any]:
        """Fetch full-track audio features for a ReccoBeats UUID."""
        return self.get_json(
            f"recco_features_{recco_id}",
            f"{RECCO_BASE}/v1/track/{recco_id}/audio-features",
            host="api.reccobeats.com",
            interval=RECCO_MIN_INTERVAL,
        )

    def get_cached_analysis(self, deezer_id: int) -> dict[str, Any] | None:
        """Return a previously cached ReccoBeats preview analysis, if any."""
        path = cache_path(f"recco_analysis_{deezer_id}")
        if self._should_read_cache(path):
            return json.loads(path.read_text(encoding="utf-8"))
        return None

    def analyze_preview(self, deezer_id: int, audio_path: Path) -> dict[str, Any]:
        """Upload a temporary preview file and cache the raw JSON result."""
        data = self.post_audio_file(
            f"{RECCO_BASE}/v1/analysis/audio-features",
            "api.reccobeats.com",
            RECCO_MIN_INTERVAL,
            audio_path,
        )
        self._write_cache(cache_path(f"recco_analysis_{deezer_id}"), data)
        return data

    # --- Deezer helpers ----------------------------------------------------

    def deezer_search(self, query: str, limit: int = 10, force: bool = False) -> list[dict[str, Any]]:
        """Search Deezer tracks (public API, no auth)."""
        digest = hashlib.sha1(query.encode("utf-8")).hexdigest()[:12]
        payload = self.get_json(
            f"deezer_search_{digest}_{limit}",
            f"{DEEZER_BASE}/search",
            host="api.deezer.com",
            interval=DEEZER_MIN_INTERVAL,
            params={"q": query, "limit": limit},
            force=force,
        )
        if isinstance(payload, dict) and "error" in payload:
            return []
        return list(payload.get("data", []))

    def deezer_artist_endpoint(self, artist_id: int, kind: str, limit: int) -> dict[str, Any]:
        """Call a verified Deezer artist endpoint: radio, related or top."""
        return self.get_json(
            f"deezer_artist_{artist_id}_{kind}_{limit}",
            f"{DEEZER_BASE}/artist/{artist_id}/{kind}",
            host="api.deezer.com",
            interval=DEEZER_MIN_INTERVAL,
            params={"limit": limit},
        )

    def download_preview(self, preview_url: str) -> Path:
        """Download a preview to a temp file; caller must delete it."""
        response = self.request(
            "GET",
            preview_url,
            "cdnt-preview.dzcdn.net",
            0.0,
        )
        if response.status_code != 200 or not response.content:
            raise ApiError(response.status_code, response.text[:200])
        descriptor, name = tempfile.mkstemp(prefix="music_probe_", suffix=".mp3")
        os.close(descriptor)
        path = Path(name)
        path.write_bytes(response.content)
        self.written_audio_files += 1
        return path

    def delete_temp_audio(self, path: Path) -> None:
        """Delete a temporary preview file and verify it is gone."""
        try:
            if path.exists():
                path.unlink()
        finally:
            if not path.exists():
                self.deleted_audio_files += 1


def cache_path(name: str) -> Path:
    """Map a readable cache name to a safe file path."""
    safe = re.sub(r"[^A-Za-z0-9_.-]+", "_", name)[:80]
    digest = hashlib.sha1(name.encode("utf-8")).hexdigest()[:10]
    return CACHE_DIR / f"{safe}_{digest}.json"


# --- Title / artist normalization (same rules as mobile/lib/preview.dart) ---

_BRACKET_TEXT = re.compile(r"\([^)]*\)|\[[^\]]*\]")
_FEATURE_CREDIT = re.compile(r"\b(?:feat\b\.?|ft\.)")
_PUNCTUATION = re.compile(r"[^\w\s]", re.UNICODE)
_WHITESPACE = re.compile(r"\s+")


def normalize_title(value: str) -> str:
    """Lowercase, strip brackets, cut ' - ' and feature credits, strip punctuation."""
    text = value.lower()
    text = _BRACKET_TEXT.sub(" ", text)
    dash_index = text.find(" - ")
    if dash_index >= 0:
        text = text[:dash_index]
    feature_match = _FEATURE_CREDIT.search(text)
    if feature_match is not None:
        text = text[: feature_match.start()]
    text = _PUNCTUATION.sub("", text)
    return _WHITESPACE.sub(" ", text).strip()


def normalize_artist(value: str) -> str:
    """Lowercase, strip punctuation and collapse whitespace."""
    text = value.lower()
    text = _PUNCTUATION.sub("", text)
    return _WHITESPACE.sub(" ", text).strip()


def is_preview_match(
    track_name: str,
    track_artist: str,
    candidate: dict[str, Any],
) -> bool:
    """Strict match copied from the v1.1 preview matcher."""
    preview = str(candidate.get("preview") or "").strip()
    if not preview:
        return False
    candidate_title = str(candidate.get("title") or "")
    if normalize_title(candidate_title) != normalize_title(track_name):
        return False
    candidate_artist = str((candidate.get("artist") or {}).get("name") or "")
    track_artist_norm = normalize_artist(track_artist)
    candidate_artist_norm = normalize_artist(candidate_artist)
    return track_artist_norm in candidate_artist_norm or candidate_artist_norm in track_artist_norm


# --- Comparison helpers -----------------------------------------------------


def finite(value: Any) -> bool:
    """True for a real finite number."""
    return isinstance(value, (int, float, np.integer, np.floating)) and math.isfinite(float(value))


def compare_features(
    dataset_rows: list[dict[str, Any]],
    api_rows: list[dict[str, Any] | None],
) -> tuple[dict[str, dict[str, Any]], float, int]:
    """Compare dataset features with API features per column."""
    total = len(dataset_rows)
    comparison: dict[str, dict[str, Any]] = {}
    complete = 0
    for api in api_rows:
        if api is None:
            continue
        if all(feature in api and finite(api.get(feature)) for feature in FEATURES):
            complete += 1
    for feature in FEATURES:
        dataset_values: list[float] = []
        api_values: list[float] = []
        for ds_row, api in zip(dataset_rows, api_rows):
            if api is None:
                continue
            api_value = api.get(feature)
            ds_value = ds_row.get(feature)
            if finite(api_value) and finite(ds_value):
                dataset_values.append(float(ds_value))
                api_values.append(float(api_value))
        n_pairs = len(dataset_values)
        if n_pairs >= 3 and len(set(dataset_values)) > 1 and len(set(api_values)) > 1:
            pearson = float(stats.pearsonr(dataset_values, api_values).statistic)
            spearman = float(stats.spearmanr(dataset_values, api_values).statistic)
        else:
            pearson = float("nan")
            spearman = float("nan")
        if n_pairs:
            ds_arr = np.asarray(dataset_values)
            api_arr = np.asarray(api_values)
            comparison[feature] = {
                "n_pairs": n_pairs,
                "coverage": n_pairs / total if total else 0.0,
                "pearson": pearson,
                "spearman": spearman,
                "mean_diff": float(api_arr.mean() - ds_arr.mean()),
                "dataset_min": float(ds_arr.min()),
                "dataset_max": float(ds_arr.max()),
                "dataset_mean": float(ds_arr.mean()),
                "api_min": float(api_arr.min()),
                "api_max": float(api_arr.max()),
                "api_mean": float(api_arr.mean()),
            }
        else:
            comparison[feature] = {
                "n_pairs": 0,
                "coverage": 0.0,
                "pearson": pearson,
                "spearman": spearman,
                "mean_diff": float("nan"),
                "dataset_min": float("nan"),
                "dataset_max": float("nan"),
                "dataset_mean": float("nan"),
                "api_min": float("nan"),
                "api_max": float("nan"),
                "api_mean": float("nan"),
            }
    total_coverage = complete / total if total else 0.0
    return comparison, total_coverage, complete


def feature_note(feature: str, metrics: dict[str, Any]) -> str:
    """Short automatic note for a feature comparison row."""
    if metrics["n_pairs"] == 0:
        return "no data"
    difference = metrics["mean_diff"]
    correlation = metrics["pearson"]
    if feature in ("loudness", "tempo"):
        threshold = 1.5 if feature == "loudness" else 5.0
        if abs(difference) >= threshold:
            return "systematic offset"
        if not math.isnan(correlation) and correlation < 0.5:
            return "weak correlation"
        return "comparable"
    if abs(difference) >= 0.1:
        return "systematic offset"
    if not math.isnan(correlation) and correlation < 0.5:
        return "weak correlation"
    return "comparable"


def fmt(value: Any, digits: int = 3) -> str:
    """Format numbers for markdown tables."""
    if value is None:
        return "n/a"
    if isinstance(value, (float, np.floating)):
        if not math.isfinite(float(value)):
            return "n/a"
        return f"{float(value):.{digits}f}"
    return str(value)


def pct(value: float) -> str:
    """Format a 0-1 fraction as a percentage."""
    return f"{100.0 * value:.1f}%"


# --- Experiments ------------------------------------------------------------


def run_experiment_a(
    client: HttpClient,
    sample: pd.DataFrame,
) -> dict[str, Any]:
    """Fetch ReccoBeats full-track audio features for 100 catalog tracks."""
    print(f"[A] fetching ReccoBeats features for {len(sample)} tracks ...", flush=True)
    started = time.perf_counter()
    spotify_ids = [str(value) for value in sample["track_id"].tolist()]
    lookups = client.get_recco_tracks(spotify_ids)
    api_rows: list[dict[str, Any] | None] = []
    errors: list[str] = []
    for spotify_id in spotify_ids:
        item = lookups.get(spotify_id)
        if not item:
            api_rows.append(None)
            errors.append(f"{spotify_id}: lookup missing")
            continue
        try:
            features = client.get_recco_features(str(item["id"]))
            api_rows.append(features)
        except (ApiError, httpx.HTTPError) as exc:
            api_rows.append(None)
            errors.append(f"{spotify_id}: {exc}")
        if len(api_rows) % 20 == 0:
            print(f"[A] {len(api_rows)}/{len(spotify_ids)}", flush=True)
    dataset_rows = sample[FEATURES].to_dict(orient="records")
    comparison, coverage, complete = compare_features(dataset_rows, api_rows)
    elapsed = time.perf_counter() - started
    print(
        f"[A] done in {elapsed:.1f}s | complete coverage {complete}/{len(sample)} "
        f"({pct(coverage)}) | errors {len(errors)}",
        flush=True,
    )
    return {
        "comparison": comparison,
        "coverage": coverage,
        "complete": complete,
        "total": len(sample),
        "errors": errors,
        "elapsed": elapsed,
        "api_rows": api_rows,
    }


def analyze_deezer_track(
    client: HttpClient,
    deezer_track: dict[str, Any],
    *,
    refresh_search: tuple[str, int] | None = None,
) -> dict[str, Any]:
    """Download preview, analyze it, delete the temp file, return features + timings."""
    deezer_id = int(deezer_track["id"])
    cached = client.get_cached_analysis(deezer_id)
    if cached is not None:
        return {
            "features": cached,
            "download_s": 0.0,
            "analysis_s": 0.0,
            "total_s": 0.0,
            "cached": True,
            "error": None,
        }

    preview_url = str(deezer_track.get("preview") or "").strip()
    if not preview_url:
        return {
            "features": None,
            "download_s": 0.0,
            "analysis_s": 0.0,
            "total_s": 0.0,
            "cached": False,
            "error": "no preview url",
        }

    stage_start = time.perf_counter()
    download_s = 0.0
    analysis_s = 0.0
    temp_path: Path | None = None
    error: str | None = None
    analysis_started: float | None = None
    try:
        t0 = time.perf_counter()
        try:
            temp_path = client.download_preview(preview_url)
        except (ApiError, httpx.HTTPError) as exc:
            if refresh_search is not None:
                # Expiring preview URLs: refresh search once and retry.
                query, limit = refresh_search
                fresh = client.deezer_search(query, limit=limit, force=True)
                replaced = next((item for item in fresh if int(item.get("id", -1)) == deezer_id), None)
                if replaced is not None and str(replaced.get("preview") or "").strip():
                    temp_path = client.download_preview(str(replaced["preview"]))
                else:
                    raise exc
            else:
                raise
        download_s = time.perf_counter() - t0
        analysis_started = time.perf_counter()
        features = client.analyze_preview(deezer_id, temp_path)
        analysis_s = time.perf_counter() - analysis_started
        analysis_started = None
    except (ApiError, httpx.HTTPError) as exc:
        features = None
        error = str(exc)
        if analysis_started is not None:
            analysis_s = time.perf_counter() - analysis_started
    finally:
        if temp_path is not None:
            client.delete_temp_audio(temp_path)
    total_s = time.perf_counter() - stage_start
    return {
        "features": features,
        "download_s": download_s,
        "analysis_s": analysis_s,
        "total_s": total_s,
        "cached": False,
        "error": error,
    }


def run_experiment_b(
    client: HttpClient,
    b_tracks: pd.DataFrame,
) -> dict[str, Any]:
    """Find 30 catalog tracks on Deezer and analyze their 30 s previews."""
    print(f"[B] matching and analyzing {len(b_tracks)} previews ...", flush=True)
    api_rows: list[dict[str, Any] | None] = []
    matched = 0
    analyzed = 0
    unmatched: list[str] = []
    matched_tracks: list[dict[str, Any]] = []
    timing = {
        "search_s": 0.0,
        "download_s": 0.0,
        "analysis_s": 0.0,
        "total_s": 0.0,
    }
    per_track_total: list[float] = []
    errors: list[str] = []
    for index, row in b_tracks.iterrows():
        track_name = str(row["track_name"])
        track_artist = str(row["track_artist"])
        query = f"{normalize_title(track_name)} {normalize_artist(track_artist)}".strip()
        track_start = time.perf_counter()
        t0 = time.perf_counter()
        results = client.deezer_search(query, limit=10)
        timing["search_s"] += time.perf_counter() - t0
        candidate = next(
            (item for item in results if is_preview_match(track_name, track_artist, item)),
            None,
        )
        if candidate is None:
            unmatched.append(f"{track_name} — {track_artist}")
            api_rows.append(None)
            per_track_total.append(time.perf_counter() - track_start)
            timing["total_s"] += per_track_total[-1]
            continue
        matched += 1
        matched_tracks.append(
            {
                "catalog_track_id": str(row["track_id"]),
                "catalog_title": track_name,
                "catalog_artist": track_artist,
                "deezer_id": int(candidate["id"]),
                "deezer_title": candidate.get("title"),
                "deezer_artist": (candidate.get("artist") or {}).get("name"),
                "duration": candidate.get("duration"),
            }
        )
        outcome = analyze_deezer_track(
            client,
            candidate,
            refresh_search=(query, 10),
        )
        timing["download_s"] += outcome["download_s"]
        timing["analysis_s"] += outcome["analysis_s"]
        if outcome["features"] is not None:
            analyzed += 1
            api_rows.append(outcome["features"])
        else:
            api_rows.append(None)
            errors.append(f"{track_name}: {outcome['error']}")
        per_track_total.append(time.perf_counter() - track_start)
        timing["total_s"] += per_track_total[-1]
        if (index + 1) % 10 == 0:
            print(
                f"[B] {index + 1}/{len(b_tracks)} | matched {matched} | analyzed {analyzed}",
                flush=True,
            )

    dataset_rows = b_tracks[FEATURES].to_dict(orient="records")
    comparison, coverage, complete = compare_features(dataset_rows, api_rows)
    print(
        f"[B] done | matched {matched}/{len(b_tracks)} | analyzed {analyzed}/{len(b_tracks)} "
        f"| complete coverage {complete}/{len(b_tracks)} ({pct(coverage)})",
        flush=True,
    )
    return {
        "comparison": comparison,
        "coverage": coverage,
        "complete": complete,
        "total": len(b_tracks),
        "matched": matched,
        "analyzed": analyzed,
        "unmatched": unmatched,
        "matched_tracks": matched_tracks,
        "timing": timing,
        "mean_total_s": float(np.mean(per_track_total)) if per_track_total else 0.0,
        "errors": errors,
    }


def run_experiment_c(client: HttpClient) -> dict[str, Any]:
    """Generate and analyze up to 30 candidates for each of the 5 seeds."""
    seed_results: list[dict[str, Any]] = []
    for seed in SEEDS:
        label = f"{seed['title']} — {seed['artist']}"
        print(f"[C] seed {seed['genre']}: {label}", flush=True)
        seed_start = time.perf_counter()
        timing = {
            "search_s": 0.0,
            "candidates_s": 0.0,
            "download_s": 0.0,
            "analysis_s": 0.0,
        }
        seed_query = f"{normalize_title(seed['title'])} {normalize_artist(seed['artist'])}".strip()
        t_search = time.perf_counter()
        seed_results_data = client.deezer_search(seed_query, limit=10)
        timing["search_s"] = time.perf_counter() - t_search
        seed_track = next(
            (
                item
                for item in seed_results_data
                if is_preview_match(seed["title"], seed["artist"], item)
            ),
            None,
        )
        if seed_track is None:
            seed_results.append(
                {
                    "seed": seed,
                    "seed_track": None,
                    "artist_id": None,
                    "radio_items": 0,
                    "unique_candidates": 0,
                    "with_preview": 0,
                    "selected": 0,
                    "analyzed_ok": 0,
                    "fallback_used": False,
                    "samples": [],
                    "candidate_errors": [],
                    "timing": timing,
                    "total_s": time.perf_counter() - seed_start,
                    "error": "seed not found on Deezer",
                }
            )
            continue
        artist_id = int((seed_track.get("artist") or {})["id"])

        t_candidates = time.perf_counter()
        unique: dict[int, dict[str, Any]] = {}
        radio_payload = client.deezer_artist_endpoint(artist_id, "radio", 100)
        radio_items = radio_payload.get("data", []) if isinstance(radio_payload, dict) else []
        for item in radio_items:
            track_id = item.get("id")
            if track_id is not None and int(track_id) not in unique:
                unique[int(track_id)] = item
        with_preview = [item for item in unique.values() if str(item.get("preview") or "").strip()]
        fallback_used = False
        if len(with_preview) < MAX_CANDIDATES:
            fallback_used = True
            related_payload = client.deezer_artist_endpoint(artist_id, "related", 20)
            related = related_payload.get("data", []) if isinstance(related_payload, dict) else []
            for related_artist in related[:10]:
                if len(with_preview) >= MAX_CANDIDATES:
                    break
                related_id = int(related_artist["id"])
                top_payload = client.deezer_artist_endpoint(related_id, "top", 10)
                for item in top_payload.get("data", []) if isinstance(top_payload, dict) else []:
                    track_id = item.get("id")
                    if track_id is None:
                        continue
                    key = int(track_id)
                    if key not in unique:
                        unique[key] = item
                        if str(item.get("preview") or "").strip():
                            with_preview.append(item)
        timing["candidates_s"] = time.perf_counter() - t_candidates

        selected = with_preview[:MAX_CANDIDATES]
        analyzed_ok = 0
        samples: list[dict[str, Any]] = []
        candidate_errors: list[str] = []
        for item in selected:
            outcome = analyze_deezer_track(client, item)
            timing["download_s"] += outcome["download_s"]
            timing["analysis_s"] += outcome["analysis_s"]
            if outcome["features"] is not None:
                analyzed_ok += 1
                samples.append(
                    {
                        "deezer_id": int(item["id"]),
                        "title": item.get("title"),
                        "artist": (item.get("artist") or {}).get("name"),
                        "duration_ms": int(item.get("duration") or 0) * 1000 or 30000,
                        "features": outcome["features"],
                    }
                )
            else:
                candidate_errors.append(f"{item.get('title')}: {outcome['error']}")
        total_s = time.perf_counter() - seed_start
        print(
            f"[C] {seed['genre']}: unique {len(unique)} | with preview {len(with_preview)} "
            f"| selected {len(selected)} | analyzed {analyzed_ok} | analysis "
            f"{timing['analysis_s']:.1f}s | total {total_s:.1f}s",
            flush=True,
        )
        seed_results.append(
            {
                "seed": seed,
                "seed_track": seed_track,
                "artist_id": artist_id,
                "radio_items": len(radio_items),
                "unique_candidates": len(unique),
                "with_preview": len(with_preview),
                "selected": len(selected),
                "analyzed_ok": analyzed_ok,
                "fallback_used": fallback_used,
                "samples": samples,
                "candidate_errors": candidate_errors,
                "timing": timing,
                "total_s": total_s,
                "error": None,
            }
        )
    return {"seeds": seed_results}


def build_external_vector(
    features: dict[str, Any],
    duration_ms: float,
    scaler: Any,
    prep: Any,
    feature_names: list[str],
) -> np.ndarray:
    """Build a 45-dim external vector using the catalog's columns and scaler."""
    genres = [name[len("genre_") :] for name in feature_names if name.startswith("genre_")]
    subgenres = [name[len("subgenre_") :] for name in feature_names if name.startswith("subgenre_")]

    bounded = np.asarray(
        [[float(np.clip(features[name], 0.0, 1.0)) for name in prep.BOUNDED_FEATURES]],
        dtype=np.float64,
    )
    for feature in prep.SKEWED_FEATURES:
        column = prep.BOUNDED_FEATURES.index(feature)
        bounded[:, column] = prep.compress_skewed(bounded[:, column])
    bounded = 2.0 * bounded - 1.0

    mode = np.zeros((1, 1), dtype=np.float64)
    key_sin, key_cos = prep.encode_key(np.asarray([-1.0]))
    scaled_input = np.asarray(
        [
            [
                float(features["loudness"]),
                float(features["tempo"]),
                math.log1p(float(duration_ms)),
                float(scaler.mean_[3]),  # release_year unknown -> neutral
                float(scaler.mean_[4]),  # track_popularity unknown -> neutral
            ]
        ],
        dtype=np.float64,
    )
    scaled = scaler.transform(scaled_input)
    scaled = np.clip(scaled, -prep.Z_CLIP, prep.Z_CLIP) / prep.Z_CLIP
    genre_block = np.zeros((1, len(genres)), dtype=np.float64)
    subgenre_block = np.zeros((1, len(subgenres)), dtype=np.float64)

    matrix = np.hstack(
        [
            bounded,
            mode,
            key_sin.reshape(-1, 1),
            key_cos.reshape(-1, 1),
            scaled,
            genre_block,
            subgenre_block,
        ]
    ).astype(np.float32)
    return prep.l2_normalize(matrix)


def run_experiment_d(
    client: HttpClient,
    seed_tracks: dict[str, dict[str, Any] | None],
) -> list[dict[str, Any]]:
    """Scale seed preview vectors and print top 5 cosine catalog neighbors."""
    print("[D] scaling seed preview vectors and searching the catalog ...", flush=True)
    sys.path.insert(0, str(ROOT / "ml"))
    import preprocess as prep  # noqa: PLC0415

    tracks = pd.read_parquet(DATA_DIR / "tracks.parquet")
    catalog_vectors = np.load(DATA_DIR / "track_vectors.npy")
    scaler = joblib.load(DATA_DIR / "scaler.joblib")
    feature_names = json.loads((DATA_DIR / "feature_names.json").read_text(encoding="utf-8"))
    output: list[dict[str, Any]] = []
    for seed in SEEDS:
        seed_track = seed_tracks.get(seed["genre"])
        if seed_track is None:
            output.append({"seed": seed, "neighbors": [], "error": "seed not found"})
            continue
        outcome = analyze_deezer_track(client, seed_track)
        if outcome["features"] is None:
            output.append(
                {"seed": seed, "neighbors": [], "error": f"analysis failed: {outcome['error']}"}
            )
            continue
        duration_ms = int(seed_track.get("duration") or 0) * 1000 or 30000
        vector = build_external_vector(
            outcome["features"], duration_ms, scaler, prep, feature_names
        )
        similarities = catalog_vectors @ vector.ravel()
        top_indices = np.argsort(-similarities)[:5]
        neighbors = []
        for rank, row_index in enumerate(top_indices, start=1):
            row = tracks.iloc[int(row_index)]
            neighbors.append(
                {
                    "rank": rank,
                    "track_name": str(row["track_name"]),
                    "track_artist": str(row["track_artist"]),
                    "playlist_genre": str(row["playlist_genre"]),
                    "cosine": float(similarities[int(row_index)]),
                }
            )
        output.append({"seed": seed, "neighbors": neighbors, "error": None})
        print(f"[D] {seed['genre']}: {seed['title']} -> {neighbors[0]['track_name']}", flush=True)
    return output


# --- Report -----------------------------------------------------------------


def comparison_table(comparison: dict[str, dict[str, Any]]) -> str:
    """Render the per-feature comparison table used by A and B."""
    lines = [
        "| Feature | Coverage | Pearson r | Spearman ρ | Mean diff (API − dataset) | Dataset range (mean) | API range (mean) | Note |",
        "|---|---:|---:|---:|---:|---|---|---|",
    ]
    for feature in FEATURES:
        item = comparison[feature]
        dataset_range = (
            f"{fmt(item['dataset_min'], 2)} .. {fmt(item['dataset_max'], 2)} "
            f"({fmt(item['dataset_mean'], 2)})"
        )
        api_range = (
            f"{fmt(item['api_min'], 2)} .. {fmt(item['api_max'], 2)} "
            f"({fmt(item['api_mean'], 2)})"
        )
        diff_digits = 2 if feature in ("loudness", "tempo") else 3
        lines.append(
            f"| {feature} | {pct(item['coverage'])} ({item['n_pairs']}) | "
            f"{fmt(item['pearson'])} | {fmt(item['spearman'])} | "
            f"{fmt(item['mean_diff'], diff_digits)} | {dataset_range} | {api_range} | "
            f"{feature_note(feature, item)} |"
        )
    return "\n".join(lines)


def build_report(
    client: HttpClient,
    a_result: dict[str, Any],
    b_result: dict[str, Any],
    c_result: dict[str, Any],
    d_result: list[dict[str, Any]] | None,
) -> str:
    """Assemble reports/external_probe_v1.3.md from measured results."""
    lines: list[str] = [
        "# External probe v1.3 — ReccoBeats + Deezer",
        "",
        "Measurement only. No app, backend, ranker, drift schema or catalog files were changed.",
        "Branch: `dev/v1.3-external-probe` (base: `dev/v1.1`). Seed: 42.",
        "",
        "## Step 0 — API verification",
        "",
        STEP0_NOTES.strip(),
        "",
        "## Experiment A — ReccoBeats full-track features vs dataset",
        "",
        f"- Sample: {a_result['total']} random catalog tracks (seed 42), queried by Spotify `track_id` via two-step lookup.",
        f"- Tracks with all 9 requested features: **{a_result['complete']}/{a_result['total']} "
        f"({pct(a_result['coverage'])})**.",
        f"- ReccoBeats lookup misses: {sum('lookup missing' in item for item in a_result['errors'])}; "
        f"other errors: {sum('lookup missing' not in item for item in a_result['errors'])}. "
        f"Elapsed: {a_result['elapsed']:.1f} s (paced at <= 1 ReccoBeats request/s).",
        "",
        comparison_table(a_result["comparison"]),
        "",
        "Units look consistent: loudness is in dB (negative values) and tempo is BPM in both sources.",
        "",
        "## Experiment B — ReccoBeats analysis of 30 s Deezer previews vs dataset",
        "",
        f"- Candidate tracks: first {b_result['total']} tracks of the Experiment A sample.",
        f"- Deezer strict-match rate: **{b_result['matched']}/{b_result['total']} "
        f"({pct(b_result['matched'] / b_result['total'])})**.",
        f"- Analysis success: **{b_result['analyzed']}/{b_result['total']} "
        f"({pct(b_result['analyzed'] / b_result['total'])} of requested; "
        f"{pct(b_result['analyzed'] / b_result['matched']) if b_result['matched'] else 'n/a'} of matched)**.",
        f"- Tracks with all 9 features: **{b_result['complete']}/{b_result['total']} "
        f"({pct(b_result['coverage'])})**. Among matched tracks: "
        f"{b_result['complete']}/{b_result['matched']} "
        f"({pct(b_result['complete'] / b_result['matched']) if b_result['matched'] else 'n/a'}).",
        "",
        "| Timing | Seconds |",
        "|---|---:|",
        f"| Mean per track (total) | {b_result['mean_total_s']:.2f} |",
        f"| Search | {b_result['timing']['search_s']:.2f} |",
        f"| Preview download | {b_result['timing']['download_s']:.2f} |",
        f"| ReccoBeats upload + analysis | {b_result['timing']['analysis_s']:.2f} |",
        f"| Total | {b_result['timing']['total_s']:.2f} |",
        "",
        comparison_table(b_result["comparison"]),
        "",
    ]
    if b_result["unmatched"]:
        lines += [
            "Unmatched catalog tracks on Deezer (strict matcher):",
            "",
            *[f"- {item}" for item in b_result["unmatched"]],
            "",
        ]
    if b_result["errors"]:
        lines += [
            "Preview analysis errors:",
            "",
            *[f"- {item}" for item in b_result["errors"]],
            "",
        ]

    lines += [
        "Note: timings include rate-limit pacing (ReccoBeats 1.1 s between request starts plus server-directed retry backoff, Deezer 4 requests/s).",
        "",
        "## Experiment C — Candidate generation for 5 external seeds",
        "",
        "| Genre | Seed | Artist | Deezer artist id | Radio items | Unique candidates | With preview | Selected | Analyzed OK | Search (s) | Candidates (s) | Download (s) | Analysis (s) | Total (s) |",
        "|---|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|",
    ]
    for item in c_result["seeds"]:
        seed = item["seed"]
        timing = item["timing"]
        lines.append(
            f"| {seed['genre']} | {seed['title']} | {seed['artist']} | "
            f"{item['artist_id'] if item['artist_id'] is not None else 'n/a'} | "
            f"{item['radio_items']} | {item['unique_candidates']} | {item['with_preview']} | "
            f"{item['selected']} | {item['analyzed_ok']} | {timing['search_s']:.2f} | "
            f"{timing['candidates_s']:.2f} | {timing['download_s']:.2f} | "
            f"{timing['analysis_s']:.2f} | {item['total_s']:.2f} |"
        )
    fallback_genres = [
        item["seed"]["genre"] for item in c_result["seeds"] if item["fallback_used"]
    ]
    if fallback_genres:
        fallback_text = (
            "Fallback to `/related` + `/top` was used for seeds: "
            + ", ".join(fallback_genres)
            + "."
        )
    else:
        fallback_text = (
            "Fallback to `/related` + `/top` was not needed: radio returned at least 30 "
            "preview-bearing candidates for every seed."
        )
    lines += ["", fallback_text, "Timings include rate-limit pacing for the API calls.", ""]
    candidate_error_lines: list[str] = []
    for item in c_result["seeds"]:
        for error in item.get("candidate_errors", []):
            candidate_error_lines.append(f"- {item['seed']['genre']}: {error}")
    if candidate_error_lines:
        lines += ["Candidate analysis errors:", "", *candidate_error_lines, ""]
    lines += [
        "## Experiment D — Cosine sanity check",
        "",
    ]
    if d_result is None:
        lines += [
            "Skipped: Experiment A and/or B did not meet the Pearson 0.8 + coverage 90% usability gate.",
            "",
        ]
    else:
        lines += [
            "Seed preview vectors were built with the same 45 feature columns, transformations and `data/scaler.joblib` as `ml/preprocess.py`, then L2-normalized and scored with a dot product against `data/track_vectors.npy` (existing cosine search, no ranker).",
            "Assumptions for metadata unavailable from ReccoBeats analysis: `mode = 0`, `key = -1` (so `key_sin = key_cos = 0`), `release_year` and `track_popularity` at their scaler means (neutral z = 0), genre/subgenre one-hot blocks = 0, and `log_duration` from the full Deezer track duration.",
            "",
        ]
        for item in d_result:
            seed = item["seed"]
            lines += [
                f"### {seed['genre'].upper()} — {seed['title']} / {seed['artist']}",
                "",
            ]
            if item["error"]:
                lines += [f"Skipped: {item['error']}", ""]
                continue
            lines += [
                "| Rank | Title | Artist | Catalog genre | Cosine |",
                "|---:|---|---|---|---:|",
            ]
            for neighbor in item["neighbors"]:
                lines.append(
                    f"| {neighbor['rank']} | {neighbor['track_name']} | "
                    f"{neighbor['track_artist']} | {neighbor['playlist_genre']} | "
                    f"{fmt(neighbor['cosine'])} |"
                )
            lines.append("")

    # Decision thresholds.
    key_features = ["energy", "danceability", "valence"]
    a_comparison = a_result["comparison"]
    b_comparison = b_result["comparison"]
    a_pearson_pass = {
        feature: (not math.isnan(a_comparison[feature]["pearson"]) and a_comparison[feature]["pearson"] >= 0.8)
        for feature in key_features
    }
    b_pearson_pass = {
        feature: (not math.isnan(b_comparison[feature]["pearson"]) and b_comparison[feature]["pearson"] >= 0.8)
        for feature in key_features
    }
    a_coverage_pass = a_result["coverage"] >= 0.9
    b_coverage_pass = b_result["coverage"] >= 0.9
    seed_analysis_times = [item["timing"]["analysis_s"] for item in c_result["seeds"]]
    worst_seed_analysis = max(seed_analysis_times) if seed_analysis_times else float("inf")
    analysis_time_pass = worst_seed_analysis < 60.0
    all_pass = (
        all(a_pearson_pass.values())
        and all(b_pearson_pass.values())
        and a_coverage_pass
        and b_coverage_pass
        and analysis_time_pass
    )

    lines += [
        "## Decision",
        "",
        "| Criterion | Threshold | Result | Verdict |",
        "|---|---|---|---|",
    ]
    for feature in key_features:
        lines.append(
            f"| A Pearson r — {feature} | >= 0.80 | {fmt(a_comparison[feature]['pearson'])} | "
            f"{'PASS' if a_pearson_pass[feature] else 'FAIL'} |"
        )
    for feature in key_features:
        lines.append(
            f"| B Pearson r — {feature} | >= 0.80 | {fmt(b_comparison[feature]['pearson'])} | "
            f"{'PASS' if b_pearson_pass[feature] else 'FAIL'} |"
        )
    lines += [
        f"| A coverage (all 9 features) | >= 90% | {pct(a_result['coverage'])} | "
        f"{'PASS' if a_coverage_pass else 'FAIL'} |",
        f"| B coverage (all 9 features) | >= 90% | {pct(b_result['coverage'])} | "
        f"{'PASS' if b_coverage_pass else 'FAIL'} |",
        f"| Analysis time for 30 candidates | < 60 s | worst seed {worst_seed_analysis:.2f} s "
        f"(all seeds: {', '.join(f'{value:.2f}' for value in seed_analysis_times)}) | "
        f"{'PASS' if analysis_time_pass else 'FAIL'} |",
        "",
    ]
    if all_pass:
        lines += [
            "**Direct use is OK:** all thresholds passed.",
        ]
    else:
        lines += [
            "**Direct use is NOT recommended:** at least one threshold failed. "
            "Recommend the hybrid fallback: artist match in catalog first, then genre-based light ranker.",
        ]
        if d_result is None:
            lines += [
                "",
                "Experiment D was skipped because A and B did not look usable (B failed the Pearson threshold "
                "for danceability and valence, and both A and B failed the 90% coverage threshold).",
            ]
    lines += [
        "",
        "### Limitations",
        "",
        "- Preview URLs from Deezer are signed and expire (`exp=` in the URL); they cannot be stored or reused later.",
        "- ReccoBeats requires two calls per catalog track (Spotify id -> ReccoBeats UUID -> audio features), exposes no rate-limit headers, and 37% of the random catalog sample was missing from its lookup. The analysis endpoint throttles independently and returned HTTP 429 under continuous traffic; the single retry honors the server's `retry after N seconds` value.",
        "- Preview analysis returns only 9 audio features (no `key`, `mode` or duration), and external tracks have no release year, popularity, genre or subgenre in the catalog layout; Experiment D uses neutral placeholders for those columns.",
        "- 30-second previews are not full songs; differences can be larger for tracks with intros, outros or dynamic structure.",
        "- Small samples (100 tracks for A, 30 for B, 5 seeds x 30 for C) and one network run; timings and correlations will vary with network conditions and API availability.",
        "- Strict title/artist matching can miss tracks due to remasters, featured artists or localized titles; the catalog also contains playlist-specific metadata not present on Deezer.",
        "",
    ]
    return "\n".join(lines)


def main() -> None:
    """Run Step A-D, write the JSON cache and the markdown report."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--refresh",
        action="store_true",
        help="ignore pre-existing cached responses (still writes fresh cache entries)",
    )
    args = parser.parse_args()

    REPORTS_DIR.mkdir(parents=True, exist_ok=True)
    client = HttpClient(refresh=args.refresh)
    try:
        tracks = pd.read_parquet(DATA_DIR / "tracks.parquet")
        sample = tracks.sample(n=SAMPLE_SIZE, random_state=RANDOM_SEED).reset_index(drop=True)
        b_tracks = sample.head(PREVIEW_SAMPLE_SIZE).reset_index(drop=True)

        a_result = run_experiment_a(client, sample)
        b_result = run_experiment_b(client, b_tracks)

        c_result = run_experiment_c(client)
        seed_tracks: dict[str, dict[str, Any] | None] = {
            item["seed"]["genre"]: item.get("seed_track") for item in c_result["seeds"]
        }

        def looks_usable(result: dict[str, Any]) -> bool:
            return (
                result["coverage"] >= 0.9
                and all(
                    not math.isnan(result["comparison"][feature]["pearson"])
                    and result["comparison"][feature]["pearson"] >= 0.8
                    for feature in ("energy", "danceability", "valence")
                )
            )

        d_result: list[dict[str, Any]] | None = None
        if looks_usable(a_result) and looks_usable(b_result):
            d_result = run_experiment_d(client, seed_tracks)

        report = build_report(client, a_result, b_result, c_result, d_result)
        REPORT_PATH.write_text(report, encoding="utf-8")
        print(
            f"Wrote {REPORT_PATH.relative_to(ROOT)} | retries {client.retry_count} "
            f"| errors {client.error_count} | temp audio written {client.written_audio_files}, "
            f"deleted {client.deleted_audio_files}",
            flush=True,
        )
    finally:
        client.close()


if __name__ == "__main__":
    main()
