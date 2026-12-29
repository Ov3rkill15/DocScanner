Commit 0673539, 2026-12-29

4 cores, 7 runs, 12 MP photos
| Step | Median ms | Slowest ms | Peak MB |
| --- | ---: | ---: | ---: |
| Live outline, one camera frame (480 x 640) | 4.2 | 5.0 | 5 |
| Store the working copy of a new photo | 87.9 | 90.3 | 85 |
| Find the outline of a photo | 12.3 | 14.3 | 60 |
| Preview 1280 px, other page, Original | 23.5 | 24.0 | 61 |
| Preview 1280 px, other page, MagicColor | 42.3 | 43.3 | 61 |
| Preview 1280 px, other page, ShadowRemoval | 30.2 | 30.6 | 61 |
| Preview 1280 px, other page, Grayscale | 23.1 | 23.3 | 61 |
| Preview 1280 px, other page, BwPro | 27.0 | 27.3 | 61 |
| Preview 1280 px, same page, MagicColor | 32.9 | 34.9 | 61 |
| Five filter thumbnails, other page | 10.5 | 10.8 | 61 |
| Thumbnails of 8 pages | 34.6 | 36.8 | 183 |
| Full photo to JPEG, 3400 px, Original | 150.9 | 164.0 | 193 |
| Full photo to JPEG, 3400 px, MagicColor | 284.1 | 288.8 | 194 |
| Full photo to JPEG, 3400 px, ShadowRemoval | 199.5 | 204.6 | 194 |
| Full photo to JPEG, 3400 px, Grayscale | 153.8 | 158.7 | 194 |
| Full photo to JPEG, 3400 px, BwPro | 169.1 | 170.9 | 195 |
| PDF, 4 pages, at most 2 MB, MagicColor | 139.3 | 140.5 | 161 |
  4 pages 2 MB MagicColor: 1758 KB
| PDF, 4 pages, at most 2 MB, BwPro | 82.0 | 84.1 | 161 |
  4 pages 2 MB BwPro: 1730 KB
| PDF, 4 pages, at most 8 MB, MagicColor | 1245.9 | 1246.6 | 339 |
  4 pages 8 MB MagicColor: 8149 KB
| PDF, 40 pages, at most 8 MB, MagicColor | 2163.9 | 2184.5 | 219 |
  40 pages 8 MB MagicColor: 8140 KB
| Merge 10 PDFs of 40 pages | 72.0 | 73.7 | 224 |

| People x sheets | Text known | List KB | Load ms | Save ms | Save one new person ms | Number and search ms |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| 40 x 4 | no | 136 | 4.2 | 2.4 | 1.6 | 0.9 |
| 200 x 4 | no | 456 | 9.8 | 5.9 | 1.4 | 1.7 |
| 200 x 4 | yes | 7172 | 21.3 | 39.1 | 1.8 | 2.6 |
| 1000 x 4 | yes | 34512 | 132.4 | 206.6 | 1.8 | 11.9 |
