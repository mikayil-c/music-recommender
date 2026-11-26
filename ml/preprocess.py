"""Clean the Spotify catalog and build L2-normalized track feature vectors.

Run from the repository root with `python ml/preprocess.py`.
"""

from __future__ import annotations

import json
import random
from pathlib import Path

import joblib
import matplotlib

matplotlib.use("Agg")

import matplotlib.pyplot as plt
import numpy as np
import pandas as pd
from sklearn.preprocessing import StandardScaler

RANDOM_SEED = 42
GENRE_WEIGHT = 0.5
SUBGENRE_WEIGHT = 0.3
Z_CLIP = 3.0
MIN_DURATION_MS = 30_000

ROOT = Path(__file__).resolve().parents[1]
DATA_DIR = ROOT / "data"
REPORTS_DIR = ROOT / "reports"
INPUT_FILE = DATA_DIR / "spotify_songs.csv"

IDENTITY_COLUMNS = ["track_id", "track_name", "track_artist"]
BOUNDED_FEATURES = [
    "danceability",
    "energy",
    "valence",
    "speechiness",
    "acousticness",
    "instrumentalness",
    "liveness",
]
SKEWED_FEATURES = ["speechiness", "instrumentalness", "liveness"]
SCALED_FEATURES = ["loudness", "tempo", "log_duration", "release_year", "track_popularity"]
AUDIO_COLUMNS = BOUNDED_FEATURES + ["key", "mode", "loudness", "tempo", "duration_ms"]

EDA_FEATURES = BOUNDED_FEATURES + ["tempo", "loudness", "track_popularity"]


def load_tracks(path: Path = INPUT_FILE) -> pd.DataFrame:
    """Load the raw CSV and strip surrounding whitespace from text columns."""
    tracks = pd.read_csv(path)
    for column in tracks.columns:
        if pd.api.types.is_string_dtype(tracks[column]):
            tracks[column] = tracks[column].str.strip()
    return tracks


def missing_mask(tracks: pd.DataFrame) -> pd.Series:
    """Return True for rows with a missing identity field or audio feature."""
    identity = tracks[IDENTITY_COLUMNS].isna() | tracks[IDENTITY_COLUMNS].eq("").fillna(False)
    audio = tracks[AUDIO_COLUMNS].isna()
    return identity.any(axis=1) | audio.any(axis=1)


def drop_missing_rows(tracks: pd.DataFrame) -> pd.DataFrame:
    """Drop rows without track identity or without every audio feature."""
    return tracks[~missing_mask(tracks)].reset_index(drop=True)


def remove_invalid_rows(tracks: pd.DataFrame) -> pd.DataFrame:
    """Drop tracks with impossible duration, tempo, or out-of-range 0-1 features."""
    mask = (tracks["duration_ms"] > MIN_DURATION_MS) & (tracks["tempo"] > 0)
    for feature in BOUNDED_FEATURES:
        mask &= tracks[feature].between(0.0, 1.0)
    return tracks[mask].reset_index(drop=True)


def deduplicate_tracks(tracks: pd.DataFrame) -> tuple[pd.DataFrame, dict[str, int]]:
    """Keep the most popular row per track_id, then per (track_name, track_artist)."""
    by_id = tracks.sort_values(
        "track_popularity", ascending=False, kind="mergesort"
    ).drop_duplicates(subset=["track_id"], keep="first")
    by_name = by_id.sort_values(
        "track_popularity", ascending=False, kind="mergesort"
    ).drop_duplicates(subset=["track_name", "track_artist"], keep="first")
    counts = {
        "dedup_by_track_id": len(by_id),
        "dedup_by_name_artist": len(by_name),
    }
    return by_name.reset_index(drop=True), counts


def parse_release_year(tracks: pd.DataFrame) -> tuple[pd.Series, dict[str, float]]:
    """Extract release_year from the album date, filling invalid years with the median."""
    raw_years = pd.to_numeric(
        tracks["track_album_release_date"].str.slice(0, 4), errors="coerce"
    )
    valid = raw_years.where(raw_years > 0)
    median_year = float(valid.median())
    filled = valid.fillna(median_year).astype(int)
    info = {
        "median_year": median_year,
        "invalid_years_filled": int(valid.isna().sum()),
    }
    return filled, info


def encode_key(keys: np.ndarray) -> tuple[np.ndarray, np.ndarray]:
    """Encode musical keys cyclically; undetected keys (-1) map to (0, 0)."""
    keys = np.asarray(keys, dtype=np.float64)
    valid = keys >= 0
    angle = 2.0 * np.pi * np.where(valid, keys, 0.0) / 12.0
    return (
        np.where(valid, np.sin(angle), 0.0),
        np.where(valid, np.cos(angle), 0.0),
    )


def compress_skewed(values: np.ndarray) -> np.ndarray:
    """Compress a skewed 0-1 feature while keeping the output in [0, 1]."""
    return np.log1p(np.asarray(values, dtype=np.float64) * 10.0) / np.log1p(10.0)


def one_hot(values: pd.Series, categories: list[str]) -> np.ndarray:
    """Build a dense one-hot matrix for the given category order."""
    column_index = {category: index for index, category in enumerate(categories)}
    columns = np.array([column_index.get(value, -1) for value in values])
    matrix = np.zeros((len(values), len(categories)), dtype=np.float64)
    rows = np.arange(len(values))
    known = columns >= 0
    matrix[rows[known], columns[known]] = 1.0
    return matrix


def build_feature_matrix(
    tracks: pd.DataFrame,
    genres: list[str],
    subgenres: list[str],
) -> tuple[np.ndarray, list[str], StandardScaler]:
    """Build the raw feature matrix in the order defined by the project plan."""
    frame = tracks.copy()
    frame["log_duration"] = np.log1p(frame["duration_ms"].astype(np.float64))

    scaler = StandardScaler()
    scaled = scaler.fit_transform(frame[SCALED_FEATURES])
    scaled = np.clip(scaled, -Z_CLIP, Z_CLIP) / Z_CLIP

    bounded = frame[BOUNDED_FEATURES].to_numpy(dtype=np.float64, copy=True)
    for feature in SKEWED_FEATURES:
        bounded[:, BOUNDED_FEATURES.index(feature)] = compress_skewed(
            bounded[:, BOUNDED_FEATURES.index(feature)]
        )
    bounded = 2.0 * bounded - 1.0

    key_sin, key_cos = encode_key(frame["key"].to_numpy())
    mode = frame["mode"].to_numpy(dtype=np.float64).reshape(-1, 1)
    genre_block = one_hot(frame["playlist_genre"], genres) * GENRE_WEIGHT
    subgenre_block = one_hot(frame["playlist_subgenre"], subgenres) * SUBGENRE_WEIGHT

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

    feature_names = (
        list(BOUNDED_FEATURES)
        + ["mode", "key_sin", "key_cos"]
        + list(SCALED_FEATURES)
        + [f"genre_{genre}" for genre in genres]
        + [f"subgenre_{subgenre}" for subgenre in subgenres]
    )
    return matrix, feature_names, scaler


def l2_normalize(matrix: np.ndarray) -> np.ndarray:
    """Scale every row to unit L2 norm; zero rows are left unchanged."""
    norms = np.linalg.norm(matrix, axis=1, keepdims=True)
    norms[norms == 0.0] = 1.0
    return (matrix / norms).astype(np.float32)


def feature_statistics(matrix: np.ndarray, feature_names: list[str]) -> dict[str, dict[str, float]]:
    """Summarize every feature before the final L2 normalization."""
    return {
        name: {
            "min": float(matrix[:, index].min()),
            "max": float(matrix[:, index].max()),
            "mean": float(matrix[:, index].mean()),
        }
        for index, name in enumerate(feature_names)
    }


def assign_category_ids(tracks: pd.DataFrame, genres: list[str], subgenres: list[str]) -> pd.DataFrame:
    """Attach stable integer ids for genres and subgenres."""
    genre_ids = {genre: index for index, genre in enumerate(genres)}
    subgenre_ids = {subgenre: index for index, subgenre in enumerate(subgenres)}
    tracks = tracks.copy()
    tracks["genre_id"] = tracks["playlist_genre"].map(genre_ids).astype(int)
    tracks["subgenre_id"] = tracks["playlist_subgenre"].map(subgenre_ids).astype(int)
    return tracks


def write_eda_reports(tracks: pd.DataFrame) -> None:
    """Write EDA summary tables and plots used to sanity-check the catalog."""
    REPORTS_DIR.mkdir(parents=True, exist_ok=True)

    stats = tracks[EDA_FEATURES].describe().T[["min", "max", "mean", "std"]]
    genre_counts = tracks["playlist_genre"].value_counts().sort_index()
    subgenre_counts = tracks["playlist_subgenre"].value_counts().sort_index()

    lines = [
        "# EDA summary",
        "",
        f"Clean catalog: {len(tracks):,} tracks.",
        "",
        "## Feature distributions",
        "",
        "| Feature | Min | Max | Mean | Std |",
        "|---|---|---|---|---|",
    ]
    for name, row in stats.iterrows():
        lines.append(
            f"| {name} | {row['min']:.4f} | {row['max']:.4f} | "
            f"{row['mean']:.4f} | {row['std']:.4f} |"
        )
    lines += [
        "",
        "## Genre counts",
        "",
        "| Genre | Tracks |",
        "|---|---|",
    ]
    for genre, count in genre_counts.items():
        lines.append(f"| {genre} | {count} |")
    lines += [
        "",
        "## Subgenre counts",
        "",
        "| Subgenre | Tracks |",
        "|---|---|",
    ]
    for subgenre, count in subgenre_counts.items():
        lines.append(f"| {subgenre} | {count} |")
    lines += [
        "",
        "## Plots",
        "",
        "![Feature histograms](feature_histograms.png)",
        "",
        "![Genre counts](genre_counts.png)",
        "",
        "![Correlation heatmap](correlation_heatmap.png)",
        "",
    ]
    (REPORTS_DIR / "eda_summary.md").write_text("\n".join(lines), encoding="utf-8")

    figure, axes = plt.subplots(2, 5, figsize=(18, 7))
    for axis, feature in zip(axes.ravel(), EDA_FEATURES):
        axis.hist(tracks[feature], bins=40, color="#3b6ea5")
        axis.set_title(feature)
    figure.tight_layout()
    figure.savefig(REPORTS_DIR / "feature_histograms.png", dpi=100)
    plt.close(figure)

    figure, axis = plt.subplots(figsize=(8, 4))
    axis.bar(genre_counts.index, genre_counts.to_numpy(), color="#3b6ea5")
    axis.set_title("Tracks per playlist genre")
    axis.set_ylabel("Tracks")
    figure.tight_layout()
    figure.savefig(REPORTS_DIR / "genre_counts.png", dpi=100)
    plt.close(figure)

    correlation = tracks[EDA_FEATURES].corr()
    figure, axis = plt.subplots(figsize=(9, 7))
    image = axis.imshow(correlation.to_numpy(), cmap="coolwarm", vmin=-1.0, vmax=1.0)
    axis.set_xticks(range(len(EDA_FEATURES)), EDA_FEATURES, rotation=45, ha="right")
    axis.set_yticks(range(len(EDA_FEATURES)), EDA_FEATURES)
    axis.set_title("Feature correlation")
    figure.colorbar(image, ax=axis, fraction=0.046, pad=0.04)
    figure.tight_layout()
    figure.savefig(REPORTS_DIR / "correlation_heatmap.png", dpi=100)
    plt.close(figure)


def main() -> None:
    """Run the preprocessing pipeline and write every artifact listed in PLAN.md."""
    random.seed(RANDOM_SEED)
    np.random.seed(RANDOM_SEED)

    if not INPUT_FILE.exists():
        raise FileNotFoundError(
            f"Dataset not found at {INPUT_FILE}. Place spotify_songs.csv in data/."
        )

    DATA_DIR.mkdir(parents=True, exist_ok=True)
    REPORTS_DIR.mkdir(parents=True, exist_ok=True)

    loaded = load_tracks()
    row_counts = {"loaded": len(loaded)}

    tracks = drop_missing_rows(loaded)
    row_counts["after_drop_missing"] = len(tracks)

    tracks = remove_invalid_rows(tracks)
    row_counts["after_remove_invalid"] = len(tracks)

    tracks, dedup_counts = deduplicate_tracks(tracks)
    row_counts.update(dedup_counts)

    tracks["release_year"], year_info = parse_release_year(tracks)
    genres = sorted(tracks["playlist_genre"].unique())
    subgenres = sorted(tracks["playlist_subgenre"].unique())
    tracks = assign_category_ids(tracks, genres, subgenres)

    raw_matrix, feature_names, scaler = build_feature_matrix(tracks, genres, subgenres)
    track_vectors = l2_normalize(raw_matrix)
    statistics = feature_statistics(raw_matrix, feature_names)

    tracks.to_parquet(DATA_DIR / "tracks.parquet", index=False)
    np.save(DATA_DIR / "track_vectors.npy", track_vectors)
    joblib.dump(scaler, DATA_DIR / "scaler.joblib")
    (DATA_DIR / "feature_names.json").write_text(
        json.dumps(feature_names, indent=2), encoding="utf-8"
    )
    (DATA_DIR / "track_index.json").write_text(
        json.dumps({track_id: index for index, track_id in enumerate(tracks["track_id"])}),
        encoding="utf-8",
    )

    report = {
        "source_file": INPUT_FILE.relative_to(ROOT).as_posix(),
        "row_counts": row_counts,
        "duplicates_removed": {
            "by_track_id": row_counts["after_remove_invalid"] - dedup_counts["dedup_by_track_id"],
            "by_name_artist": dedup_counts["dedup_by_track_id"] - dedup_counts["dedup_by_name_artist"],
        },
        "release_year": year_info,
        "feature_count": len(feature_names),
        "vector_shape": list(track_vectors.shape),
        "features_before_normalization": statistics,
        "random_seed": RANDOM_SEED,
    }
    (DATA_DIR / "preprocess_report.json").write_text(
        json.dumps(report, indent=2), encoding="utf-8"
    )

    write_eda_reports(tracks)

    norms = np.linalg.norm(track_vectors, axis=1)
    print(f"Tracks: {len(tracks):,} | Features: {len(feature_names)}")
    print(f"Rows per step: {row_counts}")
    print(f"L2 norm range: {norms.min():.6f} .. {norms.max():.6f}")
    print(f"NaN count: {int(np.isnan(track_vectors).sum())}")
    print("Wrote data/tracks.parquet, track_vectors.npy, track_index.json, scaler.joblib,")
    print("feature_names.json, preprocess_report.json and reports/eda_summary.md")


if __name__ == "__main__":
    main()
