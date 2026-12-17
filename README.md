# Context-Aware Music Recommender

Two-stage music recommender trained on the Kaggle "30000 Spotify Songs" dataset, with a
stateless FastAPI backend and a Flutter app. `PLAN.md` is the source of truth for the design.

User listening history is simulated (the dataset has no listening logs). All user data lives on
the device; the backend keeps no state between requests.

## Requirements

- Python 3.11
- Flutter 3.50+ (Dart 3.14), with the Android SDK and an emulator (only needed from v0.7 onwards)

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

## Backend (v0.6)

```bash
uvicorn backend.main:app --reload
```

Loads `data/tracks.parquet`, `data/track_vectors.npy`, `data/track_index.json` and
`data/ranker.joblib` read-only at startup. Endpoints:

- `GET /health` -> `{"status": "ok", "model_version": "v0.6"}`
- `GET /tracks/search?q=&limit=20` -> case-insensitive substring match on track name or artist, ordered by popularity
- `GET /tracks/{track_id}` -> track metadata
- `GET /tracks/{track_id}/similar?limit=10` -> cosine nearest tracks
- `POST /recommend` -> stateless recommendations from the request's `now`, `session_id`, last up to 500 events, `favorite_genres`, `limit` and optional `seed`; responds with `model_version` and `{track_id, track_name, track_artist, playlist_genre, score, explore}` items

CORS is enabled for local development, requests are validated with pydantic (bad input returns
422), and interactive docs are at `http://127.0.0.1:8000/docs`. The server never stores or
logs request events; `/recommend` returns in about 0.12-0.17 seconds for a 500-event history
on the development laptop.

## Evaluation (v0.6)

```bash
python ml/evaluate.py
```

Requires the preprocessing, simulator and ranker outputs. Uses seed `42` and writes
`reports/eval_v0.6.json` and `reports/eval_v0.6.md`. Previous reports (`eval_v0.3` to
`eval_v0.5`) are kept.

Protocol: per user, the first 80% of active calendar days are training data and the last
20% are test data (never a random split). For every test day and time bucket, one query is
made at the bucket start; relevant tracks are the distinct tracks completed in that bucket.
Only events strictly before the query are used. The report covers four methods: uniform
random (a), popularity (b), the stage 1 taste-vector model only (c), and the full
two-stage model with the context ranker (d). It also evaluates the full model with the v0.6
extra layers (15% popularity-weighted exploration outside top 3 genres, seed 42), reports
ROC-AUC on every test event, the context ablation (full ranker versus the same model
without context features) and a hidden-taste check on 20 users.

The taste model builds decayed taste vectors, splits positive events into 1-3 K-means
profiles, searches the full catalog with numpy cosine similarity, excludes tracks played in
the last 24 hours or disliked in the last 30 days, and ranks by best profile similarity.

## Flutter app (v0.7+)

The `mobile/` app stores all user data locally in a drift (SQLite) database and talks to
the stateless backend for catalog search. Local tables: `listen_events` (the PLAN §6
schema), `liked_tracks`, `settings` (favorite genres, backend URL, speed multiplier, local
user id) and `cached_recommendations` (ready for v0.8).

Run the app against a local backend:

1. Generate the data artifacts (`ml/preprocess.py`, `ml/simulator.py`, `ml/recommender.py`).
2. Start the backend from the repository root:

   ```bash
   uvicorn backend.main:app --reload --host 127.0.0.1 --port 8000
   ```

3. Start an Android emulator, e.g. `flutter emulators --launch <emulator_id>` (see
   `flutter emulators`; create one with `flutter emulators --create`). Android emulators
   reach the host at `10.0.2.2`, so the app defaults to `http://10.0.2.2:8000`. On a
   physical device either use `adb reverse tcp:8000 tcp:8000` and set
   `http://127.0.0.1:8000`, or enter your computer's LAN IP. The URL is editable in
   Settings.
4. Run the app:

   ```bash
   cd mobile
   flutter pub get
   flutter run
   ```

App tests and static analysis:

```bash
cd mobile
flutter test
flutter analyze
```

After changing the drift table definitions in `lib/db.dart`, regenerate `lib/db.g.dart` with
`dart run build_runner build`.

What is in v0.7:

- Onboarding picks favorite genres and stores them locally.
- Search calls `GET /tracks/search` on the backend and plays the selected track.
- Now Playing runs the simulated player (no audio): a timer advances the position with a
  1x, 10x or 60x speed setting; Skip, Like, Dislike and Replay record listening events with
  the section 6 action and completion-ratio rules. Events are written when the track ends,
  is skipped/disliked, is replayed, or when the app is paused/closed (partial listen saved).
- Library shows liked tracks and the full persisted listening history; everything survives
  an app restart.
- Settings edits the backend URL, the playback speed and has Clear all data.

What is in v0.8:

- Home is the default tab after onboarding. It shows "Recommended for you now" and the
  current time-bucket label (`Morning`, `Afternoon`, `Evening`, `Night`), plus each track's
  score and an `Explore` badge on exploratory picks.
- Home sends the last 500 local events, the current local time, the active session id
  (the latest event's session while it is under 30 minutes old, otherwise a new one) and
  favorite genres to `POST /recommend`. Tapping a recommendation looks up its metadata via
  `GET /tracks/{track_id}` and plays it with source `recommendation`.
- Successful responses replace the on-device `cached_recommendations` table. When the
  backend is unreachable, Home shows the cached list with an `Offline - showing cached
  recommendations` banner. Pull down to refresh.
- Settings has **Import demo user**, which loads the bundled asset
  `mobile/assets/demo_users.json` (a copy of the `data/demo_users.json` export from
  `ml/simulator.py`; regenerate it with
  `Copy-Item data/demo_users.json mobile/assets/demo_users.json` on Windows or
  `cp data/demo_users.json mobile/assets/demo_users.json` elsewhere), replaces local
  events/likes/cache with the chosen simulated user's history and adopts their user id and
  favorite genres.
- Demo screenshots of the same imported user in the morning and evening are committed in
  `reports/screenshots/` (`home_morning.png`, `home_evening.png`).

## Tests

```bash
pytest
cd mobile && flutter test
```

Python tests live in `tests.py` at the repository root and do not require the dataset.
Flutter tests live in `mobile/test/`.

## Project layout

```
ml/common.py        shared time-context and day-split helpers
ml/preprocess.py    cleaning + feature extraction
ml/simulator.py     synthetic users and listening histories
ml/recommender.py   taste candidates, ranker and extra layers (v0.6)
ml/evaluate.py      time split, ranking metrics, baselines, ablation and layers (v0.6)
backend/main.py     stateless FastAPI app (v0.6)
mobile/             Flutter app (v0.8)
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

### v0.8 - Recommendation integration and demo user import

- New `HomeScreen` (`mobile/lib/screens/home_screen.dart`) is the default tab after
  onboarding. It shows "Recommended for you now", the current time-bucket label, per-track
  scores and an `Explore` badge for exploratory tracks, with pull-to-refresh.
- `ApiClient.recommend` posts the last 500 local events, local `now`, active session id
  (latest event session under 30 minutes old, otherwise a new id) and favorite genres to
  `/recommend`; tapping a recommendation plays it with source `recommendation` after
  looking up its duration via `GET /tracks/{id}`.
- Responses are cached in the existing local `cached_recommendations` table. If the backend
  is unreachable, Home renders the cached list with an offline banner (`Offline - showing
  cached recommendations`); no cached items shows an empty offline message.
- Settings adds **Import demo user** from the bundled `mobile/assets/demo_users.json`
  export (3 users, 1,898-2,496 events each). Import replaces local events, liked tracks and
  cache in one transaction and adopts the demo user's id and favorite genres.
- `reports/screenshots/home_morning.png` and `home_evening.png` show the same imported
  demo user with visibly different morning and evening recommendations.
- Tests cover time-bucket boundaries, request payload building, active session ids,
  successful fetch + caching + explore badge, offline cache fallback, pull-to-refresh,
  and demo user import (25 Flutter tests passing, `flutter analyze` clean).

### v0.7 - Flutter app skeleton, local storage and simulated player

- Flutter project in `mobile/` (Android) using `flutter_riverpod`, `dio`, `drift` and
  `go_router`; code stays in `lib/main.dart`, `lib/db.dart`, `lib/api.dart`, `lib/player.dart`
  and one file per screen in `lib/screens/`.
- Local drift database with `listen_events`, `liked_tracks`, `settings` and
  `cached_recommendations`; settings hold favorite genres, backend URL, speed multiplier and
  the local user id.
- Onboarding, Search (calls the backend), Now Playing with the simulated player (1x/10x/60x,
  Skip, Like, Dislike, Replay), Library (liked tracks + history) and Settings (backend URL,
  speed, Clear all data).
- Event recording follows PLAN §6: completion ratio is `listened_ms / duration_ms`, early
  skips, late skips, likes, dislikes and replays use the matching action, consecutive events
  under 30 minutes share a session id, and app pause saves the partial listen.
- Tests in `mobile/test/` cover event recording, completion ratios, action rules, sessions,
  persistence across a restart, app-pause saving, onboarding, search and Clear all data
  (18 tests passing); `flutter analyze` is clean. Verified on an Android 14 x86_64 emulator.

### v0.6 - Backend API, session adaptation, exploration and cold start

- `ml/recommender.py` adds the three extra layers: session adaptation (3+ negative events
  among the last 5 of the current session re-rank candidates with
  `0.7 * ranker_prob + 0.3 * cosine(candidate, session_vector)` and remove candidates with
  cosine > 0.9 to the last 3 skipped tracks), exploration (15% of list slots rounded, at
  least 1 when `limit >= 5`, replaced by popularity-weighted random tracks outside the
  user's top 3 genres, seeded when `seed` is given) and cold start (fewer than 20 events ->
  round-robin popular list from the top 30 per genre, restricted to favorite genres plus
  15% exploration when favorites are chosen). `recommend()` applies all layers.
- `backend/main.py` adds the stateless FastAPI server with the five endpoints, CORS,
  pydantic input validation (422 on bad input), OpenAPI docs at `/docs`, and read-only
  startup loading of the catalog, vectors, index and ranker.
- Evaluation rerun to `reports/eval_v0.6.md`: the full ranker numbers are unchanged from
  v0.5 (Recall@20 0.0080 / NDCG@20 0.0060, AUC 0.6959). With the exploration layer the
  full model gets Recall@20 0.0064 / NDCG@20 0.0053, still ahead of popularity
  (0.0011 / 0.0006) and taste-only (0.0038 / 0.0025); hidden-taste share is 0.8648 with
  layers versus 0.9873 without (exploration intentionally uses other genres).
- `POST /recommend` takes about 0.12-0.17 s for a 500-event history.
- Tests cover cold start, session adaptation changing the list on a skip streak, the ~15%
  exploration share, request validation (422), statelessness (no files written), all
  endpoints, OpenAPI docs and the extra-layer logic.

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
