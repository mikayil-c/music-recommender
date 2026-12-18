# Evaluation v1.0 - context-aware ranker with extra layers

- Random seed: 42
- Users evaluated: 50 (sampled from 200)
- Train fraction: 0.80
- Events: 355,007 train, 91,384 test
- Queries: 1,559
- Mean relevant tracks per query: 7.18
- Relevant tracks across queries: 11,200
- Catalog size: 26,227 tracks

## Protocol

- The split is per user and by calendar day: the first 80% of each user's active days are training data, the last 20% are test data. The split is never random.
- One query is made at the start of every time bucket of every test day (05:00 morning, 12:00 afternoon, 17:00 evening, 22:00 night, local time). The night bucket runs from 22:00 to 05:00 across midnight.
- Relevant tracks are the distinct tracks the user completed (completion_ratio >= 0.8) inside that bucket.
- Only events strictly before the query time are used, and tracks played in the previous 24 hours are excluded from the candidates.
- Queries without a relevant track are skipped because recall is undefined.

## Models

- **Random** (a): uniform sample of catalog tracks without replacement.
- **Popularity** (b): tracks ordered by `track_popularity` (ties by `track_id`).
- **Taste** (c): stage 1 candidate generation only. A decayed taste vector is built from the user's events (positive half-life 30 days, negative 10 days), split into 1-3 K-means profiles, searched with numpy cosine similarity, filtered by the 24-hour replay window and the 30-day dislike window, and ranked by best profile similarity. No context and no ranker.
- **Full** (d): the same stage 1 candidates, re-ranked by the LightGBM classifier using context, user, track, session and taste-profile features.
- **Full + layers**: the same full ranking with the exploration layer applied (15% of slots rounded, seed 42): trailing slots are replaced with popularity-weighted random tracks outside the user's top 3 genres. Session adaptation is inactive at a fresh query because no session is active, and cold start is not reached because the evaluated users have long histories.
- **Light ablation**: the same ranker trained without the five context features (`hour_sin`, `hour_cos`, `weekday`, `is_weekend`, `time_bucket`).
- **Strict ablation**: the same ranker trained without these 14 time/bucket features: `hour_sin`, `hour_cos`, `weekday`, `is_weekend`, `time_bucket`, `track_bucket_completion_rate`, `bucket_energy_mean`, `bucket_valence_mean`, `bucket_danceability_mean`, `bucket_acousticness_mean`, `energy_diff`, `valence_diff`, `danceability_diff`, `acousticness_diff` (20 features left).

## Results

Hits are the absolute numbers of relevant tracks found across all queries; the same queries are used for every model.

| Model | Recall@10 | Recall@20 | NDCG@10 | NDCG@20 | Hits@10 | Hits@20 |
|---|---|---|---|---|---|---|
| Random | 0.0002 | 0.0006 | 0.0002 | 0.0004 | 4 | 8 |
| Popularity | 0.0002 | 0.0011 | 0.0004 | 0.0006 | 4 | 9 |
| Taste | 0.0022 | 0.0038 | 0.0020 | 0.0025 | 25 | 44 |
| Full | 0.0043 | 0.0080 | 0.0047 | 0.0060 | 48 | 90 |
| Full + layers | 0.0043 | 0.0064 | 0.0047 | 0.0053 | 48 | 73 |
| Light ablation | 0.0043 | 0.0075 | 0.0045 | 0.0058 | 47 | 91 |
| Strict ablation | 0.0033 | 0.0054 | 0.0036 | 0.0043 | 38 | 67 |

## Completion prediction (AUC)

| Model | AUC | Test events |
|---|---|---|
| Full | 0.6959 | 91,384 |
| Light ablation | 0.6961 | 91,384 |
| Strict ablation | 0.6586 | 91,384 |

## Context ablation

Positive values mean the full model is better. Deltas are (full - ablation).

| Metric | Light delta | Strict delta |
|---|---|---|
| recall@10 | -0.0000 | +0.0011 |
| recall@20 | +0.0005 | +0.0026 |
| ndcg@10 | +0.0002 | +0.0011 |
| ndcg@20 | +0.0002 | +0.0016 |
| AUC | -0.0002 | +0.0373 |

## Hidden-taste check

- Users checked: 20
- Top-20 recommendations checked (Full): 12,380
- Share in the user's true favorite genres (Full): 0.9873
- Top-20 recommendations checked (Full + layers): 12,380
- Share in the user's true favorite genres (Full + layers): 0.8648

## Ranker

- Training rows: 355,007 events
- Training positive rate: 0.4934
- Features: 34 full, 29 light ablation, 20 strict ablation

## Plots

![Ranking quality by model](eval_v1.0_ranking.png)

![Completion prediction AUC](eval_v1.0_auc.png)
