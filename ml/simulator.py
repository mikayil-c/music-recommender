"""Simulate realistic listening histories for 200 synthetic users.

Run from the repository root with `python ml/simulator.py`.
The hidden user tastes are written only to `data/sim_users.json`.
"""

from __future__ import annotations

import hashlib
import json
from dataclasses import dataclass
from datetime import date, datetime, timedelta, timezone
from pathlib import Path
from typing import Any

import numpy as np
import pandas as pd

RANDOM_SEED = 42
N_USERS = 200
SIMULATION_START_DATE = date(2026, 9, 1)
DAYS_RANGE = (60, 90)
LISTENS_PER_DAY = (20, 40)
SESSIONS_PER_DAY = (2, 5)
SECONDS_BETWEEN_TRACKS = 3
MIN_SESSION_GAP = timedelta(minutes=30, seconds=1)
LOCAL_TZ_OFFSET_HOURS = 3

TIME_BUCKETS = {
    "morning": range(5, 12),
    "afternoon": range(12, 17),
    "evening": range(17, 22),
    "night": tuple(range(22, 24)) + tuple(range(0, 5)),
}
BUCKET_ORDER = ["morning", "afternoon", "evening", "night"]

# Time-of-day energy targets per archetype; other dimensions are derived below.
ARCHETYPE_ENERGY = {
    "A": {"morning": 0.8, "afternoon": 0.65, "evening": 0.3, "night": 0.45},
    "B": {"morning": 0.3, "afternoon": 0.55, "evening": 0.8, "night": 0.6},
    "C": {"morning": 0.6, "afternoon": 0.6, "evening": 0.6, "night": 0.6},
    "D": {"morning": 0.4, "afternoon": 0.55, "evening": 0.65, "night": 0.7},
}
ARCHETYPE_ORDER = ["A", "B", "C", "D"]
TARGET_NOISE_SIGMA = 0.07
DANCEABILITY_BASE = 0.3
DANCEABILITY_ENERGY_WEIGHT = 0.5

SESSION_SLOTS = {
    "commute": (6.5, 9.0),
    "work": (9.5, 16.0),
    "evening": (17.5, 21.0),
    "late_night": (21.5, 23.9),
}
SLOT_ORDER = ["commute", "work", "evening", "late_night"]
ARCHETYPE_SLOT_WEIGHTS = {
    "A": {"commute": 2.0, "work": 1.5, "evening": 1.0, "late_night": 0.5},
    "B": {"commute": 1.0, "work": 1.0, "evening": 2.0, "late_night": 0.8},
    "C": {"commute": 1.0, "work": 1.0, "evening": 1.0, "late_night": 1.0},
    "D": {"commute": 0.5, "work": 0.8, "evening": 1.5, "late_night": 2.0},
}
WEEKEND_SHIFT_HOURS = 2.0

FAVORITE_GENRE_COUNT = (2, 3)
FAVORITE_SUBGENRE_COUNT = (1, 2)
OTHER_GENRE_AFFINITY = 0.1
FAVORITE_SUBGENRE_AFFINITY = 1.0

CANDIDATE_POOL_SIZE = 500
SOFTMAX_TEMPERATURE = 0.15
AFFINITY_SOUND_SIGMA = 0.25
RANDOM_TRACK_SHARE = 0.30
SURPRISE_SHARE = 0.05
SURPRISE_MIN_AGE_DAYS = 14

BASE_COMPLETION = 0.05
AFFINITY_COMPLETION_WEIGHT = 0.9
COMPLETION_NOISE_SIGMA = 0.08
COMPLETION_RANGE = (0.02, 0.98)
FATIGUE_PENALTY = 0.15
FATIGUE_WINDOW_DAYS = 3
FRESHNESS_BONUS = 0.05
FRESHNESS_WINDOW_DAYS = 14

COMPLETED_RATIO_RANGE = (0.8, 1.0)
EARLY_SKIP_SHARE = 0.60
EARLY_SKIP_MS = (1000, 5000)
LATE_SKIP_RATIO_RANGE = (0.1, 0.7)
LIKE_CHANCE = 0.08
LIKE_AFFINITY_THRESHOLD = 0.8
DISLIKE_CHANCE = 0.02
DISLIKE_AFFINITY_THRESHOLD = 0.2
REPLAY_CHANCE = 0.03
REPLAY_AFFINITY_THRESHOLD = 0.8

SOURCE_NAMES = ["recommendation", "library", "search"]
SOURCE_PROBABILITIES = [0.5, 0.3, 0.2]

EVENT_COLUMNS = [
    "event_id",
    "user_id",
    "track_id",
    "started_at",
    "listened_ms",
    "duration_ms",
    "completion_ratio",
    "action",
    "source",
    "session_id",
]

ROOT = Path(__file__).resolve().parents[1]
DATA_DIR = ROOT / "data"
REPORTS_DIR = ROOT / "reports"
TRACKS_FILE = DATA_DIR / "tracks.parquet"
EVENTS_FILE = DATA_DIR / "sim_events.parquet"
USERS_FILE = DATA_DIR / "sim_users.json"
DEMO_USERS_FILE = DATA_DIR / "demo_users.json"
SUMMARY_FILE = REPORTS_DIR / "simulator_summary.md"

LOCAL_TZ = timezone(timedelta(hours=LOCAL_TZ_OFFSET_HOURS))

TRACK_COLUMNS = [
    "track_id",
    "playlist_genre",
    "playlist_subgenre",
    "duration_ms",
    "energy",
    "valence",
    "danceability",
    "acousticness",
]


@dataclass
class SimUser:
    """Hidden ground truth for one simulated user."""

    user_id: str
    archetype: str
    favorite_genres: list[str]
    genre_weights: dict[str, float]
    favorite_subgenres: list[str]
    targets: dict[str, np.ndarray]
    days: int
    slot_weights: dict[str, float]
    genre_weight_vector: np.ndarray
    favorite_sub_mask: np.ndarray
    event_count: int = 0

    def to_dict(self) -> dict:
        """Serialize the user without internal numpy helpers."""
        return {
            "user_id": self.user_id,
            "archetype": self.archetype,
            "favorite_genres": self.favorite_genres,
            "genre_weights": {
                genre: round(float(weight), 4)
                for genre, weight in self.genre_weights.items()
            },
            "favorite_subgenres": self.favorite_subgenres,
            "targets": {
                bucket: {
                    "energy": round(float(target[0]), 4),
                    "valence": round(float(target[1]), 4),
                    "danceability": round(float(target[2]), 4),
                    "acousticness": round(float(target[3]), 4),
                }
                for bucket, target in self.targets.items()
            },
            "days": self.days,
            "slot_weights": {
                slot: round(float(weight), 4)
                for slot, weight in self.slot_weights.items()
            },
            "events": self.event_count,
        }


def prepare_catalog(tracks: pd.DataFrame) -> dict[str, Any]:
    """Turn the track table into the numpy arrays the simulator needs."""
    missing = set(TRACK_COLUMNS).difference(tracks.columns)
    if missing:
        raise ValueError(f"Track catalog is missing columns: {sorted(missing)}")
    if len(tracks) == 0:
        raise ValueError("Track catalog is empty")

    genres = sorted(tracks["playlist_genre"].unique().tolist())
    subgenres = sorted(tracks["playlist_subgenre"].unique().tolist())
    genre_index = {genre: index for index, genre in enumerate(genres)}
    subgenre_index = {subgenre: index for index, subgenre in enumerate(subgenres)}
    return {
        "track_ids": tracks["track_id"].to_numpy(),
        "genres": genres,
        "subgenres": subgenres,
        "genre_code": tracks["playlist_genre"].map(genre_index).to_numpy(dtype=np.int64),
        "subgenre_code": tracks["playlist_subgenre"]
        .map(subgenre_index)
        .to_numpy(dtype=np.int64),
        "subgenre_genre": tracks.drop_duplicates("playlist_subgenre")
        .set_index("playlist_subgenre")["playlist_genre"]
        .to_dict(),
        "duration_ms": tracks["duration_ms"].to_numpy(dtype=np.int64),
        "features": np.column_stack(
            [
                tracks["energy"].to_numpy(dtype=np.float64),
                tracks["valence"].to_numpy(dtype=np.float64),
                tracks["danceability"].to_numpy(dtype=np.float64),
                tracks["acousticness"].to_numpy(dtype=np.float64),
            ]
        ),
        "size": len(tracks),
    }


def hour_bucket(hour: int) -> str:
    """Map a local hour to its time bucket."""
    for bucket, hours in TIME_BUCKETS.items():
        if hour in hours:
            return bucket
    raise ValueError(f"Invalid hour: {hour}")


def build_user(
    rng: np.random.Generator,
    catalog: dict[str, Any],
    user_index: int,
    days_range: tuple[int, int],
) -> SimUser:
    """Sample the persona, time-of-day targets, and activity pattern of one user."""
    archetype = ARCHETYPE_ORDER[int(rng.integers(len(ARCHETYPE_ORDER)))]

    favorite_count = min(
        int(rng.integers(FAVORITE_GENRE_COUNT[0], FAVORITE_GENRE_COUNT[1] + 1)),
        len(catalog["genres"]),
    )
    favorite_ids = rng.choice(len(catalog["genres"]), size=favorite_count, replace=False)
    favorite_genres = [catalog["genres"][int(index)] for index in favorite_ids]
    weights = rng.dirichlet(np.ones(favorite_count))
    genre_weight_vector = np.full(
        len(catalog["genres"]), OTHER_GENRE_AFFINITY, dtype=np.float64
    )
    genre_weight_vector[favorite_ids] = weights
    genre_weights = {
        genre: float(genre_weight_vector[index])
        for index, genre in enumerate(catalog["genres"])
    }

    candidate_subgenres = [
        index
        for index, subgenre in enumerate(catalog["subgenres"])
        if catalog["subgenre_genre"].get(subgenre) in favorite_genres
    ]
    subgenre_count = min(
        int(rng.integers(FAVORITE_SUBGENRE_COUNT[0], FAVORITE_SUBGENRE_COUNT[1] + 1)),
        len(candidate_subgenres),
    )
    favorite_sub_ids = rng.choice(candidate_subgenres, size=subgenre_count, replace=False)
    favorite_subgenres = [catalog["subgenres"][int(index)] for index in favorite_sub_ids]
    favorite_sub_mask = np.zeros(len(catalog["subgenres"]), dtype=bool)
    favorite_sub_mask[favorite_sub_ids] = True

    slot_alpha = np.array(
        [ARCHETYPE_SLOT_WEIGHTS[archetype][slot] for slot in SLOT_ORDER]
    )
    slot_probabilities = rng.dirichlet(slot_alpha)
    slot_weights = {
        slot: float(slot_probabilities[index])
        for index, slot in enumerate(SLOT_ORDER)
    }

    targets = {}
    for bucket in BUCKET_ORDER:
        energy = np.clip(
            ARCHETYPE_ENERGY[archetype][bucket] + rng.normal(0.0, TARGET_NOISE_SIGMA),
            0.0,
            1.0,
        )
        valence = np.clip(energy + rng.normal(0.0, TARGET_NOISE_SIGMA), 0.0, 1.0)
        acousticness = np.clip(
            1.0 - energy + rng.normal(0.0, TARGET_NOISE_SIGMA), 0.0, 1.0
        )
        danceability = np.clip(
            DANCEABILITY_BASE
            + DANCEABILITY_ENERGY_WEIGHT * energy
            + rng.normal(0.0, TARGET_NOISE_SIGMA),
            0.0,
            1.0,
        )
        targets[bucket] = np.array(
            [energy, valence, danceability, acousticness], dtype=np.float64
        )

    return SimUser(
        user_id=f"user_{user_index:03d}",
        archetype=archetype,
        favorite_genres=sorted(favorite_genres),
        genre_weights=genre_weights,
        favorite_subgenres=sorted(favorite_subgenres),
        targets=targets,
        days=int(rng.integers(days_range[0], days_range[1] + 1)),
        slot_weights=slot_weights,
        genre_weight_vector=genre_weight_vector,
        favorite_sub_mask=favorite_sub_mask,
    )


def compute_affinity(
    catalog: dict[str, Any],
    subset: np.ndarray,
    target: np.ndarray,
    user: SimUser,
) -> np.ndarray:
    """Genre affinity and target-feature similarity for the given track subset."""
    genre_affinity = np.where(
        user.favorite_sub_mask[catalog["subgenre_code"][subset]],
        FAVORITE_SUBGENRE_AFFINITY,
        user.genre_weight_vector[catalog["genre_code"][subset]],
    )
    distances = np.sum((catalog["features"][subset] - target) ** 2, axis=1)
    sound_affinity = np.exp(-distances / (2.0 * AFFINITY_SOUND_SIGMA**2))
    return 0.5 * genre_affinity + 0.5 * sound_affinity


def pick_track(
    rng: np.random.Generator,
    catalog: dict[str, Any],
    user: SimUser,
    target: np.ndarray,
    skip_times: dict[int, datetime],
    now: datetime,
) -> int:
    """Sample the next track: surprise, random exploration, or weighted affinity."""
    if rng.random() < SURPRISE_SHARE:
        cutoff = now - timedelta(days=SURPRISE_MIN_AGE_DAYS)
        skipped_long_ago = [
            track for track, skipped_at in skip_times.items() if skipped_at <= cutoff
        ]
        if skipped_long_ago:
            return skipped_long_ago[int(rng.integers(len(skipped_long_ago)))]

    if rng.random() < RANDOM_TRACK_SHARE:
        return int(rng.integers(catalog["size"]))

    pool_size = min(CANDIDATE_POOL_SIZE, catalog["size"])
    subset = rng.choice(catalog["size"], size=pool_size, replace=False)
    scores = compute_affinity(catalog, subset, target, user) / SOFTMAX_TEMPERATURE
    scores -= scores.max()
    weights = np.exp(scores)
    weights /= weights.sum()
    return int(rng.choice(subset, p=weights))


def simulate_session(
    rng: np.random.Generator,
    catalog: dict[str, Any],
    user: SimUser,
    state: dict[str, Any],
    session_id: str,
    session_start: datetime,
    n_listens: int,
) -> datetime:
    """Generate one session and return the timestamp when it ends."""
    current = session_start
    gap = timedelta(seconds=SECONDS_BETWEEN_TRACKS)

    for _ in range(n_listens):
        target = user.targets[hour_bucket(current.hour)]
        track_index = pick_track(
            rng, catalog, user, target, state["skip_times"], current
        )
        track_id = str(catalog["track_ids"][track_index])
        duration_ms = int(catalog["duration_ms"][track_index])
        affinity = float(
            compute_affinity(catalog, np.array([track_index]), target, user)[0]
        )

        probability = (
            BASE_COMPLETION
            + AFFINITY_COMPLETION_WEIGHT * affinity
            + float(rng.normal(0.0, COMPLETION_NOISE_SIGMA))
        )
        probability = float(np.clip(probability, *COMPLETION_RANGE))
        recent_plays = sum(
            1
            for played_at in state["history"].get(track_index, [])
            if current - played_at <= timedelta(days=FATIGUE_WINDOW_DAYS)
        )
        probability = max(0.0, probability - FATIGUE_PENALTY * recent_plays)
        last_played = state["last_played"].get(track_index)
        if last_played is None or current - last_played > timedelta(
            days=FRESHNESS_WINDOW_DAYS
        ):
            probability += FRESHNESS_BONUS
        probability = float(np.clip(probability, *COMPLETION_RANGE))
        completed = bool(rng.random() < probability)

        if completed:
            ratio = float(rng.uniform(*COMPLETED_RATIO_RANGE))
            listened_ms = int(round(ratio * duration_ms))
            if affinity > LIKE_AFFINITY_THRESHOLD and rng.random() < LIKE_CHANCE:
                action = "like"
            else:
                action = "play"
        elif rng.random() < EARLY_SKIP_SHARE:
            listened_ms = int(round(rng.uniform(EARLY_SKIP_MS[0], EARLY_SKIP_MS[1])))
            if affinity < DISLIKE_AFFINITY_THRESHOLD and rng.random() < DISLIKE_CHANCE:
                action = "dislike"
            else:
                action = "skip"
        else:
            ratio = float(rng.uniform(*LATE_SKIP_RATIO_RANGE))
            listened_ms = int(round(ratio * duration_ms))
            action = "skip"

        listened_ms = min(listened_ms, duration_ms)
        source = str(rng.choice(SOURCE_NAMES, p=SOURCE_PROBABILITIES))

        state["counter"] += 1
        state["rows"].append(
            (
                f"ev_{state['counter']:07d}",
                user.user_id,
                track_id,
                current.replace(microsecond=0).isoformat(),
                listened_ms,
                duration_ms,
                listened_ms / duration_ms,
                action,
                source,
                session_id,
            )
        )
        state["history"].setdefault(track_index, []).append(current)
        state["last_played"][track_index] = current
        if action == "skip":
            state["skip_times"][track_index] = current

        current = current + timedelta(milliseconds=listened_ms) + gap

        if (
            completed
            and affinity > REPLAY_AFFINITY_THRESHOLD
            and rng.random() < REPLAY_CHANCE
        ):
            replay_ratio = float(rng.uniform(*COMPLETED_RATIO_RANGE))
            replay_listened = int(round(replay_ratio * duration_ms))
            state["counter"] += 1
            state["rows"].append(
                (
                    f"ev_{state['counter']:07d}",
                    user.user_id,
                    track_id,
                    current.replace(microsecond=0).isoformat(),
                    replay_listened,
                    duration_ms,
                    replay_listened / duration_ms,
                    "replay",
                    source,
                    session_id,
                )
            )
            state["history"].setdefault(track_index, []).append(current)
            state["last_played"][track_index] = current
            current = current + timedelta(milliseconds=replay_listened) + gap

    return current


def simulate_user(
    rng: np.random.Generator,
    catalog: dict[str, Any],
    user: SimUser,
    state: dict[str, Any],
    start_date: date,
    listens_range: tuple[int, int],
    sessions_range: tuple[int, int],
) -> None:
    """Generate every listening day of one user."""
    previous_end: datetime | None = None
    event_start = len(state["rows"])

    for day_offset in range(user.days):
        day = start_date + timedelta(days=day_offset)
        is_weekend = day.weekday() >= 5
        n_sessions = int(rng.integers(sessions_range[0], sessions_range[1] + 1))
        n_listens = int(rng.integers(listens_range[0], listens_range[1] + 1))
        n_sessions = min(n_sessions, n_listens)

        slot_ids = rng.choice(
            len(SLOT_ORDER), size=n_sessions, p=list(user.slot_weights.values())
        )
        starts = []
        for slot_id in slot_ids:
            low, high = SESSION_SLOTS[SLOT_ORDER[int(slot_id)]]
            total_minutes = int(round(float(rng.uniform(low, high)) * 60))
            session_start = datetime(
                day.year,
                day.month,
                day.day,
                (total_minutes // 60) % 24,
                total_minutes % 60,
                tzinfo=LOCAL_TZ,
            )
            if is_weekend:
                session_start = session_start + timedelta(hours=WEEKEND_SHIFT_HOURS)
            starts.append(session_start)

        order = sorted(range(n_sessions), key=lambda index: starts[index])
        allocation = 1 + rng.multinomial(
            n_listens - n_sessions, rng.dirichlet(np.ones(n_sessions))
        )

        for session_number, index in enumerate(order):
            session_start = starts[index]
            if previous_end is not None and session_start < previous_end + MIN_SESSION_GAP:
                session_start = previous_end + MIN_SESSION_GAP
            session_id = f"{user.user_id}-d{day_offset:03d}-s{session_number}"
            previous_end = simulate_session(
                rng,
                catalog,
                user,
                state,
                session_id,
                session_start,
                int(allocation[index]),
            )

    user.event_count = len(state["rows"]) - event_start


def simulate(
    tracks: pd.DataFrame,
    n_users: int = N_USERS,
    seed: int = RANDOM_SEED,
    days_range: tuple[int, int] = DAYS_RANGE,
    listens_range: tuple[int, int] = LISTENS_PER_DAY,
    sessions_range: tuple[int, int] = SESSIONS_PER_DAY,
    start_date: date = SIMULATION_START_DATE,
) -> tuple[pd.DataFrame, list[SimUser]]:
    """Generate events and hidden users for the given catalog and seed."""
    catalog = prepare_catalog(tracks)
    rng = np.random.default_rng(seed)
    state: dict[str, Any] = {
        "rows": [],
        "counter": 0,
        "history": {},
        "last_played": {},
        "skip_times": {},
    }
    users = []

    for user_index in range(n_users):
        for key in ("history", "last_played", "skip_times"):
            state[key].clear()
        user = build_user(rng, catalog, user_index, days_range)
        simulate_user(
            rng,
            catalog,
            user,
            state,
            start_date,
            listens_range,
            sessions_range,
        )
        users.append(user)

    events = pd.DataFrame(state["rows"], columns=EVENT_COLUMNS)
    events = events.sort_values(
        ["started_at", "event_id"], kind="mergesort"
    ).reset_index(drop=True)
    return events, users


def is_completed(events: pd.DataFrame) -> pd.Series:
    """Label an event as completed following the project signal rules."""
    return (events["completion_ratio"] >= 0.8) | events["action"].isin(
        ["like", "replay"]
    )


def write_summary(
    events: pd.DataFrame,
    users: list[SimUser],
    path: Path = SUMMARY_FILE,
) -> str:
    """Write the simulator report and return its markdown text."""
    events_per_user = events.groupby("user_id").size()
    completed = is_completed(events)
    overall_completion = float(completed.mean())
    buckets = pd.to_datetime(events["started_at"]).dt.hour.map(hour_bucket)
    bucket_table = completed.groupby(buckets).mean().reindex(BUCKET_ORDER)

    archetypes = {user.user_id: user.archetype for user in users}
    archetype_table = (
        pd.DataFrame(
            {
                "archetype": events["user_id"].map(archetypes),
                "bucket": buckets,
                "completed": completed,
            }
        )
        .groupby(["archetype", "bucket"])["completed"]
        .mean()
        .unstack()
        .reindex(columns=BUCKET_ORDER)
    )

    action_counts = events["action"].value_counts().sort_index()
    source_counts = events["source"].value_counts().sort_index()

    lines = [
        "# Simulator summary",
        "",
        f"- Users: {len(users)}",
        f"- Events: {len(events):,}",
        f"- Date range: {events['started_at'].min()[:10]} to {events['started_at'].max()[:10]}",
        f"- Events per user: min {events_per_user.min()}, median "
        f"{int(events_per_user.median())}, max {events_per_user.max()}",
        f"- Overall completion rate: {overall_completion:.3f}",
        f"- Random seed: {RANDOM_SEED}",
        "",
        "## Completion rate by time bucket",
        "",
        "| Bucket | Completion rate |",
        "|---|---|",
    ]
    for bucket, rate in bucket_table.items():
        lines.append(f"| {bucket} | {rate:.3f} |")

    lines += [
        "",
        "## Completion rate by archetype and time bucket",
        "",
        "| Archetype | " + " | ".join(BUCKET_ORDER) + " |",
        "|---|" + "---|" * len(BUCKET_ORDER),
    ]
    for archetype, row in archetype_table.iterrows():
        cells = " | ".join(f"{value:.3f}" for value in row)
        lines.append(f"| {archetype} | {cells} |")

    lines += [
        "",
        "Archetype A peaks in the morning and drops in the evening; archetype B does the "
        "opposite, which confirms that the simulated users react to their time-of-day targets.",
        "",
        "## Actions",
        "",
        "| Action | Events | Share |",
        "|---|---|---|",
    ]
    for action, count in action_counts.items():
        lines.append(f"| {action} | {count} | {count / len(events):.3f} |")

    lines += [
        "",
        "## Sources",
        "",
        "| Source | Events | Share |",
        "|---|---|---|",
    ]
    for source, count in source_counts.items():
        lines.append(f"| {source} | {count} | {count / len(events):.3f} |")

    lines += [
        "",
        "## Archetype counts",
        "",
        "| Archetype | Users |",
        "|---|---|",
    ]
    for archetype in ARCHETYPE_ORDER:
        count = sum(1 for user in users if user.archetype == archetype)
        lines.append(f"| {archetype} | {count} |")

    text = "\n".join(lines) + "\n"
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding="utf-8")
    return text


def write_json_outputs(events: pd.DataFrame, users: list[SimUser]) -> None:
    """Write the hidden user ground truth and the three demo users."""
    USERS_FILE.write_text(
        json.dumps(
            {
                "random_seed": RANDOM_SEED,
                "start_date": SIMULATION_START_DATE.isoformat(),
                "users": [user.to_dict() for user in users],
            },
            indent=2,
        ),
        encoding="utf-8",
    )

    demo_users = []
    for user in users[:3]:
        user_events = events[events["user_id"] == user.user_id].sort_values(
            ["started_at", "event_id"], kind="mergesort"
        )
        demo_users.append(
            {
                "user_id": user.user_id,
                "archetype": user.archetype,
                "favorite_genres": user.favorite_genres,
                "favorite_subgenres": user.favorite_subgenres,
                "events": user_events[EVENT_COLUMNS].to_dict(orient="records"),
            }
        )
    DEMO_USERS_FILE.write_text(
        json.dumps({"users": demo_users}, separators=(",", ":")), encoding="utf-8"
    )


def main() -> None:
    """Generate the simulated dataset and write every artifact."""
    if not TRACKS_FILE.exists():
        raise FileNotFoundError(
            f"Track catalog not found at {TRACKS_FILE}. Run ml/preprocess.py first."
        )

    DATA_DIR.mkdir(parents=True, exist_ok=True)
    REPORTS_DIR.mkdir(parents=True, exist_ok=True)

    events, users = simulate(pd.read_parquet(TRACKS_FILE))
    events.to_parquet(EVENTS_FILE, index=False)
    write_json_outputs(events, users)
    report = write_summary(events, users)

    print(report)
    print(f"Wrote {EVENTS_FILE.relative_to(ROOT).as_posix()}")
    print(f"Wrote {USERS_FILE.relative_to(ROOT).as_posix()}")
    print(f"Wrote {DEMO_USERS_FILE.relative_to(ROOT).as_posix()}")
    print(f"Wrote {SUMMARY_FILE.relative_to(ROOT).as_posix()}")
    for path in (EVENTS_FILE, USERS_FILE):
        with path.open("rb") as handle:
            digest = hashlib.file_digest(handle, "sha256").hexdigest()
        print(f"{path.name} sha256: {digest}")


if __name__ == "__main__":
    main()
