# R076 video: a risky pull request gets reviewed before merge

`r076-ops-agent-code-risk.mp4` is a 66.6-second, 16:9 (1920x1080, 30 fps) silent video for customer presentations. It shows how AWS Ops Agent code change risk analysis reviews a pull request against the AWS account it will deploy to, and posts its findings as inline comments before anyone merges. The example is this demo's potion shop: a pull request that adds `dynamodb:*` on `*` and deletes the error alarm.

| Time | Scene | Section |
|---|---|---|
| 0:00.0 to 0:02.6 | Opening: the re:Invent wordmark turns into re:Cap | |
| 0:02.6 to 0:06.8 | Title card: "Code change risk analysis", "Flags risky changes before merge" | Feature |
| 0:06.8 to 0:15.8 | A quick Friday pull request opens every table and drops an alarm; findings arrive as comments on the pull request | Why it matters |
| 0:15.8 to 0:26.8 | It reviews every pull request: a loop of three cycles (pull request opened, new push, new push), each one reviewed, labelled as an illustration with no figures | How it works |
| 0:26.8 to 0:37.8 | It checks the account behind the code: alarms, IAM and resource settings, read-only | How it works |
| 0:37.8 to 0:49.3 | Findings land on the changed lines; a required status check with a BLOCK result stops the merge (comment wording is an illustration) | How it works |
| 0:49.3 to 0:58.8 | What the demo is built to show: risky pull request, then the fix reviewed again on the same pull request; no additional cost through 2 Feb 2027 | Result |
| 0:58.8 to 1:06.6 | Closing card: "Try it in the re:Cap samples", with a QR code to this folder on GitHub | Try it |

The live pull request review has not run yet (see the status in `../README.md`), so the Result scene shows what the demo is designed to show and says so. The review comment text in the video is an illustration; real findings are worded by the agent and vary.

Each text stays on screen at least 0.5 s plus 0.3 s per word after it has fully appeared. All reading text is 28 px or larger. Every name, number and command comes from `../README.md`, `../demo-script.md` and `../pr-changes/`. The video does not run the demo. The commands to run it are in `../README.md`.

## Format

Same layout as the other re:Cap demo videos: black opening with the wordmark, dark purple-and-orange background, header with the AWS logo, a chapter label (`AWS OPS AGENT / <section>`), a segmented progress bar (one segment per scene, 7 in total) and the re:Invent mark, then a rounded panel with a framed visual on the left and text on the right. `DESIGN.md` is the AWS Official style guide plus a table of where the reference format overrides it.

## Fonts

All text is set in Amazon Ember Display (Heavy for headlines, the wordmark and the chapter label; Regular for subtitles; Light for the header mark) and Amazon Ember Mono Regular (tags, code). The font files are not in this repo. Put these four files from the AWS brand kit in `assets/fonts/` before rendering, or the text falls back to a generic font:

* `AmazonEmberDisplay_Lt.woff2`
* `AmazonEmberDisplay_Rg.woff2`
* `AmazonEmberDisplay_He.woff2`
* `AmazonEmberMono_Rg.woff2`

## Re-render

Node.js 22 or later:

```bash
npx --yes hyperframes@0.10.60 check
npx --yes hyperframes@0.10.60 render --fps 30 --output r076-ops-agent-code-risk.mp4
```

Sources: `index.html` mounts one scene per file in `compositions/` (`open`, `chrome`, `title`, `hook`, `pr`, `ctx`, `find`, `result`, `land`). `chrome` draws the background, header and progress bar for the whole video. `assets/aws-logo.svg` is the AWS logo; the QR code in `compositions/land.html` is inline SVG, generated offline.

## Sources

Read 2026-12-22:

* [AWS Ops Agent code change risk analysis is now generally available](https://aws.amazon.com/about-aws/whats-new/2026/12/ops-agent-code-change-analysis/) (What's New, 2 Dec 2026): generally available ("Available now"), and available at no additional cost through 2 February 2027.
* [Reviewing code changes](https://docs.aws.amazon.com/devopsagent/latest/userguide/code-change-risk-analysis-reviewing-code-changes.html): reviews trigger on a new pull request and on new pushes, findings are inline comments, the `aws-devops-agent/code-change-risk-analysis` status fails only on BLOCK, automatic reviews only on private repos, read-only production context (alarms, resource configuration, topology).
* [AWS DevOps Agent pricing](https://aws.amazon.com/devops-agent/pricing/): pay per agent-second; checked, the video quotes no per-review rate.
