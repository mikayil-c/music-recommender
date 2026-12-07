"""Unit tests for the preprocessing, simulator, evaluation and ranker modules.

Run from the repository root with `pytest`.
"""

from __future__ import annotations

import math
import sys
from datetime import date
from pathlib import Path

import numpy as np
import pandas as pd

sys.path.insert(0, str(Path(__file__).resolve().parent / "ml"))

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
