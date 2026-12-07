# Context-Aware Music Recommender

Two-stage music recommender trained on the Kaggle "30000 Spotify Songs" dataset, with a
stateless FastAPI backend and a Flutter app. `PLAN.md` is the source of truth for the design.

User listening history is simulated (the dataset has no listening logs). All user data lives on
the device; the backend keeps no state between requests.

## Requirements

- Python 3.11
- Node.js and Flutter (only needed from v0.7 onwards)

## Setup

```bash
git clone https://github.com/mikayil-c/music-recommender.git
cd music-recommender
py -3.11 -m venv .venv          # Windows; use `python3.11 -m venv .venv` elsewhere
source .venv/bin/activate       # Windows: .venv\Scripts\activate
pip install -r requirements.txt
```

Place the dataset at `data/spotify_songs.csv` (Kaggle "30000 Spotify Songs"). `data/` is
gitignored and never committed.

## Preprocessing (v0.1)

```bash
python ml/preprocess.py
```

Creates in `data/`:

| File | Content |
|---|---|
| `tracks.parquet` | cleaned catalog + metadata |
| `track_vectors.npy` | float32 matrix, one L2-normalized row per track |
| `track_index.json` | `track_id -> row index` |
| `scaler.joblib` | `StandardScaler` fitted on the numeric catalog features |
| `feature_names.json` | final feature order |
| `preprocess_report.json` | row counts per step, feature count, per-feature statistics |

Also writes `reports/eda_summary.md`, `reports/feature_histograms.png`,
`reports/genre_counts.png` and `reports/correlation_heatmap.png`. Generated artifacts are
overwritten on every run.

## Simulation (v0.2)

```bash
python ml/simulator.py
```

Requires the preprocessing outputs. Uses seed `42` and a fixed simulated date range, so
re-running produces byte-identical files. Creates in `data/`:

| File | Content |
|---|---|
| `sim_events.parquet` | 200 users, about 446k listening events (schema from PLAN §6) |
| `sim_users.json` | hidden ground truth (persona, favorite genres/subgenres, targets) |
| `demo_users.json` | 3 demo users with their full event history, for the app import feature |

Also writes `reports/simulator_summary.md` with completion rates per time bucket and archetype.

## Ranker training (v0.5)

```bash
python ml/recommender.py
```

Requires the preprocessing and simulator outputs. Builds leakage-free features for the
first 80% of every user's active days (taste-profile similarity, recent completions,
per-bucket completion rates and decayed signals, user/context means, track metadata and
session statistics), trains the LightGBM classifier plus a context-free ablation model, and
writes `data/ranker.joblib` (a dict with both models, the feature order and training
metadata). The fixed seed is `42`. The script also prints the top 10 full-model tracks for
the first three simulated users.

## Evaluation (v0.5)

```bash
python ml/evaluate.py
```

Requires the preprocessing, simulator and ranker outputs. Uses seed `42` and writes
`reports/eval_v0.5.json` and `reports/eval_v0.5.md`.

Protocol: per user, the first 80% of active calendar days are training data and the last
20% are test data (never a random split). For every test day and time bucket, one query is
made at the bucket start; relevant tracks are the distinct tracks completed in that bucket.
Only events strictly before the query are used. The v0.5 report covers four methods:
uniform random (a), popularity (b), the stage 1 taste-vector model only (c), and the full
two-stage model with the context ranker (d). It also reports ROC-AUC on every test event,
the context ablation (full ranker versus the same model without context features) and a
hidden-taste check on 20 users.

The taste model builds decayed taste vectors, splits positive events into 1-3 K-means
profiles, searches the full catalog with numpy cosine similarity, excludes tracks played in
the last 24 hours or disliked in the last 30 days, and ranks by best profile similarity.

## Tests

```bash
pytest
```

Tests live in `tests.py` at the repository root and do not require the dataset.

## Project layout

```
ml/common.py        shared time-context and day-split helpers
ml/preprocess.py    cleaning + feature extraction
ml/simulator.py     synthetic users and listening histories
ml/recommender.py   taste candidates, context features and LightGBM ranker (v0.5)
ml/evaluate.py      time split, ranking metrics, baselines and ablation (v0.3+)
backend/main.py     FastAPI app (v0.6)
mobile/             Flutter app (v0.7)
tests.py            pytest suite
reports/            committed metrics and plots
```

## Version workflow and rollback

Each released version is a Git tag on `main`. To inspect an old version:

```bash
git checkout v0.1              # read-only view
git checkout -b restore-v0.1 v0.1   # continue working from it
```

Never rewrite history or force-push.

## Version notes

### v0.5 - Context-aware ranker

- `ml/recommender.py` adds stage 2: leakage-free feature generation, LightGBM training and
  inference over the 200 stage 1 candidates, plus light and strict ablation models. Saved
  as `data/ranker.joblib`.
- 34 features cover context (hour, weekday, weekend, time bucket), user x track history
  (profile similarity, recent completions, per-bucket and overall completion rates, decayed
  signals, recency, play count), user x context means and diffs, track metadata and session
  statistics.
- `ml/evaluate.py` now evaluates all four methods (random, popularity, taste-only, full),
  reports ROC-AUC on every test event, hit counts, a light context ablation (5 features
  removed) and a strict one (all 14 time-of-day/bucket features removed), plus the
  hidden-taste share for 20 users in `reports/eval_v0.5.md`.
- Results: full Recall@20 0.0080 / NDCG@20 0.0060 versus popularity 0.0011 / 0.0006 and
  taste-only 0.0038 / 0.0025. AUC is 0.6959. The light ablation is within noise; the strict
  ablation drops to Recall@20 0.0054 / NDCG@20 0.0043 and AUC 0.6586, so time/bucket
  features matter mainly for completion prediction. 98.7% of the top-20 recommendations for
  the 20 checked users fall in their true favorite genres.
- Tests cover leakage-free feature rows, day-based training split reuse, bucket-specific
  completion and early-skip statistics, and session feature resets.

### v0.4 - Candidate generation

- `ml/recommender.py`: signal weighting with a 30-day half-life for positive events and a
  10-day half-life for negative events, early skips scoped to their time bucket, a single
  taste vector, K-means taste profiles (3 clusters at 30+ positive events, 2 at 10-29,
  otherwise 1), numpy cosine search over the full catalog, and 24-hour recent-play plus
  30-day dislike exclusions.
- `python ml/recommender.py` prints the top 10 for the first three simulated users.
- Evaluation adds baseline (c): taste-vector-only reaches Recall@20 0.0038 / NDCG@20
  0.0025, versus popularity 0.0011 / 0.0006 and random 0.0006 / 0.0004, in
  `reports/eval_v0.4.md`.
- Tests cover signal decay, bucket-scoped early skips, the cluster-count rule, exclusions
  and candidate deduplication.

### v0.3 - Evaluation framework and baselines

- `ml/evaluate.py`: per-user time split by calendar day (80/20, never random), time-bucket
  query construction, Recall@K, NDCG@K and ROC-AUC helpers.
- Random and popularity baselines evaluated on 50 sampled users (seed `42`), 1,559 queries.
- Report in `reports/eval_v0.3.md` and `reports/eval_v0.3.json`. Recall@20 / NDCG@20:
  random 0.0006 / 0.0004, popularity 0.0011 / 0.0006. Both are close to zero, as expected
  for a 26k-track catalog and a simulator that does not use popularity.
- Tests cover hand-computed metric values, the day-based split and the
  history-before-query rule that prevents leakage.

### v0.2 - User simulator

- `ml/simulator.py` generates 200 users with hidden personas, four time-of-day archetypes,
  weekday/weekend session scheduling and per-bucket targets.
- 446,391 events written to `data/sim_events.parquet`; hidden ground truth in
  `data/sim_users.json`; three demo users exported to `data/demo_users.json`.
- Completion rates clearly follow the archetypes (A: morning 0.53 / evening 0.40,
  B: morning 0.42 / evening 0.53, C: steady, D: night peak).
- Fixed seed and fixed date range; two runs produce identical SHA-256 hashes.
- Tests cover the event schema, timestamp offsets, completion-ratio ranges and determinism.

### v0.1 - Project setup and data preprocessing

- Repository scaffold, `.gitignore`, `requirements.txt`, this README.
- `ml/preprocess.py`: cleaning, deduplication, release-year parsing, cyclic key encoding,
  skew compression, standardization, genre/subgenre one-hot blocks and L2 normalization.
- 45 features per track; `pytest` covers deduplication, key encoding and normalization.
- EDA summary and plots in `reports/`.

## Limitations

All recommendation quality numbers in later versions are measured on simulated listening logs.
They show how well the model learns the simulator's rules, not real-world listening behaviour.
