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

## Full pipeline at a glance

From a clean clone after placing the dataset:

```bash
python ml/preprocess.py
python ml/simulator.py
python ml/recommender.py
python ml/evaluate.py
uvicorn backend.main:app --reload --host 127.0.0.1 --port 8000
```

In a second terminal, with an Android emulator running:

```bash
cd mobile
flutter pub get
flutter run
```

Checks:

```bash
pytest
cd mobile && flutter test && flutter analyze
```

## Architecture and data flow

```mermaid
flowchart LR
    subgraph Device["User device - Flutter app (mobile/)"]
        Screens["Screens: Home, Search, Library, Now Playing, Settings"]
        Player["Audio player (player.dart)"]
        Preview["Preview resolver (preview.dart)"]
        DB[("drift SQLite: listen_events, liked_tracks, settings, cached_recommendations")]
        Screens --> Player
        Player --> Preview
        Player -->|"records listening event"| DB
        DB -->|"last 500 events, now, session, genres"| Screens
        DB -->|"offline cache"| Screens
    end

    Apple["Apple iTunes Search API + CDN"]

    Preview -->|"track title + artist only"| Apple
    Apple -->|"previewUrl, artworkUrl100"| Preview
    Player -->|"streams 30-second preview"| Apple

    subgraph Server["Stateless FastAPI backend (backend/main.py)"]
        API["GET /health, /tracks/search, /tracks/:id, /tracks/:id/similar; POST /recommend, /similar/external"]
        Rec["ml/recommender.py: taste profiles, LightGBM ranker, session adaptation, exploration, cold start"]
        API --> Rec
    end

    Data[("Read-only artifacts: tracks.parquet, track_vectors.npy, track_index.json, ranker.joblib, scaler.joblib")]

    Screens -->|"POST /recommend with transient payload"| API
    API -->|"recommendations; events discarded"| Screens
    Data -->|"loaded once at startup"| API
```

**Where user data lives.** Listening events, liked tracks, settings (backend URL, favorite
genres, local user id) and cached recommendations are written only to the
on-device SQLite database (`mobile/lib/db.dart`). The app has no account system, no cloud
sync and no server-side database. On each Home refresh it sends `now`, `session_id`,
`favorite_genres` and the last 500 events as the request body of `POST /recommend`; Search
and track/browse lookups send only a query string or track id. The backend builds the user
profile in memory for that single request, returns recommendations and discards the
events. It never logs, caches or writes request data to disk (covered by
`test_backend_is_stateless_and_writes_no_files`); the only files it reads are the read-only
model artifacts in `data/`. To play a catalog track, the app separately sends only the song
title and artist to Apple's iTunes Search API. Search also sends the query to the iTunes
Search API (with Deezer Search as a fallback) to find tracks outside the catalog. Catalog
results stay in "In catalog" and external results are always shown separately in "Outside
catalog" — matching title/artist entries are not hidden or merged. External results can be
previewed but stay out of listening history, likes and recommendations. If a Deezer preview
fails to load, the app requests that track by id from
`GET https://api.deezer.com/track/{id}` for a fresh preview URL and retries once; if that
still fails, playback shows an error. No user id, listening history, liked tracks or
settings are sent to Apple or Deezer. Preview URLs stay in memory for the app session and
audio is streamed from the provider's CDN - nothing is downloaded to or stored on the
device. The "More like this" flow for external tracks is the one extra case that sends
the seed track's **preview URL** and metadata (`title`, `artist`, optional
`primary_genre`) together with the normal recommendation context (`now`, `session_id`,
last 500 events, `favorite_genres`) to the stateless backend at `POST /similar/external`.
The backend downloads the preview audio into memory only, forwards the bytes to
ReccoBeats for analysis, and drops the audio and features at the end of the request; it
never stores audio and never logs preview URLs or audio bytes. The local development
server uses plain HTTP and open CORS - put it behind HTTPS and restrict origins before
exposing it outside local development.

## Design decisions

- **Why two stages.** Stage 1 narrows the 26k-track catalog to about 200 candidates with
  cosine similarity over interpretable audio/genre vectors. Stage 2 runs the LightGBM
  ranker only on those candidates, so a request stays fast while the ranker can use rich
  context features. Scoring the whole catalog with the ranker on every request would be
  slower and would waste model capacity on clearly irrelevant tracks.
- **Why time decay.** Taste is not static: a like from months ago should matter less than
  a like from last week, and a bad skip should fade faster than a positive signal.
  Positive weights use a 30-day half-life and negative weights a 10-day half-life, so the
  profile follows recent behaviour without overreacting to one bad session.
- **Why per-time-bucket skip statistics.** Skipping a calm track in the morning does not
  mean the user dislikes it at night. Early skips (first 5 s) are stored per
  (user, track, time bucket), and the ranker also sees per-bucket completion rates and
  context means, so a skip teaches the model about that context instead of globally
  down-ranking the track.
- **Why a stateless backend.** All history lives in the device's SQLite database; each
  `/recommend` request carries the last 500 events and the server rebuilds the profile in
  memory for that request only. This keeps deployment simple (no database, no accounts,
  no cleanup jobs) and leaves the server nothing to leak or lose. The cost is a larger
  request payload and repeated feature computation per request, which the measured
  ~170 ms latency covers for local/demo use.
- **Why external tracks are preview-only.** Tracks found through external search have no
  catalog audio features, so the recommender cannot score or recall them reliably. They
  can be searched and played for convenience, but are not stored as listening events or
  likes and never enter the recommendation pipeline. External search results are shown in
  their own "Outside catalog" section without deduplicating them against catalog results.
- **Why simulated data.** The Kaggle dataset has no listening history, so the project
  ships a simulator with hidden personas, time-of-day targets and realistic
  completion/skip behaviour. This makes the whole pipeline reproducible end to end, but
  every quality metric measures how well the model learns the simulator's rules, not
  real-world listening behaviour.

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

Loads `data/tracks.parquet`, `data/track_vectors.npy`, `data/track_index.json`,
`data/ranker.joblib` and `data/scaler.joblib` read-only at startup. Endpoints:

- `GET /health` -> `{"status": "ok", "model_version": "v1.0"}`
- `GET /tracks/search?q=&limit=20` -> case-insensitive substring match on track name or artist, ordered by popularity
- `GET /tracks/{track_id}` -> track metadata
- `GET /tracks/{track_id}/similar?limit=10` -> cosine nearest tracks
- `POST /recommend` -> stateless recommendations from the request's `now`, `session_id`, last up to 500 events, `favorite_genres`, `limit` and optional `seed`; responds with `model_version` and `{track_id, track_name, track_artist, playlist_genre, score, explore}` items
- `POST /similar/external` -> stateless catalog recommendations similar to one external preview (`title`, `artist`, optional `primary_genre`, `preview_url` plus the normal recommendation context); responds with `model_version`, `mode` (`audio` or `genre_only`) and up to 20 catalog recommendations

CORS is enabled for local development, requests are validated with pydantic (bad input returns
422), and interactive docs are at `http://127.0.0.1:8000/docs`. The server never stores or
logs request events; `/recommend` returns in about 0.17 seconds for a 500-event history
on the development laptop (`reports/perf_v0.9.md`).

## Evaluation (v0.6, final report v1.0)

```bash
python ml/evaluate.py
```

Requires the preprocessing, simulator and ranker outputs. Uses seed `42` and writes the
final `reports/eval_v1.0.json` and `reports/eval_v1.0.md`, plus
`reports/eval_v1.0_ranking.png` (Recall@20 and NDCG@20 per model) and
`reports/eval_v1.0_auc.png` (completion-prediction AUC). Previous reports (`eval_v0.3`
to `eval_v0.6`) are kept.

v0.9 also records a performance check in `reports/perf_v0.9.md`.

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
schema), `liked_tracks`, `settings` (favorite genres, backend URL, local user id; the
legacy speed multiplier column stays unused) and `cached_recommendations` (offline
fallback).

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

### Audio previews (v1.1)

Playback uses real **30-second song previews** instead of a timer. When the user opens a
track from Home, Search or Library, the app makes one lookup request to the Apple iTunes
Search API (`GET https://itunes.apple.com/search` with `term`, `media=music`,
`entity=song`, `limit=10`, `country=US`, 8-second timeout). Only the song title and artist
(normalized into the search term) are sent; no user id, history or settings leave the
device for this lookup. The first accepted result supplies `previewUrl` (30 s m4a) and
`artworkUrl100`; the URL is kept only in an in-memory `Map<trackId, PreviewInfo>` for the
app session and is never persisted. `just_audio` streams the audio directly from Apple's
CDN: nothing is downloaded to disk or stored, and there is no prefetching, bulk lookup,
queue, seek, autoplay or background playback. Lookups happen only when the user opens a
track, because the iTunes Search API allows roughly 20 calls per minute.

Matching is strict, with no guessing. Titles are lowercased, text inside `(...)` and
`[...]` is removed, everything from ` - ` onward is cut, everything from
`feat.`/`feat`/`ft.` onward is cut, punctuation is removed and whitespace is collapsed.
Artists are lowercased, stripped of punctuation and whitespace-collapsed. A result is
accepted only if it has a non-empty `previewUrl`, its normalized title equals the track's
normalized title and one normalized artist string contains the other; the first accepted
result wins, otherwise the track is unavailable. On a sample of 100 random tracks from
`tracks.parquet` (seed 42) queried with 3.5 s pauses, **84/100 (84.0%) matched**.
Unmatched tracks show "Preview not available for this track" and write no listening
event; network/API errors show a short error message and also write no event.

In `listen_events`, `duration_ms` is now the preview length reported by the player
(30000 ms fallback), not the catalog full-song duration returned by the backend.
`listened_ms` is the playback position in ms clamped to `[0, duration_ms]`, `started_at`
is the moment the player first reaches the playing state, natural completion records
`play` with `completion_ratio` 1.0, and the pause button pauses audio without writing an
event. Skipping, liking, disliking, replaying and app lifecycle
paused/hidden/detached follow the same event rules as before (app pause saves one
partial-listen event).

Limitations: previews are 30 seconds, not full songs; availability depends on Apple's
catalog and the strict matcher (about 84% on the sampled catalog), so older, regional or
non-mainstream tracks may be unavailable, and playback requires an internet connection.
Audio is Android-only and is not cached for offline playback. The iTunes Search API and
previews are provided under Apple's terms; review Apple's terms of service before any
public release or distribution of the app.

### Similar external tracks (v1.4)

On Now Playing, an external track shows a **More like this** button. Tapping it calls the
stateless `POST /similar/external` endpoint with the external seed's `title`, `artist`,
optional `primary_genre` (iTunes `primaryGenreName` mapped to the six catalog genres;
unknown or Deezer tracks send none) and `preview_url`, plus the same user/context fields
as `/recommend`. The button is disabled with a spinner while the request runs, duplicate
result track ids are removed, errors show a Retry action, and tapping a result plays that
normal catalog track through the usual preview/event flow. The external seed itself
still writes no listening event and is never added to likes or history.

How the backend ranks matches (`backend/external_similar.py` + `ml/recommender.py`):

- **Feature subset and why.** Energy, acousticness, loudness and instrumentalness are
  treated as reliable preview features (weight `1.0`); danceability and valence are medium
  features (weight `0.5`). Tempo, liveness and speechiness are excluded because the v1.3
  probe showed weaker preview-vs-catalog agreement (e.g. tempo Pearson r 0.16,
  speechiness 0.47) and 30-second clips make them noisy.
- **Similarity.** The preview features are transformed exactly like `ml/preprocess.py`
  (bounded/skew compression and the saved `data/scaler.joblib`), multiplied by
  `sqrt(weight)` and L2-normalized. The top 200 catalog candidates come from weighted
  cosine similarity over the same six sub-vector columns, plus a soft `+0.10` boost when
  the candidate's `playlist_genre` matches the mapped external genre. Genre is never a
  hard filter. The existing context-aware ranker then re-ranks those candidates for the
  user/context and returns up to 20 catalog-only tracks with `mode: "audio"`.
- **`genre_only` fallback.** If preview download or ReccoBeats analysis fails or times
  out (or ReccoBeats still returns 429 after one honor-`Retry-After` retry capped at 5 s),
  and a mapped genre exists, the backend instead takes catalog tracks of that genre
  ordered by popularity (top 200), applies the same context ranker, and returns
  `mode: "genre_only"`. The app shows **"Approximate result (genre only)"** under the
  results. If there is no audio vector and no mapped genre, the endpoint returns a clear
  `422` error instead of a 500.
- **SSRF-safe preview download.** `preview_url` must be HTTPS on the default port with
  no userinfo (`https://good.host@evil.com` is rejected), the host must be exactly
  `audio-ssl.itunes.apple.com` or match the Deezer preview pattern
  `^cdn[a-z0-9-]*-preview[a-z0-9-]*\.dzcdn\.net$` (live hosts observed in v1.3/v1.4 were
  `audio-ssl.itunes.apple.com` and `cdnt-preview.dzcdn.net`), redirects are rejected, the
  request times out after 8 s, the body is capped at 3 MB, and `Content-Type` must start
  with `audio/`. Invalid URLs or responses return `422` before any analysis.
- **Privacy and storage.** Preview URLs and user context go to the backend only for that
  request. Audio is downloaded into memory (never written to disk by the backend), sent
  to ReccoBeats as multipart `audioFile`, and discarded when the request ends. The backend
  never logs preview URLs or audio bytes, and no server-side events or profile changes are
  written. The app sends no new data to Apple/Deezer for this flow beyond the preview
  playback that already streams the seed preview.
- **Validation.** `experiments/similar_validate.py` samples 100 catalog tracks (seed 42)
  that strict-match on Deezer, analyzes their previews, and compares true-vector vs
  preview-vector top 20 across V1-V4 on two halves; results are in
  `reports/similar_validate_v1.4.md`. Audio-only variants have low overlap with the true
  vector top 20 (about 2-3%), while V4's soft genre boost raises same-genre share to
  about 99% and overlap to about 7% overall (selected on the first half and confirmed on
  the other 50; small-sample caveat in the report).

What is in v0.7:

- Onboarding picks favorite genres and stores them locally.
- Search calls `GET /tracks/search` on the backend and plays the selected track.
- Now Playing ran the v0.7 simulated player (no audio; replaced in v1.1 by real 30-second
  previews): a timer advanced the position with a 1x, 10x or 60x speed setting; Skip,
  Like, Dislike and Replay recorded listening events with the section 6 action and
  completion-ratio rules. Events are written when the track ends, is skipped/disliked, is
  replayed, or when the app is paused/closed (partial listen saved).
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

What is in v0.9:

- Error handling and loading states are filled in across the app: a spinner on the tapped
  recommendation while its metadata loads, disabled/working buttons while onboarding,
  settings save/import/clear and recommendations run, retry buttons in Library error states,
  snackbars for failed playback/save/import/clear actions, malformed-response mapping in the
  API client, and a fallback screen if the local database cannot be opened.
- Backend input validation now also bounds id/session lengths, the search query length,
  favorite-genre count and length, and the random seed range (`422` on bad input).
- Cold-start recommendation generation was optimized after the performance check (from
  about 3 s to about 33 ms per request); 500-event `/recommend` requests stay around
  170 ms. Details in `reports/perf_v0.9.md`.
- README adds the Mermaid architecture diagram and the data-flow/privacy explanation.

What is in v1.0:

- Final evaluation report `reports/eval_v1.0.md` / `.json` with the full model comparison,
  context ablation and hidden-taste check, plus `eval_v1.0_ranking.png` and
  `eval_v1.0_auc.png`.
- A "Design decisions" section in this README covering the two-stage design, time decay,
  per-time-bucket skip statistics, the stateless backend and simulated data.
- Release cleanup: the backend reports `model_version: v1.0`, and the pipeline, backend,
  Python tests, Flutter tests and analysis were re-verified from a clean clone.

What is in v1.1:

- Replaced the simulated timer player and the 1x/10x/60x speed multiplier with real
  30-second preview playback streamed by `just_audio` (Android), with artwork, a
  "30-second preview" label, a read-only progress bar, play/pause, skip, like, dislike
  and replay on Now Playing; Home, Search and Library all start playback through the
  same flow.
- Added `lib/preview.dart` with strict title/artist normalization and matching, an
  in-memory session-only `PreviewInfo` cache, `PreviewNotFound`/`PreviewServiceError`,
  and an 8-second `dio` lookup against the iTunes Search API only when a track is opened.
- Rewrote `lib/player.dart` around the `AudioBackend` abstraction (`JustAudioBackend`
  in the app, `FakeAudioBackend` only under `test/`) with resolving/loading/paused/error
  states. `listen_events.duration_ms` is now the preview length reported by the player
  (30000 fallback); the drift schema is unchanged and the legacy settings speed column
  remains unused.
- Added normalization/matching unit tests and rewrote the player tests around the fake
  backend (completion, early/late skip, like/dislike/replay, pause, lifecycle, session
  boundary, unavailable and failed loads).
- README documents preview playback, the 84.0% measured match rate on 100 tracks and the
  preview/Apple terms limitations.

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
ml/recommender.py   taste candidates, ranker, extra layers and cold-start scan fix (v0.9)
ml/evaluate.py      time split, metrics, ablation and final report plots (v1.0)
backend/main.py     stateless FastAPI app and input validation (v1.0)
backend/external_similar.py  safe preview download + ReccoBeats analysis (v1.4)
mobile/             Flutter app (v1.0)
experiments/        v1.3/v1.4 probe and similarity validation scripts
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

### v1.4 - Similar songs for external tracks

- Added stateless `POST /similar/external` (`backend/external_similar.py`,
  `ml/recommender.py`) with strict validation, SSRF-hardened in-memory preview download,
  8 s ReccoBeats analysis with one 429 retry, weighted six-feature cosine + soft `+0.10`
  mapped-genre boost, top-200 candidates re-ranked by the existing context ranker, and
  `audio`/`genre_only` response modes.
- Now Playing shows "More like this" for external tracks with loading, deduplicated
  results, error/Retry, the "Approximate result (genre only)" hint, and result rows that
  play as normal catalog tracks; external seeds still write no events.
- Validation experiment and report in `experiments/similar_validate.py` and
  `reports/similar_validate_v1.4.md`; backend no-network tests and Flutter tests added.

### v1.1 - Real audio previews

- The app now plays real 30-second previews from the Apple iTunes Search API using
  `just_audio` on Android. Lookups use `dio` with an 8-second timeout, run only when the
  user opens a track, and cache `PreviewInfo` in memory for the session; preview URLs are
  never persisted and audio is streamed from Apple's CDN without downloading or caching
  files. Only the track title and artist are sent to Apple's search API.
- Strict matching (normalized titles must be equal; one normalized artist string must
  contain the other; non-empty `previewUrl`) matched 84/100 random catalog tracks
  (seed 42, 3.5 s between requests). Unavailable tracks and network/API errors show an
  error on Now Playing and write no listening event.
- `lib/player.dart` is rebuilt around `AudioBackend`/`JustAudioBackend` with states
  `idle, resolving, loading, playing, paused, completed, skipped, disliked, interrupted,
  error`; `FakeAudioBackend` lives only under `test/`. The simulated timer player and the
  speed multiplier were removed from logic and UI (the drift settings column is left
  unused, schema version 1 unchanged).
- Event recording uses the preview duration reported by the player (fallback 30000 ms):
  `started_at` is when playback first reaches the playing state, natural completion is
  `play` with ratio 1.0, skip/like/dislike/replay and lifecycle pause keep the same
  rules, pause writes no event, and app pause/hidden/detached saves exactly one partial
  event per track.
- Now Playing shows title, artist, genre, artwork with an error placeholder, the
  "30-second preview" label, a read-only progress bar, play/pause, skip, like, dislike,
  replay, a spinner while resolving/loading and error text; Home, Search and Library use
  the same playback flow.
- Verification: `flutter analyze` clean; `flutter test` 53 passed; `pytest` 41 passed
  (Python side unchanged).

### v1.0 - Final report assets and release

- `ml/evaluate.py` writes the final `reports/eval_v1.0.md` / `.json` plus
  `reports/eval_v1.0_ranking.png` (Recall@20 and NDCG@20 per model) and
  `reports/eval_v1.0_auc.png` (completion-prediction AUC). The metrics match v0.6
  because the model code is unchanged: Full Recall@20 0.0080 / NDCG@20 0.0060, AUC
  0.6959; Full + layers 0.0064 / 0.0053; popularity 0.0011 / 0.0006; taste-only
  0.0038 / 0.0025; strict context ablation AUC 0.6586.
- README adds the "Design decisions" section: why two stages, why time decay, why
  per-time-bucket skip statistics, why a stateless backend and why simulated data.
- Release cleanup: the backend reports `model_version: v1.0`; `pytest` 41 passed;
  `flutter test` 27 passed and `flutter analyze` is clean.
- Reproducibility check: on a fresh clone of `dev/v1.0` with only
  `data/spotify_songs.csv` copied in, the README commands recreated preprocessing,
  simulation, ranker training and the v1.0 evaluation reports (identical report and
  artifacts; 41 Python tests passed), the backend served `/health` with
  `model_version: v1.0`, and `flutter test` (27 passed) plus `flutter analyze` were
  clean.
- Tags `v0.1` to `v0.9` are on GitHub; `v1.0` is tagged and pushed after approval.

### v0.9 - Hardening, validation, performance check and documentation

- App error handling and loading states: `ApiClient` turns malformed `200` bodies and
  HTTP errors into friendly `ApiException` messages; Home shows a per-track spinner and
  blocks double taps while metadata loads; playback, onboarding, settings save, speed,
  demo import and clear-data actions catch failures and show snackbars; Library error
  views have Retry; a local database startup failure shows a fallback screen instead of
  crashing.
- Backend validation limits: ids/session ids 128 chars, search query 200 chars, up to 20
  favorite genres of 40 chars, seed in `0..2^32-1`; all invalid requests return 422.
  Tests cover each new limit.
- Performance check in `reports/perf_v0.9.md` on real artifacts: 500-event `/recommend`
  median 174.0 ms in-process (max 224.4 ms) and 172.4 ms via local uvicorn (max 193.4 ms).
  The check exposed a cold-start hotspot: `cold_start_recommendations` scanned all 26,227
  catalog rows with `tracks.iloc` even after every genre list was full (~2.8-3.4 s per
  request). It now uses the precomputed genre array and exits early (~33 ms, ~90x faster);
  cold-start output is unchanged.
- README adds a Mermaid architecture diagram, the data-flow/privacy explanation and a
  full pipeline run order. Optional item2vec embeddings were considered and deliberately
  not added in v0.9.
- Verification: `pytest` 40 passed; `flutter test` 27 passed; `flutter analyze` clean.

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

All recommendation quality numbers in later versions are measured on simulated listening
logs. They show how well the model learns the simulator's rules, not real-world listening
behaviour or real-world success. The dataset has no audio files and no real listening
history: audio features are metadata proxies. The mobile app plays real previews, but
they are only 30 seconds of each song, streamed from Apple's CDN and subject to strict
title/artist matching (84.0% match rate on 100 sampled tracks), so some tracks are
unavailable, full songs are never played, and `listen_events.duration_ms` records the
preview length rather than the catalog song duration. Audio is not cached and requires
network access; review Apple's terms before any public release. Item2vec embeddings over
real listening sessions were not added. Demo users are synthetic and the local
development backend uses plain HTTP with open CORS; use HTTPS and restricted origins
before exposing it beyond local development.
