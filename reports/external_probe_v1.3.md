# External probe v1.3 — ReccoBeats + Deezer

Measurement only. No app, backend, ranker, drift schema or catalog files were changed.
Branch: `dev/v1.3-external-probe` (base: `dev/v1.1`). Seed: 42.

## Step 0 — API verification

Verified live on 2026-12-23 with the probe's HTTP client (10 s timeout):

| Service | Endpoint | Method | Status | Response fields | Notes / errors |
|---|---|---|---|---|---|
| ReccoBeats | `/v1/track?ids={spotify_id}` | GET | 200 | `content[]`: `id` (ReccoBeats UUID), `trackTitle`, `artists[{id,name,href}]`, `durationMs`, `isrc`, `ean`, `upc`, `href`, `availableCountries`, `popularity` | No API key. Multiple comma-separated ids work in one lookup. |
| ReccoBeats | `/v1/track/{spotify_id}/audio-features` | GET | 404 | `{"error":"Track not found ...","status":4041}` | The path does **not** accept a Spotify id directly; it needs the ReccoBeats UUID from the lookup above. |
| ReccoBeats | `/v1/track/{reccobeats_uuid}/audio-features` | GET | 200 | `id`, `href`, `isrc`, `acousticness`, `danceability`, `energy`, `instrumentalness`, `key`, `liveness`, `loudness`, `mode`, `speechiness`, `tempo`, `valence` | No `duration_ms` in this response. Loudness in dB, tempo in BPM. |
| ReccoBeats | `/v1/analysis/audio-features` | POST multipart | 200 | `acousticness`, `danceability`, `energy`, `instrumentalness`, `liveness`, `loudness`, `speechiness`, `tempo`, `valence` | Multipart part name must be `audioFile`. Missing part returns 400 `Required part 'audioFile' is not present.` No `key`, `mode` or duration returned. About 1.1 s per 30 s preview. |
| Deezer | `/search?q=&limit=` | GET | 200 | `data[]`: `id`, `title`, `artist{id,name,...}`, `preview`, `duration`, `isrc`, `rank`, ... | `preview` is a signed CDN URL containing `exp=<unix time>` and `hmac=...` (expires). |
| Deezer | `/artist/{id}/radio?limit=100` | GET | 200 | `data[]` tracks with `preview` | No `total` field. Unknown artist returns `{"error":{"type":"DataException","message":"no data","code":800}}`. |
| Deezer | `/artist/{id}/related?limit=` | GET | 200 | `data[]` artists, `total`, `next` | No preview directly; use artist ids for `/top`. |
| Deezer | `/artist/{id}/top?limit=` | GET | 200 | `data[]` tracks with `preview`, `total`, `next` | Tracks include full `contributors` list. |

Rate limits: neither service returned rate-limit headers in the Step 0 responses. In practice ReccoBeats returned HTTP 429 `{"error":"Too many request, retry after N seconds", ...}` during continuous preview analysis (the analysis endpoint throttles independently from track lookup/features). The probe paces ReccoBeats at 1.1 s between request starts (<= 1 request/second), Deezer at 0.25 s (<= 5 requests/second), and honors the server's `retry after N seconds` value with a single retry. No API keys or accounts were used.

## Experiment A — ReccoBeats full-track features vs dataset

- Sample: 100 random catalog tracks (seed 42), queried by Spotify `track_id` via two-step lookup.
- Tracks with all 9 requested features: **63/100 (63.0%)**.
- ReccoBeats lookup misses: 37; other errors: 0. Elapsed: 72.0 s (paced at <= 1 ReccoBeats request/s).

| Feature | Coverage | Pearson r | Spearman ρ | Mean diff (API − dataset) | Dataset range (mean) | API range (mean) | Note |
|---|---:|---:|---:|---:|---|---|---|
| danceability | 63.0% (63) | 0.996 | 0.999 | 0.001 | 0.28 .. 0.97 (0.68) | 0.28 .. 0.97 (0.68) | comparable |
| energy | 63.0% (63) | 1.000 | 1.000 | -0.000 | 0.21 .. 0.98 (0.72) | 0.21 .. 0.98 (0.72) | comparable |
| loudness | 63.0% (63) | 1.000 | 1.000 | 0.00 | -15.49 .. -0.80 (-6.57) | -15.49 .. -0.80 (-6.57) | comparable |
| speechiness | 63.0% (63) | 1.000 | 1.000 | -0.000 | 0.03 .. 0.58 (0.11) | 0.03 .. 0.58 (0.11) | comparable |
| acousticness | 63.0% (63) | 1.000 | 1.000 | 0.001 | 0.00 .. 0.59 (0.13) | 0.00 .. 0.59 (0.13) | comparable |
| instrumentalness | 63.0% (63) | 1.000 | 0.999 | -0.000 | 0.00 .. 0.90 (0.15) | 0.00 .. 0.90 (0.15) | comparable |
| liveness | 63.0% (63) | 1.000 | 1.000 | -0.000 | 0.02 .. 0.67 (0.17) | 0.02 .. 0.67 (0.17) | comparable |
| valence | 63.0% (63) | 1.000 | 1.000 | 0.001 | 0.05 .. 0.96 (0.52) | 0.05 .. 0.96 (0.52) | comparable |
| tempo | 63.0% (63) | 1.000 | 1.000 | 0.04 | 73.88 .. 199.69 (121.30) | 73.90 .. 199.69 (121.35) | comparable |

Units look consistent: loudness is in dB (negative values) and tempo is BPM in both sources.

## Experiment B — ReccoBeats analysis of 30 s Deezer previews vs dataset

- Candidate tracks: first 30 tracks of the Experiment A sample.
- Deezer strict-match rate: **26/30 (86.7%)**.
- Analysis success: **26/30 (86.7% of requested; 100.0% of matched)**.
- Tracks with all 9 features: **26/30 (86.7%)**. Among matched tracks: 26/26 (100.0%).

| Timing | Seconds |
|---|---:|
| Mean per track (total) | 1.29 |
| Search | 6.27 |
| Preview download | 2.07 |
| ReccoBeats upload + analysis | 30.26 |
| Total | 38.63 |

| Feature | Coverage | Pearson r | Spearman ρ | Mean diff (API − dataset) | Dataset range (mean) | API range (mean) | Note |
|---|---:|---:|---:|---:|---|---|---|
| danceability | 86.7% (26) | 0.723 | 0.717 | 0.009 | 0.28 .. 0.88 (0.65) | 0.41 .. 0.85 (0.66) | comparable |
| energy | 86.7% (26) | 0.848 | 0.741 | -0.032 | 0.21 .. 0.97 (0.74) | 0.25 .. 0.94 (0.71) | comparable |
| loudness | 86.7% (26) | 0.778 | 0.715 | -0.35 | -15.49 .. -0.80 (-6.50) | -17.66 .. -3.46 (-6.85) | comparable |
| speechiness | 86.7% (26) | 0.470 | 0.757 | -0.009 | 0.03 .. 0.58 (0.11) | 0.03 .. 0.25 (0.11) | weak correlation |
| acousticness | 86.7% (26) | 0.806 | 0.862 | 0.074 | 0.00 .. 0.57 (0.12) | 0.00 .. 0.54 (0.19) | comparable |
| instrumentalness | 86.7% (26) | 0.772 | 0.786 | -0.040 | 0.00 .. 0.89 (0.16) | 0.00 .. 0.87 (0.12) | comparable |
| liveness | 86.7% (26) | 0.717 | 0.453 | -0.040 | 0.06 .. 0.67 (0.18) | 0.10 .. 0.22 (0.14) | comparable |
| valence | 86.7% (26) | 0.637 | 0.612 | 0.005 | 0.19 .. 0.94 (0.50) | 0.19 .. 0.87 (0.50) | comparable |
| tempo | 86.7% (26) | 0.160 | 0.234 | -1.70 | 73.88 .. 199.69 (124.42) | 89.72 .. 160.73 (122.71) | weak correlation |

Unmatched catalog tracks on Deezer (strict matcher):

- 5o Clock — Jonny Joel
- Don't Wanna Love You — Shanice
- Maschine — The Cratez
- Lume — AWASAKI

Note: timings include rate-limit pacing (ReccoBeats 1.1 s between request starts plus server-directed retry backoff, Deezer 4 requests/s).

## Experiment C — Candidate generation for 5 external seeds

| Genre | Seed | Artist | Deezer artist id | Radio items | Unique candidates | With preview | Selected | Analyzed OK | Search (s) | Candidates (s) | Download (s) | Analysis (s) | Total (s) |
|---|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| pop | Blinding Lights | The Weeknd | 4050205 | 100 | 100 | 100 | 30 | 30 | 0.17 | 0.44 | 7.82 | 51.71 | 60.16 |
| rock | Bohemian Rhapsody | Queen | 412 | 100 | 100 | 100 | 30 | 30 | 0.31 | 0.65 | 9.18 | 50.37 | 60.54 |
| rap | Sicko Mode | Travis Scott | 4495513 | 100 | 100 | 100 | 30 | 30 | 0.36 | 0.41 | 8.65 | 50.02 | 59.46 |
| latin | Despacito | Luis Fonsi | 6707 | 100 | 100 | 100 | 30 | 30 | 0.33 | 0.29 | 12.08 | 47.90 | 60.61 |
| edm | Titanium | David Guetta | 542 | 100 | 100 | 100 | 30 | 30 | 0.34 | 0.42 | 10.62 | 48.24 | 59.65 |

Fallback to `/related` + `/top` was not needed: radio returned at least 30 preview-bearing candidates for every seed.
Timings include rate-limit pacing for the API calls.

## Experiment D — Cosine sanity check

Skipped: Experiment A and/or B did not meet the Pearson 0.8 + coverage 90% usability gate.

## Decision

| Criterion | Threshold | Result | Verdict |
|---|---|---|---|
| A Pearson r — energy | >= 0.80 | 1.000 | PASS |
| A Pearson r — danceability | >= 0.80 | 0.996 | PASS |
| A Pearson r — valence | >= 0.80 | 1.000 | PASS |
| B Pearson r — energy | >= 0.80 | 0.848 | PASS |
| B Pearson r — danceability | >= 0.80 | 0.723 | FAIL |
| B Pearson r — valence | >= 0.80 | 0.637 | FAIL |
| A coverage (all 9 features) | >= 90% | 63.0% | FAIL |
| B coverage (all 9 features) | >= 90% | 86.7% | FAIL |
| Analysis time for 30 candidates | < 60 s | worst seed 51.71 s (all seeds: 51.71, 50.37, 50.02, 47.90, 48.24) | PASS |

**Direct use is NOT recommended:** at least one threshold failed. Recommend the hybrid fallback: artist match in catalog first, then genre-based light ranker.

Experiment D was skipped because A and B did not look usable (B failed the Pearson threshold for danceability and valence, and both A and B failed the 90% coverage threshold).

### Limitations

- Preview URLs from Deezer are signed and expire (`exp=` in the URL); they cannot be stored or reused later.
- ReccoBeats requires two calls per catalog track (Spotify id -> ReccoBeats UUID -> audio features), exposes no rate-limit headers, and 37% of the random catalog sample was missing from its lookup. The analysis endpoint throttles independently and returned HTTP 429 under continuous traffic; the single retry honors the server's `retry after N seconds` value.
- Preview analysis returns only 9 audio features (no `key`, `mode` or duration), and external tracks have no release year, popularity, genre or subgenre in the catalog layout; Experiment D uses neutral placeholders for those columns.
- 30-second previews are not full songs; differences can be larger for tracks with intros, outros or dynamic structure.
- Small samples (100 tracks for A, 30 for B, 5 seeds x 30 for C) and one network run; timings and correlations will vary with network conditions and API availability.
- Strict title/artist matching can miss tracks due to remasters, featured artists or localized titles; the catalog also contains playlist-specific metadata not present on Deezer.
