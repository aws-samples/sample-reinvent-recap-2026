# R061 video: Amazon EC2 X9g memory bandwidth, side by side

`r061-ec2-x9g-benchmark.mp4` is a 69-second, 16:9 (1920x1080, 30 fps) silent video for customer presentations. It opens with the re:Invent wordmark turning into re:Cap. Then it shows why memory speed matters when data grows past the processor's cache, how X9g (AWS Graviton5) keeps more data close and moves the rest faster, and how this demo measures it on `x9g.medium` and `x8g.medium` side by side. It ends with the demo's real Triad result and a QR code to this folder on GitHub.

## Scenes

| Time | Scene | Content |
|---|---|---|
| 0.0 to 2.6 s | Opening | re:Invent turns into re:Cap |
| 2.6 to 6.6 s | Feature | "Amazon EC2 X9g", faster memory on AWS Graviton5 |
| 6.6 to 15.8 s | Why it matters | The app slowed as the data grew while the CPU graph stayed flat; faster memory means less waiting for in-memory databases, caches and analytics |
| 15.8 to 27.8 s | How it works 1 | Past the cache (L3), the core waits on main memory (DRAM). A three-pass loop, marked ILLUSTRATION and showing no figures, shows the wait adding up on every pass |
| 27.8 to 39.8 s | How it works 2 | X9g: 5x larger L3 cache than X8g, DDR5 memory at 8800 MT/s |
| 39.8 to 51.8 s | How it works 3 | Same size (1 vCPU, 16 GiB), one Systems Manager Run Command, a STREAM-style test over 2.4 GB of arrays, median of 3 runs |
| 51.8 to 60.8 s | Result | Triad 29,178 MB/s on x9g.medium vs 23,321 MB/s on x8g.medium, +25.1% (real run, us-west-2, 8 December 2026) |
| 60.8 to 68.6 s | Try it | "Available now", the repo, this folder, and a QR code to it |

Each text stays on screen at least 0.5 s plus 0.3 s per word after it has fully appeared. All reading text is 28 px or larger. The video has no cost line: the per-run cost in `../README.md` could not be confirmed through the AWS Knowledge toolkit, so it is left out.

Every number comes from `../README.md` and `../demo-script.md`. The video does not run the demo. The result covers one size and one thread only. It is a STREAM-style program written for the demo, not the official STREAM benchmark or an AWS performance claim. The commands to run the demo are in `../README.md`.

## Format

The layout follows the re:Invent recap reference video. It has a black opening with the wordmark and a dark purple-and-orange background. The header holds the AWS logo, a chapter label (`AMAZON EC2 / <section>`), a segmented progress bar (one segment per scene, 7 in total) and the re:Invent mark. Below it sits a rounded panel with a framed visual on the left and text on the right. It leaves out the speaker badge, the bottom caption bar and the voice label. `DESIGN.md` is the AWS Official style guide plus a table of where the reference format overrides it.

## Fonts

All text is set in Amazon Ember Display (Heavy for headlines, the wordmark and the chapter label; Regular for subtitles; Light for the header mark) and Amazon Ember Mono Regular (tags, labels). The font files are not in this repo. Put these four files from the AWS brand kit in `assets/fonts/` before rendering, or the text falls back to a generic font:

* `AmazonEmberDisplay_Lt.woff2`
* `AmazonEmberDisplay_Rg.woff2`
* `AmazonEmberDisplay_He.woff2`
* `AmazonEmberMono_Rg.woff2`

## Re-render

Node.js 22 or later:

```bash
npx --yes hyperframes@0.10.60 check
npx --yes hyperframes@0.10.60 render --fps 30 --output r061-ec2-x9g-benchmark.mp4
```

Sources: `index.html` mounts one scene per file in `compositions/` (`open`, `chrome`, `title`, `hook`, `cache`, `mem`, `bench`, `click`, `land`). `chrome` draws the background, header and progress bar for the whole video. `assets/aws-logo.svg` is the AWS logo. The QR code in `compositions/land.html` is inline SVG, generated offline.

## Sources

All sources were read on 2026-12-22.

* Status "Available now" (general availability), Graviton5, DDR5 8800 MT/s, 5x larger L3 than X8g: [Introducing memory-optimized Amazon EC2 X9g and X9gd instances (What's New)](https://aws.amazon.com/about-aws/whats-new/2026/12/memory-optimized-ec2-x9g-x9gd-instances/)
* `x9g.medium` 1 vCPU / 16 GiB, DDR5 8800 MT/s: [Amazon EC2 X9g instances](https://aws.amazon.com/ec2/instance-types/x9g/) and [Memory optimized instance types](https://aws.amazon.com/ec2/instance-types/memory-optimized/)
* Skills checked: `aws-compute` (EC2 instance selection) and `aws-billing-and-cost-management` (`references/pricing-lookup.md`, Price List API). The toolkit could not confirm an on-demand price for either instance type, so the video makes no cost claim.
* Result, mechanism and test setup: `../README.md` and `../demo-script.md`
