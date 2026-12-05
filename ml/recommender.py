"""Stage 1 candidate generation: taste vectors, taste profiles and cosine search.

Run from the repository root with `python ml/recommender.py` to print demo
recommendations for the first three simulated users. Requires the
preprocessing and simulator outputs from v0.1 and v0.2.
"""

from __future__ import annotations

import json
import math
from pathlib import Path

import numpy as np
import pandas as pd
from sklearn.cluster import KMeans

RANDOM_SEED = 42
POSITIVE_HALF_LIFE_DAYS = 30.0
NEGATIVE_HALF_LIFE_DAYS = 10.0
COMPLETION_THRESHOLD = 0.8
EARLY_SKIP_MS = 5_000
WEAK_SKIP_MS = 30_000
WEAK_SKIP_RATIO_RANGE = (0.3, 0.8)

SIGNAL_LIKE = 2.0
SIGNAL_COMPLETE = 1.0
SIGNAL_WEAK_SKIP = -0.3
SIGNAL_EARLY_SKIP = -1.0
SIGNAL_DISLIKE = -2.0

CANDIDATE_COUNT = 200
RECENT_PLAY_WINDOW = pd.Timedelta(hours=24)
DISLIKE_WINDOW = pd.Timedelta(days=30)

TIME_BUCKETS = {
    "morning": range(5, 12),
    "afternoon": range(12, 17),
    "evening": range(17, 22),
    "night": tuple(range(22, 24)) + tuple(range(0, 5)),
}
BUCKET_ORDER = ["morning", "afternoon", "evening", "night"]

ROOT = Path(__file__).resolve().parents[1]
DATA_DIR = ROOT / "data"
TRACKS_FILE = DATA_DIR / "tracks.parquet"
VECTORS_FILE = DATA_DIR / "track_vectors.npy"
INDEX_FILE = DATA_DIR / "track_index.json"
EVENTS_FILE = DATA_DIR / "sim_events.parquet"


def hour_bucket(hour: int) -> str:
    """Map a local hour to its time bucket."""
    for bucket, hours in TIME_BUCKETS.items():
        if hour in hours:
            return bucket
    raise ValueError(f"Invalid hour: {hour}")


def decayed_weight(signal: float, age_days: float) -> float:
    """Apply the signal-specific exponential decay from PLAN section 6."""
    if signal == 0.0:
        return 0.0
    half_life = POSITIVE_HALF_LIFE_DAYS if signal > 0 else NEGATIVE_HALF_LIFE_DAYS
    return float(signal * 0.5 ** (max(age_days, 0.0) / half_life))


def event_signals(events: pd.DataFrame, bucket: str | None = None) -> np.ndarray:
    """Return the raw signal value of every event, before time decay.

    A strong negative early skip only counts for the time bucket in which it
    happened. If `bucket` is None, early skips count for every bucket.
    """
    if len(events) == 0:
        return np.zeros(0, dtype=np.float64)

    actions = events["action"].to_numpy()
    ratios = events["completion_ratio"].to_numpy(dtype=np.float64)
    listened_ms = events["listened_ms"].to_numpy(dtype=np.float64)
    signals = np.zeros(len(events), dtype=np.float64)

    strong_positive = np.isin(actions, ["like", "replay"])
    dislike = (actions == "dislike") & ~strong_positive
    completed = (ratios >= COMPLETION_THRESHOLD) & ~strong_positive & ~dislike
    signals[strong_positive] = SIGNAL_LIKE
    signals[dislike] = SIGNAL_DISLIKE
    signals[completed] = SIGNAL_COMPLETE

    early_skip = (actions == "skip") & (listened_ms < EARLY_SKIP_MS) & (signals == 0)
    if bucket is not None:
        event_buckets = pd.to_datetime(events["started_at"]).dt.hour.map(hour_bucket)
        early_skip &= event_buckets.to_numpy() == bucket
    signals[early_skip] = SIGNAL_EARLY_SKIP

    weak_skip = (
        (actions == "skip")
        & ~early_skip
        & (signals == 0)
        & (
            (listened_ms > WEAK_SKIP_MS)
            | (
                (ratios >= WEAK_SKIP_RATIO_RANGE[0])
                & (ratios < WEAK_SKIP_RATIO_RANGE[1])
            )
        )
    )
    signals[weak_skip] = SIGNAL_WEAK_SKIP
    return signals


def event_weights(
    events: pd.DataFrame, now: pd.Timestamp, bucket: str | None = None
) -> np.ndarray:
    """Return signal value times time decay for every event."""
    signals = event_signals(events, bucket)
    if len(events) == 0:
        return signals
    age_days = (
        (pd.Timestamp(now) - pd.to_datetime(events["started_at"]))
        .dt.total_seconds()
        .to_numpy()
        / 86_400.0
    )
    half_life = np.where(
        signals > 0, POSITIVE_HALF_LIFE_DAYS, NEGATIVE_HALF_LIFE_DAYS
    )
    decay = np.power(0.5, np.clip(age_days, 0.0, None) / half_life)
    return signals * decay


def normalize_vector(vector: np.ndarray) -> np.ndarray:
    """L2-normalize one vector, returning zeros for a zero vector."""
    norm = float(np.linalg.norm(vector))
    if norm == 0.0:
        return np.zeros_like(vector, dtype=np.float64)
    return vector.astype(np.float64) / norm


def normalize_rows(matrix: np.ndarray) -> np.ndarray:
    """L2-normalize every row of a matrix, leaving zero rows as zeros."""
    matrix = np.asarray(matrix, dtype=np.float64)
    norms = np.linalg.norm(matrix, axis=1, keepdims=True)
    return np.divide(matrix, norms, out=np.zeros_like(matrix), where=norms > 0)


def taste_vector(
    events: pd.DataFrame,
    vectors: np.ndarray,
    track_index: dict[str, int],
    now: pd.Timestamp,
    bucket: str | None = None,
) -> np.ndarray:
    """Weighted mean of track vectors with decayed positive and negative signals."""
    empty = np.zeros(vectors.shape[1], dtype=np.float64)
    if len(events) == 0:
        return empty

    weights = event_weights(events, now, bucket)
    rows = events["track_id"].map(track_index)
    valid = rows.notna().to_numpy() & (weights != 0.0)
    if not valid.any():
        return empty

    row_ids = rows[valid].to_numpy(dtype=np.int64)
    event_weights_valid = weights[valid]
    total_weight = float(np.abs(event_weights_valid).sum())
    if total_weight == 0.0:
        return empty
    combined = event_weights_valid @ vectors[row_ids]
    return normalize_vector(combined.astype(np.float64))


def profile_count(positive_events: int) -> int:
    """Cluster count rule from PLAN section 7 stage 1."""
    if positive_events >= 30:
        return 3
    if positive_events >= 10:
        return 2
    return 1


def build_taste_profiles(
    events: pd.DataFrame,
    vectors: np.ndarray,
    track_index: dict[str, int],
    now: pd.Timestamp,
    bucket: str | None = None,
) -> np.ndarray:
    """Build one or more normalized taste profiles for a user and context."""
    signals = event_signals(events, bucket)
    cluster_count = profile_count(int(np.sum(signals > 0)))

    if cluster_count == 1:
        return taste_vector(events, vectors, track_index, now, bucket).reshape(1, -1)

    positive_rows = events.loc[signals > 0, "track_id"].map(track_index)
    valid = positive_rows.notna().to_numpy()
    sample_rows = positive_rows[valid].to_numpy(dtype=np.int64)
    samples = vectors[sample_rows].astype(np.float64)
    cluster_count = min(cluster_count, len(samples))
    if cluster_count <= 1 or len(samples) == 0:
        return taste_vector(events, vectors, track_index, now, bucket).reshape(1, -1)

    model = KMeans(
        n_clusters=cluster_count,
        n_init=10,
        random_state=RANDOM_SEED,
    )
    model.fit(samples)
    return normalize_rows(model.cluster_centers_)


def excluded_tracks(events: pd.DataFrame, now: pd.Timestamp) -> set[str]:
    """Tracks played in the last 24 hours or disliked in the last 30 days."""
    if len(events) == 0:
        return set()

    now = pd.Timestamp(now)
    timestamps = pd.to_datetime(events["started_at"])
    in_past = timestamps <= now
    recent = in_past & (timestamps >= now - RECENT_PLAY_WINDOW)
    disliked = (
        in_past
        & (events["action"] == "dislike")
        & (timestamps >= now - DISLIKE_WINDOW)
    )
    return set(events.loc[recent | disliked, "track_id"])


def candidates_per_profile(profiles: int) -> int:
    """Number of candidates each taste profile contributes."""
    return int(math.ceil(CANDIDATE_COUNT / profiles))


def select_candidate_rows(
    profiles: np.ndarray,
    vectors: np.ndarray,
    excluded_rows: set[int],
    per_profile: int,
) -> list[int]:
    """Top rows per profile by cosine similarity, merged and deduplicated."""
    if profiles.size == 0 or vectors.size == 0:
        return []

    scores = vectors @ profiles.T
    if excluded_rows:
        scores[np.fromiter(excluded_rows, dtype=np.int64), :] = -np.inf

    selected: list[int] = []
    seen: set[int] = set()
    for profile_number in range(profiles.shape[0]):
        profile_scores = scores[:, profile_number]
        allowed = int(np.isfinite(profile_scores).sum())
        if allowed == 0:
            continue
        take = min(per_profile, allowed)
        if take == allowed:
            top = np.flatnonzero(np.isfinite(profile_scores))
        else:
            top = np.argpartition(profile_scores, -take)[-take:]
        top = top[np.argsort(-profile_scores[top], kind="mergesort")]
        for row in top:
            row_number = int(row)
            if row_number not in seen:
                seen.add(row_number)
                selected.append(row_number)
    return selected


def rank_candidates(
    selected_rows: list[int], profiles: np.ndarray, vectors: np.ndarray
) -> list[tuple[int, float]]:
    """Rank stage 1 candidates by their best cosine similarity across profiles."""
    if not selected_rows:
        return []
    scores = vectors[selected_rows] @ profiles.T
    best_scores = scores.max(axis=1)
    order = np.argsort(-best_scores, kind="mergesort")
    return [
        (int(selected_rows[position]), float(best_scores[position]))
        for position in order
    ]


def recommend_taste_only(
    events: pd.DataFrame,
    tracks: pd.DataFrame,
    vectors: np.ndarray,
    track_index: dict[str, int],
    now: pd.Timestamp,
    bucket: str | None = None,
    limit: int = 20,
) -> list[tuple[str, float]]:
    """Stage 1 recommendations from taste profiles, without context ranking.

    Only events strictly before `now` are used. Returns `(track_id, score)`
    pairs ordered by best profile cosine similarity.
    """
    now = pd.Timestamp(now)
    history = events.loc[pd.to_datetime(events["started_at"]) < now]
    profiles = build_taste_profiles(history, vectors, track_index, now, bucket)
    if not np.any(profiles):
        return []

    excluded = {
        track_index[track_id]
        for track_id in excluded_tracks(history, now)
        if track_id in track_index
    }
    selected = select_candidate_rows(
        profiles,
        vectors,
        excluded,
        candidates_per_profile(profiles.shape[0]),
    )
    ranked = rank_candidates(selected, profiles, vectors)

    track_ids = tracks["track_id"].to_numpy()
    return [(str(track_ids[row]), score) for row, score in ranked[:limit]]


def load_catalog(
    tracks_file: Path = TRACKS_FILE,
    vectors_file: Path = VECTORS_FILE,
    index_file: Path = INDEX_FILE,
) -> tuple[pd.DataFrame, np.ndarray, dict[str, int]]:
    """Load the processed catalog, L2-normalized vectors and track index."""
    for path in (tracks_file, vectors_file, index_file):
        if not path.exists():
            raise FileNotFoundError(
                f"Missing {path.name}. Run ml/preprocess.py and ml/simulator.py first."
            )
    tracks = pd.read_parquet(tracks_file)
    vectors = np.load(vectors_file)
    track_index = json.loads(index_file.read_text(encoding="utf-8"))
    return tracks, vectors, track_index


def demo() -> None:
    """Print the top 10 stage 1 tracks for the first three simulated users."""
    tracks, vectors, track_index = load_catalog()
    if not EVENTS_FILE.exists():
        raise FileNotFoundError(
            f"Missing {EVENTS_FILE.name}. Run ml/simulator.py first."
        )

    events = pd.read_parquet(EVENTS_FILE)
    events["started_at"] = pd.to_datetime(events["started_at"])
    metadata = tracks.set_index("track_id")

    user_ids = sorted(events["user_id"].unique())[:3]
    for user_id in user_ids:
        user_events = events[events["user_id"] == user_id].sort_values(
            ["started_at", "event_id"], kind="mergesort"
        )
        now = user_events["started_at"].max() + pd.Timedelta(seconds=1)
        bucket = hour_bucket(now.hour)
        positive_events = int(np.sum(event_signals(user_events, bucket) > 0))
        profiles = build_taste_profiles(
            user_events, vectors, track_index, now, bucket
        )
        recommendations = recommend_taste_only(
            user_events,
            tracks,
            vectors,
            track_index,
            now,
            bucket,
            limit=10,
        )

        print(
            f"## {user_id} - {bucket} - {len(profiles)} taste profile(s) "
            f"from {positive_events} positive events"
        )
        for rank, (track_id, score) in enumerate(recommendations, start=1):
            track = metadata.loc[track_id]
            print(
                f"{rank:2d}. {track['track_name']} - {track['track_artist']} "
                f"[{track['playlist_genre']}] {score:.4f}"
            )
        print()


def main() -> None:
    """Run the stage 1 demo."""
    demo()


if __name__ == "__main__":
    main()
