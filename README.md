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

## Tests

```bash
pytest
```

Tests live in `tests.py` at the repository root and do not require the dataset.

## Project layout

```
ml/preprocess.py    cleaning + feature extraction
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

### v0.1 - Project setup and data preprocessing

- Repository scaffold, `.gitignore`, `requirements.txt`, this README.
- `ml/preprocess.py`: cleaning, deduplication, release-year parsing, cyclic key encoding,
  skew compression, standardization, genre/subgenre one-hot blocks and L2 normalization.
- 45 features per track; `pytest` covers deduplication, key encoding and normalization.
- EDA summary and plots in `reports/`.

## Limitations

All recommendation quality numbers in later versions are measured on simulated listening logs.
They show how well the model learns the simulator's rules, not real-world listening behaviour.
