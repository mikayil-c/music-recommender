"""Time-context helpers shared by the ML modules.

A bucket is one of the four local-time periods from PLAN section 6:
morning 05-11, afternoon 12-16, evening 17-21, night 22-04.
"""

from __future__ import annotations

import numpy as np
import pandas as pd

TRAIN_FRACTION = 0.8

TIME_BUCKETS = {
    "morning": range(5, 12),
    "afternoon": range(12, 17),
    "evening": range(17, 22),
    "night": tuple(range(22, 24)) + tuple(range(0, 5)),
}
BUCKET_ORDER = ["morning", "afternoon", "evening", "night"]


def hour_bucket(hour: int) -> str:
    """Map a local hour (0-23) to its time bucket."""
    for bucket, hours in TIME_BUCKETS.items():
        if hour in hours:
            return bucket
    raise ValueError(f"Invalid hour: {hour}")


def split_train_test(
    events: pd.DataFrame, train_fraction: float = TRAIN_FRACTION
) -> tuple[pd.DataFrame, pd.DataFrame]:
    """Split each user's events by calendar day: earliest days train, latest test.

    The split is never random, so no future event can leak into training. A user
    with a single active day contributes only training events.
    """
    if not 0.0 < train_fraction < 1.0:
        raise ValueError("train_fraction must be between 0 and 1")

    days = pd.to_datetime(events["started_at"]).dt.date
    train_mask = pd.Series(False, index=events.index)

    for _, user_days in days.groupby(events["user_id"]):
        unique_days = np.array(sorted(user_days.unique()))
        if len(unique_days) < 2:
            continue
        train_count = max(
            1, min(len(unique_days) - 1, int(len(unique_days) * train_fraction))
        )
        train_days = set(unique_days[:train_count])
        train_mask.loc[user_days.index] = user_days.isin(train_days)

    return events.loc[train_mask].copy(), events.loc[~train_mask].copy()
