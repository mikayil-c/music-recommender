"""Validate external-preview similarity against true catalog audio vectors.

Reuses the v1.3 probe helpers and JSON cache under data/probe_cache/, samples
100 catalog tracks that strict-match on Deezer (seed 42), analyzes their
Deezer previews with ReccoBeats, and compares true-vector vs preview-vector
top 20 rankings across variants V1-V4. Temporary audio is written only by the
v1.3 probe helper and deleted immediately after analysis.

Run from the repository root with:

    .venv/Scripts/python.exe experiments/similar_validate.py
"""

from __future__ import annotations

import json
import math
import sys
import time
from pathlib import Path
from typing import Any

import joblib
import numpy as np
import pandas as pd

ROOT = Path(__file__).resolve().parents[1]
DATA_DIR = ROOT / "data"
REPORTS_DIR = ROOT / "reports"
REPORT_PATH = REPORTS_DIR / "similar_validate_v1.4.md"
sys.path.insert(0, str(ROOT))
sys.path.insert(0, str(ROOT / "ml"))
sys.path.insert(0, str(Path(__file__).resolve().parent))

import external_probe as probe  # noqa: E402
import recommender as rec  # noqa: E402

RANDOM_SEED = 42
SAMPLE_SIZE = 100
HALF_SIZE = SAMPLE_SIZE // 2
TOP_K = 20
GENRE_BOOST = 0.10
Z_CLIP = 3.0
MAX_ATTEMPTS = 400

BOUNDED_FEATURES = [
    "danceability",
    "energy",
    "valence",
    "speechiness",
    "acousticness",
    "instrumentalness",
    "liveness",
]
SKEWED_FEATURES = {"speechiness", "instrumentalness", "liveness"}
ASSET_FEATURES = [
    "danceability",
    "energy",
    "valence",
    "speechiness",
    "acousticness",
    "instrumentalness",
    "liveness",
    "loudness",
    "tempo",
]
SIX_FEATURES = [
    "danceability",
    "energy",
    "valence",
    "acousticness",
    "instrumentalness",
    "loudness",
]
SIX_WEIGHTS = {
    "danceability": 0.5,
    "energy": 1.0,
    "valence": 0.5,
    "acousticness": 1.0,
    "instrumentalness": 1.0,
    "loudness": 1.0,
}
VARIANTS: dict[str, dict[str, Any]] = {
    "V1": {
        "label": "All 9 features, equal weights",
        "features": ASSET_FEATURES,
        "weights": {name: 1.0 for name in ASSET_FEATURES},
        "genre_boost": False,
    },
    "V2": {
        "label": "6 features, equal weights",
        "features": SIX_FEATURES,
        "weights": {name: 1.0 for name in SIX_FEATURES},
        "genre_boost": False,
    },
    "V3": {
        "label": "6 features, weighted (1.0 reliable / 0.5 medium)",
        "features": SIX_FEATURES,
        "weights": SIX_WEIGHTS,
        "genre_boost": False,
    },
    "V4": {
        "label": "V3 + soft genre +0.10",
        "features": SIX_FEATURES,
        "weights": SIX_WEIGHTS,
        "genre_boost": True,
    },
}


def compress_skewed(value: float) -> float:
    """Compress skewed 0-1 features like `ml/preprocess.py`."""
    clipped = min(max(float(value), 0.0), 1.0)
    return math.log1p(clipped * 10.0) / math.log1p(10.0)


def transformed_audio_values(
    features: dict[str, Any],
    scaler: Any,
) -> dict[str, float]:
    """Apply the exact preprocessing transforms to one feature dictionary."""
    values: dict[str, float] = {}
    mean = np.asarray(scaler.mean_, dtype=np.float64)
    scale = np.asarray(scaler.scale_, dtype=np.float64)
    safe_scale = np.where(scale == 0.0, 1.0, scale)
    for name in BOUNDED_FEATURES:
        value = min(max(float(features[name]), 0.0), 1.0)
        if name in SKEWED_FEATURES:
            value = compress_skewed(value)
        values[name] = 2.0 * value - 1.0
    for name, position in (("loudness", 0), ("tempo", 1)):
        raw = (float(features[name]) - mean[position]) / safe_scale[position]
        values[name] = float(np.clip(raw, -Z_CLIP, Z_CLIP) / Z_CLIP)
    return values


def build_query_vector(
    values: dict[str, float],
    features: list[str],
    weights: dict[str, float],
) -> np.ndarray:
    """Weighted, L2-normalized query vector for one variant."""
    vector = np.asarray(
        [values[name] * math.sqrt(weights[name]) for name in features],
        dtype=np.float64,
    )
    return rec.normalize_vector(vector)


def build_catalog_matrix(
    vectors: np.ndarray,
    feature_names: list[str],
    features: list[str],
    weights: dict[str, float],
) -> np.ndarray:
    """Weighted catalog sub-matrix for one variant."""
    indices = [feature_names.index(name) for name in features]
    selected = np.asarray(vectors, dtype=np.float64)[:, indices]
    weights_array = np.asarray(
        [math.sqrt(weights[name]) for name in features], dtype=np.float64
    )
    return rec.normalize_rows(selected * weights_array)


def top_k_rows(scores: np.ndarray, excluded_row: int, k: int) -> list[int]:
    """Top-k row indices excluding the seed track."""
    adjusted = np.asarray(scores, dtype=np.float64).copy()
    adjusted[excluded_row] = -np.inf
    order = np.argsort(-adjusted, kind="mergesort")[:k]
    return [int(row) for row in order]


def sample_and_analyze(
    client: probe.HttpClient,
    tracks: pd.DataFrame,
) -> tuple[list[dict[str, Any]], dict[str, Any]]:
    """Sample random strict-matched catalog tracks and analyze their previews."""
    order = np.random.default_rng(RANDOM_SEED).permutation(len(tracks))
    samples: list[dict[str, Any]] = []
    attempts = 0
    matched = 0
    unmatched: list[str] = []
    failed_analysis: list[str] = []
    started = time.perf_counter()
    for position in order:
        if len(samples) >= SAMPLE_SIZE or attempts >= MAX_ATTEMPTS:
            break
        row_index = int(position)
        row = tracks.iloc[row_index]
        attempts += 1
        track_name = str(row["track_name"])
        track_artist = str(row["track_artist"])
        query = (
            f"{probe.normalize_title(track_name)} "
            f"{probe.normalize_artist(track_artist)}"
        ).strip()
        results = client.deezer_search(query, limit=10)
        candidate = next(
            (
                item
                for item in results
                if probe.is_preview_match(track_name, track_artist, item)
            ),
            None,
        )
        if candidate is None:
            unmatched.append(f"{track_name} - {track_artist}")
            continue
        matched += 1
        outcome = probe.analyze_deezer_track(
            client,
            candidate,
            refresh_search=(query, 10),
        )
        features = outcome["features"]
        if features is None or not all(
            probe.finite(features.get(name)) for name in ASSET_FEATURES
        ):
            failed_analysis.append(
                f"{track_name} - {track_artist}: {outcome.get('error')}"
            )
            continue
        samples.append(
            {
                "row_index": row_index,
                "track_id": str(row["track_id"]),
                "track_name": track_name,
                "track_artist": track_artist,
                "true_genre": str(row["playlist_genre"]),
                "true_features": {
                    name: float(row[name]) for name in ASSET_FEATURES
                },
                "preview_features": {
                    name: float(features[name]) for name in ASSET_FEATURES
                },
                "deezer_id": int(candidate["id"]),
                "cached_analysis": bool(outcome["cached"]),
            }
        )
        if len(samples) % 10 == 0 or len(samples) == SAMPLE_SIZE:
            print(
                f"[validate] analyzed {len(samples)}/{SAMPLE_SIZE} "
                f"(attempts {attempts}, matched {matched}, "
                f"{time.perf_counter() - started:.1f}s)",
                flush=True,
            )
    info = {
        "attempts": attempts,
        "matched": matched,
        "analyzed": len(samples),
        "unmatched": len(unmatched),
        "failed_analysis": len(failed_analysis),
        "elapsed_s": time.perf_counter() - started,
        "written_audio_files": client.written_audio_files,
        "deleted_audio_files": client.deleted_audio_files,
    }
    return samples, info


def evaluate_samples(
    samples: list[dict[str, Any]],
    tracks: pd.DataFrame,
    vectors: np.ndarray,
    scaler: Any,
    feature_names: list[str],
) -> dict[str, list[dict[str, Any]]]:
    """Compute per-seed overlap and same-genre metrics for every variant."""
    genres = tracks["playlist_genre"].astype(str).str.lower().to_numpy()
    genre_counts = pd.Series(genres).value_counts().to_dict()
    total_tracks = len(tracks)
    matrices = {
        name: build_catalog_matrix(
            vectors,
            feature_names,
            spec["features"],
            spec["weights"],
        )
        for name, spec in VARIANTS.items()
    }
    per_variant: dict[str, list[dict[str, Any]]] = {
        name: [] for name in VARIANTS
    }
    for sample in samples:
        row_index = int(sample["row_index"])
        seed_genre = rec.map_external_genre(sample["true_genre"]) or str(
            sample["true_genre"]
        ).lower()
        true_values = transformed_audio_values(
            sample["true_features"], scaler
        )
        preview_values = transformed_audio_values(
            sample["preview_features"], scaler
        )
        random_genre_share = (
            (genre_counts.get(seed_genre, 0) - 1) / (total_tracks - 1)
            if total_tracks > 1
            else 0.0
        )
        random_overlap = TOP_K / (total_tracks - 1) if total_tracks > 1 else 0.0
        for name, spec in VARIANTS.items():
            matrix = matrices[name]
            true_query = build_query_vector(
                true_values, spec["features"], spec["weights"]
            )
            preview_query = build_query_vector(
                preview_values, spec["features"], spec["weights"]
            )
            true_scores = matrix @ true_query
            preview_scores = matrix @ preview_query
            if spec["genre_boost"]:
                match = (genres == seed_genre).astype(np.float64) * GENRE_BOOST
                true_scores = true_scores + match
                preview_scores = preview_scores + match
            true_top = top_k_rows(true_scores, row_index, TOP_K)
            preview_top = top_k_rows(preview_scores, row_index, TOP_K)
            shared = len(set(true_top) & set(preview_top))
            per_variant[name].append(
                {
                    "track_id": sample["track_id"],
                    "overlap_count": shared,
                    "overlap_fraction": shared / TOP_K,
                    "preview_same_genre": float(
                        np.mean(genres[preview_top] == seed_genre)
                    ),
                    "true_same_genre": float(
                        np.mean(genres[true_top] == seed_genre)
                    ),
                    "random_same_genre": random_genre_share,
                    "random_overlap_fraction": random_overlap,
                }
            )
    return per_variant


def summarize(rows: list[dict[str, Any]]) -> dict[str, float]:
    """Average metric values for a subset of seeds."""
    if not rows:
        return {
            "n": 0.0,
            "overlap_count": 0.0,
            "overlap_fraction": 0.0,
            "preview_same_genre": 0.0,
            "true_same_genre": 0.0,
            "random_same_genre": 0.0,
            "random_overlap_fraction": 0.0,
        }
    return {
        "n": float(len(rows)),
        "overlap_count": float(np.mean([row["overlap_count"] for row in rows])),
        "overlap_fraction": float(
            np.mean([row["overlap_fraction"] for row in rows])
        ),
        "preview_same_genre": float(
            np.mean([row["preview_same_genre"] for row in rows])
        ),
        "true_same_genre": float(
            np.mean([row["true_same_genre"] for row in rows])
        ),
        "random_same_genre": float(
            np.mean([row["random_same_genre"] for row in rows])
        ),
        "random_overlap_fraction": float(
            np.mean([row["random_overlap_fraction"] for row in rows])
        ),
    }


def percent(value: float) -> str:
    """Format a 0-1 fraction as a percentage."""
    return f"{100.0 * value:.2f}%"


def metric_table(
    samples: list[dict[str, Any]],
    per_variant: dict[str, list[dict[str, Any]]],
    start: int,
    end: int,
) -> tuple[list[str], dict[str, dict[str, float]]]:
    """Markdown table and metrics for one sample slice."""
    scoped = samples[start:end]
    metrics: dict[str, dict[str, float]] = {}
    lines = [
        "| Variant | Definition | Seeds | Overlap@20 (tracks / share) | "
        "Same-genre share (preview top 20) | Same-genre share (true top 20) | "
        "Random overlap@20 | Random same-genre share |",
        "|---|---|---:|---|---:|---:|---:|---:|",
    ]
    for name, spec in VARIANTS.items():
        summary = summarize(per_variant[name][start:end])
        metrics[name] = summary
        lines.append(
            f"| {name} | {spec['label']} | {int(summary['n'])} | "
            f"{summary['overlap_count']:.2f} / 20 "
            f"({percent(summary['overlap_fraction'])}) | "
            f"{percent(summary['preview_same_genre'])} | "
            f"{percent(summary['true_same_genre'])} | "
            f"{percent(summary['random_overlap_fraction'])} | "
            f"{percent(summary['random_same_genre'])} |"
        )
    if not scoped:
        lines.append("| n/a | No seeds in this slice | 0 | n/a | n/a | n/a | n/a | n/a |")
    return lines, metrics


def choose_variant(first_half: dict[str, dict[str, float]]) -> str:
    """Pick the variant with the best first-half overlap@20, tie-break genre."""
    return max(
        VARIANTS,
        key=lambda name: (
            first_half[name]["overlap_count"],
            first_half[name]["preview_same_genre"],
            -int(name[1:]),
        ),
    )


def write_report(
    samples: list[dict[str, Any]],
    info: dict[str, Any],
    tracks: pd.DataFrame,
    per_variant: dict[str, list[dict[str, Any]]],
) -> dict[str, Any]:
    """Write reports/similar_validate_v1.4.md and return the summary."""
    first_lines, first_metrics = metric_table(
        samples, per_variant, 0, min(HALF_SIZE, len(samples))
    )
    second_lines, second_metrics = metric_table(
        samples, per_variant, min(HALF_SIZE, len(samples)), len(samples)
    )
    all_lines, all_metrics = metric_table(samples, per_variant, 0, len(samples))
    selected = choose_variant(first_metrics)
    second_ranked = sorted(
        VARIANTS,
        key=lambda name: (
            -second_metrics[name]["overlap_count"],
            -second_metrics[name]["preview_same_genre"],
        ),
    )
    second_rank = second_ranked.index(selected) + 1
    genre_distribution = (
        pd.Series([sample["true_genre"] for sample in samples])
        .value_counts()
        .sort_index()
    )
    matched_rate = (
        info["matched"] / info["attempts"] if info["attempts"] else 0.0
    )
    analyzed_rate = (
        info["analyzed"] / info["matched"] if info["matched"] else 0.0
    )
    lines = [
        "# Similar-track validation v1.4",
        "",
        "Measurement only. No app, backend, ranker, catalog or drift files are",
        "changed by this experiment. The script is `experiments/similar_validate.py`.",
        f"Random seed: {RANDOM_SEED}. Sample target: {SAMPLE_SIZE} strict Deezer matches.",
        "",
        "## Method",
        "",
        "- Randomly permute the catalog with seed 42 and scan tracks in that order.",
        "- Strict-match each track on Deezer using the v1.3 `is_preview_match` helper",
        "  and cached JSON under `data/probe_cache/` where present.",
        "- Reuse cached ReccoBeats analysis JSON under `data/probe_cache/` when",
        "  present; otherwise download the 30 s Deezer preview to a temporary file,",
        "  upload it to ReccoBeats (`audioFile` multipart), and delete the file",
        "  immediately.",
        "- Build the 9 preview audio features with the same transforms as",
        "  `ml/preprocess.py` (bounded/skew compression, `2*x-1`; loudness and tempo",
        "  clipped StandardScaler values divided by 3).",
        "- For each seed, rank every other catalog track by weighted cosine similarity",
        "  to (a) the seed's true catalog audio vector and (b) the seed's preview",
        "  analysis vector, excluding the seed itself, and take top 20.",
        "- Variants:",
        "  - **V1**: all 9 features, equal weights.",
        "  - **V2**: 6 features (energy, acousticness, loudness, instrumentalness,",
        "    danceability, valence), equal weights.",
        "  - **V3**: 6 features, weighted 1.0 for energy/acousticness/instrumentalness/",
        "    loudness and 0.5 for danceability/valence.",
        f"  - **V4**: V3 + soft `+{GENRE_BOOST:.2f}` genre boost when candidate genre equals the",
        "    seed's true mapped catalog genre (applied to both true and preview",
        "    rankings so the boost itself is controlled).",
        "- **Overlap@20** = mean intersection size of the true top 20 and preview",
        "  top 20 divided by 20.",
        "- **Same-genre share** = fraction of a top 20 list in the seed's true genre.",
        "- **Random baselines** are analytic uniform-random expectations excluding the",
        "  seed: random overlap@20 = `20 / (N - 1)` and random same-genre share =",
        "  `(genre_count - 1) / (N - 1)`, averaged over the same seeds.",
        "",
        "## Sample",
        "",
        f"- Catalog tracks: {len(tracks):,}.",
        f"- Attempts: {info['attempts']}; strict Deezer matches: {info['matched']} "
        f"({percent(matched_rate)}); analyzed with all 9 features: {info['analyzed']} "
        f"({percent(analyzed_rate)} of matches).",
        f"- Unmatched: {info['unmatched']}; matched but analysis failed: "
        f"{info['failed_analysis']}.",
        f"- Temporary audio files written/deleted: "
        f"{info['written_audio_files']}/{info['deleted_audio_files']}.",
        f"- Sampling + analysis elapsed: {info['elapsed_s']:.1f} s.",
        "",
        "Genre distribution of the analyzed sample:",
        "",
        "| Genre | Tracks |",
        "|---|---:|",
    ]
    for genre, count in genre_distribution.items():
        lines.append(f"| {genre} | {int(count)} |")
    lines += [
        "",
        "## First 50 (variant selection)",
        "",
        *first_lines,
        "",
        f"Selection rule: highest first-half overlap@20, tie-break same-genre share.",
        f"**Selected variant: {selected}** "
        f"({VARIANTS[selected]['label']}).",
        "",
        f"## Other 50 (confirmation)",
        "",
        *second_lines,
        "",
        f"Selected variant {selected} on the confirmation half: mean overlap@20 "
        f"{second_metrics[selected]['overlap_count']:.2f} / 20 "
        f"({percent(second_metrics[selected]['overlap_fraction'])}), "
        f"same-genre share {percent(second_metrics[selected]['preview_same_genre'])}; "
        f"rank {second_rank} of {len(VARIANTS)} by overlap@20. "
        + (
            "The first-half choice remains the top-overlap variant on the second half."
            if second_rank == 1
            else "The first-half choice is not the top-overlap variant on the second half."
        ),
        "",
        "## Combined (descriptive only)",
        "",
        *all_lines,
        "",
        "## Caveats",
        "",
        f"- Small sample: {HALF_SIZE} seeds per half ({len(samples)} total) and only 20 items",
        "  per ranking list; differences of a few percentage points are noisy.",
        "- **Only Deezer MP3 previews were used.** All sampled tracks were",
        "  strict-matched on Deezer and analyzed from Deezer preview URLs (signed",
        "  MP3 streams); no iTunes m4a previews were tested, so this validation",
        "  does not measure iTunes m4a preview quality or behavior.",
        "- The sample is restricted to catalog tracks with a strict Deezer match and",
        "  successful preview analysis, so it may differ from the full catalog or from",
        "  external tracks that lack a preview.",
        "- Deezer previews are signed and expire; the probe refreshes the search once",
        "  when a preview download fails. Preview URLs are not stored.",
        "- Preview analysis has only 9 features (no key, mode or duration) and previews",
        "  are 30 s excerpts, so true vs preview vectors differ for structural reasons.",
        "- V4 uses the seed's true mapped genre, which the app only has when the",
        "  external provider supplies `primaryGenreName` (iTunes); Deezer seeds fall",
        "  back to audio-only V3 behavior (or `genre_only` if analysis fails).",
        "- With the `+0.10` boost, V4's top 20 is almost entirely the seed's genre",
        "  (about 99% same-genre share). Its higher overlap partly reflects two lists",
        "  collapsing onto the same genre rather than fine-grained audio agreement;",
        "  audio-only variants have much lower overlap (about 2-3%).",
        "- One network run with ReccoBeats and Deezer rate limits; results can vary",
        "  with service availability and catalog/sample randomness.",
        "",
    ]
    REPORTS_DIR.mkdir(parents=True, exist_ok=True)
    REPORT_PATH.write_text("\n".join(lines), encoding="utf-8")
    return {
        "selected": selected,
        "first_half": first_metrics,
        "second_half": second_metrics,
        "all": all_metrics,
        "info": info,
    }


def main() -> None:
    """Run the v1.4 validation experiment and write the report."""
    tracks = pd.read_parquet(DATA_DIR / "tracks.parquet")
    vectors = np.load(DATA_DIR / "track_vectors.npy")
    scaler = joblib.load(DATA_DIR / "scaler.joblib")
    feature_names = json.loads(
        (DATA_DIR / "feature_names.json").read_text(encoding="utf-8")
    )
    client = probe.HttpClient()
    try:
        samples, info = sample_and_analyze(client, tracks)
    finally:
        client.close()
    if not samples:
        raise RuntimeError("No catalog tracks were sampled and analyzed")
    per_variant = evaluate_samples(
        samples, tracks, vectors, scaler, feature_names
    )
    summary = write_report(samples, info, tracks, per_variant)
    print(
        f"[validate] wrote {REPORT_PATH} | analyzed {info['analyzed']} | "
        f"selected {summary['selected']}",
        flush=True,
    )
    for label, metrics in (
        ("first50", summary["first_half"]),
        ("other50", summary["second_half"]),
        ("all", summary["all"]),
    ):
        parts = [
            f"{name}: overlap={metrics[name]['overlap_fraction']:.4f} "
            f"same_genre={metrics[name]['preview_same_genre']:.4f}"
            for name in VARIANTS
        ]
        print(f"[validate] {label} | " + " | ".join(parts), flush=True)


if __name__ == "__main__":
    main()
