# R104 video: fail over an EBS volume with one call

`r104-ebs-multi-az-volumes.mp4` is a 64-second, 16:9 (1920x1080, 30 fps) silent video for customer presentations. It opens with the re:Invent wordmark turning into re:Cap, then explains Amazon EBS multi-AZ volumes: every write is kept in two Availability Zones (AZs), one `FailoverVolumes` call swaps the active and standby zone on the same volume ID, and the app then moves to a server in the new active zone. The result card shows this demo's real AWS run (us-east-1, 7 December 2026): the call returned in 1.1 s and the swap was visible in `DescribeVolumes` at 2.0 s.

## Scenes

| Time | Scene | Section | What it shows |
|---|---|---|---|
| 0:00.0 to 0:02.6 | `open` | | re:Invent turns into re:Cap |
| 0:02.6 to 0:06.8 | `title` | Feature | "EBS multi-AZ volumes", every write kept in two AZs, chip GP3 AND IO2 |
| 0:06.8 to 0:15.8 | `hook` | Why it matters | A zone outage takes the app and its data offline; with the data in a second zone you stay online and lose no data |
| 0:15.8 to 0:26.3 | `sync` | How it works | Each write goes to the active zone and is copied to the standby; it is confirmed once both have it |
| 0:26.3 to 0:36.8 | `swap` | How it works | A loop of two failovers: zone 1 to zone 2, then back, same volume ID (the demo ran both directions) |
| 0:36.8 to 0:47.3 | `follow` | How it works | After the swap, mount the volume on a server in the new active zone, restart the app, send traffic there |
| 0:47.3 to 0:56.3 | `click` | Result | 1.1 s call, 2.0 s until the swap is visible; active zone use1-az1 to use1-az2; price includes cross-AZ replication |
| 0:56.3 to 1:04.1 | `land` | Try it | "Try it in the re:Cap samples", QR code to this folder on GitHub |

Each text stays on screen at least 0.5 s plus 0.3 s per word after it has fully appeared. All reading text is 28 px or larger. Every number comes from `../README.md` and `../demo-script.md`; the video does not run the demo. The commands to run the demo are in `../README.md`.

## Format

Same layout as the other re:Cap demo videos: black opening with the wordmark, dark purple-and-orange background, header with the AWS logo, a chapter label (`AMAZON EBS / <section>`), a segmented progress bar (one segment per scene, 7 in total) and the re:Invent mark, then a rounded panel with a framed visual on the left and text on the right. `DESIGN.md` is the AWS Official style guide plus a table of where the reference format overrides it.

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
npx --yes hyperframes@0.10.60 render --fps 30 --output r104-ebs-multi-az-volumes.mp4
```

`index.html` mounts one scene per file in `compositions/` (`open`, `chrome`, `title`, `hook`, `sync`, `swap`, `follow`, `click`, `land`). `chrome` draws the background, header and progress bar for the whole video. `assets/aws-logo.svg` is the AWS logo; the QR code in `compositions/land.html` is inline SVG, generated offline.

## Sources

Read on 2026-12-22.

* Status ("Available now"): [Amazon EBS now supports multi-Availability Zone volumes](https://aws.amazon.com/about-aws/whats-new/2026/11/ebs-multi-az-volumes/) (What's New, 30 November 2026).
* Failover behaviour (never automatic, promotes the standby, swaps the zones): [Amazon EBS Multi-AZ volumes](https://docs.aws.amazon.com/ebs/latest/userguide/ebs-multi-az-volumes.html).
* "Price includes cross-AZ replication": [Amazon EBS Multi-AZ Volumes product page](https://aws.amazon.com/ebs/multi-az/) ("Pricing includes cross-AZ replication, including data transfer incurred for replicating writes") and [Amazon EBS pricing](https://aws.amazon.com/ebs/pricing/) (Example 16, gp3 multi-AZ volume).
* Timings and zones: `../README.md` (real AWS run, us-east-1, 7 December 2026) and `../demo-script.md`.
