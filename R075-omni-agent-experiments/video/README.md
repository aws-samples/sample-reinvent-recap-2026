# R075 video: a pass/fail gate for your agent

`r075-omni-agent-experiments.mp4` is a 67-second, 16:9 (1920x1080, 30 fps) silent video for customer presentations. It opens with the re:Invent wordmark turning into re:Cap, then shows CloudWatch Omni agent experiments acting as a release gate: a support bot's prompt is trimmed to save tokens, the bot still sounds friendly but stops giving facts, and the experiment turns that into a failed verdict and exit code 1, with every broken case named. Every number and name comes from `../README.md`, `../demo-script.md` and the demo's dataset and rule files. The video does not run the demo.

## Scenes

| Time | Section | What it shows |
|---|---|---|
| 0.0 to 2.6 s | Opening | The re:Invent wordmark turns into re:Cap |
| 2.6 to 7.0 s | Feature | "Agent experiments": pass or fail for your agent, before it ships |
| 7.0 to 16.4 s | Why it matters | A trimmed prompt: the bot still sounds friendly, every check passes, the price is gone. Wrong answers should stop before release |
| 16.4 to 27.4 s | How it works | The dataset (10 questions with expected answers) and the rule (a case passes at 0.8, the run at 90%) |
| 27.4 to 38.4 s | How it works | The agent's traces go to CloudWatch and an Amazon Bedrock AgentCore evaluator (`Builtin.Correctness`) scores each answer |
| 38.4 to 49.9 s | How it works | Three successive runs, each compared with the last passing run: run 1 and run 2 (good prompt) pass with exit 0, run 3 (trimmed prompt) fails with exit 1 and names the regressed cases |
| 49.9 to 58.9 s | Result | 10/10 passed with the good prompt (exit 0), 0/10 with the trimmed prompt (exit 1), from the run verified in us-west-2 on 8 December 2026 |
| 58.9 to 66.7 s | Try it | "Try it in the re:Cap samples", this folder's name and a QR code to it on GitHub |

Each text stays on screen at least 0.5 s plus 0.3 s per word after it has fully appeared. All reading text is 28 px or larger. The commands to run the demo are in `../README.md`.

## Format

The layout follows the re:Invent recap reference video: black opening with the wordmark, dark purple-and-orange background, header with the AWS logo, a chapter label (`AMAZON CLOUDWATCH OMNI / <section>`), a segmented progress bar (one segment per scene, 7 in total) and the re:Invent mark, then a rounded panel with a framed visual on the left and text on the right. It leaves out the speaker badge, the bottom caption bar and the voice label. `DESIGN.md` is the AWS Official style guide plus a table of where the reference format overrides it.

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
npx --yes hyperframes@0.10.60 render --fps 30 --output r075-omni-agent-experiments.mp4
```

Sources: `index.html` mounts one scene per file in `compositions/` (`open`, `chrome`, `title`, `hook`, `cases`, `score`, `gate`, `click`, `land`). `chrome` draws the background, header and progress bar for the whole video. `assets/aws-logo.svg` is the AWS logo; the QR code in `compositions/land.html` is inline SVG, generated offline.

## Sources

Read 2026-12-22:

* [Amazon CloudWatch Omni now includes agent experiments, agent cost, and SLOs](https://aws.amazon.com/about-aws/whats-new/2026/12/cloudwatch-omni-agent-observability-v2/) (What's New, 1 December 2026): agent experiments are launched; only agent cost is marked as preview. Basis for "Available now".
* [Experiments](https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/omni-agents-experiments.html) (Amazon CloudWatch User Guide): runs, rules, control runs, verdicts and exit codes.
* AWS agent toolkit skill `aws-observability`, `references/cloudwatch-omni/experiments.md`: rules, `regressedCases`, control runs and CI exit codes.
