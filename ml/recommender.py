"""Two-stage recommender: taste-based candidates and a context-aware ranker.

Run from the repository root with `python ml/recommender.py` to train the
LightGBM ranker and write `data/ranker.joblib`. Requires the preprocessing and
simulator outputs from v0.1 and v0.2.
"""

from __future__ import annotations

import json
import math
from collections import deque
from pathlib import Path

import joblib
import numpy as np
import pandas as pd
from lightgbm import LGBMClassifier
from sklearn.cluster import KMeans

try:
    from . import common
except ImportError:  # running as a plain script, e.g. `python ml/recommender.py`
    import common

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

RANKER_PARAMS = {
    "n_estimators": 300,
    "learning_rate": 0.05,
    "num_leaves": 31,
    "min_child_samples": 20,
    "subsample": 0.8,
    "colsample_bytree": 0.8,
    "random_state": RANDOM_SEED,
    "verbosity": -1,
}
RECENT_COMPLETED_LIMIT = 20
UNSEEN_DAYS = 999.0
NS_PER_DAY = 86_400_000_000_000

CONTEXT_FEATURES = ["hour_sin", "hour_cos", "weekday", "is_weekend", "time_bucket"]
USER_TRACK_FEATURES = [
    "profile_similarity",
    "recent_completed_similarity",
    "track_bucket_completion_rate",
    "track_completion_rate",
    "track_positive_weight",
    "track_negative_weight",
    "days_since_last_play",
    "play_count",
]
USER_CONTEXT_FEATURES = [
    "bucket_energy_mean",
    "bucket_valence_mean",
    "bucket_danceability_mean",
    "bucket_acousticness_mean",
    "energy_diff",
    "valence_diff",
    "danceability_diff",
    "acousticness_diff",
]
TRACK_MODEL_FEATURES = [
    "danceability",
    "energy",
    "valence",
    "acousticness",
    "speechiness",
    "instrumentalness",
    "tempo",
    "loudness",
    "track_popularity",
    "genre_id",
    "subgenre_id",
]
SESSION_FEATURES = ["session_skip_count", "session_completed_similarity"]
FEATURE_NAMES = [
    *CONTEXT_FEATURES,
    *USER_TRACK_FEATURES,
    *USER_CONTEXT_FEATURES,
    *TRACK_MODEL_FEATURES,
    *SESSION_FEATURES,
]
ABLATION_FEATURES = [
    name for name in FEATURE_NAMES if name not in CONTEXT_FEATURES
]
STRICT_CONTEXT_FEATURES = [
    *CONTEXT_FEATURES,
    "track_bucket_completion_rate",
    *USER_CONTEXT_FEATURES,
]
STRICT_ABLATION_FEATURES = [
    name for name in FEATURE_NAMES if name not in STRICT_CONTEXT_FEATURES
]
MODEL_FEATURE_KEYS = {
    "model": "feature_names",
    "ablation_model": "ablation_feature_names",
    "strict_ablation_model": "strict_ablation_feature_names",
}

BUCKET_INDEX = {bucket: index for index, bucket in enumerate(common.BUCKET_ORDER)}

ROOT = Path(__file__).resolve().parents[1]
DATA_DIR = ROOT / "data"
TRACKS_FILE = DATA_DIR / "tracks.parquet"
VECTORS_FILE = DATA_DIR / "track_vectors.npy"
INDEX_FILE = DATA_DIR / "track_index.json"
EVENTS_FILE = DATA_DIR / "sim_events.parquet"
RANKER_FILE = DATA_DIR / "ranker.joblib"
TRAIN_FRACTION = common.TRAIN_FRACTION


def decayed_weight(signal: float, age_days: float) -> float:
    """Apply the signal-specific exponential decay from PLAN section 6."""
    if signal == 0.0:
        return 0.0
    half_life = POSITIVE_HALF_LIFE_DAYS if signal > 0 else NEGATIVE_HALF_LIFE_DAYS
    return float(signal * 0.5 ** (max(age_days, 0.0) / half_life))


def event_signals(events: pd.DataFrame, bucket: str | None = None) -> np.ndarray:
    """Raw signal value of every event, before time decay."""
    if len(events) == 0:
        return np.zeros(0)

    action = events["action"].to_numpy()
    ratio = events["completion_ratio"].to_numpy(dtype=float)
    ms = events["listened_ms"].to_numpy(dtype=float)

    is_skip = action == "skip"
    early_skip = is_skip & (ms < EARLY_SKIP_MS)
    if bucket is not None:  # early skips only count inside their own bucket
        hours = pd.to_datetime(events["started_at"]).dt.hour
        early_skip &= hours.map(common.hour_bucket).to_numpy() == bucket

    lo, hi = WEAK_SKIP_RATIO_RANGE
    weak_skip = is_skip & ((ms > WEAK_SKIP_MS) | ((ratio >= lo) & (ratio < hi)))

    # The first condition that is true wins, so the order is the priority.
    return np.select(
        [np.isin(action, ["like", "replay"]), action == "dislike",
         ratio >= COMPLETION_THRESHOLD, early_skip, weak_skip],
        [SIGNAL_LIKE, SIGNAL_DISLIKE, SIGNAL_COMPLETE,
         SIGNAL_EARLY_SKIP, SIGNAL_WEAK_SKIP],
        default=0.0,
    )


def event_signal(action: str, completion_ratio: float, listened_ms: float) -> float:
    """Signal value of one event before time decay (PLAN section 6)."""
    if action in ("like", "replay"):
        return SIGNAL_LIKE
    if action == "dislike":
        return SIGNAL_DISLIKE
    if completion_ratio >= COMPLETION_THRESHOLD:
        return SIGNAL_COMPLETE
    if action == "skip" and listened_ms < EARLY_SKIP_MS:
        return SIGNAL_EARLY_SKIP
    lo, hi = WEAK_SKIP_RATIO_RANGE
    if action == "skip" and (
        listened_ms > WEAK_SKIP_MS or (lo <= completion_ratio < hi)
    ):
        return SIGNAL_WEAK_SKIP
    return 0.0


def completed_labels(events: pd.DataFrame) -> np.ndarray:
    """Binary completion target from PLAN section 7 stage 2."""
    return (
        (events["completion_ratio"] >= COMPLETION_THRESHOLD)
        | events["action"].isin(["like", "replay"])
    ).to_numpy(dtype=np.int64)


def decayed_value(
    value: float, last_ns: int, now_ns: int, half_life_days: float
) -> float:
    """Decay a running signal sum from its last update to `now_ns`."""
    if value == 0.0 or last_ns < 0:
        return 0.0
    age_days = max(now_ns - last_ns, 0) / NS_PER_DAY
    return float(value * 0.5 ** (age_days / half_life_days))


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
        scores[list(excluded_rows)] = -np.inf

    selected: list[int] = []
    seen: set[int] = set()

    for profile_number in range(profiles.shape[0]):
        profile_scores = scores[:, profile_number]
        choosable = int(np.isfinite(profile_scores).sum())
        if choosable == 0:
            continue
        take = min(per_profile, choosable)
        order = np.argsort(-profile_scores, kind="mergesort")
        top = order[:take]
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


class UserFeatureState:
    """Incremental statistics for one user, built only from observed events.

    Call `features` for a candidate, then `update` with the event that really
    happened. Because `update` is the only method that ingests data, a feature
    row can never see an event that has not happened yet.
    """

    def __init__(self, tracks: pd.DataFrame, vectors: np.ndarray) -> None:
        self.vectors = vectors.astype(np.float64)
        self.track_matrix = np.column_stack(
            [
                tracks["danceability"],
                tracks["energy"],
                tracks["valence"],
                tracks["acousticness"],
                tracks["speechiness"],
                tracks["instrumentalness"],
                tracks["tempo"],
                tracks["loudness"],
                tracks["track_popularity"],
                tracks["genre_id"],
                tracks["subgenre_id"],
            ]
        ).astype(np.float64)
        track_count = len(tracks)
        bucket_count = len(common.BUCKET_ORDER)

        self.plays = np.zeros(track_count, dtype=np.int32)
        self.completions = np.zeros(track_count, dtype=np.int32)
        self.bucket_plays = np.zeros((bucket_count, track_count), dtype=np.int32)
        self.bucket_completions = np.zeros(
            (bucket_count, track_count), dtype=np.int32
        )
        self.last_play_ns = np.full(track_count, -1, dtype=np.int64)

        self.positive_sum = np.zeros(track_count, dtype=np.float64)
        self.positive_last_ns = np.full(track_count, -1, dtype=np.int64)
        self.negative_sum = np.zeros(track_count, dtype=np.float64)
        self.negative_last_ns = np.full(track_count, -1, dtype=np.int64)
        self.negative_bucket_sum = np.zeros(
            (bucket_count, track_count), dtype=np.float64
        )
        self.negative_bucket_last_ns = np.full(
            (bucket_count, track_count), -1, dtype=np.int64
        )

        self.context_sums = np.zeros((bucket_count, 4), dtype=np.float64)
        self.context_counts = np.zeros(bucket_count, dtype=np.int64)
        self.overall_sums = np.zeros(4, dtype=np.float64)
        self.overall_count = 0

        self.recent_completed: deque[int] = deque()
        self.recent_sum = np.zeros(vectors.shape[1], dtype=np.float64)

        self.session_id: str | None = None
        self.session_actions: deque[bool] = deque(maxlen=5)
        self.session_completed_sum = np.zeros(
            vectors.shape[1], dtype=np.float64
        )
        self.session_completed_count = 0

    def features(
        self,
        row: int,
        when: pd.Timestamp,
        bucket: str,
        profiles: np.ndarray,
        session_id: str | None = None,
    ) -> np.ndarray:
        """Feature vector for one candidate at `when`, using past events only."""
        when = pd.Timestamp(when)
        now_ns = int(when.value)
        bucket_index = BUCKET_INDEX[bucket]
        vector = self.vectors[row]
        track_values = self.track_matrix[row]

        if profiles.size and np.any(profiles):
            profile_similarity = float(np.max(profiles @ vector))
        else:
            profile_similarity = 0.0

        if self.recent_completed:
            recent_mean = self.recent_sum / len(self.recent_completed)
            recent_similarity = float(np.dot(recent_mean, vector))
        else:
            recent_similarity = 0.0

        bucket_plays = int(self.bucket_plays[bucket_index, row])
        bucket_completions = int(self.bucket_completions[bucket_index, row])
        bucket_rate = (bucket_completions + 1.0) / (bucket_plays + 2.0)
        overall_rate = (int(self.completions[row]) + 1.0) / (
            int(self.plays[row]) + 2.0
        )

        positive_weight = decayed_value(
            self.positive_sum[row],
            int(self.positive_last_ns[row]),
            now_ns,
            POSITIVE_HALF_LIFE_DAYS,
        )
        negative_weight = decayed_value(
            self.negative_sum[row],
            int(self.negative_last_ns[row]),
            now_ns,
            NEGATIVE_HALF_LIFE_DAYS,
        ) + decayed_value(
            self.negative_bucket_sum[bucket_index, row],
            int(self.negative_bucket_last_ns[bucket_index, row]),
            now_ns,
            NEGATIVE_HALF_LIFE_DAYS,
        )

        last_play_ns = int(self.last_play_ns[row])
        if last_play_ns < 0:
            days_since_last_play = UNSEEN_DAYS
        else:
            days_since_last_play = max(now_ns - last_play_ns, 0) / NS_PER_DAY

        context_count = int(self.context_counts[bucket_index])
        if context_count > 0:
            context_mean = self.context_sums[bucket_index] / context_count
        elif self.overall_count > 0:
            context_mean = self.overall_sums / self.overall_count
        else:
            context_mean = track_values[[1, 2, 0, 3]]
        candidate_context = track_values[[1, 2, 0, 3]]
        context_diff = np.abs(candidate_context - context_mean)

        if session_id is not None and session_id == self.session_id:
            session_skip_count = float(sum(self.session_actions))
            if self.session_completed_count > 0:
                session_mean = (
                    self.session_completed_sum / self.session_completed_count
                )
                session_similarity = float(np.dot(session_mean, vector))
            else:
                session_similarity = 0.0
        else:
            session_skip_count = 0.0
            session_similarity = 0.0

        hour = int(when.hour)
        weekday = int(when.weekday())
        values = [
            math.sin(2.0 * math.pi * hour / 24.0),
            math.cos(2.0 * math.pi * hour / 24.0),
            float(weekday),
            float(weekday >= 5),
            float(bucket_index),
            profile_similarity,
            recent_similarity,
            float(bucket_rate),
            float(overall_rate),
            float(positive_weight),
            float(negative_weight),
            float(days_since_last_play),
            float(self.plays[row]),
            *(float(value) for value in context_mean),
            *(float(value) for value in context_diff),
            *(float(value) for value in track_values),
            session_skip_count,
            session_similarity,
        ]
        return np.asarray(values, dtype=np.float32)

    def feature_matrix(
        self,
        rows: list[int] | np.ndarray,
        when: pd.Timestamp,
        bucket: str,
        profiles: np.ndarray,
        session_id: str | None = None,
    ) -> np.ndarray:
        """Feature matrix for several candidate rows at one moment."""
        if len(rows) == 0:
            return np.empty((0, len(FEATURE_NAMES)), dtype=np.float32)
        return np.vstack(
            [
                self.features(int(row), when, bucket, profiles, session_id)
                for row in rows
            ]
        )

    def update(
        self,
        row: int,
        when: pd.Timestamp,
        bucket: str,
        action: str,
        completion_ratio: float,
        listened_ms: float,
        session_id: str | None,
    ) -> None:
        """Ingest one observed event into the running statistics."""
        when = pd.Timestamp(when)
        now_ns = int(when.value)
        bucket_index = BUCKET_INDEX[bucket]
        label = int(
            completion_ratio >= COMPLETION_THRESHOLD or action in ("like", "replay")
        )
        signal = event_signal(action, completion_ratio, listened_ms)

        self.plays[row] += 1
        self.bucket_plays[bucket_index, row] += 1
        self.last_play_ns[row] = now_ns
        if label:
            self.completions[row] += 1
            self.bucket_completions[bucket_index, row] += 1
            context_values = self.track_matrix[row][[1, 2, 0, 3]]
            self.context_sums[bucket_index] += context_values
            self.context_counts[bucket_index] += 1
            self.overall_sums += context_values
            self.overall_count += 1

        if signal > 0.0:
            self.positive_sum[row] = decayed_value(
                self.positive_sum[row],
                int(self.positive_last_ns[row]),
                now_ns,
                POSITIVE_HALF_LIFE_DAYS,
            ) + signal
            self.positive_last_ns[row] = now_ns
        elif signal < 0.0:
            early_skip = action == "skip" and listened_ms < EARLY_SKIP_MS
            if early_skip:
                self.negative_bucket_sum[bucket_index, row] = (
                    decayed_value(
                        self.negative_bucket_sum[bucket_index, row],
                        int(self.negative_bucket_last_ns[bucket_index, row]),
                        now_ns,
                        NEGATIVE_HALF_LIFE_DAYS,
                    )
                    + signal
                )
                self.negative_bucket_last_ns[bucket_index, row] = now_ns
            else:
                self.negative_sum[row] = decayed_value(
                    self.negative_sum[row],
                    int(self.negative_last_ns[row]),
                    now_ns,
                    NEGATIVE_HALF_LIFE_DAYS,
                ) + signal
                self.negative_last_ns[row] = now_ns

        if label:
            if len(self.recent_completed) == RECENT_COMPLETED_LIMIT:
                old_row = self.recent_completed.popleft()
                self.recent_sum -= self.vectors[old_row]
            self.recent_completed.append(row)
            self.recent_sum += self.vectors[row]

        if session_id != self.session_id:
            self.session_id = session_id
            self.session_actions.clear()
            self.session_completed_sum[:] = 0.0
            self.session_completed_count = 0
        self.session_actions.append(action == "skip")
        if label:
            self.session_completed_sum += self.vectors[row]
            self.session_completed_count += 1


def build_day_profiles(
    prefix: pd.DataFrame,
    vectors: np.ndarray,
    track_index: dict[str, int],
    when: pd.Timestamp,
) -> np.ndarray:
    """Taste profiles from events before a day, or an empty matrix."""
    if len(prefix) == 0:
        return np.empty((0, vectors.shape[1]), dtype=np.float64)
    profiles = build_taste_profiles(prefix, vectors, track_index, when)
    if not np.any(profiles):
        return np.empty((0, vectors.shape[1]), dtype=np.float64)
    return profiles


def generate_event_features(
    events: pd.DataFrame,
    tracks: pd.DataFrame,
    vectors: np.ndarray,
    track_index: dict[str, int],
    include_mask: pd.Series,
) -> pd.DataFrame:
    """Feature rows for the selected events, computed without leakage.

    Events are replayed in chronological order per user. Taste profiles are
    rebuilt at the start of each day from strictly earlier events, and the
    incremental state only contains events already replayed past.
    """
    events = events.copy()
    events["started_at"] = pd.to_datetime(events["started_at"])
    include_mask = include_mask.reindex(events.index, fill_value=False).astype(bool)

    feature_rows: list[np.ndarray] = []
    row_ids: list[int] = []
    for _, user_events in events.groupby("user_id", sort=True):
        user_events = user_events.sort_values(
            ["started_at", "event_id"], kind="mergesort"
        )
        user_mask = include_mask.loc[user_events.index]
        event_dates = user_events["started_at"].dt.date
        days_with_rows = set(event_dates[user_mask])

        state = UserFeatureState(tracks, vectors)
        profiles = np.empty((0, vectors.shape[1]), dtype=np.float64)
        current_day = None

        for position, (event_index, event) in enumerate(user_events.iterrows()):
            when = pd.Timestamp(event["started_at"])
            day = when.date()
            if day != current_day:
                current_day = day
                if day in days_with_rows:
                    profiles = build_day_profiles(
                        user_events.iloc[:position], vectors, track_index, when
                    )
                else:
                    profiles = np.empty(
                        (0, vectors.shape[1]), dtype=np.float64
                    )

            if user_mask.loc[event_index]:
                bucket = common.hour_bucket(when.hour)
                row = track_index[str(event["track_id"])]
                feature_rows.append(
                    state.features(
                        row,
                        when,
                        bucket,
                        profiles,
                        str(event["session_id"]),
                    )
                )
                row_ids.append(int(event_index))

            row = track_index[str(event["track_id"])]
            when_bucket = common.hour_bucket(when.hour)
            state.update(
                row,
                when,
                when_bucket,
                str(event["action"]),
                float(event["completion_ratio"]),
                float(event["listened_ms"]),
                str(event["session_id"]),
            )

    if not feature_rows:
        return pd.DataFrame(
            np.empty((0, len(FEATURE_NAMES)), dtype=np.float32),
            columns=FEATURE_NAMES,
        )
    matrix = np.vstack(feature_rows)
    return pd.DataFrame(matrix, columns=FEATURE_NAMES, index=row_ids)


def build_training_frame(
    events: pd.DataFrame,
    tracks: pd.DataFrame,
    vectors: np.ndarray,
    track_index: dict[str, int],
    train_fraction: float = TRAIN_FRACTION,
) -> tuple[pd.DataFrame, np.ndarray]:
    """Features and labels for the training portion of each user's history."""
    train_events, _ = common.split_train_test(events, train_fraction)
    include_mask = pd.Series(
        events.index.isin(train_events.index), index=events.index
    )
    features = generate_event_features(
        events, tracks, vectors, track_index, include_mask
    )
    labels = completed_labels(events.loc[features.index])
    return features, labels


def predict_scores(
    artifact: dict,
    features: pd.DataFrame,
    model_key: str = "model",
) -> np.ndarray:
    """Probability that the user completes each row, from a saved artifact."""
    feature_key = MODEL_FEATURE_KEYS.get(model_key)
    if feature_key is None:
        raise KeyError(f"Unknown ranker model: {model_key}")
    columns = artifact[feature_key]
    model = artifact[model_key]
    return model.predict_proba(features[columns])[:, 1]


def train_ranker(
    events: pd.DataFrame,
    tracks: pd.DataFrame,
    vectors: np.ndarray,
    track_index: dict[str, int],
    train_fraction: float = TRAIN_FRACTION,
) -> tuple[dict, pd.DataFrame, np.ndarray]:
    """Train the full ranker and the context-ablation ranker, then save both."""
    features, labels = build_training_frame(
        events, tracks, vectors, track_index, train_fraction
    )
    if len(features) == 0 or len(np.unique(labels)) < 2:
        raise ValueError("Training data needs at least two classes")

    model = LGBMClassifier(**RANKER_PARAMS)
    model.fit(features[FEATURE_NAMES], labels)
    ablation_model = LGBMClassifier(**RANKER_PARAMS)
    ablation_model.fit(features[ABLATION_FEATURES], labels)
    strict_ablation_model = LGBMClassifier(**RANKER_PARAMS)
    strict_ablation_model.fit(features[STRICT_ABLATION_FEATURES], labels)

    artifact = {
        "model": model,
        "ablation_model": ablation_model,
        "strict_ablation_model": strict_ablation_model,
        "feature_names": FEATURE_NAMES,
        "ablation_feature_names": ABLATION_FEATURES,
        "strict_ablation_feature_names": STRICT_ABLATION_FEATURES,
        "context_features": CONTEXT_FEATURES,
        "strict_context_features": STRICT_CONTEXT_FEATURES,
        "random_seed": RANDOM_SEED,
        "training_rows": int(len(features)),
        "training_positive_rate": float(np.mean(labels)),
    }
    RANKER_FILE.parent.mkdir(parents=True, exist_ok=True)
    joblib.dump(artifact, RANKER_FILE, compress=3)
    return artifact, features, labels


def load_ranker(path: Path = RANKER_FILE) -> dict:
    """Load the saved ranker artifact, accepting a plain model as fallback."""
    if not path.exists():
        raise FileNotFoundError(
            f"Missing {path.name}. Run `python ml/recommender.py` first."
        )
    artifact = joblib.load(path)
    if isinstance(artifact, dict) and "model" in artifact:
        return artifact
    return {
        "model": artifact,
        "ablation_model": None,
        "strict_ablation_model": None,
        "feature_names": FEATURE_NAMES,
        "ablation_feature_names": ABLATION_FEATURES,
        "strict_ablation_feature_names": STRICT_ABLATION_FEATURES,
        "context_features": CONTEXT_FEATURES,
        "strict_context_features": STRICT_CONTEXT_FEATURES,
    }


def build_ranker_matrix(
    events: pd.DataFrame,
    tracks: pd.DataFrame,
    vectors: np.ndarray,
    track_index: dict[str, int],
    now: pd.Timestamp,
    bucket: str | None = None,
    session_id: str | None = None,
) -> tuple[list[int], pd.DataFrame]:
    """Stage 1 candidates and their ranker features at one moment."""
    now = pd.Timestamp(now)
    history = events.loc[pd.to_datetime(events["started_at"]) < now]
    history = history.sort_values(
        ["started_at", "event_id"], kind="mergesort"
    )
    if bucket is None:
        bucket = common.hour_bucket(now.hour)

    profiles = build_taste_profiles(history, vectors, track_index, now, bucket)
    if not np.any(profiles):
        return [], pd.DataFrame(
            np.empty((0, len(FEATURE_NAMES)), dtype=np.float32),
            columns=FEATURE_NAMES,
        )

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
    state = UserFeatureState(tracks, vectors)
    for _, event in history.iterrows():
        when = pd.Timestamp(event["started_at"])
        state.update(
            track_index[str(event["track_id"])],
            when,
            common.hour_bucket(when.hour),
            str(event["action"]),
            float(event["completion_ratio"]),
            float(event["listened_ms"]),
            str(event["session_id"]),
        )
    matrix = state.feature_matrix(selected, now, bucket, profiles, session_id)
    return selected, pd.DataFrame(matrix, columns=FEATURE_NAMES)


def rank_with_ranker_models(
    events: pd.DataFrame,
    tracks: pd.DataFrame,
    vectors: np.ndarray,
    track_index: dict[str, int],
    artifact: dict,
    now: pd.Timestamp,
    bucket: str | None = None,
    session_id: str | None = None,
    limit: int = 20,
    model_keys: tuple[str, ...] = ("model",),
) -> dict[str, list[tuple[str, float]]]:
    """Rank stage 1 candidates with one or more saved ranker models."""
    selected, features = build_ranker_matrix(
        events, tracks, vectors, track_index, now, bucket, session_id
    )
    if not selected:
        return {key: [] for key in model_keys}

    track_ids = tracks["track_id"].to_numpy()
    outputs: dict[str, list[tuple[str, float]]] = {}
    for key in model_keys:
        probabilities = predict_scores(artifact, features, key)
        order = np.argsort(-probabilities, kind="mergesort")
        outputs[key] = [
            (str(track_ids[selected[position]]), float(probabilities[position]))
            for position in order[:limit]
        ]
    return outputs


def recommend_with_ranker(
    events: pd.DataFrame,
    tracks: pd.DataFrame,
    vectors: np.ndarray,
    track_index: dict[str, int],
    artifact: dict,
    now: pd.Timestamp,
    bucket: str | None = None,
    session_id: str | None = None,
    limit: int = 20,
    model_key: str = "model",
) -> list[tuple[str, float]]:
    """Full stage 1 + stage 2 recommendations for one context."""
    ranked = rank_with_ranker_models(
        events,
        tracks,
        vectors,
        track_index,
        artifact,
        now,
        bucket,
        session_id,
        limit,
        (model_key,),
    )
    return ranked[model_key]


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


def demo(artifact: dict) -> None:
    """Print the top 10 full-model tracks for the first three simulated users."""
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
        bucket = common.hour_bucket(now.hour)
        recommendations = recommend_with_ranker(
            user_events,
            tracks,
            vectors,
            track_index,
            artifact,
            now,
            bucket,
            limit=10,
        )

        print(f"## {user_id} - {bucket}")
        for rank, (track_id, score) in enumerate(recommendations, start=1):
            track = metadata.loc[track_id]
            print(
                f"{rank:2d}. {track['track_name']} - {track['track_artist']} "
                f"[{track['playlist_genre']}] {score:.4f}"
            )
        print()


def main() -> None:
    """Train the context-aware ranker and print a small demo."""
    tracks, vectors, track_index = load_catalog()
    if not EVENTS_FILE.exists():
        raise FileNotFoundError(
            f"Missing {EVENTS_FILE.name}. Run ml/simulator.py first."
        )

    events = pd.read_parquet(EVENTS_FILE)
    artifact, features, labels = train_ranker(
        events, tracks, vectors, track_index
    )

    print(
        f"Trained ranker on {len(features):,} events "
        f"({np.mean(labels):.3f} positive) with {len(features.columns)} features."
    )
    print(f"Light ablation uses {len(artifact['ablation_feature_names'])} features.")
    print(
        f"Strict ablation uses {len(artifact['strict_ablation_feature_names'])} features."
    )
    print(f"Wrote {RANKER_FILE.relative_to(ROOT).as_posix()}")
    demo(artifact)


if __name__ == "__main__":
    main()
