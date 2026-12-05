# Evaluation v0.3 - baselines

- Random seed: 42
- Users evaluated: 50 (sampled from 200)
- Train fraction: 0.80
- Events: 355,007 train, 91,384 test
- Queries: 1,559
- Mean relevant tracks per query: 7.18
- Catalog size: 26,227 tracks

## Protocol

- The split is per user and by calendar day: the first 80% of each user's active days are training data, the last 20% are test data. The split is never random.
- One query is made at the start of every time bucket of every test day (05:00 morning, 12:00 afternoon, 17:00 evening, 22:00 night, local time). The night bucket runs from 22:00 to 05:00 across midnight.
- Relevant tracks are the distinct tracks the user completed (completion_ratio >= 0.8) inside that bucket.
- Only events strictly before the query time are used, and tracks played in the previous 24 hours are excluded from the candidates.
- Queries without a relevant track are skipped because recall is undefined.

## Models

- **Random**: uniform sample of catalog tracks without replacement.
- **Popularity**: tracks ordered by `track_popularity` (ties by `track_id`).

## Results

| Model | Recall@10 | Recall@20 | NDCG@10 | NDCG@20 |
|---|---|---|---|---|
| Random | 0.0002 | 0.0006 | 0.0002 | 0.0004 |
| Popularity | 0.0002 | 0.0011 | 0.0004 | 0.0006 |
