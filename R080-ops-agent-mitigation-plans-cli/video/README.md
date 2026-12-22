# R080 CLI video: approve each fix, stage by stage

`r080-ops-agent-mitigation-plans-cli.mp4` is a 65-second, 16:9 (1920x1080, 30 fps) silent video for customer presentations. It opens with the re:Invent wordmark turning into re:Cap. Then it shows the problem: orders pile up in a dead-letter queue (DLQ) after a bad config change, and the alarm fires. Next it shows how AWS Ops Agent directed mitigation plans work. The agent finds the root cause and writes a three-stage plan, and the stages complete one after another. A change the agent does not make becomes a manual step, and the redrive waits for a single-use approval. The change runs under a scoped elevated role, and AWS CloudTrail names the approval. The video ends with the demo's real result and a QR code to this folder.

## Scenes

| Time | Scene | Section |
|---|---|---|
| 0.0-2.6 s | re:Invent turns into re:Cap | Opening |
| 2.6-6.6 s | "Directed mitigation plans" | Feature |
| 6.6-15.6 s | Orders pile up in the DLQ, the alarm fires at 2 AM; approve the fix instead of writing it | Why it matters |
| 15.6-26.6 s | Root cause from the alarm, metrics, logs and CloudTrail, then 3 stages that complete one after another (stage counter fills 1, 2, 3) | How it works |
| 26.6-37.6 s | Stage 1 is a manual step with the command; stage 2 is an approval request for one operation on two queues | How it works |
| 37.6-48.6 s | Elevated role as the ceiling, a session scoped to one operation, the CloudTrail entry with the source identity | How it works |
| 48.6-57.6 s | Real run, us-east-1, 8 December 2026: 12 orders in the DLQ go to 0; USD 0.0083 per agent-second; this run 527 s, about USD 4.37 | Result |
| 57.6-65.4 s | Try it in the re:Cap samples, QR code to this folder | Try it |

Every number and name comes from `../README.md` and `../demo-script.md`. The video does not run the demo. The commands to run it are in `../README.md`.

## Format

The format matches the R106 video: a black opening with the wordmark, a dark purple-and-orange background, a header with the AWS logo, a chapter label (`AWS OPS AGENT / <section>`), a segmented progress bar (one segment per scene, 7 in total) and the re:Invent mark. Scenes use a rounded panel with a framed visual on the left and text on the right. All reading text is 28 px or larger, and each line stays on screen for at least its reading floor (0.5 s plus 0.3 s per word). `DESIGN.md` is the AWS Official style guide plus the table of reference-format overrides.

## Fonts

All text is set in Amazon Ember Display (Heavy, Regular, Light) and Amazon Ember Mono Regular. The font files are not in this repo. Put these four files from the AWS brand kit in `assets/fonts/` before rendering, or the text falls back to a generic font:

* `AmazonEmberDisplay_Lt.woff2`
* `AmazonEmberDisplay_Rg.woff2`
* `AmazonEmberDisplay_He.woff2`
* `AmazonEmberMono_Rg.woff2`

## Re-render

Node.js 22 or later:

```bash
npx --yes hyperframes@0.10.60 check
npx --yes hyperframes@0.10.60 render --fps 30 --output r080-ops-agent-mitigation-plans-cli.mp4
```

`index.html` mounts one scene per file in `compositions/` (`open`, `chrome`, `title`, `hook`, `plan`, `approve`, `audit`, `click`, `land`). `chrome` draws the background, header and progress bar for the whole video. `assets/aws-logo.svg` is the AWS logo. The QR code in `compositions/land.html` is inline SVG, generated offline.

## Sources

Read on 2026-12-22:

* [AWS Ops Agent adds directed mitigation plans (What's New, 2 December 2026)](https://aws.amazon.com/about-aws/whats-new/2026/12/aws-ops-agent-directed-mitigation-plans/): the feature, approval before actions run, no preview label
* [AWS DevOps Agent is now generally available (What's New)](https://aws.amazon.com/about-aws/whats-new/2026/03/aws-devops-agent-generally-available/): service status
* [Release history](https://docs.aws.amazon.com/devopsagent/latest/userguide/whats-new.html): "Run mitigation plans in chat", one stage at a time, approval before each stage, the elevated role
* [Working with directed actions](https://docs.aws.amazon.com/devopsagent/latest/userguide/working-with-devops-agent-working-with-directed-actions.html): approvals, the elevated role, CloudTrail source identity
* [Pricing](https://aws.amazon.com/devops-agent/pricing/): USD 0.0083 per agent-second, billed only while the agent works
