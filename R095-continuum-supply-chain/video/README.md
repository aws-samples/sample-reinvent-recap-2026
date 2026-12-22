# R095 video: stop a package before it installs

`r095-continuum-supply-chain.mp4` is a 68-second, 16:9 (1920x1080, 30 fps) silent video for customer presentations. It shows AWS Continuum for software supply chain (preview): the open-source client `cscf` runs your usual `npm install`, asks Continuum for a verdict on every package, a custom policy blocks one harmless package with exit code 1, and an exception lets the same package install. Every number and name comes from `../README.md` and `../demo-script.md` (the real run of 7 December 2026 in us-east-1). The video does not run the demo; the commands to run it are in `../README.md`.

## Scenes

| Time | Section | Scene |
|---|---|---|
| 0:00.0 to 0:02.6 | Opening | The re:Invent wordmark turns into re:Cap |
| 0:02.6 to 0:07.0 | Feature | "Software supply chain", new in AWS Continuum, IN PREVIEW chip |
| 0:07.0 to 0:16.8 | Why it matters | You ask npm for one package and it installs 65; check each one before it lands, on laptops, in CI builds and for AI coding agents |
| 0:16.8 to 0:27.8 | How it works | npm to cscf to AWS Continuum: every download gets a verdict. A loop of three installs (laptop, CI build, AI coding agent) adds to the decision history, marked ILLUSTRATION, no figures |
| 0:27.8 to 0:39.3 | How it works | A custom policy denies `is-odd`: BLOCK, exit code 1, nothing written |
| 0:39.3 to 0:50.3 | How it works | An exception with an expiry lets `is-odd` through: exit code 0 |
| 0:50.3 to 0:59.8 | Result | exit 1 to exit 0 from the real run, 65 packages checked for express, USD 0.0004 per package check, 30-day free trial |
| 0:59.8 to 1:07.6 | Try it | "Try it in the re:Cap samples", IN PREVIEW, QR code to this folder on GitHub |

Each text stays on screen at least 0.5 s plus 0.3 s per word after it has fully appeared. All reading text is 28 px or larger.

## Format

The layout follows the re:Invent recap reference video: black opening with the wordmark, dark purple-and-orange background, header with the AWS logo, a chapter label (`AWS CONTINUUM / <section>`), a segmented progress bar (one segment per scene, 7 in total) and the re:Invent mark, then a rounded panel with a framed visual on the left and text on the right. It leaves out the speaker badge, the bottom caption bar and the voice label. `DESIGN.md` is the AWS Official style guide plus a table of where the reference format overrides it.

## Fonts

All text is set in Amazon Ember Display (Heavy for headlines, the wordmark and the chapter label; Regular for subtitles; Light for the header mark) and Amazon Ember Mono Regular (tags, terminal lines). The font files are not in this repo because their license does not allow redistribution. Put these four files from the AWS brand kit in `assets/fonts/` before rendering, or the text falls back to a generic font:

* `AmazonEmberDisplay_Lt.woff2`
* `AmazonEmberDisplay_Rg.woff2`
* `AmazonEmberDisplay_He.woff2`
* `AmazonEmberMono_Rg.woff2`

## Re-render

Node.js 22 or later:

```bash
npx --yes hyperframes@0.10.60 check
npx --yes hyperframes@0.10.60 render --fps 30 --output r095-continuum-supply-chain.mp4
```

Sources: `index.html` mounts one scene per file in `compositions/` (`open`, `chrome`, `title`, `hook`, `check`, `policy`, `allow`, `click`, `land`). `chrome` draws the background, header and progress bar for the whole video. `assets/aws-logo.svg` is the AWS logo; the QR code in `compositions/land.html` is inline SVG, generated offline.

## Sources

Read on 2026-12-22 through the AWS Knowledge MCP server:

* Status (IN PREVIEW) and Regions: [Introducing AWS Continuum for software supply chain (Preview)](https://aws.amazon.com/about-aws/whats-new/2026/12/continuum-software-supply-chain-preview/)
* Cost (USD 0.0004 per package evaluation, 30-day free trial per account): [AWS Continuum pricing](https://aws.amazon.com/continuum/pricing/), checked against the `aws-billing-and-cost-management` skill (`references/pricing-lookup.md`)
