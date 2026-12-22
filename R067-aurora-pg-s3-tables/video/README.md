# R067 video: Aurora PostgreSQL rows, queryable in Athena minutes later

`r067-aurora-pg-s3-tables.mp4` is a 64-second, 16:9 (1920x1080, 30 fps) silent video for customer presentations. It opens with the re:Invent wordmark turning into re:Cap, then shows, in order:

1. Title card: "Aurora PostgreSQL to S3 Tables", with the IN PREVIEW chip.
2. Why it matters: a dashboard that is a day old because the nightly export has not run, and the plain benefit (fresh data, no pipeline to build).
3. How it works, three scenes: one integration links an Aurora PostgreSQL cluster to an Amazon S3 table bucket; changes follow within minutes into an Apache Iceberg table (a short loop of three inserts, marked ILLUSTRATION, no figures); data rules leave the `ssn` column out.
4. Result: what the demo is built to show (3 rows in Athena, then 4 after the live insert of row 1001, no `ssn` column). The Athena steps have not been run live yet (see `../README.md`), so the card says "built to show". The first sync of 433 s is measured, from `../README.md`. Cost: ongoing replication is not charged during the preview.
5. Closing card: "Try it in the re:Cap samples", with a QR code to this folder on GitHub. The commands are in `../README.md`.

Every text stays on screen at least 0.5 s plus 0.3 s per word after it has fully appeared. All reading text is 28 px or larger. Numbers and names come from `../README.md` and `../demo-script.md`. The video does not run the demo.

## Format

Follows the re:Invent recap reference format: black opening, dark purple-and-orange background, header with the AWS logo, chapter label (`AMAZON AURORA / <section>`), a segmented progress bar (7 segments) and the re:Invent mark, then a rounded panel with a framed visual on the left and text on the right. `DESIGN.md` is the AWS Official style guide plus a table of the reference-format overrides.

## Fonts

Amazon Ember Display (Heavy, Regular, Light) and Amazon Ember Mono Regular. The font files are not in this repo because their license does not allow redistribution. Put these four files from the AWS brand kit in `assets/fonts/` before rendering, or the text falls back to a generic font:

* `AmazonEmberDisplay_Lt.woff2`
* `AmazonEmberDisplay_Rg.woff2`
* `AmazonEmberDisplay_He.woff2`
* `AmazonEmberMono_Rg.woff2`

## Re-render

Node.js 22 or later:

```bash
npx --yes hyperframes@0.10.60 check
npx --yes hyperframes@0.10.60 render --fps 30 --output r067-aurora-pg-s3-tables.mp4
```

Sources: `index.html` mounts one scene per file in `compositions/` (`open`, `chrome`, `title`, `hook`, `one`, `chg`, `rules`, `result`, `land`). `assets/aws-logo.svg` is the AWS logo; the QR code in `compositions/land.html` is inline SVG, generated offline.

## Sources

Read 2026-12-22.

* Status (preview, Aurora PostgreSQL 16.4+, 17.4+, 18.3+): https://aws.amazon.com/about-aws/whats-new/2026/12/aurora-postgresql-s3-tables-preview/
* How it works (initial sync, then continuous inserts, updates, deletes and schema changes; column-level filters; Athena and other Iceberg engines): https://docs.aws.amazon.com/AmazonRDS/latest/AuroraUserGuide/s3tables-integration.html
* Cost (no charge for ongoing replication during the preview; standard rates for the initial export, Aurora I/O and storage, and S3 Tables storage and compaction): https://docs.aws.amazon.com/AmazonRDS/latest/AuroraUserGuide/s3tables-integration.html (Pricing) and https://aws.amazon.com/rds/aurora/faqs/
* Checked against the agent toolkit skill `aws-billing-and-cost-management` (pricing lookups go through the Price List API; the video states no price figure).
