"""Unit tests for the preprocessing, simulator, evaluation, ranker and backend.

Run from the repository root with `pytest`.
"""

from __future__ import annotations

import json
import math
import sys
from datetime import date
from pathlib import Path

import httpx
import numpy as np
import pandas as pd
import pytest
from fastapi.testclient import TestClient

ROOT = Path(__file__).resolve().parent
sys.path.insert(0, str(ROOT))
sys.path.insert(0, str(ROOT / "ml"))

import backend.main as backend
from backend import external_similar as ext
import common
import evaluate as ev
import preprocess as pp
import recommender as rec
import simulator as sim


def make_frame(**overrides) -> pd.DataFrame:
    """Build a catalog frame for a test, repeating scalar defaults per row."""
    row_count = 1
    for value in overrides.values():
        if isinstance(value, (list, tuple, np.ndarray, pd.Series)):
            row_count = len(value)
            break

    defaults = {
        "track_id": "t1",
        "track_name": "Song",
        "track_artist": "Artist",
        "track_popularity": 50,
        "track_album_release_date": "2000-01-01",
        "playlist_genre": "pop",
        "playlist_subgenre": "dance pop",
        "danceability": 0.5,
        "energy": 0.5,
        "valence": 0.5,
        "speechiness": 0.05,
        "acousticness": 0.5,
        "instrumentalness": 0.0,
        "liveness": 0.1,
        "key": 0,
        "mode": 1,
        "loudness": -5.0,
        "tempo": 120.0,
        "duration_ms": 200_000,
        "release_year": 2000,
    }
    base = {
        column: [value] * row_count for column, value in defaults.items()
    }
    base.update(overrides)
    return pd.DataFrame(base)


def test_deduplicate_keeps_most_popular_row_per_track_id() -> None:
    frame = make_frame(
        track_id=["a", "a", "b"],
        track_name=["Song A", "Song A", "Song B"],
        track_artist=["Artist", "Artist", "Other"],
        track_popularity=[10, 90, 50],
    )
    result, counts = pp.deduplicate_tracks(frame)

    assert len(result) == 2
    assert counts["dedup_by_track_id"] == 2
    assert result.loc[result["track_id"] == "a", "track_popularity"].item() == 90


def test_deduplicate_keeps_most_popular_row_per_name_and_artist() -> None:
    frame = make_frame(
        track_id=["a", "b"],
        track_name=["Same Song", "Same Song"],
        track_artist=["Same Artist", "Same Artist"],
        track_popularity=[10, 70],
    )
    result, _ = pp.deduplicate_tracks(frame)

    assert len(result) == 1
    assert result["track_id"].item() == "b"


def test_encode_key_is_cyclic_and_handles_undetected_key() -> None:
    keys = np.array([0, 3, 6, 9, -1])
    sin, cos = pp.encode_key(keys)

    assert np.allclose(sin, [0.0, 1.0, 0.0, -1.0, 0.0], atol=1e-12)
    assert np.allclose(cos, [1.0, 0.0, -1.0, 0.0, 0.0], atol=1e-12)


def test_l2_normalization_scales_rows_to_unit_norm() -> None:
    matrix = np.array([[3.0, 4.0], [0.0, 0.0], [1.0, 0.0]], dtype=np.float32)
    normalized = pp.l2_normalize(matrix)

    assert np.allclose(normalized[0], [0.6, 0.8])
    assert np.allclose(normalized[1], [0.0, 0.0])
    assert np.allclose(np.linalg.norm(normalized, axis=1), [1.0, 0.0, 1.0])


def test_skewed_compression_stays_in_unit_range() -> None:
    values = np.array([0.0, 0.5, 1.0])
    compressed = pp.compress_skewed(values)

    assert np.isclose(compressed[0], 0.0)
    assert np.isclose(compressed[2], 1.0)
    assert np.all(np.diff(compressed) > 0)


def test_release_year_falls_back_to_median() -> None:
    frame = make_frame(
        track_album_release_date=["1999-01-01", "2001-05", "not a date"]
    )
    years, info = pp.parse_release_year(frame)

    assert years.tolist() == [1999, 2001, 2000]
    assert info["invalid_years_filled"] == 1


def test_feature_matrix_order_and_group_weights() -> None:
    frame = make_frame(
        playlist_genre=["pop", "rock"],
        playlist_subgenre=["dance pop", "album rock"],
    )
    matrix, names, _ = pp.build_feature_matrix(frame, ["pop", "rock"], ["album rock", "dance pop"])

    assert matrix.shape == (2, 15 + 2 + 2)
    assert names[:7] == pp.BOUNDED_FEATURES
    assert names[7:10] == ["mode", "key_sin", "key_cos"]
    assert names[10:15] == pp.SCALED_FEATURES

    genre_columns = [column for column in names if column.startswith("genre_")]
    subgenre_columns = [column for column in names if column.startswith("subgenre_")]
    assert matrix[0, names.index("genre_pop")] == np.float32(pp.GENRE_WEIGHT)
    assert matrix[0, names.index("genre_rock")] == 0.0
    assert matrix[0, names.index("subgenre_dance pop")] == np.float32(pp.SUBGENRE_WEIGHT)
    assert matrix[0, names.index("subgenre_album rock")] == 0.0
    assert len(genre_columns) == 2 and len(subgenre_columns) == 2


def test_feature_matrix_bounded_values_and_key_encoding() -> None:
    matrix, names, _ = pp.build_feature_matrix(make_frame(), ["pop"], ["dance pop"])

    assert matrix[0, names.index("mode")] == 1.0
    assert np.isclose(matrix[0, names.index("key_sin")], 0.0, atol=1e-7)
    assert np.isclose(matrix[0, names.index("key_cos")], 1.0, atol=1e-7)

    expected_speechiness = 2.0 * pp.compress_skewed(np.array([0.05]))[0] - 1.0
    assert np.isclose(matrix[0, names.index("speechiness")], expected_speechiness, atol=1e-6)

    numeric = matrix[0, :15]
    assert np.all(np.abs(numeric) <= 1.0 + 1e-6)


def test_missing_and_invalid_rows_are_removed() -> None:
    frame = make_frame(
        track_id=["a", "b", "c", "d"],
        track_name=["Song", None, "Song C", "Song D"],
        track_artist=["Artist", "Artist", "Artist", "Artist"],
        tempo=[120.0, 120.0, 0.0, 120.0],
        duration_ms=[200_000, 200_000, 200_000, 10_000],
        key=[0, 1, 2, 3],
    )
    cleaned = pp.remove_invalid_rows(pp.drop_missing_rows(frame))

    assert cleaned["track_id"].tolist() == ["a"]

def make_catalog(track_count: int = 36) -> pd.DataFrame:
    """Build a small synthetic catalog for fast simulator tests."""
    genres = ["edm", "latin", "pop", "r&b", "rap", "rock"]
    pairs = [(genre, f"{genre} sub {index}") for genre in genres for index in range(2)]
    rng = np.random.default_rng(0)
    rows = []
    for index in range(track_count):
        genre, subgenre = pairs[index % len(pairs)]
        rows.append(
            {
                "track_id": f"track_{index:03d}",
                "playlist_genre": genre,
                "playlist_subgenre": subgenre,
                "duration_ms": int(rng.integers(120_000, 300_000)),
                "energy": float(rng.random()),
                "valence": float(rng.random()),
                "danceability": float(rng.random()),
                "acousticness": float(rng.random()),
            }
        )
    return pd.DataFrame(rows)


def tiny_simulation():
    """Run a two-user, three-day simulation on the synthetic catalog."""
    return sim.simulate(
        make_catalog(),
        n_users=2,
        seed=42,
        days_range=(3, 3),
        listens_range=(6, 8),
        sessions_range=(1, 2),
        start_date=date(2026, 9, 1),
    )


def test_hour_bucket_boundaries() -> None:
    expected = {
        0: "night",
        4: "night",
        5: "morning",
        11: "morning",
        12: "afternoon",
        16: "afternoon",
        17: "evening",
        21: "evening",
        22: "night",
        23: "night",
    }
    for hour, bucket in expected.items():
        assert common.hour_bucket(hour) == bucket


def test_simulator_event_schema() -> None:
    events, users = tiny_simulation()

    assert list(events.columns) == sim.EVENT_COLUMNS
    assert len(events) > 0
    assert events["event_id"].is_unique
    assert events["user_id"].isin([user.user_id for user in users]).all()
    assert set(events["action"]) <= {"play", "skip", "like", "dislike", "replay"}
    assert set(events["source"]) <= set(sim.SOURCE_NAMES)
    assert events.isna().sum().sum() == 0

    started = pd.to_datetime(events["started_at"])
    assert started.dt.tz is not None
    assert events["started_at"].str.endswith("+03:00").all()
    assert events["listened_ms"].between(0, events["duration_ms"]).all()
    assert events["completion_ratio"].between(0.0, 1.0).all()
    assert np.allclose(
        events["completion_ratio"],
        events["listened_ms"] / events["duration_ms"],
        atol=1e-9,
    )


def test_simulator_completion_ratio_ranges() -> None:
    events, _ = tiny_simulation()
    skipped = events[events["action"].isin(["skip", "dislike"])]

    assert skipped["completion_ratio"].between(0.0, 1.0).all()
    assert (
        skipped["listened_ms"].between(1000, 5000)
        | skipped["completion_ratio"].between(0.1, 0.7)
    ).all()
    early = skipped[skipped["listened_ms"].between(1000, 5000)]
    assert early["listened_ms"].between(1000, 5000).all()
    completed = events[events["completion_ratio"] >= 0.8]
    assert completed["completion_ratio"].between(0.8, 1.0).all()


def test_simulator_is_deterministic() -> None:
    first, first_users = tiny_simulation()
    second, second_users = tiny_simulation()

    pd.testing.assert_frame_equal(first, second)
    assert [user.to_dict() for user in first_users] == [
        user.to_dict() for user in second_users
    ]


def make_split_events() -> pd.DataFrame:
    """Two users with ten active days each and two events per day."""
    rows = []
    for user_id in ("u1", "u2"):
        for day in range(1, 11):
            for hour in (6, 20):
                rows.append(
                    {
                        "event_id": f"{user_id}-{day:02d}-{hour:02d}",
                        "user_id": user_id,
                        "track_id": f"track_{day}",
                        "started_at": f"2026-09-{day:02d}T{hour:02d}:00:00+03:00",
                        "completion_ratio": 0.9,
                        "action": "play",
                    }
                )
    return pd.DataFrame(rows)


def test_recall_at_k_hand_computed() -> None:
    recommended = ["a", "b", "c"]
    relevant = {"b", "d"}

    assert ev.recall_at_k(recommended, relevant, 1) == 0.0
    assert ev.recall_at_k(recommended, relevant, 2) == 0.5
    assert ev.recall_at_k(["d", "b", "a"], relevant, 2) == 1.0


def test_ndcg_at_k_hand_computed() -> None:
    one_relevant = {"b"}
    assert ev.ndcg_at_k(["b", "a"], one_relevant, 2) == 1.0
    assert ev.ndcg_at_k(["a", "b"], one_relevant, 1) == 0.0
    assert np.isclose(
        ev.ndcg_at_k(["a", "b", "c"], one_relevant, 3), 1.0 / math.log2(3)
    )

    two_relevant = {"b", "d"}
    expected = (1.0 / math.log2(3)) / (1.0 + 1.0 / math.log2(3))
    assert np.isclose(ev.ndcg_at_k(["a", "b"], two_relevant, 2), expected)
    assert ev.ndcg_at_k(["d", "b"], two_relevant, 2) == 1.0


def test_roc_auc_hand_computed() -> None:
    assert ev.roc_auc([1, 0, 1, 0], [0.9, 0.8, 0.7, 0.1]) == 0.75
    assert ev.roc_auc([1, 0], [0.5, 0.5]) == 0.5
    assert ev.roc_auc([1, 1, 0, 0], [0.9, 0.8, 0.2, 0.1]) == 1.0
    assert math.isnan(ev.roc_auc([1, 1], [0.9, 0.1]))


def test_write_plots_creates_ranking_and_auc_charts(tmp_path: Path) -> None:
    models = (
        "random",
        "popularity",
        "taste",
        "full",
        "full_layers",
        "ablation",
        "strict",
    )
    result = {
        "models": {
            model: {"recall@20": 0.01, "ndcg@20": 0.005} for model in models
        },
        "auc": {"full": 0.70, "ablation": 0.69, "strict": 0.65, "rows": 1000},
        "queries": 10,
    }
    ranking_path = tmp_path / "ranking.png"
    auc_path = tmp_path / "auc.png"

    paths = ev.write_plots(result, ranking_path, auc_path)

    assert paths == [ranking_path, auc_path]
    for path in paths:
        assert path.exists()
        assert path.stat().st_size > 0


def test_time_split_uses_earliest_days_for_training() -> None:
    events = make_split_events()
    train, test = ev.split_train_test(events, train_fraction=0.8)

    assert len(train) == 32
    assert len(test) == 8
    assert set(train.index).isdisjoint(test.index)

    train_days = pd.to_datetime(train["started_at"]).dt.date
    test_days = pd.to_datetime(test["started_at"]).dt.date
    assert train_days.max() < test_days.min()

    for user_id in ("u1", "u2"):
        user_train_days = set(
            train_days[train["user_id"] == user_id]
        )
        user_test_days = set(test_days[test["user_id"] == user_id])
        assert user_train_days == {date(2026, 9, day) for day in range(1, 9)}
        assert user_test_days == {date(2026, 9, 9), date(2026, 9, 10)}


def test_events_before_excludes_future_and_equal_timestamps() -> None:
    events = make_split_events()
    user_events = events[events["user_id"] == "u1"]
    query_time = pd.Timestamp("2026-09-05T20:00:00+03:00")

    history = ev.events_before(user_events, query_time)
    timestamps = pd.to_datetime(history["started_at"])

    assert len(history) == 9
    assert (timestamps < query_time).all()
    assert "2026-09-05T20:00:00+03:00" not in history["started_at"].tolist()


def test_bucket_period_start_handles_night_across_midnight() -> None:
    timestamps = pd.Series(
        pd.to_datetime(
            [
                "2026-09-02T02:00:00+03:00",
                "2026-09-01T23:00:00+03:00",
                "2026-09-01T06:00:00+03:00",
                "2026-09-01T13:00:00+03:00",
                "2026-09-01T18:00:00+03:00",
            ]
        )
    )
    starts = ev.bucket_period_start(timestamps)

    assert starts.iloc[0] == pd.Timestamp("2026-09-01T22:00:00+03:00")
    assert starts.iloc[1] == pd.Timestamp("2026-09-01T22:00:00+03:00")
    assert starts.iloc[2] == pd.Timestamp("2026-09-01T05:00:00+03:00")
    assert starts.iloc[3] == pd.Timestamp("2026-09-01T12:00:00+03:00")
    assert starts.iloc[4] == pd.Timestamp("2026-09-01T17:00:00+03:00")


def test_popularity_candidates_skip_excluded_tracks() -> None:
    order = np.array(["a", "b", "c", "d"], dtype=object)

    assert ev.top_popular(order, 2, {"b"}) == ["a", "c"]
    assert ev.top_popular(order, 10, {"a", "d"}) == ["b", "c"]



def test_event_weights_apply_signal_and_half_life() -> None:
    now = pd.Timestamp("2026-10-01T12:00:00+03:00")
    events = pd.DataFrame(
        {
            "track_id": ["a", "b", "c", "d", "e"],
            "started_at": [
                now - pd.Timedelta(days=30),
                now - pd.Timedelta(days=10),
                now,
                now,
                now,
            ],
            "action": ["like", "skip", "play", "dislike", "skip"],
            "completion_ratio": [1.0, 0.5, 0.9, 0.01, 0.02],
            "listened_ms": [200_000, 100_000, 200_000, 3_000, 3_000],
        }
    )

    weights = rec.event_weights(events, now, bucket="afternoon")

    assert np.allclose(weights, [1.0, -0.15, 1.0, -2.0, -1.0])


def test_early_skip_only_counts_in_its_time_bucket() -> None:
    morning = pd.Timestamp("2026-10-01T06:00:00+03:00")
    evening = pd.Timestamp("2026-10-01T20:00:00+03:00")
    events = pd.DataFrame(
        {
            "track_id": ["a", "b"],
            "started_at": [morning, evening],
            "action": ["skip", "skip"],
            "completion_ratio": [0.02, 0.02],
            "listened_ms": [3_000, 3_000],
        }
    )
    now = pd.Timestamp("2026-10-02T12:00:00+03:00")

    morning_weights = rec.event_weights(events, now, bucket="morning")
    evening_weights = rec.event_weights(events, now, bucket="evening")

    assert morning_weights[0] < 0 and morning_weights[1] == 0.0
    assert evening_weights[0] == 0.0 and evening_weights[1] < 0


def test_taste_vector_subtracts_negative_events() -> None:
    vectors = np.array([[1.0, 0.0], [0.0, 1.0]], dtype=np.float32)
    track_index = {"a": 0, "b": 1}
    now = pd.Timestamp("2026-10-01T12:00:00+03:00")
    events = pd.DataFrame(
        {
            "track_id": ["a", "b"],
            "started_at": [now - pd.Timedelta(days=30), now],
            "action": ["play", "skip"],
            "completion_ratio": [0.9, 0.5],
            "listened_ms": [200_000, 100_000],
        }
    )

    vector = rec.taste_vector(events, vectors, track_index, now, bucket="afternoon")

    expected = np.array([0.5, -0.3])
    expected = expected / np.linalg.norm(expected)
    assert np.allclose(vector, expected)
    assert np.isclose(np.linalg.norm(vector), 1.0)


def test_profile_count_follows_event_thresholds() -> None:
    assert rec.profile_count(9) == 1
    assert rec.profile_count(10) == 2
    assert rec.profile_count(29) == 2
    assert rec.profile_count(30) == 3


def test_exclusions_cover_recent_plays_and_dislikes() -> None:
    now = pd.Timestamp("2026-10-01T12:00:00+03:00")
    events = pd.DataFrame(
        {
            "track_id": ["a", "b", "c", "d", "e", "f"],
            "started_at": [
                now - pd.Timedelta(hours=1),
                now - pd.Timedelta(hours=25),
                now - pd.Timedelta(days=10),
                now - pd.Timedelta(days=31),
                now + pd.Timedelta(hours=1),
                now - pd.Timedelta(hours=2),
            ],
            "action": ["play", "play", "dislike", "dislike", "play", "play"],
        }
    )

    excluded = rec.excluded_tracks(events, now)

    assert excluded == {"a", "c", "f"}


def test_candidate_selection_deduplicates_and_excludes() -> None:
    vectors = np.array(
        [
            [1.0, 0.0],
            [0.9, 0.1],
            [0.1, 0.9],
            [0.0, 1.0],
            [0.7, 0.7],
        ],
        dtype=np.float64,
    )
    profiles = np.array([[1.0, 0.0], [0.0, 1.0]])

    selected = rec.select_candidate_rows(
        profiles, vectors, excluded_rows={0}, per_profile=2
    )

    assert selected == [1, 4, 3, 2]


def make_ranker_catalog() -> tuple[pd.DataFrame, np.ndarray, dict[str, int]]:
    """Four tracks with the columns the ranker features need."""
    tracks = pd.DataFrame(
        {
            "track_id": ["a", "b", "c", "d"],
            "danceability": [0.2, 0.8, 0.5, 0.4],
            "energy": [0.9, 0.2, 0.6, 0.5],
            "valence": [0.7, 0.3, 0.5, 0.6],
            "acousticness": [0.1, 0.8, 0.4, 0.3],
            "speechiness": [0.05, 0.06, 0.07, 0.08],
            "instrumentalness": [0.0, 0.1, 0.2, 0.3],
            "tempo": [120.0, 90.0, 110.0, 100.0],
            "loudness": [-5.0, -10.0, -7.0, -8.0],
            "track_popularity": [80, 40, 60, 50],
            "genre_id": [0, 1, 0, 1],
            "subgenre_id": [0, 1, 2, 3],
        }
    )
    vectors = np.eye(4, dtype=np.float32)
    track_index = {"a": 0, "b": 1, "c": 2, "d": 3}
    return tracks, vectors, track_index


def make_ranker_events() -> pd.DataFrame:
    """Three chronological events for one user."""
    return pd.DataFrame(
        {
            "event_id": ["e1", "e2", "e3"],
            "user_id": ["u1", "u1", "u1"],
            "track_id": ["a", "b", "c"],
            "started_at": [
                "2026-09-01T06:00:00+03:00",
                "2026-09-01T13:00:00+03:00",
                "2026-09-01T20:00:00+03:00",
            ],
            "listened_ms": [180_000, 160_000, 60_000],
            "completion_ratio": [0.9, 0.8, 0.3],
            "action": ["play", "play", "skip"],
            "session_id": ["s1", "s2", "s3"],
        }
    )


def test_ranker_feature_generation_does_not_use_future_events() -> None:
    tracks, vectors, track_index = make_ranker_catalog()
    events = make_ranker_events()
    mask = pd.Series([True, False, False], index=events.index)

    before = rec.generate_event_features(
        events, tracks, vectors, track_index, mask
    )

    future_event = pd.DataFrame(
        {
            "event_id": ["e4"],
            "user_id": ["u1"],
            "track_id": ["d"],
            "started_at": ["2026-09-02T06:00:00+03:00"],
            "listened_ms": [200_000],
            "completion_ratio": [1.0],
            "action": ["play"],
            "session_id": ["s4"],
        }
    )
    extended = pd.concat([events, future_event], ignore_index=True)
    extended_mask = pd.Series([True, False, False, False], index=extended.index)
    after = rec.generate_event_features(
        extended, tracks, vectors, track_index, extended_mask
    )

    pd.testing.assert_frame_equal(before, after)
    first = before.iloc[0]
    assert first["play_count"] == 0.0
    assert first["days_since_last_play"] == rec.UNSEEN_DAYS
    assert first["profile_similarity"] == 0.0


def test_track_completion_rates_are_bucket_specific() -> None:
    tracks, vectors, _ = make_ranker_catalog()
    state = rec.UserFeatureState(tracks, vectors)
    morning = pd.Timestamp("2026-09-01T06:00:00+03:00")
    evening = pd.Timestamp("2026-09-01T20:00:00+03:00")
    query = pd.Timestamp("2026-09-02T02:00:00+03:00")
    profiles = np.empty((0, vectors.shape[1]))

    state.update(0, morning, "morning", "play", 0.9, 180_000, "s1")
    state.update(0, evening, "evening", "skip", 0.5, 60_000, "s2")

    morning_rate = state.features(0, query, "morning", profiles)[
        rec.FEATURE_NAMES.index("track_bucket_completion_rate")
    ]
    evening_rate = state.features(0, query, "evening", profiles)[
        rec.FEATURE_NAMES.index("track_bucket_completion_rate")
    ]
    night_rate = state.features(0, query, "night", profiles)[
        rec.FEATURE_NAMES.index("track_bucket_completion_rate")
    ]
    overall_rate = state.features(0, query, "morning", profiles)[
        rec.FEATURE_NAMES.index("track_completion_rate")
    ]

    assert np.isclose(morning_rate, 2.0 / 3.0)
    assert np.isclose(evening_rate, 1.0 / 3.0)
    assert np.isclose(night_rate, 0.5)
    assert np.isclose(overall_rate, 0.5)


def test_early_skip_negative_weight_is_bucket_specific() -> None:
    tracks, vectors, _ = make_ranker_catalog()
    state = rec.UserFeatureState(tracks, vectors)
    morning = pd.Timestamp("2026-09-01T06:00:00+03:00")
    query = pd.Timestamp("2026-09-01T13:00:00+03:00")
    profiles = np.empty((0, vectors.shape[1]))

    state.update(1, morning, "morning", "skip", 0.02, 3_000, "s1")

    morning_weight = state.features(1, query, "morning", profiles)[
        rec.FEATURE_NAMES.index("track_negative_weight")
    ]
    evening_weight = state.features(1, query, "evening", profiles)[
        rec.FEATURE_NAMES.index("track_negative_weight")
    ]

    assert morning_weight < -0.9
    assert evening_weight == 0.0


def test_session_features_reset_between_sessions() -> None:
    tracks, vectors, _ = make_ranker_catalog()
    state = rec.UserFeatureState(tracks, vectors)
    morning = pd.Timestamp("2026-09-01T06:00:00+03:00")
    profiles = np.empty((0, vectors.shape[1]))

    state.update(0, morning, "morning", "skip", 0.2, 10_000, "s1")
    state.update(
        1,
        morning + pd.Timedelta(minutes=1),
        "morning",
        "skip",
        0.2,
        10_000,
        "s1",
    )

    same_session = state.features(2, morning, "morning", profiles, "s1")
    other_session = state.features(2, morning, "morning", profiles, "s2")
    skip_index = rec.FEATURE_NAMES.index("session_skip_count")

    assert same_session[skip_index] == 2.0
    assert other_session[skip_index] == 0.0


def test_hits_at_k_hand_computed() -> None:
    recommended = ["a", "b", "c"]
    relevant = {"b", "d"}

    assert ev.hits_at_k(recommended, relevant, 1) == 0
    assert ev.hits_at_k(recommended, relevant, 2) == 1
    assert ev.hits_at_k(["d", "b", "a"], relevant, 2) == 2


def test_ranker_feature_sets_match_the_model_contract() -> None:
    assert len(rec.FEATURE_NAMES) == 34
    assert len(rec.ABLATION_FEATURES) == 29
    assert len(rec.STRICT_ABLATION_FEATURES) == 20
    assert rec.ABLATION_FEATURES == [
        name for name in rec.FEATURE_NAMES if name not in rec.CONTEXT_FEATURES
    ]
    assert rec.STRICT_ABLATION_FEATURES == [
        name
        for name in rec.FEATURE_NAMES
        if name not in rec.STRICT_CONTEXT_FEATURES
    ]
    time_features = {
        "hour_sin",
        "hour_cos",
        "weekday",
        "is_weekend",
        "time_bucket",
        "track_bucket_completion_rate",
        *rec.USER_CONTEXT_FEATURES,
    }
    assert time_features.isdisjoint(rec.STRICT_ABLATION_FEATURES)
    assert rec.completed_labels(
        pd.DataFrame(
            {
                "completion_ratio": [0.79, 0.8, 0.1, 0.1],
                "action": ["play", "play", "like", "skip"],
            }
        )
    ).tolist() == [0, 1, 1, 0]


GENRES = ["edm", "latin", "pop", "r&b", "rap", "rock"]
API_NOW = "2026-10-10T12:00:00+03:00"


class ConstantRanker:
    """Ranker stub returning the same probability for every candidate."""

    def predict_proba(self, frame: pd.DataFrame) -> np.ndarray:
        probabilities = np.full(len(frame), 0.5, dtype=np.float64)
        return np.column_stack([1.0 - probabilities, probabilities])


def make_backend_state(per_genre: int = 10, seed: int = 7) -> backend.CatalogState:
    """Synthetic catalog, vectors, index and ranker stub for API and layer tests."""
    rng = np.random.default_rng(seed)
    rows = []
    for genre_index, genre in enumerate(GENRES):
        for index in range(per_genre):
            rows.append(
                {
                    "track_id": f"{genre}_{index:02d}",
                    "track_name": f"{genre.title()} Song {index}",
                    "track_artist": f"Artist {genre} {index % 3}",
                    "track_popularity": int(
                        20 + (index * 13 + genre_index * 7) % 81
                    ),
                    "track_album_id": f"album_{genre_index}",
                    "track_album_name": f"Album {genre}",
                    "track_album_release_date": "2020-01-01",
                    "playlist_name": "Test playlist",
                    "playlist_id": f"playlist_{genre_index}",
                    "playlist_genre": genre,
                    "playlist_subgenre": f"{genre} sub {index % 2}",
                    "danceability": float(rng.random()),
                    "energy": float(rng.random()),
                    "valence": float(rng.random()),
                    "speechiness": float(rng.random() * 0.2),
                    "acousticness": float(rng.random()),
                    "instrumentalness": float(rng.random() * 0.2),
                    "liveness": float(rng.random() * 0.2),
                    "key": index % 12,
                    "mode": index % 2,
                    "loudness": -10.0 + float(rng.random() * 5.0),
                    "tempo": 90.0 + float(rng.random() * 60.0),
                    "duration_ms": 180_000 + index * 1000,
                    "release_year": 2020,
                    "genre_id": genre_index,
                    "subgenre_id": genre_index * 2 + index % 2,
                }
            )
    tracks = pd.DataFrame(rows)
    vectors = rec.normalize_rows(rng.normal(size=(len(tracks), 6))).astype(
        np.float32
    )
    track_index = {
        str(track_id): position
        for position, track_id in enumerate(tracks["track_id"])
    }
    artifact = {
        "model": ConstantRanker(),
        "feature_names": rec.FEATURE_NAMES,
        "ablation_model": None,
        "strict_ablation_model": None,
    }
    return backend.CatalogState(tracks, vectors, track_index, artifact)


def make_api_event(
    index: int = 0,
    track_id: str = "pop_00",
    started_at: str = "2026-09-01T06:00:00+03:00",
    action: str = "play",
    completion_ratio: float = 0.9,
    listened_ms: int | None = None,
    session_id: str = "s1",
    user_id: str = "u1",
) -> dict:
    """Build one valid event dictionary for API tests."""
    duration_ms = 200_000
    if listened_ms is None:
        listened_ms = int(duration_ms * completion_ratio)
    return {
        "event_id": f"e{index}",
        "user_id": user_id,
        "track_id": track_id,
        "started_at": started_at,
        "listened_ms": listened_ms,
        "duration_ms": duration_ms,
        "completion_ratio": completion_ratio,
        "action": action,
        "source": "recommendation",
        "session_id": session_id,
    }


def make_api_history() -> list[dict]:
    """24 positive events over 6 days in the pop, rock and latin genres."""
    pool = [
        f"{genre}_{index:02d}"
        for genre in ("pop", "rock", "latin")
        for index in range(4)
    ]
    events = []
    for day in range(6):
        for slot in range(4):
            events.append(
                make_api_event(
                    index=day * 4 + slot,
                    track_id=pool[(day * 4 + slot) % len(pool)],
                    started_at=f"2026-09-{day + 1:02d}T{6 + slot * 4:02d}:00:00+03:00",
                    session_id=f"hist-{day}",
                )
            )
    return events


def make_recommend_payload(**overrides) -> dict:
    """Build a valid POST /recommend payload."""
    payload = {
        "now": API_NOW,
        "limit": 20,
        "session_id": "cur",
        "events": make_api_history(),
        "favorite_genres": [],
        "seed": 42,
    }
    payload.update(overrides)
    return payload


def test_exploration_slots_rounded_and_minimum() -> None:
    assert rec.exploration_slots(0) == 0
    assert rec.exploration_slots(1) == 0
    assert rec.exploration_slots(3) == 0
    assert rec.exploration_slots(4) == 1
    assert rec.exploration_slots(5) == 1
    assert rec.exploration_slots(10) == 2
    assert rec.exploration_slots(20) == 3


def test_exploration_replaces_fifteen_percent_outside_top_genres() -> None:
    state = make_backend_state()
    tracks = state.tracks
    top_genres = {"pop", "rock", "latin"}
    ranked_rows = list(range(20))
    ranked_scores = [1.0 - position * 0.01 for position in range(20)]

    result = rec.apply_exploration(
        ranked_rows, ranked_scores, tracks, top_genres, 20, seed=42
    )

    assert len(result) == 20
    base = [(row, score) for row, score, explore in result if not explore]
    explores = [(row, score) for row, score, explore in result if explore]
    assert [row for row, _ in base] == ranked_rows[:17]
    assert len(explores) == 3
    assert len({row for row, _, _ in result}) == 20
    for row, score in explores:
        assert tracks.iloc[row]["playlist_genre"] not in top_genres
        assert np.isclose(score, tracks.iloc[row]["track_popularity"] / 100.0)

    repeated = rec.apply_exploration(
        ranked_rows, ranked_scores, tracks, top_genres, 20, seed=42
    )
    assert repeated == result
    other_seed = rec.apply_exploration(
        ranked_rows, ranked_scores, tracks, top_genres, 20, seed=7
    )
    assert [row for row, _, explore in other_seed if explore] != [
        row for row, _ in explores
    ]

    small = rec.apply_exploration(
        ranked_rows, ranked_scores, tracks, top_genres, 5, seed=42
    )
    assert len(small) == 5
    assert sum(explore for _, _, explore in small) == 1


def test_cold_start_is_diverse_and_respects_favorite_genres() -> None:
    state = make_backend_state()
    tracks = state.tracks

    diverse = rec.cold_start_recommendations(tracks, None, limit=20, seed=42)
    assert len(diverse) == 20
    assert len({row for row, _, _ in diverse}) == 20
    assert all(not explore for _, _, explore in diverse)
    first_round_genres = {
        tracks.iloc[row]["playlist_genre"] for row, _, _ in diverse[:6]
    }
    assert first_round_genres == set(GENRES)

    preferred = ["pop", "rock"]
    favorites = rec.cold_start_recommendations(
        tracks, preferred, limit=20, seed=42
    )
    assert len(favorites) == 20
    assert len({row for row, _, _ in favorites}) == 20
    explore_rows = [row for row, _, explore in favorites if explore]
    base_rows = [row for row, _, explore in favorites if not explore]
    assert len(explore_rows) == 3
    assert all(
        tracks.iloc[row]["playlist_genre"] in preferred for row in base_rows
    )
    assert all(
        tracks.iloc[row]["playlist_genre"] not in preferred
        for row in explore_rows
    )
    assert rec.cold_start_recommendations(
        tracks, preferred, limit=20, seed=42
    ) == favorites

    events = pd.DataFrame(
        [make_api_event(index=index, track_id=f"pop_{index:02d}") for index in range(5)],
        columns=backend.EVENT_COLUMNS,
    )
    now = pd.Timestamp(API_NOW)
    cold = rec.recommend(
        events,
        tracks,
        state.vectors,
        state.track_index,
        None,
        now,
        limit=10,
        favorite_genres=preferred,
        seed=42,
    )
    assert len(cold) == 10
    assert sum(item["explore"] for item in cold) == 2


def test_session_adaptation_triggers_on_skip_streak_and_changes_scores() -> None:
    vectors = np.array(
        [[1.0, 0.0], [0.0, 1.0], [0.8, 0.6], [0.6, 0.8]], dtype=np.float64
    )
    track_index = {"a": 0, "b": 1, "c": 2, "d": 3}
    history = pd.DataFrame(
        {
            "event_id": ["e1", "e2", "e3", "e4", "e5"],
            "session_id": ["s1"] * 5,
            "track_id": ["a", "b", "c", "c", "c"],
            "started_at": pd.to_datetime(
                [
                    "2026-10-10T18:00:00+03:00",
                    "2026-10-10T18:05:00+03:00",
                    "2026-10-10T18:10:00+03:00",
                    "2026-10-10T18:20:00+03:00",
                    "2026-10-10T18:30:00+03:00",
                ]
            ),
            "action": ["play", "play", "skip", "skip", "skip"],
            "completion_ratio": [0.9, 0.9, 0.02, 0.02, 0.02],
            "listened_ms": [180_000, 180_000, 3_000, 3_000, 3_000],
        }
    )
    rows = [0, 1, 3]
    scores = np.array([0.5, 0.5, 0.5])

    adapted_rows, adapted_scores = rec.apply_session_adaptation(
        rows, scores, history, vectors, track_index, "s1"
    )

    assert adapted_rows == [0, 1]
    session_vector = np.array([1.0, 1.0]) / math.sqrt(2.0)
    expected = 0.7 * 0.5 + 0.3 * float(np.dot(vectors[0], session_vector))
    assert np.allclose(adapted_scores, [expected, expected])

    unchanged_rows, unchanged_scores = rec.apply_session_adaptation(
        rows, scores, history, vectors, track_index, "other-session"
    )
    assert unchanged_rows == rows
    assert np.allclose(unchanged_scores, scores)


def test_skip_streak_changes_end_to_end_recommendation_list() -> None:
    state = make_backend_state()
    events = make_api_history()
    session_events = [
        make_api_event(
            index=24,
            track_id="pop_00",
            started_at="2026-10-10T08:00:00+03:00",
            action="play",
            completion_ratio=0.9,
            session_id="streak",
        ),
        make_api_event(
            index=25,
            track_id="rock_00",
            started_at="2026-10-10T08:05:00+03:00",
            action="play",
            completion_ratio=0.9,
            session_id="streak",
        ),
        make_api_event(
            index=26,
            track_id="latin_00",
            started_at="2026-10-10T08:10:00+03:00",
            action="skip",
            completion_ratio=0.02,
            listened_ms=3_000,
            session_id="streak",
        ),
        make_api_event(
            index=27,
            track_id="latin_01",
            started_at="2026-10-10T08:12:00+03:00",
            action="skip",
            completion_ratio=0.02,
            listened_ms=3_000,
            session_id="streak",
        ),
        make_api_event(
            index=28,
            track_id="latin_02",
            started_at="2026-10-10T08:14:00+03:00",
            action="skip",
            completion_ratio=0.02,
            listened_ms=3_000,
            session_id="streak",
        ),
    ]
    frame = pd.DataFrame(events + session_events, columns=backend.EVENT_COLUMNS)
    now = pd.Timestamp(API_NOW)

    with_streak = rec.recommend(
        frame,
        state.tracks,
        state.vectors,
        state.track_index,
        state.artifact,
        now,
        limit=20,
        session_id="streak",
        seed=42,
    )
    without_streak = rec.recommend(
        frame,
        state.tracks,
        state.vectors,
        state.track_index,
        state.artifact,
        now,
        limit=20,
        session_id="another-session",
        seed=42,
    )
    assert [item["track_id"] for item in with_streak] != [
        item["track_id"] for item in without_streak
    ]


def test_variation_rotates_seeded_recommendations() -> None:
    state = make_backend_state()
    events = pd.DataFrame(make_api_history(), columns=backend.EVENT_COLUMNS)
    now = pd.Timestamp(API_NOW)

    def run(seed: int, mode: str = "context") -> list[dict]:
        return rec.recommend(
            events,
            state.tracks,
            state.vectors,
            state.track_index,
            state.artifact,
            now,
            limit=20,
            session_id="cur",
            seed=seed,
            mode=mode,
        )

    first = run(7)
    second = run(8)
    assert len(first) == len(second) == 20
    assert [item["track_id"] for item in first] != [
        item["track_id"] for item in second
    ]
    assert sum(item["explore"] for item in first) == 3
    assert sum(item["explore"] for item in second) == 3
    assert run(7) == first


def test_general_mode_ranks_without_context() -> None:
    state = make_backend_state()
    events = pd.DataFrame(make_api_history(), columns=backend.EVENT_COLUMNS)
    now = pd.Timestamp(API_NOW)

    general = rec.recommend(
        events,
        state.tracks,
        state.vectors,
        state.track_index,
        state.artifact,
        now,
        limit=15,
        session_id="cur",
        seed=5,
        mode="general",
    )
    repeated = rec.recommend(
        events,
        state.tracks,
        state.vectors,
        state.track_index,
        state.artifact,
        now,
        limit=15,
        session_id="cur",
        seed=5,
        mode="general",
    )
    assert len(general) == 15
    assert len({item["track_id"] for item in general}) == 15
    assert sum(item["explore"] for item in general) == 2
    assert general == repeated


def test_backend_general_mode_and_mode_validation() -> None:
    app = backend.create_app(make_backend_state())
    with TestClient(app) as client:
        general = client.post(
            "/recommend", json=make_recommend_payload(mode="general")
        )
        assert general.status_code == 200
        items = general.json()["recommendations"]
        assert len(items) == 20
        assert sum(item["explore"] for item in items) == 3

        invalid = client.post(
            "/recommend", json=make_recommend_payload(mode="other")
        )
        assert invalid.status_code == 422


def test_backend_endpoints_work() -> None:
    state = make_backend_state()
    app = backend.create_app(state)
    with TestClient(app) as client:
        health = client.get("/health")
        assert health.status_code == 200
        assert health.json() == {"status": "ok", "model_version": "v1.0"}
        assert client.get("/docs").status_code == 200
        assert client.get("/openapi.json").status_code == 200

        search = client.get("/tracks/search", params={"q": "POP SONG"})
        assert search.status_code == 200
        results = search.json()
        assert len(results) == 10
        assert all("Pop Song" in item["track_name"] for item in results)
        popularity = [item["track_popularity"] for item in results]
        assert popularity == sorted(popularity, reverse=True)

        by_artist = client.get(
            "/tracks/search", params={"q": "artist rock 1", "limit": 5}
        ).json()
        assert len(by_artist) <= 5
        assert all("artist rock 1" in item["track_artist"].lower() for item in by_artist)

        track = client.get("/tracks/pop_00")
        assert track.status_code == 200
        assert track.json()["track_name"] == "Pop Song 0"
        assert client.get("/tracks/unknown").status_code == 404
        assert client.get("/tracks/unknown/similar").status_code == 404

        similar = client.get("/tracks/pop_00/similar", params={"limit": 3})
        assert similar.status_code == 200
        similar_items = similar.json()
        assert len(similar_items) == 3
        assert "pop_00" not in [item["track_id"] for item in similar_items]
        scores = [item["score"] for item in similar_items]
        assert scores == sorted(scores, reverse=True)
        row = state.track_index["pop_00"]
        expected = state.vectors.astype(np.float64) @ state.vectors[row].astype(
            np.float64
        )
        expected[row] = -np.inf
        assert np.isclose(scores[0], float(np.max(expected)))

        cold_payload = make_recommend_payload(
            limit=20,
            session_id="cold",
            events=[
                make_api_event(
                    index=0,
                    track_id="pop_00",
                    started_at="2026-10-10T10:00:00+03:00",
                )
            ],
            favorite_genres=["pop", "rock"],
            seed=42,
        )
        cold = client.post("/recommend", json=cold_payload)
        assert cold.status_code == 200
        body = cold.json()
        assert body["model_version"] == "v1.0"
        assert len(body["recommendations"]) == 20
        assert sum(item["explore"] for item in body["recommendations"]) == 3
        assert all(
            item["playlist_genre"] in {"pop", "rock"}
            for item in body["recommendations"]
            if not item["explore"]
        )
        for item in body["recommendations"]:
            assert set(item) == {
                "track_id",
                "track_name",
                "track_artist",
                "playlist_genre",
                "score",
                "explore",
            }

        regular = client.post("/recommend", json=make_recommend_payload())
        assert regular.status_code == 200
        regular_items = regular.json()["recommendations"]
        assert len(regular_items) == 20
        assert sum(item["explore"] for item in regular_items) == 3
        assert len({item["track_id"] for item in regular_items}) == 20
        assert regular_items[-3]["explore"] is True


def test_backend_recommend_validates_input() -> None:
    app = backend.create_app(make_backend_state())
    with TestClient(app) as client:
        invalid_payloads = []
        invalid_payloads.append(
            make_recommend_payload(
                events=[make_api_event(action="pause")]
            )
        )
        invalid_payloads.append(
            make_recommend_payload(
                events=[make_api_event(completion_ratio=1.2)]
            )
        )
        invalid_payloads.append(
            make_recommend_payload(
                events=[
                    make_api_event(
                        listened_ms=250_000, completion_ratio=0.9
                    )
                ]
            )
        )
        invalid_payloads.append(make_recommend_payload(limit=0))
        invalid_payloads.append(make_recommend_payload(limit=101))
        invalid_payloads.append(
            make_recommend_payload(now="2026-10-10T12:00:00")
        )
        invalid_payloads.append(make_recommend_payload(session_id=""))
        invalid_payloads.append(
            make_recommend_payload(session_id="s" * (backend.MAX_ID_LENGTH + 1))
        )
        invalid_payloads.append(make_recommend_payload(seed=-1))
        invalid_payloads.append(make_recommend_payload(seed=backend.MAX_SEED + 1))
        invalid_payloads.append(
            make_recommend_payload(
                favorite_genres=[
                    f"genre-{index}" for index in range(backend.MAX_GENRES + 1)
                ]
            )
        )
        invalid_payloads.append(
            make_recommend_payload(
                favorite_genres=["g" * (backend.MAX_GENRE_LENGTH + 1)]
            )
        )
        invalid_payloads.append(make_recommend_payload(favorite_genres=[""]))
        long_event = make_api_event()
        long_event["event_id"] = "e" * (backend.MAX_ID_LENGTH + 1)
        invalid_payloads.append(
            make_recommend_payload(events=[long_event])
        )

        missing_field_event = make_api_event()
        del missing_field_event["user_id"]
        invalid_payloads.append(
            make_recommend_payload(events=[missing_field_event])
        )
        extra_field_event = make_api_event()
        extra_field_event["unexpected"] = 1
        invalid_payloads.append(
            make_recommend_payload(events=[extra_field_event])
        )
        too_many = []
        for index in range(501):
            event = make_api_event(index=index)
            event["event_id"] = f"bulk-{index}"
            too_many.append(event)
        invalid_payloads.append(make_recommend_payload(events=too_many))

        for payload in invalid_payloads:
            response = client.post("/recommend", json=payload)
            assert response.status_code == 422

        assert (
            client.get("/tracks/search", params={"limit": 0}).status_code
            == 422
        )
        assert (
            client.get(
                "/tracks/search",
                params={"q": "q" * (backend.MAX_QUERY_LENGTH + 1)},
            ).status_code
            == 422
        )
        assert (
            client.get("/tracks/pop_00/similar", params={"limit": 0}).status_code
            == 422
        )


def snapshot_files() -> dict[str, tuple[int, int]]:
    """Snapshot mtime and size of project files, ignoring tooling folders."""
    ignored = {".git", ".venv", "__pycache__", ".pytest_cache"}
    snapshot: dict[str, tuple[int, int]] = {}
    for path in ROOT.rglob("*"):
        if not path.is_file():
            continue
        if ignored.intersection(path.parts):
            continue
        stat = path.stat()
        snapshot[str(path)] = (stat.st_mtime_ns, stat.st_size)
    return snapshot


def test_backend_is_stateless_and_writes_no_files() -> None:
    state = make_backend_state()
    app = backend.create_app(state)
    with TestClient(app) as client:
        cold_payload = make_recommend_payload(
            events=[],
            limit=10,
            session_id="cold",
            favorite_genres=["pop"],
            seed=42,
        )
        first_cold = client.post("/recommend", json=cold_payload).json()

        before = snapshot_files()
        response = client.post(
            "/recommend", json=make_recommend_payload(limit=20)
        )
        after = snapshot_files()
        assert response.status_code == 200
        assert before == after

        second_cold = client.post("/recommend", json=cold_payload).json()
        assert second_cold == first_cold


SAMPLE_FEATURES = {
    "danceability": 0.62,
    "energy": 0.81,
    "valence": 0.45,
    "acousticness": 0.18,
    "instrumentalness": 0.02,
    "loudness": -5.6,
    "speechiness": 0.08,
    "liveness": 0.14,
    "tempo": 124.0,
}


class _FakeFetcher:
    """Deterministic in-memory preview fetcher for endpoint tests."""

    def __init__(self, audio: bytes = b"fake-preview-bytes", error=None) -> None:
        self.audio = audio
        self.error = error
        self.urls: list[str] = []

    def fetch(self, url: str) -> ext.PreviewAudio:
        self.urls.append(url)
        if self.error is not None:
            raise self.error
        return ext.PreviewAudio(self.audio, "audio/mp4")


class _FakeAnalyzer:
    """Deterministic analyzer returning fixed features or raising."""

    def __init__(self, features=None, error=None) -> None:
        self.features = features or dict(SAMPLE_FEATURES)
        self.error = error
        self.calls: list[tuple[bytes, str]] = []

    def analyze(self, audio: bytes, content_type: str) -> dict[str, float]:
        self.calls.append((audio, content_type))
        if self.error is not None:
            raise self.error
        return dict(self.features)


def make_similar_payload(**overrides) -> dict:
    """Build a valid POST /similar/external payload."""
    payload = make_recommend_payload(
        events=make_api_history(),
        seed=None,
    )
    payload.update(
        {
            "title": "External Song",
            "artist": "External Artist",
            "primary_genre": "Rock",
            "preview_url": (
                "https://audio-ssl.itunes.apple.com/preview/file.m4a"
            ),
        }
    )
    payload.update(overrides)
    return payload


def test_external_genre_mapping_and_feature_weights() -> None:
    assert rec.map_external_genre("Pop") == "pop"
    assert rec.map_external_genre("Rock") == "rock"
    assert rec.map_external_genre("Hip-Hop/Rap") == "rap"
    assert rec.map_external_genre("R&B/Soul") == "r&b"
    assert rec.map_external_genre("Pop Latino") == "latin"
    assert rec.map_external_genre("Dance") == "edm"
    assert rec.map_external_genre("Electronic") == "edm"
    assert rec.map_external_genre("Country") is None
    assert rec.map_external_genre(None) is None

    class _Scaler:
        mean_ = np.array([0.0, 0.0, 0.0, 0.0, 0.0])
        scale_ = np.array([1.0, 1.0, 1.0, 1.0, 1.0])

    features = {
        "danceability": 0.75,
        "energy": 0.75,
        "valence": 0.75,
        "acousticness": 0.75,
        "instrumentalness": 0.25,
        "loudness": 0.0,
    }
    vector = rec.external_audio_vector(features, _Scaler())
    assert np.isclose(np.linalg.norm(vector), 1.0)
    # energy (weight 1.0) / danceability (weight 0.5) -> sqrt(2)
    assert vector[1] / vector[0] == pytest.approx(math.sqrt(2.0), rel=1e-6)
    # valence (weight 0.5) and acousticness (weight 1.0) differ by sqrt(2)
    assert vector[3] / vector[2] == pytest.approx(math.sqrt(2.0), rel=1e-6)


def test_external_similarity_applies_soft_genre_boost() -> None:
    tracks = pd.DataFrame(
        {
            "playlist_genre": ["rock", "pop", "rock"],
            "track_id": ["a", "b", "c"],
        }
    )
    audio_matrix = np.eye(3, dtype=np.float64)
    query = np.array([1.0, 0.0, 0.0])
    plain = rec.external_similarity_scores(
        audio_matrix, query, tracks, None
    )
    boosted = rec.external_similarity_scores(
        audio_matrix, query, tracks, "rock"
    )
    assert plain[0] == pytest.approx(1.0)
    assert boosted[0] == pytest.approx(1.1)
    assert boosted[2] == pytest.approx(0.1)
    # Non-matching genres keep their audio score (soft boost, not a filter).
    assert boosted[1] == pytest.approx(plain[1])


def test_external_preview_url_allowlist() -> None:
    valid = [
        "https://audio-ssl.itunes.apple.com/preview/file.m4a",
        "https://cdnt-preview.dzcdn.net/stream/abc.mp3",
        "https://cdn-preview-1.dzcdn.net/stream/abc.mp3",
        "https://cdn2-preview-3.dzcdn.net/stream/abc.mp3",
    ]
    for url in valid:
        assert ext.validate_preview_url(url) == url

    invalid = [
        "http://audio-ssl.itunes.apple.com/preview/file.m4a",
        "https://evil.example/preview/file.m4a",
        "https://audio-ssl.itunes.apple.com.evil.example/file.m4a",
        "https://good.host@evil.example/file.m4a",
        "https://audio-ssl.itunes.apple.com@evil.example/file.m4a",
        "https://user:pass@audio-ssl.itunes.apple.com/file.m4a",
        "https://cdnt-preview.dzcdn.net.evil.example/file.mp3",
        "https://cdn-preview.dzcdn.net:8443/file.mp3",
        "https://audio-ssl.itunes.apple.com/",
        "ftp://audio-ssl.itunes.apple.com/file.m4a",
        "not a url",
    ]
    for url in invalid:
        with pytest.raises(ext.PreviewUrlError):
            ext.validate_preview_url(url)


def test_preview_fetcher_rejects_redirects_bad_type_and_oversized_body() -> None:
    seen_urls: list[str] = []

    def handler(request: httpx.Request) -> httpx.Response:
        seen_urls.append(str(request.url))
        if request.url.path == "/redirect.m4a":
            return httpx.Response(
                302,
                headers={"Location": "https://evil.example/file.m4a"},
            )
        if request.url.path == "/html.m4a":
            return httpx.Response(
                200,
                headers={"Content-Type": "text/html"},
                content=b"<html></html>",
            )
        if request.url.path == "/huge.m4a":
            return httpx.Response(
                200,
                headers={"Content-Type": "audio/mp4"},
                content=b"x" * (ext.MAX_PREVIEW_BYTES + 1),
            )
        return httpx.Response(
            200,
            headers={"Content-Type": "audio/mp4"},
            content=b"audio-bytes",
        )

    transport = httpx.MockTransport(handler)
    with httpx.Client(transport=transport, follow_redirects=False) as client:
        fetcher = ext.PreviewFetcher(client=client)
        good = fetcher.fetch(
            "https://audio-ssl.itunes.apple.com/good.m4a"
        )
        assert good.data == b"audio-bytes"
        assert good.content_type == "audio/mp4"

        with pytest.raises(ext.PreviewUrlError):
            fetcher.fetch("https://audio-ssl.itunes.apple.com/redirect.m4a")
        with pytest.raises(ext.PreviewUrlError):
            fetcher.fetch("https://audio-ssl.itunes.apple.com/html.m4a")
        with pytest.raises(ext.PreviewUrlError):
            fetcher.fetch("https://audio-ssl.itunes.apple.com/huge.m4a")

        before = len(seen_urls)
        with pytest.raises(ext.PreviewUrlError):
            fetcher.fetch("https://good.host@evil.example/file.m4a")
        with pytest.raises(ext.PreviewUrlError):
            fetcher.fetch("http://audio-ssl.itunes.apple.com/good.m4a")
        assert len(seen_urls) == before
    assert all("evil.example" not in url for url in seen_urls)


def test_reccobeats_analyzer_retries_429_once_and_caps_retry_after() -> None:
    calls: list[httpx.Request] = []
    slept: list[float] = []

    def handler(request: httpx.Request) -> httpx.Response:
        calls.append(request)
        if len(calls) == 1:
            return httpx.Response(
                429,
                headers={"Retry-After": "30"},
                json={"error": "Too many request, retry after 30 seconds"},
            )
        return httpx.Response(200, json=SAMPLE_FEATURES)

    transport = httpx.MockTransport(handler)
    with httpx.Client(transport=transport) as client:
        analyzer = ext.ReccoBeatsAnalyzer(
            client=client, sleep=slept.append
        )
        features = analyzer.analyze(b"audio", "audio/mp4")

    assert features["energy"] == pytest.approx(SAMPLE_FEATURES["energy"])
    assert len(calls) == 2
    assert slept == [5.0]
    body = calls[0].content
    assert b'name="audioFile"' in body

    still_429 = httpx.MockTransport(
        lambda request: httpx.Response(429, headers={"Retry-After": "1"})
    )
    with httpx.Client(transport=still_429) as client:
        analyzer = ext.ReccoBeatsAnalyzer(
            client=client, sleep=lambda _: None
        )
        with pytest.raises(ext.AnalysisError):
            analyzer.analyze(b"audio", "audio/mp4")


def test_similar_external_audio_mode_returns_only_catalog_tracks() -> None:
    state = make_backend_state()
    fetcher = _FakeFetcher()
    analyzer = _FakeAnalyzer()
    app = backend.create_app(
        state, preview_fetcher=fetcher, audio_analyzer=analyzer
    )
    with TestClient(app) as client:
        response = client.post(
            "/similar/external",
            json=make_similar_payload(primary_genre="Rock"),
        )
    assert response.status_code == 200
    body = response.json()
    assert body["model_version"] == "v1.0"
    assert body["mode"] == "audio"
    assert len(body["recommendations"]) == 20
    ids = [item["track_id"] for item in body["recommendations"]]
    assert len(set(ids)) == len(ids)
    assert all(track_id in state.track_index for track_id in ids)
    assert fetcher.urls == [
        "https://audio-ssl.itunes.apple.com/preview/file.m4a"
    ]
    assert len(analyzer.calls) == 1
    assert analyzer.calls[0][0] == b"fake-preview-bytes"
    assert analyzer.calls[0][1] == "audio/mp4"
    for item in body["recommendations"]:
        assert set(item) == {
            "track_id",
            "track_name",
            "track_artist",
            "playlist_genre",
            "score",
            "explore",
        }


def test_similar_external_falls_back_to_genre_only() -> None:
    state = make_backend_state()
    fetcher = _FakeFetcher()
    analyzer = _FakeAnalyzer(error=RuntimeError("reccobeats down"))
    app = backend.create_app(
        state, preview_fetcher=fetcher, audio_analyzer=analyzer
    )
    with TestClient(app) as client:
        response = client.post(
            "/similar/external",
            json=make_similar_payload(primary_genre="Rock"),
        )
    assert response.status_code == 200
    body = response.json()
    assert body["mode"] == "genre_only"
    assert 0 < len(body["recommendations"]) <= 20
    assert all(
        item["playlist_genre"] == "rock"
        for item in body["recommendations"]
    )
    rock_rows = state.tracks.loc[state.tracks["playlist_genre"] == "rock"]
    top_popularity = int(rock_rows["track_popularity"].max())
    top_rows = rock_rows.loc[
        rock_rows["track_popularity"] == top_popularity
    ].sort_values("track_id")
    assert (
        body["recommendations"][0]["track_id"]
        == str(top_rows.iloc[0]["track_id"])
    )


def test_similar_external_analyzer_failure_without_genre_is_clear_error() -> None:
    state = make_backend_state()
    app = backend.create_app(
        state,
        preview_fetcher=_FakeFetcher(),
        audio_analyzer=_FakeAnalyzer(error=RuntimeError("down")),
    )
    with TestClient(app) as client:
        unmapped = client.post(
            "/similar/external",
            json=make_similar_payload(primary_genre="Country"),
        )
        missing = client.post(
            "/similar/external",
            json=make_similar_payload(primary_genre=None),
        )
    for response in (unmapped, missing):
        assert response.status_code == 422
        assert response.json()["detail"]


def test_similar_external_rejects_bad_preview_url_before_network() -> None:
    state = make_backend_state()
    fetcher = _FakeFetcher()
    analyzer = _FakeAnalyzer()
    app = backend.create_app(
        state, preview_fetcher=fetcher, audio_analyzer=analyzer
    )
    invalid_urls = [
        "http://audio-ssl.itunes.apple.com/file.m4a",
        "https://good.host@evil.example/file.m4a",
        "https://evil.example/file.m4a",
    ]
    with TestClient(app) as client:
        for url in invalid_urls:
            response = client.post(
                "/similar/external",
                json=make_similar_payload(preview_url=url),
            )
            assert response.status_code == 422
    assert fetcher.urls == []
    assert analyzer.calls == []


def test_similar_external_validation_is_strict_and_stateless() -> None:
    state = make_backend_state()
    fetcher = _FakeFetcher()
    analyzer = _FakeAnalyzer()
    app = backend.create_app(
        state, preview_fetcher=fetcher, audio_analyzer=analyzer
    )
    with TestClient(app) as client:
        extra = make_similar_payload()
        extra["unexpected"] = 1
        assert (
            client.post("/similar/external", json=extra).status_code == 422
        )
        assert (
            client.post(
                "/similar/external",
                json=make_similar_payload(limit=0),
            ).status_code
            == 422
        )
        assert (
            client.post(
                "/similar/external",
                json=make_similar_payload(preview_url=""),
            ).status_code
            == 422
        )

        before = snapshot_files()
        first = client.post(
            "/similar/external", json=make_similar_payload()
        )
        after = snapshot_files()
        second = client.post(
            "/similar/external", json=make_similar_payload()
        )
    assert first.status_code == 200
    assert before == after
    assert second.json() == first.json()


def test_similar_external_rejects_preview_response_validation_errors() -> None:
    state = make_backend_state()
    app = backend.create_app(
        state,
        preview_fetcher=_FakeFetcher(
            error=ext.PreviewUrlError("Preview must be audio content")
        ),
        audio_analyzer=_FakeAnalyzer(),
    )
    with TestClient(app) as client:
        response = client.post(
            "/similar/external", json=make_similar_payload()
        )
    assert response.status_code == 422
    assert "audio" in response.json()["detail"].lower()
