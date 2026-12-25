# Similar-track validation v1.4

Measurement only. No app, backend, ranker, catalog or drift files are
changed by this experiment. The script is `experiments/similar_validate.py`.
Random seed: 42. Sample target: 100 strict Deezer matches.

## Method

- Randomly permute the catalog with seed 42 and scan tracks in that order.
- Strict-match each track on Deezer using the v1.3 `is_preview_match` helper
  and cached JSON under `data/probe_cache/` where present.
- Reuse cached ReccoBeats analysis JSON under `data/probe_cache/` when
  present; otherwise download the 30 s Deezer preview to a temporary file,
  upload it to ReccoBeats (`audioFile` multipart), and delete the file
  immediately.
- Build the 9 preview audio features with the same transforms as
  `ml/preprocess.py` (bounded/skew compression, `2*x-1`; loudness and tempo
  clipped StandardScaler values divided by 3).
- For each seed, rank every other catalog track by weighted cosine similarity
  to (a) the seed's true catalog audio vector and (b) the seed's preview
  analysis vector, excluding the seed itself, and take top 20.
- Variants:
  - **V1**: all 9 features, equal weights.
  - **V2**: 6 features (energy, acousticness, loudness, instrumentalness,
    danceability, valence), equal weights.
  - **V3**: 6 features, weighted 1.0 for energy/acousticness/instrumentalness/
    loudness and 0.5 for danceability/valence.
  - **V4**: V3 + soft `+0.10` genre boost when candidate genre equals the
    seed's true mapped catalog genre (applied to both true and preview
    rankings so the boost itself is controlled).
- **Overlap@20** = mean intersection size of the true top 20 and preview
  top 20 divided by 20.
- **Same-genre share** = fraction of a top 20 list in the seed's true genre.
- **Random baselines** are analytic uniform-random expectations excluding the
  seed: random overlap@20 = `20 / (N - 1)` and random same-genre share =
  `(genre_count - 1) / (N - 1)`, averaged over the same seeds.

## Sample

- Catalog tracks: 26,227.
- Attempts: 112; strict Deezer matches: 100 (89.29%); analyzed with all 9 features: 100 (100.00% of matches).
- Unmatched: 12; matched but analysis failed: 0.
- Temporary audio files written/deleted: 0/0.
- Sampling + analysis elapsed: 0.1 s.

Genre distribution of the analyzed sample:

| Genre | Tracks |
| ----- | -----: |
| edm   |     13 |
| latin |     15 |
| pop   |     18 |
| r&b   |     15 |
| rap   |     24 |
| rock  |     15 |

## First 50 (variant selection)

| Variant | Definition                                       | Seeds | Overlap@20 (tracks / share) | Same-genre share (preview top 20) | Same-genre share (true top 20) | Random overlap@20 | Random same-genre share |
| ------- | ------------------------------------------------ | ----: | --------------------------- | --------------------------------: | -----------------------------: | ----------------: | ----------------------: |
| V1      | All 9 features, equal weights                    |    50 | 0.40 / 20 (2.00%)           |                            35.00% |                         39.50% |             0.08% |                  16.98% |
| V2      | 6 features, equal weights                        |    50 | 0.48 / 20 (2.40%)           |                            31.00% |                         34.40% |             0.08% |                  16.98% |
| V3      | 6 features, weighted (1.0 reliable / 0.5 medium) |    50 | 0.42 / 20 (2.10%)           |                            31.00% |                         34.70% |             0.08% |                  16.98% |
| V4      | V3 + soft genre +0.10                            |    50 | 1.16 / 20 (5.80%)           |                            98.90% |                         99.30% |             0.08% |                  16.98% |

Selection rule: highest first-half overlap@20, tie-break same-genre share.
**Selected variant: V4** (V3 + soft genre +0.10).

## Other 50 (confirmation)

| Variant | Definition                                       | Seeds | Overlap@20 (tracks / share) | Same-genre share (preview top 20) | Same-genre share (true top 20) | Random overlap@20 | Random same-genre share |
| ------- | ------------------------------------------------ | ----: | --------------------------- | --------------------------------: | -----------------------------: | ----------------: | ----------------------: |
| V1      | All 9 features, equal weights                    |    50 | 0.64 / 20 (3.20%)           |                            29.70% |                         33.40% |             0.08% |                  16.91% |
| V2      | 6 features, equal weights                        |    50 | 0.44 / 20 (2.20%)           |                            28.60% |                         30.00% |             0.08% |                  16.91% |
| V3      | 6 features, weighted (1.0 reliable / 0.5 medium) |    50 | 0.40 / 20 (2.00%)           |                            28.60% |                         29.00% |             0.08% |                  16.91% |
| V4      | V3 + soft genre +0.10                            |    50 | 1.72 / 20 (8.60%)           |                            98.80% |                         97.80% |             0.08% |                  16.91% |

Selected variant V4 on the confirmation half: mean overlap@20 1.72 / 20 (8.60%), same-genre share 98.80%; rank 1 of 4 by overlap@20. The first-half choice remains the top-overlap variant on the second half.

## Combined (descriptive only)

| Variant | Definition                                       | Seeds | Overlap@20 (tracks / share) | Same-genre share (preview top 20) | Same-genre share (true top 20) | Random overlap@20 | Random same-genre share |
| ------- | ------------------------------------------------ | ----: | --------------------------- | --------------------------------: | -----------------------------: | ----------------: | ----------------------: |
| V1      | All 9 features, equal weights                    |   100 | 0.52 / 20 (2.60%)           |                            32.35% |                         36.45% |             0.08% |                  16.94% |
| V2      | 6 features, equal weights                        |   100 | 0.46 / 20 (2.30%)           |                            29.80% |                         32.20% |             0.08% |                  16.94% |
| V3      | 6 features, weighted (1.0 reliable / 0.5 medium) |   100 | 0.41 / 20 (2.05%)           |                            29.80% |                         31.85% |             0.08% |                  16.94% |
| V4      | V3 + soft genre +0.10                            |   100 | 1.44 / 20 (7.20%)           |                            98.85% |                         98.55% |             0.08% |                  16.94% |

## Caveats

- Small sample: 50 seeds per half (100 total) and only 20 items
  per ranking list; differences of a few percentage points are noisy.
- **Only Deezer MP3 previews were used.** All sampled tracks were
  strict-matched on Deezer and analyzed from Deezer preview URLs (signed
  MP3 streams); no iTunes m4a previews were tested, so this validation
  does not measure iTunes m4a preview quality or behavior.
- The sample is restricted to catalog tracks with a strict Deezer match and
  successful preview analysis, so it may differ from the full catalog or from
  external tracks that lack a preview.
- Deezer previews are signed and expire; the probe refreshes the search once
  when a preview download fails. Preview URLs are not stored.
- Preview analysis has only 9 features (no key, mode or duration) and previews
  are 30 s excerpts, so true vs preview vectors differ for structural reasons.
- V4 uses the seed's true mapped genre, which the app only has when the
  external provider supplies `primaryGenreName` (iTunes); Deezer seeds fall
  back to audio-only V3 behavior (or `genre_only` if analysis fails).
- With the `+0.10` boost, V4's top 20 is almost entirely the seed's genre
  (about 99% same-genre share). Its higher overlap partly reflects two lists
  collapsing onto the same genre rather than fine-grained audio agreement;
  audio-only variants have much lower overlap (about 2-3%).
- One network run with ReccoBeats and Deezer rate limits; results can vary
  with service availability and catalog/sample randomness.
