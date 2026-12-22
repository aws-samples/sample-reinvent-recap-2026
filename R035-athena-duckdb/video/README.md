# R035 video: one query, two engines on Amazon Athena

`r035-athena-duckdb.mp4` is a 55-second, 16:9 (1920x1080, 30 fps) silent video for customer presentations. It opens with the re:Invent wordmark turning into re:Cap, then shows, in order:

1. Title card: "DuckDB on Amazon Athena", with the chip "IN PREVIEW".
2. Why it matters: a dashboard that runs the same summary query again and again. Two successive runs (run 1 and run 2 from the README table) grow as stacked bars per engine, 4.3 s then 3.3 s on engine version 3 and 2.2 s then 2.2 s on DuckDB, followed by the value of picking the engine that fits the job on the same data.
3. How it works, in two scenes: the engine is chosen for a whole workgroup (`SelectedEngineVersion`), or for one query with `--engine-version DuckDB`.
4. Result from run 2 of this demo's real run (20 million rows, 330 MB of Parquet): 3.3 s on Athena engine version 3 and 2.2 s on DuckDB (run 2 total time), the same bytes scanned, the same result checksum. Cost: the demo run is under USD 0.05, and DuckDB queries are billed per millisecond of compute.
5. Closing card: "Try it in the re:Cap samples", with a QR code to this folder on GitHub. The commands to run the demo are in `../README.md`.

| Scene | Start (s) | Length (s) |
|---|---|---|
| Opening | 0 | 2.6 |
| Title | 2.6 | 4.2 |
| Why it matters | 6.8 | 10.0 |
| How it works: workgroup | 16.8 | 11.0 |
| How it works: one query | 27.8 | 11.0 |
| Result | 38.8 | 9.0 |
| Try it | 47.8 | 7.8 |

Each text stays on screen at least 0.5 s plus 0.3 s per word after it has fully appeared. All reading text is 28 px or larger. Times in the result card come from one run on one dataset and vary with your data and query. The video does not run the demo.

## Format

Same format as the other re:Cap videos: black opening, dark purple-and-orange background, header with the AWS logo, chapter label (`AMAZON ATHENA / <section>`), a segmented progress bar (one segment per scene, 6 in total) and the re:Invent mark, then a rounded panel with a framed visual on the left and text on the right. `DESIGN.md` is the AWS Official style guide plus the table of reference-format overrides.

## Fonts

All text is set in Amazon Ember Display and Amazon Ember Mono Regular. The font files are not in this repo because their license does not allow redistribution. Put these four files from the AWS brand kit in `assets/fonts/` before rendering, or the text falls back to a generic font:

* `AmazonEmberDisplay_Lt.woff2`
* `AmazonEmberDisplay_Rg.woff2`
* `AmazonEmberDisplay_He.woff2`
* `AmazonEmberMono_Rg.woff2`

## Re-render

Node.js 22 or later:

```bash
npx --yes hyperframes@0.10.60 check
npx --yes hyperframes@0.10.60 render --fps 30 --output r035-athena-duckdb.mp4
```

Sources: `index.html` mounts one scene per file in `compositions/` (`open`, `chrome`, `title`, `hook`, `pick`, `over`, `click`, `land`). `chrome` draws the background, header and progress bar. The QR code in `compositions/land.html` is inline SVG, generated offline.

## Sources

Read on 2026-12-22.

* Status (public preview): https://aws.amazon.com/about-aws/whats-new/2026/12/amazon-athena-now-powered-by-duckdb/
* Pricing (DuckDB billed per millisecond of compute, USD 0.35 per DPU-hour; engine version 3 USD 5 per TB scanned): https://aws.amazon.com/athena/pricing/
* Engine differences and shared Glue Data Catalog: https://aws.amazon.com/athena/faqs/
* Numbers, names and results: `../README.md`, `../demo-script.md`
