# Performance check (v0.9)

Measured on 2026-12-17 on the development laptop (Windows, Python 3.11.9).

Setup: `backend/main.py` loaded the real artifacts (`data/tracks.parquet` with 26,227
tracks, `data/track_vectors.npy`, `data/ranker.joblib`). Each request used 500 events from
`data/sim_events.parquet` (2 simulated users, `user_000` and `user_100`), `limit=20`,
`seed=42`, `favorite_genres=["pop"]`. Each user's warmup request was excluded, then 10
requests were timed per user (20 total). Cold-start requests used 0 events and favorite
genres `["pop", "rock"]` (10 requests).

| Measurement                                             |   Median |      p95 |      Max |
| ------------------------------------------------------- | -------: | -------: | -------: |
| `POST /recommend`, 500 events, in-process TestClient    | 174.0 ms | 196.6 ms | 224.4 ms |
| `POST /recommend`, 500 events, local uvicorn            | 172.4 ms | 186.1 ms | 193.4 ms |
| `POST /recommend`, cold start (0 events), local uvicorn |  33.1 ms |        - |  35.2 ms |

Startup: 1.3 s to load the catalog, vectors, index and ranker in process; 4.8 s for a
fresh `uvicorn backend.main:app` process (including interpreter startup) until `/health`
responded.

## Finding fixed in v0.9

Before the fix, cold-start requests took 2.77-3.39 s. `cold_start_recommendations` kept
scanning all 26,227 catalog rows with single-row `tracks.iloc[row]` lookups even after
every requested genre already had its top 30 tracks. It now uses the precomputed genre
array and stops once all requested genre lists are full. In-process cold-start time
dropped to 31.8-36.8 ms (about 90x faster) and the output order is unchanged.

## Notes

- These are development-laptop measurements, not runtime guarantees.
- 500-event requests remain well below the v0.6 target of 1 second.
- The backend is stateless; no request data is written to disk.
