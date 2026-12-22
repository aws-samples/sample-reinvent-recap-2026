# R064 video: a branch takes the migration, the parent stays the same

`r064-aurora-pg-branching.mp4` is a 67-second, 16:9 (1920x1080, 30 fps) silent video for customer presentations. It opens with the re:Invent wordmark turning into re:Cap, then shows database branching for Amazon Aurora PostgreSQL (in preview): one shared test database makes every risky change wait, while a branch gives each pull request its own writable copy of production data. It explains how a branch works (copy-on-write pages, its own serverless compute and endpoint, one child level and a required time to live), shows the result of this demo's real run (200,000 rows rewritten on the branch, the parent's 200,000 rows and schema unchanged, the branch ready in 97 to 102 seconds), and ends on a card with a QR code to this folder.

## Scenes

| Time | Scene | File |
|---|---|---|
| 0.0 to 2.6 s | Opening: re:Invent turns into re:Cap | `compositions/open.html` |
| 2.6 to 6.8 s | Feature: "Database branching", IN PREVIEW | `compositions/title.html` |
| 6.8 to 15.8 s | Why it matters: three pull requests take turns on one shared test database (a loop marked ILLUSTRATION), then each gets its own copy | `compositions/hook.html` |
| 15.8 to 26.8 s | How it works: a branch copies nothing up front (copy-on-write) | `compositions/cow.html` |
| 26.8 to 38.3 s | How it works: break the branch, the parent stays the same | `compositions/brk.html` |
| 38.3 to 49.8 s | How it works: branch the branch, let it expire (time to live) | `compositions/nest.html` |
| 49.8 to 58.8 s | Result: 200,000 rows rewritten on the branch, 200,000 unchanged on the parent; no extra charge for branching | `compositions/click.html` |
| 58.8 to 66.6 s | Try it: closing card with the QR code | `compositions/land.html` |

`compositions/chrome.html` draws the background, the header (AWS logo, `AMAZON AURORA / <section>` label, re:Invent mark) and the progress bar for the whole video. Each text stays on screen at least 0.5 s plus 0.3 s per word after it has fully appeared. All reading text is 28 px or larger.

Every number comes from `../README.md` and `../demo-script.md`. The video does not run the demo; the commands to run it are in `../README.md`.

## Format

16:9, 1920x1080, 30 fps, no audio. The layout follows the re:Invent recap reference format; `DESIGN.md` is the AWS Official style guide plus a table of where that format overrides it.

## Fonts

All text is set in Amazon Ember Display (Heavy, Regular, Light) and Amazon Ember Mono Regular. The font files are not in this repo because their license does not allow redistribution. Put these four files from the AWS brand kit in `assets/fonts/` before rendering, or the text falls back to a generic font:

* `AmazonEmberDisplay_Lt.woff2`
* `AmazonEmberDisplay_Rg.woff2`
* `AmazonEmberDisplay_He.woff2`
* `AmazonEmberMono_Rg.woff2`

## Re-render

Node.js 22 or later:

```bash
npx --yes hyperframes@0.10.60 check
npx --yes hyperframes@0.10.60 render --fps 30 --output r064-aurora-pg-branching.mp4
```

`assets/aws-logo.svg` is the AWS logo; the QR code in `compositions/land.html` is inline SVG, generated offline. It opens https://github.com/aws-samples/sample-reinvent-recap-2026/tree/main/R064-aurora-pg-branching.

## Sources

Read on 2026-12-22:

* [Announcing database branching for Amazon Aurora PostgreSQL (Preview)](https://aws.amazon.com/about-aws/whats-new/2026/12/aurora-postgresql-branching-preview/): preview status, Regions, "no additional charge for branching", you pay for the branches' serverless compute and the data changed in them.
* [How database branches work](https://docs.aws.amazon.com/AmazonRDS/latest/AuroraUserGuide/aurora-branching-how-it-works.html): copy-on-write storage, serverless compute, dedicated endpoint, required time to live, one child level.
