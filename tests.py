"""Unit tests for the preprocessing pipeline.

Run from the repository root with `pytest`.
"""

from __future__ import annotations

import sys
from pathlib import Path

import numpy as np
import pandas as pd

sys.path.insert(0, str(Path(__file__).resolve().parent / "ml"))

import preprocess as pp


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
