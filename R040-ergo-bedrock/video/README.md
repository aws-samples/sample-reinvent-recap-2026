# R040 video: Amazon Ergo fixes a failing test

`r040-ergo-bedrock.mp4` is a 65.8-second, 16:9 (1920x1080, 30 fps) silent video for customer presentations. It opens with the re:Invent wordmark turning into re:Cap, then shows:

| Time (s) | Scene | Content |
|---|---|---|
| 0.0 to 2.6 | Opening | re:Invent becomes re:Cap |
| 2.6 to 6.8 | Feature | Amazon Ergo, a coding model with open weights, now on Amazon Bedrock |
| 6.8 to 16.0 | Why it matters | A test turns red and someone has to find out why. A model drafts the fix, and teams review it |
| 16.0 to 27.0 | How it works 1 | Ergo gets three tools (`read_file`, `write_file`, `run_tests`) through the Converse API |
| 27.0 to 38.0 | How it works 2 | The tool layer enforces the rules: temporary copy, test files and outside paths refused |
| 38.0 to 49.0 | How it works 3 | The loop ends at `end_turn` or after 12 turns, then the script runs pytest itself. Five turns grow a token bar (marked ILLUSTRATION, no figures) |
| 49.0 to 58.0 | Result | What the demo is designed to show: 1 failing test becomes 0 (`1 failed, 2 passed` to `3 passed`), with the US profile token prices and "no AWS resources created" |
| 58.0 to 65.8 | Try it | "Available now", the repo, the demo folder, and a QR code to this folder on GitHub |

The Result scene shows the designed outcome, not a recorded run: the demo README has no measured result and labels its sample output as not recorded. Every name and number comes from `../README.md` and `../demo-script.md`. The video does not run the demo.

## Format

Same layout as the R106 video: black opening, dark purple-and-orange background, header with the AWS logo, chapter label (`AMAZON BEDROCK / <section>`), segmented progress bar (7 scenes) and the re:Invent mark, then a rounded panel with a framed visual on the left and text on the right. All reading text is 28 px or larger. `DESIGN.md` is the AWS Official style guide plus the table of where the reference format overrides it.

## Fonts

Text is set in Amazon Ember Display and Amazon Ember Mono. The font files are not in this repo because their license does not allow redistribution. Put these four files from the AWS brand kit in `assets/fonts/` before rendering, or the text falls back to a generic font:

* `AmazonEmberDisplay_Lt.woff2`
* `AmazonEmberDisplay_Rg.woff2`
* `AmazonEmberDisplay_He.woff2`
* `AmazonEmberMono_Rg.woff2`

## Re-render

Node.js 22 or later:

```bash
npx --yes hyperframes@0.10.60 check
npx --yes hyperframes@0.10.60 render --fps 30 --output r040-ergo-bedrock.mp4
```

`index.html` mounts one scene per file in `compositions/` (`open`, `chrome`, `title`, `hook`, `loop`, `rules`, `proof`, `click`, `land`). `chrome` draws the background, header and progress bar. `assets/aws-logo.svg` is the AWS logo; the QR code in `compositions/land.html` is inline SVG, generated offline.

## Sources

Read 2026-12-22 through the AWS agent toolkit (AWS Knowledge MCP server):

* Status (available, with IP indemnity for generally available Amazon models including Ergo): https://aws.amazon.com/about-aws/whats-new/2026/11/amazon-ergo-open-weight-foundation-model-amazon-bedrock/
* Prices (US cross-Region inference, Standard: US$1.10 input, US$3.30 output per million tokens): https://aws.amazon.com/products/ergo/pricing/
* Product page: https://aws.amazon.com/products/ergo/
* Skill `amazon-bedrock` (points to https://aws.amazon.com/bedrock/pricing/ for Bedrock prices); skill `aws-billing-and-cost-management` (no Ergo-specific content).
* Mechanism, tools, rules and the "no AWS resources" statement: `../README.md` and `../demo-script.md`.
