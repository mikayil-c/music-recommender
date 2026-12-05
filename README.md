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

## Evaluation (v0.3)

```bash
python ml/evaluate.py
```

Requires the preprocessing and simulator outputs. Uses seed `42` and writes
`reports/eval_v0.3.json` and `reports/eval_v0.3.md`.

Protocol: per user, the first 80% of active calendar days are training data and the last
20% are test data (never a random split). For every test day and time bucket, one query is
made at the bucket start; relevant tracks are the distinct tracks completed in that bucket.
Only events strictly before the query are used. The v0.3 report covers two baselines:
uniform random and popularity.

## Tests

```bash
pytest
```

Tests live in `tests.py` at the repository root and do not require the dataset.

## Project layout

```
ml/preprocess.py    cleaning + feature extraction
ml/simulator.py     synthetic users and listening histories
ml/evaluate.py      time split, ranking metrics and baselines (v0.3)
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
