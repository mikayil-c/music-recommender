"""Time-context helpers shared by the ML modules.

A bucket is one of the four local-time periods from PLAN section 6:
morning 05-11, afternoon 12-16, evening 17-21, night 22-04.
"""

from __future__ import annotations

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
