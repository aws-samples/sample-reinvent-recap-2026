# R040 video: an open-weight model fixes a failing test

`r040-amazon-ergo-model.mp4` is a 66.5-second, 16:9 (1920x1080, 30 fps) silent video for customer presentations. It opens with the re:Invent wordmark turning into re:Cap, then shows Amazon Ergo, an open-weight model for coding agents on Amazon Bedrock: why a routine test fix is worth handing to an agent, how the agent calls Ergo through the Converse API with three tools, how the tool-use loop runs until the model stops, what open weights let you do, and the one-character fix a passing run of this demo shows, checked by pytest. Every name and result comes from `../README.md` and `../demo-script.md`; the video does not run the demo, and the commands to run it are in `../README.md`.

## Scenes

| Time (s) | Scene | Shows |
|---|---|---|
| 0.0 to 2.6 | Opening | The re:Invent wordmark turns into re:Cap |
| 2.6 to 6.8 | Feature | "Amazon Ergo", a model for coding agents, chip "OPEN WEIGHTS" |
| 6.8 to 16.0 | Why it matters | One failing test blocks a merge; hand the routine fix to an agent and review the diff |
| 16.0 to 27.0 | How it works | One Converse request: the model ID `us.amazon.ergo-1.0`, the task, three tools |
| 27.0 to 38.5 | How it works | The tool-use loop: `read_file`, `run_tests`, `write_file`, `run_tests`, then `stopReason: end_turn` |
| 38.5 to 49.5 | How it works | Open weights: call it on Amazon Bedrock, fine-tune it on Amazon SageMaker AI, or run it on your own hardware |
| 49.5 to 58.7 | Result | `> 10` becomes `>= 10`: 1 failed, 2 passed becomes 3 passed with the tests untouched; US profile price per million tokens |
| 58.7 to 66.5 | Try it | "Available now", the repo, this folder, the AWS logo and a QR code to this folder on GitHub |

Each text stays on screen at least 0.5 s plus 0.3 s per word after it has fully appeared. All reading text is 28 px or larger.

## Format

The layout follows the re:Invent recap reference video: black opening with the wordmark, dark purple-and-orange background, header with the AWS logo, a chapter label (`AMAZON BEDROCK / <section>`), a segmented progress bar (one segment per scene after the opening, 7 in total) and the re:Invent mark, then a rounded panel with a framed visual on the left and text on the right. `DESIGN.md` is the AWS Official style guide plus a table of where the reference format overrides it.

## Fonts

All text is set in Amazon Ember Display (Heavy for headlines, the wordmark and the chapter label; Regular for subtitles; Light for the header mark) and Amazon Ember Mono Regular (tags, code). The font files are not in this repo because their license does not allow redistribution. Put these four files from the AWS brand kit in `assets/fonts/` before rendering, or the text falls back to a generic font:

* `AmazonEmberDisplay_Lt.woff2`
* `AmazonEmberDisplay_Rg.woff2`
* `AmazonEmberDisplay_He.woff2`
* `AmazonEmberMono_Rg.woff2`

## Re-render

Node.js 22 or later:

```bash
npx --yes hyperframes@0.10.60 check
npx --yes hyperframes@0.10.60 render --fps 30 --output r040-amazon-ergo-model.mp4
```

Sources: `index.html` mounts one scene per file in `compositions/` (`open`, `chrome`, `title`, `hook`, `api`, `loop`, `weights`, `click`, `land`). `chrome` draws the background, header and progress bar for the whole video. `assets/aws-logo.svg` is the AWS logo; the QR code in `compositions/land.html` is inline SVG, generated offline.

## Sources

Read on 2026-12-22.

* Status (generally available): [Amazon Ergo open weight foundation model is now available on Amazon Bedrock](https://aws.amazon.com/about-aws/whats-new/2026/11/amazon-ergo-open-weight-foundation-model-amazon-bedrock/) (What's New) and [AWS builds for more ambitious agents](https://aws.amazon.com/blogs/aws/aws-builds-for-more-ambitious-agents/) (AWS News Blog)
* Price, US cross-Region profile, $1.10 per million input tokens and $3.30 per million output tokens: [Amazon Ergo-1.0 model card](https://docs.aws.amazon.com/bedrock/latest/userguide/model-card-amazon-ergo-1-0.html) and [Amazon Ergo pricing](https://aws.amazon.com/products/ergo/pricing/)
* Open weights, fine-tuning on Amazon SageMaker AI, running on your own hardware: [Amazon Ergo-1.0 model card](https://docs.aws.amazon.com/bedrock/latest/userguide/model-card-amazon-ergo-1-0.html) and the What's New post above
* Demo mechanism and result: `../README.md`, `../demo-script.md`
