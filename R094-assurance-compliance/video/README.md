# R094 video: compliance gaps become ranked tasks, and a fix closes one

`r094-assurance-compliance.mp4` is a 65-second, 16:9 (1920x1080, 30 fps) silent video for customer presentations. It opens with the re:Invent wordmark turning into re:Cap, then shows how AWS Assurance discovers the resources of one AWS CDK stack, checks them against three custom controls, turns each gap into a task with the fix, and closes the task after a one-line CDK fix. The demo has not run live yet, so the Result scene shows what the demo is built to show (3 open tasks, then 2 after the fix), not a measured run. Every name and number comes from `../README.md` and `../demo-script.md`; the video does not run the demo.

## Scenes

| Time (s) | Scene | Section | Shows |
|---|---|---|---|
| 0.0 to 2.6 | `open` | | The re:Invent wordmark turns into re:Cap |
| 2.6 to 6.8 | `title` | Feature | "AWS Assurance", compliance gaps ranked with steps to fix, GENERALLY AVAILABLE |
| 6.8 to 15.8 | `hook` | Why it matters | An auditor asks for proof and you spend a week on screenshots; Assurance takes the proof from your resources daily |
| 15.8 to 26.3 | `scope` | How it works | Discovery of the S3 bucket, security group and SNS topic; a project scoped to one CDK stack |
| 26.3 to 36.8 | `assess` | How it works | Three custom controls (LOG-1, NET-1, ENC-1) checked; each needs attention |
| 36.8 to 47.8 | `fix` | How it works | Each gap becomes a task; the CDK fix closes the NET-1 task; a loop of three successive assessments shows 3 open, then 2, then still 2 (the daily assessment keeps checking) |
| 47.8 to 56.8 | `click` | Result | 3 open tasks to 2 after one CDK fix; about USD 0.60 per run (6 processing units); not yet run live |
| 56.8 to 64.6 | `land` | Try it | "Try it in the re:Cap samples", the repo, `R094-assurance-compliance`, and a QR code to this folder on GitHub |

Each text stays on screen at least 0.5 s plus 0.3 s per word after it has fully appeared. All reading text is 28 px or larger.

## Format

The layout follows the re:Invent recap reference video and the R106 video: black opening with the wordmark, dark purple-and-orange background, header with the AWS logo, a chapter label (`AWS ASSURANCE / <section>`), a segmented progress bar (one segment per scene, 7 in total) and the re:Invent mark, then a rounded panel with a framed visual on the left and text on the right. `DESIGN.md` is the AWS Official style guide plus a table of where the reference format overrides it.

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
npx --yes hyperframes@0.10.60 render --fps 30 --output r094-assurance-compliance.mp4
```

Sources: `index.html` mounts one scene per file in `compositions/` (`open`, `chrome`, `title`, `hook`, `scope`, `assess`, `fix`, `click`, `land`). `chrome` draws the background, header and progress bar for the whole video. `assets/aws-logo.svg` is the AWS logo; the QR code in `compositions/land.html` is inline SVG, generated offline.

## Sources

Read on 2026-12-22:

* [Announcing AWS Assurance (What's New, 1 December 2026)](https://aws.amazon.com/about-aws/whats-new/2026/12/aws-assurance-ga/): general availability, 15+ frameworks and custom frameworks, priority-ranked findings with remediation.
* [AWS Assurance pricing](https://aws.amazon.com/assurance/pricing/): USD 0.10 per Assurance Processing Unit (APU); monthly APUs = controls x frequency x (resources / 100).
* [AWS Assurance FAQs](https://aws.amazon.com/assurance/faqs/): USD 0.10 per APU; one APU is one control assessment across 100 resources.
* [Concepts and terminology for AWS Assurance](https://docs.aws.amazon.com/assurance/latest/userguide/concepts.html): daily assessment mode is the default.
* Demo `../README.md` (Cost, Things to know) and `../demo-script.md`: 3 controls x 2 assessments x 1 batch = about 6 APUs, USD 0.60; first discovery can take up to an hour.
