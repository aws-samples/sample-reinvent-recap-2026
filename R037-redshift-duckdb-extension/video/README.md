# R037 video: join a Redshift table with a CSV on your laptop

`r037-redshift-duckdb-extension.mp4` is a 66.5-second, 16:9 (1920x1080, 30 fps) silent video for customer presentations. It opens with the re:Invent wordmark turning into re:Cap, then shows, in order:

| Time (s) | Scene |
|---|---|
| 0.0 - 2.6 | Opening: re:Invent turns into re:Cap |
| 2.6 - 6.8 | Title: "Redshift extension for DuckDB", open source |
| 6.8 - 16.2 | Why it matters: sales sit in the warehouse, targets sit in a file on a laptop; join them in one query |
| 16.2 - 27.2 | How it works 1: install and attach from DuckDB, signing in with IAM (no database password) |
| 27.2 - 38.2 | How it works 2: `redshift_query` runs on Redshift and returns only the answer rows; three successive queries are shown as an ILLUSTRATION with no figures |
| 38.2 - 49.7 | How it works 3: one statement joins the result with a CSV file and writes Parquet |
| 49.7 - 58.7 | Result: 24 rows in the Redshift table, 4 rows sent to the laptop; LATAM at 93.3% of target; Parquet totals match Redshift; the extension is free and you pay for Redshift compute |
| 58.7 - 66.5 | Try it: "Try it in the re:Cap samples", repo, demo folder, QR code |

The numbers come from `../README.md` (real run, 7 Dec 2026). The video does not run the demo.

## Format

16:9, 1920x1080, 30 fps, no audio. Same layout as the other re:Cap videos: black opening, dark purple-and-orange background, header with the AWS logo, chapter label, segmented progress bar (7 segments) and the re:Invent mark. `DESIGN.md` is the AWS Official style guide plus the table of reference-format overrides.

## Fonts

The font files are not in this repo because their license does not allow redistribution. Put these four files from the AWS brand kit in `assets/fonts/` before rendering, or the text falls back to a generic font:

* `AmazonEmberDisplay_Lt.woff2`
* `AmazonEmberDisplay_Rg.woff2`
* `AmazonEmberDisplay_He.woff2`
* `AmazonEmberMono_Rg.woff2`

## Re-render

Node.js 22 or later:

```bash
npx --yes hyperframes@0.10.60 check
npx --yes hyperframes@0.10.60 render --fps 30 --output r037-redshift-duckdb-extension.mp4
```

The QR code in `compositions/land.html` is inline SVG, generated offline, and points to the demo folder on GitHub.

## Sources

Read on 2026-12-22.

* Launch and status (generally available, Apache 2.0, DuckDB v2.0.1): https://aws.amazon.com/about-aws/whats-new/2026/12/amazon-redshift-duckdb-extension/
* How it works (query runs on Redshift, results return as DuckDB tables): https://docs.aws.amazon.com/redshift/latest/mgmt/duckdb-redshift-extension.html
* Installing: https://docs.aws.amazon.com/redshift/latest/mgmt/duckdb-redshift-install.html
* Cost ("The extension is free and open source under the Apache 2.0 license. You pay only for the queries that run on Amazon Redshift, billed as standard Redshift compute."): https://aws.amazon.com/redshift/faqs/
* Redshift Serverless billing: https://aws.amazon.com/redshift/pricing/
