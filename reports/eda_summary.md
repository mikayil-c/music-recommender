# EDA summary

Clean catalog: 26,227 tracks.

## Feature distributions

| Feature          | Min      | Max      | Mean     | Std     |
| ---------------- | -------- | -------- | -------- | ------- |
| danceability     | 0.0771   | 0.9830   | 0.6537   | 0.1455  |
| energy           | 0.0002   | 1.0000   | 0.6965   | 0.1848  |
| valence          | 0.0000   | 0.9900   | 0.5063   | 0.2346  |
| speechiness      | 0.0224   | 0.9180   | 0.1087   | 0.1033  |
| acousticness     | 0.0000   | 0.9940   | 0.1808   | 0.2262  |
| instrumentalness | 0.0000   | 0.9940   | 0.0952   | 0.2377  |
| liveness         | 0.0094   | 0.9960   | 0.1912   | 0.1565  |
| tempo            | 35.4770  | 239.4400 | 121.0136 | 26.9278 |
| loudness         | -46.4480 | 1.2750   | -6.8404  | 3.0474  |
| track_popularity | 0.0000   | 100.0000 | 40.4517  | 23.2284 |

## Genre counts

| Genre | Tracks |
| ----- | ------ |
| edm   | 4631   |
| latin | 3874   |
| pop   | 4711   |
| r&b   | 4107   |
| rap   | 5132   |
| rock  | 3772   |

## Subgenre counts

| Subgenre                  | Tracks |
| ------------------------- | ------ |
| album rock                | 966    |
| big room                  | 973    |
| classic rock              | 879    |
| dance pop                 | 1230   |
| electro house             | 1374   |
| electropop                | 1094   |
| gangster rap              | 1198   |
| hard rock                 | 1022   |
| hip hop                   | 1263   |
| hip pop                   | 762    |
| indie poptimism           | 1471   |
| latin hip hop             | 1090   |
| latin pop                 | 1059   |
| neo soul                  | 1409   |
| new jack swing            | 782    |
| permanent wave            | 905    |
| pop edm                   | 895    |
| post-teen pop             | 916    |
| progressive electro house | 1389   |
| reggaeton                 | 597    |
| southern hip hop          | 1493   |
| trap                      | 1178   |
| tropical                  | 1128   |
| urban contemporary        | 1154   |

## Plots

![Feature histograms](feature_histograms.png)

![Genre counts](genre_counts.png)

![Correlation heatmap](correlation_heatmap.png)
