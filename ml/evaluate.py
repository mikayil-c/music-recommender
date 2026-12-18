"""Evaluation protocol, baselines, context ranker and extra layers.

Run from the repository root with `python ml/evaluate.py`.
Requires the preprocessing, simulator and ranker artifacts.
Writes `reports/eval_v1.0.json`, `reports/eval_v1.0.md`,
`reports/eval_v1.0_ranking.png` and `reports/eval_v1.0_auc.png`.
"""

from __future__ import annotations

import json
import math
from pathlib import Path
from typing import Iterable, Sequence

import matplotlib

matplotlib.use("Agg")

import matplotlib.pyplot as plt
import numpy as np
import pandas as pd

try:
    from . import common
    from . import recommender as rec
except ImportError:  # running as a plain script, e.g. `python ml/evaluate.py`
    import common
    import recommender as rec

RANDOM_SEED = 42
N_EVAL_USERS = 50
N_TASTE_USERS = 20
TRAIN_FRACTION = common.TRAIN_FRACTION
K_VALUES = (10, 20)
MAX_K = max(K_VALUES)
COMPLETION_THRESHOLD = 0.8
RECENT_PLAY_WINDOW = pd.Timedelta(hours=24)

# A bucket starts at this local hour and lasts this many hours.
BUCKET_START_HOUR = {"morning": 5, "afternoon": 12, "evening": 17, "night": 22}
BUCKET_LENGTH_HOURS = {"morning": 7, "afternoon": 5, "evening": 5, "night": 7}
BUCKET_ORDER = common.BUCKET_ORDER

REPORT_VERSION = "v1.0"
ROOT = Path(__file__).resolve().parents[1]
DATA_DIR = ROOT / "data"
REPORTS_DIR = ROOT / "reports"
TRACKS_FILE = DATA_DIR / "tracks.parquet"
EVENTS_FILE = DATA_DIR / "sim_events.parquet"
USERS_FILE = DATA_DIR / "sim_users.json"
JSON_REPORT = REPORTS_DIR / f"eval_{REPORT_VERSION}.json"
MD_REPORT = REPORTS_DIR / f"eval_{REPORT_VERSION}.md"
RANKING_PLOT = REPORTS_DIR / f"eval_{REPORT_VERSION}_ranking.png"
AUC_PLOT = REPORTS_DIR / f"eval_{REPORT_VERSION}_auc.png"

MODEL_LABELS = {
    "random": "Random",
    "popularity": "Popularity",
    "taste": "Taste",
    "full": "Full",
    "full_layers": "Full + layers",
    "ablation": "Light ablation",
    "strict": "Strict ablation",
}


def hits_at_k(
    recommended: Sequence[str], relevant: Iterable[str], k: int
) -> int:
    """Absolute number of relevant tracks found in the first k recommendations."""
    return len(set(recommended[:k]) & set(relevant))


def recall_at_k(
    recommended: Sequence[str], relevant: Iterable[str], k: int
) -> float:
    """Fraction of relevant tracks that appear in the first k recommendations."""
    relevant_set = set(relevant)
    if not relevant_set:
        return 0.0
    return hits_at_k(recommended, relevant_set, k) / len(relevant_set)


def ndcg_at_k(
    recommended: Sequence[str], relevant: Iterable[str], k: int
) -> float:
    """Normalized discounted cumulative gain with binary relevance."""
    relevant_set = set(relevant)
    if not relevant_set:
        return 0.0
    dcg = sum(
        1.0 / math.log2(position + 2)
        for position, track_id in enumerate(recommended[:k])
        if track_id in relevant_set
    )
    ideal = sum(
        1.0 / math.log2(position + 2)
        for position in range(min(k, len(relevant_set)))
    )
    return dcg / ideal


def roc_auc(labels: Sequence[int], scores: Sequence[float]) -> float:
    """ROC-AUC from the Mann-Whitney U statistic, with average ranks for ties.

    Returns NaN when the sample contains only one class.
    """
    labels_array = np.asarray(labels, dtype=np.int64)
    scores_array = np.asarray(scores, dtype=np.float64)
    if labels_array.size == 0:
        raise ValueError("roc_auc needs at least one sample")
    if labels_array.size != scores_array.size:
        raise ValueError("labels and scores must have the same length")

    n_positive = int(np.sum(labels_array == 1))
    n_negative = int(np.sum(labels_array == 0))
    if n_positive == 0 or n_negative == 0:
        return float("nan")

    order = np.argsort(scores_array, kind="mergesort")
    sorted_scores = scores_array[order]
    ranks = np.empty(scores_array.size, dtype=np.float64)
    start = 0
    while start < scores_array.size:
        end = start + 1
        while end < scores_array.size and sorted_scores[end] == sorted_scores[start]:
            end += 1
        average_rank = 0.5 * (start + 1 + end)
        ranks[order[start:end]] = average_rank
        start = end

    positive_rank_sum = float(np.sum(ranks[labels_array == 1]))
    return (positive_rank_sum - n_positive * (n_positive + 1) / 2.0) / (
        n_positive * n_negative
    )


def bucket_period_start(timestamps: pd.Series) -> pd.Series:
    """Return the start timestamp of the time bucket that contains each event.

    The night bucket runs from 22:00 to 05:00, so early-morning events are
    assigned to the previous day's night period.
    """
    timestamps = pd.to_datetime(timestamps)
    hours = timestamps.dt.hour
    midnight = timestamps.dt.normalize()
    starts = pd.Series(pd.NaT, index=timestamps.index, dtype=timestamps.dtype)

    for bucket in BUCKET_ORDER:
        start_hour = BUCKET_START_HOUR[bucket]
        if bucket == "night":
            late = hours >= start_hour
            early = hours < start_hour + BUCKET_LENGTH_HOURS[bucket] - 24
            starts[late] = midnight[late] + pd.Timedelta(hours=start_hour)
            starts[early] = (
                midnight[early]
                - pd.Timedelta(hours=24)
                + pd.Timedelta(hours=start_hour)
            )
        else:
            end_hour = start_hour + BUCKET_LENGTH_HOURS[bucket]
            mask = (hours >= start_hour) & (hours < end_hour)
            starts[mask] = midnight[mask] + pd.Timedelta(hours=start_hour)

    return starts


def split_train_test(
    events: pd.DataFrame, train_fraction: float = TRAIN_FRACTION
) -> tuple[pd.DataFrame, pd.DataFrame]:
    """Split each user's events by calendar day, delegating to the shared helper."""
    return common.split_train_test(events, train_fraction)


def events_before(events: pd.DataFrame, when: pd.Timestamp) -> pd.DataFrame:
    """Return the events of one user that happened strictly before `when`."""
    timestamps = pd.to_datetime(events["started_at"])
    return events.loc[timestamps < pd.Timestamp(when)]


def sample_random(
    rng: np.random.Generator,
    catalog_ids: np.ndarray,
    k: int,
    excluded: set[str],
) -> list[str]:
    """Uniform sample of catalog tracks, without replacement and without exclusions."""
    if excluded:
        keep = ~np.isin(catalog_ids, np.fromiter(excluded, dtype=catalog_ids.dtype))
        allowed = catalog_ids[keep]
    else:
        allowed = catalog_ids
    if len(allowed) == 0:
        return []
    size = min(k, len(allowed))
    return rng.choice(allowed, size=size, replace=False).tolist()


def top_popular(
    popularity_order: np.ndarray, k: int, excluded: set[str]
) -> list[str]:
    """First k tracks in popularity order, skipping excluded tracks."""
    picked: list[str] = []
    for track_id in popularity_order:
        if track_id in excluded:
            continue
        picked.append(track_id)
        if len(picked) == k:
            break
    return picked


def score_test_events(
    events: pd.DataFrame,
    test_events: pd.DataFrame,
    tracks: pd.DataFrame,
    vectors: np.ndarray,
    track_index: dict[str, int],
    artifact: dict,
) -> dict:
    """ROC-AUC of the full and ablated rankers on every test event."""
    include_mask = pd.Series(
        events.index.isin(test_events.index), index=events.index
    )
    features = rec.generate_event_features(
        events, tracks, vectors, track_index, include_mask
    )
    labels = rec.completed_labels(events.loc[features.index])
    full_scores = rec.predict_scores(artifact, features, "model")
    ablation_scores = rec.predict_scores(artifact, features, "ablation_model")
    strict_scores = rec.predict_scores(
        artifact, features, "strict_ablation_model"
    )
    return {
        "rows": int(len(features)),
        "full": float(roc_auc(labels, full_scores)),
        "ablation": float(roc_auc(labels, ablation_scores)),
        "strict": float(roc_auc(labels, strict_scores)),
    }


def evaluate_models(
    events: pd.DataFrame,
    tracks: pd.DataFrame,
    vectors: np.ndarray,
    track_index: dict[str, int],
    artifact: dict,
    favorite_genres: dict[str, list[str]] | None = None,
    seed: int = RANDOM_SEED,
    n_users: int = N_EVAL_USERS,
    n_taste_users: int = N_TASTE_USERS,
    train_fraction: float = TRAIN_FRACTION,
) -> dict:
    """Evaluate the four methods and the context ablation on the logs."""
    if artifact.get("ablation_model") is None:
        raise ValueError(
            "Ranker artifact has no ablation model. Run `python ml/recommender.py`."
        )
    if artifact.get("strict_ablation_model") is None:
        raise ValueError(
            "Ranker artifact has no strict ablation model. "
            "Run `python ml/recommender.py`."
        )

    events = events.copy()
    events["started_at"] = pd.to_datetime(events["started_at"])
    train_events, test_events = split_train_test(events, train_fraction)
    test_events["_period_start"] = bucket_period_start(test_events["started_at"])
    test_events["_completed"] = (
        test_events["completion_ratio"] >= COMPLETION_THRESHOLD
    )

    rng = np.random.default_rng(seed)
    user_ids = np.array(sorted(events["user_id"].unique()), dtype=object)
    sampled_users = np.sort(
        rng.choice(user_ids, size=min(n_users, len(user_ids)), replace=False)
    )
    taste_users = set(sampled_users[:n_taste_users])
    genres_by_track = tracks.set_index("track_id")["playlist_genre"].to_dict()

    catalog_ids = np.array(sorted(tracks["track_id"].unique()), dtype=object)
    popularity_order = (
        tracks.sort_values(
            ["track_popularity", "track_id"],
            ascending=[False, True],
            kind="mergesort",
        )["track_id"]
        .to_numpy()
    )

    metric_names = [
        f"{metric}@{k}" for metric in ("recall", "ndcg") for k in K_VALUES
    ]
    hit_names = [f"recall@{k}" for k in K_VALUES]
    model_names = (
        "random",
        "popularity",
        "taste",
        "full",
        "full_layers",
        "ablation",
        "strict",
    )
    scores: dict[str, dict[str, list[float]]] = {
        model: {name: [] for name in metric_names} for model in model_names
    }
    hit_counts: dict[str, dict[str, int]] = {
        model: {name: 0 for name in hit_names} for model in model_names
    }
    relevant_counts: list[int] = []
    hidden_hits = 0
    hidden_recommendations = 0
    hidden_layers_hits = 0
    hidden_layers_recommendations = 0
    track_ids = tracks["track_id"].to_numpy()

    for user_id in sampled_users:
        user_all = events[events["user_id"] == user_id].sort_values(
            ["started_at", "event_id"], kind="mergesort"
        )
        user_test = test_events[test_events["user_id"] == user_id]
        test_days = set(pd.to_datetime(user_test["started_at"]).dt.date)
        favorite = set((favorite_genres or {}).get(str(user_id), []))

        for period_start, period_events in user_test.groupby(
            "_period_start", sort=True
        ):
            if period_start.date() not in test_days:
                continue

            relevant = set(
                period_events.loc[period_events["_completed"], "track_id"]
            )
            if not relevant:
                continue

            query_time = pd.Timestamp(period_start)
            history_events = events_before(user_all, query_time)
            recent_events = history_events.loc[
                pd.to_datetime(history_events["started_at"])
                >= query_time - RECENT_PLAY_WINDOW
            ]
            excluded = set(recent_events["track_id"])
            bucket = common.hour_bucket(query_time.hour)

            recommendations = {
                "random": sample_random(rng, catalog_ids, MAX_K, excluded),
                "popularity": top_popular(popularity_order, MAX_K, excluded),
                "taste": [
                    track_id
                    for track_id, _ in rec.recommend_taste_only(
                        history_events,
                        tracks,
                        vectors,
                        track_index,
                        query_time,
                        bucket,
                        limit=MAX_K,
                    )
                ],
            }
            ranker_lists = rec.rank_with_ranker_models(
                history_events,
                tracks,
                vectors,
                track_index,
                artifact,
                query_time,
                bucket,
                limit=MAX_K,
                model_keys=(
                    "model",
                    "ablation_model",
                    "strict_ablation_model",
                ),
            )
            recommendations["full"] = [
                track_id for track_id, _ in ranker_lists["model"]
            ]
            full_rows = [
                track_index[track_id] for track_id, _ in ranker_lists["model"]
            ]
            full_scores = [
                score for _, score in ranker_lists["model"]
            ]
            top_genres = rec.user_top_genres(history_events, tracks, query_time)
            layer_ranked = rec.apply_exploration(
                full_rows,
                full_scores,
                tracks,
                top_genres,
                MAX_K,
                seed=seed,
                extra_excluded_rows={
                    track_index[track_id]
                    for track_id in excluded
                    if track_id in track_index
                },
            )
            recommendations["full_layers"] = [
                str(track_ids[row]) for row, _, _ in layer_ranked
            ]
            recommendations["ablation"] = [
                track_id for track_id, _ in ranker_lists["ablation_model"]
            ]
            recommendations["strict"] = [
                track_id
                for track_id, _ in ranker_lists["strict_ablation_model"]
            ]

            relevant_counts.append(len(relevant))
            for model, ranked in recommendations.items():
                for k in K_VALUES:
                    scores[model][f"recall@{k}"].append(
                        recall_at_k(ranked, relevant, k)
                    )
                    scores[model][f"ndcg@{k}"].append(
                        ndcg_at_k(ranked, relevant, k)
                    )
                    hit_counts[model][f"recall@{k}"] += hits_at_k(
                        ranked, relevant, k
                    )

            if user_id in taste_users and favorite:
                hidden_hits += sum(
                    1
                    for track_id in recommendations["full"]
                    if genres_by_track.get(track_id) in favorite
                )
                hidden_recommendations += len(recommendations["full"])
                hidden_layers_hits += sum(
                    1
                    for track_id in recommendations["full_layers"]
                    if genres_by_track.get(track_id) in favorite
                )
                hidden_layers_recommendations += len(
                    recommendations["full_layers"]
                )

    if not relevant_counts:
        raise ValueError("No test query with a relevant track was found")

    models = {
        model: {
            name: float(np.mean(values)) for name, values in model_scores.items()
        }
        for model, model_scores in scores.items()
    }
    auc = score_test_events(
        events, test_events, tracks, vectors, track_index, artifact
    )
    deltas = {
        name: models["full"][name] - models["ablation"][name]
        for name in metric_names
    }
    strict_deltas = {
        name: models["full"][name] - models["strict"][name]
        for name in metric_names
    }
    hidden_taste = {
        "users": len(taste_users),
        "recommendations": int(hidden_recommendations),
        "favorite_genre_share": (
            float(hidden_hits / hidden_recommendations)
            if hidden_recommendations
            else float("nan")
        ),
        "layers_recommendations": int(hidden_layers_recommendations),
        "layers_favorite_genre_share": (
            float(hidden_layers_hits / hidden_layers_recommendations)
            if hidden_layers_recommendations
            else float("nan")
        ),
    }

    return {
        "version": REPORT_VERSION,
        "random_seed": seed,
        "available_users": int(len(user_ids)),
        "evaluated_users": int(len(sampled_users)),
        "train_fraction": train_fraction,
        "train_events": int(len(train_events)),
        "test_events": int(len(test_events)),
        "catalog_size": int(len(catalog_ids)),
        "queries": int(len(relevant_counts)),
        "mean_relevant_per_query": float(np.mean(relevant_counts)),
        "relevant_tracks": int(sum(relevant_counts)),
        "models": models,
        "hit_counts": hit_counts,
        "auc": auc,
        "ablation": {
            "context_features": artifact.get("context_features", []),
            "metric_deltas": deltas,
            "auc_delta": auc["full"] - auc["ablation"],
        },
        "strict_ablation": {
            "context_features": artifact.get("strict_context_features", []),
            "metric_deltas": strict_deltas,
            "auc_delta": auc["full"] - auc["strict"],
        },
        "hidden_taste": hidden_taste,
        "ranker": {
            "training_rows": int(artifact.get("training_rows", 0)),
            "training_positive_rate": float(
                artifact.get("training_positive_rate", float("nan"))
            ),
            "features": len(artifact.get("feature_names", [])),
            "ablation_features": len(
                artifact.get("ablation_feature_names", [])
            ),
            "strict_ablation_features": len(
                artifact.get("strict_ablation_feature_names", [])
            ),
        },
    }


def write_reports(
    result: dict, json_path: Path = JSON_REPORT, md_path: Path = MD_REPORT
) -> str:
    """Write the JSON and Markdown evaluation reports, returning the Markdown."""
    json_path.parent.mkdir(parents=True, exist_ok=True)
    json_path.write_text(json.dumps(result, indent=2) + "\n", encoding="utf-8")

    strict_removed = ", ".join(
        f"`{name}`" for name in result["strict_ablation"]["context_features"]
    )
    metric_labels = {"recall": "Recall", "ndcg": "NDCG"}
    header = "| Model | " + " | ".join(
        f"{metric_labels[metric]}@{k}"
        for metric in ("recall", "ndcg")
        for k in K_VALUES
    ) + " | Hits@10 | Hits@20 |"
    separator = "|---|" + "---|" * (2 * len(K_VALUES)) + "---|---|"

    lines = [
        f"# Evaluation {REPORT_VERSION} - context-aware ranker with extra layers",
        "",
        f"- Random seed: {result['random_seed']}",
        f"- Users evaluated: {result['evaluated_users']} "
        f"(sampled from {result['available_users']})",
        f"- Train fraction: {result['train_fraction']:.2f}",
        f"- Events: {result['train_events']:,} train, {result['test_events']:,} test",
        f"- Queries: {result['queries']:,}",
        f"- Mean relevant tracks per query: {result['mean_relevant_per_query']:.2f}",
        f"- Relevant tracks across queries: {result['relevant_tracks']:,}",
        f"- Catalog size: {result['catalog_size']:,} tracks",
        "",
        "## Protocol",
        "",
        "- The split is per user and by calendar day: the first 80% of each user's "
        "active days are training data, the last 20% are test data. The split is "
        "never random.",
        "- One query is made at the start of every time bucket of every test day "
        "(05:00 morning, 12:00 afternoon, 17:00 evening, 22:00 night, local time). "
        "The night bucket runs from 22:00 to 05:00 across midnight.",
        "- Relevant tracks are the distinct tracks the user completed "
        f"(completion_ratio >= {COMPLETION_THRESHOLD}) inside that bucket.",
        "- Only events strictly before the query time are used, and tracks played in "
        "the previous 24 hours are excluded from the candidates.",
        "- Queries without a relevant track are skipped because recall is undefined.",
        "",
        "## Models",
        "",
        "- **Random** (a): uniform sample of catalog tracks without replacement.",
        "- **Popularity** (b): tracks ordered by `track_popularity` (ties by `track_id`).",
        "- **Taste** (c): stage 1 candidate generation only. A decayed taste vector is "
        "built from the user's events (positive half-life 30 days, negative 10 days), "
        "split into 1-3 K-means profiles, searched with numpy cosine similarity, "
        "filtered by the 24-hour replay window and the 30-day dislike window, and "
        "ranked by best profile similarity. No context and no ranker.",
        "- **Full** (d): the same stage 1 candidates, re-ranked by the LightGBM "
        "classifier using context, user, track, session and taste-profile features.",
        "- **Full + layers**: the same full ranking with the exploration layer "
        f"applied (15% of slots rounded, seed {result['random_seed']}): trailing "
        "slots are replaced with popularity-weighted random tracks outside the "
        "user's top 3 genres. Session adaptation is inactive at a fresh query "
        "because no session is active, and cold start is not reached because the "
        "evaluated users have long histories.",
        "- **Light ablation**: the same ranker trained without the five context "
        "features (`hour_sin`, `hour_cos`, `weekday`, `is_weekend`, `time_bucket`).",
        f"- **Strict ablation**: the same ranker trained without these 14 time/bucket "
        f"features: {strict_removed} (20 features left).",
        "",
        "## Results",
        "",
        "Hits are the absolute numbers of relevant tracks found across all queries; "
        "the same queries are used for every model.",
        "",
        header,
        separator,
    ]
    for model, metrics in result["models"].items():
        cells = " | ".join(
            f"{metrics[f'{metric}@{k}']:.4f}"
            for metric in ("recall", "ndcg")
            for k in K_VALUES
        )
        hits = result["hit_counts"][model]
        label = MODEL_LABELS.get(model, model.capitalize())
        lines.append(
            f"| {label} | {cells} | "
            f"{hits['recall@10']:,} | {hits['recall@20']:,} |"
        )

    lines += [
        "",
        "## Completion prediction (AUC)",
        "",
        "| Model | AUC | Test events |",
        "|---|---|---|",
        f"| Full | {result['auc']['full']:.4f} | {result['auc']['rows']:,} |",
        f"| Light ablation | {result['auc']['ablation']:.4f} | "
        f"{result['auc']['rows']:,} |",
        f"| Strict ablation | {result['auc']['strict']:.4f} | "
        f"{result['auc']['rows']:,} |",
        "",
        "## Context ablation",
        "",
        "Positive values mean the full model is better. Deltas are "
        "(full - ablation).",
        "",
        "| Metric | Light delta | Strict delta |",
        "|---|---|---|",
    ]
    for name, delta in result["ablation"]["metric_deltas"].items():
        strict_delta = result["strict_ablation"]["metric_deltas"][name]
        lines.append(f"| {name} | {delta:+.4f} | {strict_delta:+.4f} |")
    lines.append(
        f"| AUC | {result['ablation']['auc_delta']:+.4f} | "
        f"{result['strict_ablation']['auc_delta']:+.4f} |"
    )

    hidden = result["hidden_taste"]
    ranker = result["ranker"]
    lines += [
        "",
        "## Hidden-taste check",
        "",
        f"- Users checked: {hidden['users']}",
        f"- Top-20 recommendations checked (Full): {hidden['recommendations']:,}",
        f"- Share in the user's true favorite genres (Full): "
        f"{hidden['favorite_genre_share']:.4f}",
        f"- Top-20 recommendations checked (Full + layers): "
        f"{hidden['layers_recommendations']:,}",
        f"- Share in the user's true favorite genres (Full + layers): "
        f"{hidden['layers_favorite_genre_share']:.4f}",
        "",
        "## Ranker",
        "",
        f"- Training rows: {ranker['training_rows']:,} events",
        f"- Training positive rate: {ranker['training_positive_rate']:.4f}",
        f"- Features: {ranker['features']} full, {ranker['ablation_features']} "
        f"light ablation, {ranker['strict_ablation_features']} strict ablation",
        "",
        "## Plots",
        "",
        f"![Ranking quality by model](eval_{REPORT_VERSION}_ranking.png)",
        "",
        f"![Completion prediction AUC](eval_{REPORT_VERSION}_auc.png)",
    ]

    text = "\n".join(lines) + "\n"
    md_path.write_text(text, encoding="utf-8")
    return text


def write_plots(
    result: dict,
    ranking_path: Path = RANKING_PLOT,
    auc_path: Path = AUC_PLOT,
) -> list[Path]:
    """Write the final ranking and AUC bar charts, returning their paths."""
    ranking_path.parent.mkdir(parents=True, exist_ok=True)
    model_keys = list(result["models"])
    labels = [MODEL_LABELS.get(model, model.capitalize()) for model in model_keys]

    figure, axes = plt.subplots(1, 2, figsize=(12, 5), sharey=True)
    for axis, metric in zip(axes, ("recall@20", "ndcg@20")):
        values = [result["models"][model][metric] for model in model_keys]
        bars = axis.barh(labels, values, color="#2a6f97")
        axis.set_title(metric.upper())
        axis.set_xlabel("Score")
        axis.bar_label(bars, fmt="%.4f", padding=2, fontsize=8)
        axis.invert_yaxis()
    figure.suptitle(
        f"Final ranking evaluation {REPORT_VERSION} "
        f"({result['queries']:,} queries, K=20)"
    )
    figure.tight_layout()
    figure.savefig(ranking_path, dpi=100)
    plt.close(figure)

    auc = result["auc"]
    auc_labels = ["Full", "Light ablation", "Strict ablation"]
    auc_values = [auc["full"], auc["ablation"], auc["strict"]]
    figure, axis = plt.subplots(figsize=(7, 4))
    bars = axis.bar(auc_labels, auc_values, color="#2a6f97")
    axis.set_ylim(0.5, 0.75)
    axis.set_ylabel("ROC-AUC")
    axis.set_title(
        f"Completion prediction {REPORT_VERSION} ({auc['rows']:,} test events)"
    )
    axis.bar_label(bars, fmt="%.4f", padding=2)
    figure.tight_layout()
    figure.savefig(auc_path, dpi=100)
    plt.close(figure)

    return [ranking_path, auc_path]


def main() -> None:
    """Run the evaluation and write both reports and the final plots."""
    if not TRACKS_FILE.exists() or not EVENTS_FILE.exists():
        raise FileNotFoundError(
            "Missing evaluation inputs. Run ml/preprocess.py and ml/simulator.py first."
        )
    if not rec.RANKER_FILE.exists():
        raise FileNotFoundError(
            "Missing ranker.joblib. Run `python ml/recommender.py` first."
        )
    if not USERS_FILE.exists():
        raise FileNotFoundError(
            "Missing sim_users.json. Run ml/simulator.py first."
        )

    events = pd.read_parquet(EVENTS_FILE)
    tracks, vectors, track_index = rec.load_catalog()
    artifact = rec.load_ranker()
    users = json.loads(USERS_FILE.read_text(encoding="utf-8"))["users"]
    favorite_genres = {
        str(user["user_id"]): list(user["favorite_genres"]) for user in users
    }
    result = evaluate_models(
        events,
        tracks,
        vectors,
        track_index,
        artifact,
        favorite_genres,
    )
    report = write_reports(result)
    plots = write_plots(result)

    print(report)
    print(f"Wrote {JSON_REPORT.relative_to(ROOT).as_posix()}")
    print(f"Wrote {MD_REPORT.relative_to(ROOT).as_posix()}")
    for plot in plots:
        print(f"Wrote {plot.relative_to(ROOT).as_posix()}")


if __name__ == "__main__":
    main()
