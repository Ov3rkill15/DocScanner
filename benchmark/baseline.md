Commit 4f7296e, 2026-12-29

4 cores, 7 runs, 12 MP photos
| Step | Median ms | Slowest ms | Peak MB |
| --- | ---: | ---: | ---: |
| Live outline, one camera frame (480 x 640) | 4.2 | 4.7 | 5 |
| Store the working copy of a new photo | 149.8 | 151.4 | 84 |
| Find the outline of a photo | 15.6 | 17.5 | 59 |
| Preview 1280 px, other page, Original | 47.1 | 47.2 | 59 |
| Preview 1280 px, other page, MagicColor | 67.3 | 67.6 | 60 |
| Preview 1280 px, other page, ShadowRemoval | 54.5 | 56.5 | 60 |
| Preview 1280 px, other page, Grayscale | 47.7 | 47.9 | 60 |
| Preview 1280 px, other page, BwPro | 57.3 | 58.6 | 77 |
| Preview 1280 px, same page, MagicColor | 55.1 | 57.2 | 77 |
| Five filter thumbnails, other page | 14.2 | 14.6 | 79 |
| Thumbnails of 8 pages | 44.4 | 46.2 | 173 |
| Full photo to JPEG, 3400 px, Original | 299.3 | 314.4 | 179 |
| Full photo to JPEG, 3400 px, MagicColor | 474.6 | 477.5 | 218 |
| Full photo to JPEG, 3400 px, ShadowRemoval | 363.6 | 374.7 | 179 |
| Full photo to JPEG, 3400 px, Grayscale | 308.8 | 320.1 | 179 |
| Full photo to JPEG, 3400 px, BwPro | 391.2 | 398.5 | 310 |
| PDF, 4 pages, at most 2 MB, MagicColor | 194.9 | 209.7 | 185 |
  4 pages 2 MB MagicColor: 1732 KB
| PDF, 4 pages, at most 2 MB, BwPro | 144.4 | 145.2 | 239 |
  4 pages 2 MB BwPro: 1819 KB
| PDF, 4 pages, at most 8 MB, MagicColor | 2760.5 | 2772.5 | 435 |
  4 pages 8 MB MagicColor: 7780 KB
| PDF, 40 pages, at most 8 MB, MagicColor | 23464.2 | 23583.5 | 525 |
  40 pages 8 MB MagicColor: 9399 KB
| Merge 10 PDFs of 40 pages | 84.3 | 84.4 | 304 |

| People x sheets | Text known | List KB | Load ms | Save ms | Save one new person ms | Number and search ms |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| 40 x 4 | no | 70 | 2.8 | 2.7 | 7.0 | 0.5 |
| 200 x 4 | no | 356 | 8.2 | 5.7 | 20.6 | 1.5 |
| 200 x 4 | yes | 8464 | 72.6 | 91.6 | 425.6 | 3.3 |
| 1000 x 4 | yes | 42328 | 386.6 | 460.5 | 2333.1 | 11.7 |
