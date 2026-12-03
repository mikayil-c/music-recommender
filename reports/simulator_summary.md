# Simulator summary

- Users: 200
- Events: 446,391
- Date range: 2026-09-01 to 2026-11-30
- Events per user: min 1740, median 2207, max 2794
- Overall completion rate: 0.493
- Random seed: 42

## Completion rate by time bucket

| Bucket | Completion rate |
|---|---|
| morning | 0.484 |
| afternoon | 0.500 |
| evening | 0.494 |
| night | 0.498 |

## Completion rate by archetype and time bucket

| Archetype | morning | afternoon | evening | night |
|---|---|---|---|---|
| A | 0.527 | 0.512 | 0.399 | 0.432 |
| B | 0.418 | 0.504 | 0.530 | 0.497 |
| C | 0.496 | 0.491 | 0.499 | 0.497 |
| D | 0.426 | 0.484 | 0.499 | 0.513 |

Archetype A peaks in the morning and drops in the evening; archetype B does the opposite, which confirms that the simulated users react to their time-of-day targets.

## Actions

| Action | Events | Share |
|---|---|---|
| dislike | 1020 | 0.002 |
| like | 2962 | 0.007 |
| play | 216117 | 0.484 |
| replay | 1040 | 0.002 |
| skip | 225252 | 0.505 |

## Sources

| Source | Events | Share |
|---|---|---|
| library | 133649 | 0.299 |
| recommendation | 223398 | 0.500 |
| search | 89344 | 0.200 |

## Archetype counts

| Archetype | Users |
|---|---|
| A | 47 |
| B | 52 |
| C | 51 |
| D | 50 |
