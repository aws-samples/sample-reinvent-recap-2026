# R080 video: approve each fix, stage by stage

`r080-ops-agent-mitigation-plans.mp4` is a 67-second, 16:9 (1920x1080, 30 fps) silent video for customer presentations. It opens with the re:Invent wordmark turning into re:Cap, then shows, in order:

1. Title card (2.6 to 7.0 s): "Directed mitigation plans", new in AWS Ops Agent.
2. Why it matters (7.0 to 16.6 s): at 3 a.m. a bad config change (`RECIPE_VERSION=v3-untested`) makes every order fail. The orders land in the dead-letter queue (DLQ) and the alarm fires. The value: faster fixes, and the agent runs only the steps you allow.
3. How it works, one idea per scene:
   * The plan (16.6 to 27.6 s): the agent finds the root cause and writes a plan of two stages. A short loop runs both stages in turn: Allowed, check first, change, check result, and a counter goes from 0 to 2 of 2.
   * The manual step (27.6 to 38.6 s): the agent's role cannot change the Lambda consumer, so it hands you the AWS Command Line Interface (CLI) command and you mark it done.
   * The approval (38.6 to 50.1 s): nothing runs until you click Allow. The agent moves the 5 failed orders back from the DLQ with a role limited to this one queue, and checks the result.
4. Result (50.1 to 59.1 s), from this demo's run on real AWS in us-west-2: 5 orders in the DLQ after the fault, 0 after the approved plan. The agent is billed per agent-second ($0.0083), about $5 of agent time per run.
5. Try it (59.1 to 66.9 s): "Try it in the re:Cap samples", with a QR code to this folder on GitHub. The commands to run the demo are in `../README.md`.

Each text stays on screen at least 0.5 s plus 0.3 s per word after it has fully appeared. All reading text is 28 px or larger.

Every number and command comes from `../README.md` and `../demo-script.md`. The video does not run the demo.

## Format

The layout follows the re:Invent recap reference video: black opening with the wordmark, dark purple-and-orange background, header with the AWS logo, a chapter label (`AWS OPS AGENT / <section>`), a segmented progress bar (one segment per scene, 7 in total) and the re:Invent mark, then a rounded panel with a framed visual on the left and text on the right. It leaves out the speaker badge, the bottom caption bar and the voice label. `DESIGN.md` is the AWS Official style guide plus a table of where the reference format overrides it.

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
npx --yes hyperframes@0.10.60 render --fps 30 --output r080-ops-agent-mitigation-plans.mp4
```

Sources: `index.html` mounts one scene per file in `compositions/` (`open`, `chrome`, `title`, `hook`, `plan`, `manual`, `allow`, `click`, `land`). `chrome` draws the background, header and progress bar for the whole video. `assets/aws-logo.svg` is the AWS logo; the QR code in `compositions/land.html` is inline SVG, generated offline.

## Sources

Read on 2026-12-22:

* [AWS Ops Agent adds directed mitigation plans to speed up incident response](https://aws.amazon.com/about-aws/whats-new/2026/12/aws-ops-agent-directed-mitigation-plans/) (What's New, posted Dec 2, 2026): the feature and its "Available now" status.
* [AWS DevOps Agent is now generally available](https://aws.amazon.com/about-aws/whats-new/2026/03/aws-devops-agent-generally-available/) (What's New): the service is generally available.
* [AWS Ops Agent release history](https://docs.aws.amazon.com/devopsagent/latest/userguide/whats-new.html): AWS DevOps Agent is now AWS Ops Agent (December 2, 2026).
* [AWS DevOps Agent pricing](https://aws.amazon.com/devops-agent/pricing/): $0.0083 per agent-second, billed per second.
* [Running a mitigation plan](https://docs.aws.amazon.com/devopsagent/latest/userguide/mitigation-plans-running-a-mitigation-plan.html): one stage at a time, pre-validation checks, changes, verification checks.
* [Working with directed actions](https://docs.aws.amazon.com/devopsagent/latest/userguide/working-with-devops-agent-working-with-directed-actions.html): per-action approval, credentials scoped to the approved operation and resource, CloudTrail attribution to the approving operator.
