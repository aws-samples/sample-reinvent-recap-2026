# R106 video: deleted data stays out of the next snapshot

`r106-ebs-trim.mp4` is a 63-second, 16:9 (1920x1080, 30 fps) silent video for customer presentations. Scenes, in order:

| Time | Scene | What it shows |
|---|---|---|
| 0.0 to 2.6 s | Opening | The re:Invent wordmark turns into re:Cap |
| 2.6 to 6.6 s | Feature | Title card: "TRIM on Amazon EBS", chip "ALL VOLUME TYPES" |
| 6.6 to 15.6 s | Why it matters | A loop of three cycles (write files, delete them, take a snapshot). Without TRIM, every snapshot still holds the deleted data; with TRIM, each new snapshot leaves it out. Cycle 1 shows this demo's measured figures (4232 vs 136 blocks, 2.07 vs 0.07 GiB); cycles 2 and 3 are labelled ILLUSTRATION and show no numbers |
| 15.6 to 25.6 s | How it works | A snapshot copies blocks, not files |
| 25.6 to 35.6 s | How it works | Deleting a file does not tell the disk |
| 35.6 to 46.1 s | How it works | TRIM (`fstrim`) tells EBS which blocks are free |
| 46.1 to 55.6 s | Result | This demo's real run: 4232 blocks in snapshot 1, 136 in snapshot 2, counted with the EBS direct API `ListSnapshotBlocks` (2.07 GiB to 0.07 GiB), and "No additional charge for TRIM" |
| 55.6 to 63.4 s | Try it | "AVAILABLE NOW", "Try it in the re:Cap samples", the repo and folder name, the AWS logo, and a QR code to this folder on GitHub. The commands to run the demo are in `../README.md` |

Each text stays on screen at least 0.5 s plus 0.3 s per word after it has fully appeared, so the scenes are paced for reading. All reading text is 28 px or larger.

Every number and command comes from `../README.md` and `../demo-script.md`. The video does not run the demo.

## Format

The layout follows the re:Invent recap reference video: black opening with the wordmark, dark purple-and-orange background, header with the AWS logo, a chapter label (`AMAZON EBS / <section>`), a segmented progress bar (one segment per scene, 7 in total) and the re:Invent mark, then a rounded panel with a framed visual on the left and text on the right. It leaves out the speaker badge, the bottom caption bar and the voice label. `DESIGN.md` is the AWS Official style guide plus a table of where the reference format overrides it.

## Fonts

All text is set in Amazon Ember Display (Heavy for headlines, the wordmark and the chapter label; Regular for subtitles; Light for the header mark) and Amazon Ember Mono Regular (tags, terminal). The font files are not in this repo because their license does not allow redistribution. Put these four files from the AWS brand kit in `assets/fonts/` before rendering, or the text falls back to a generic font:

* `AmazonEmberDisplay_Lt.woff2`
* `AmazonEmberDisplay_Rg.woff2`
* `AmazonEmberDisplay_He.woff2`
* `AmazonEmberMono_Rg.woff2`

## Re-render

Node.js 22 or later:

```bash
npx --yes hyperframes@0.10.60 check
npx --yes hyperframes@0.10.60 render --fps 30 --output r106-ebs-trim.mp4
```

Sources: `index.html` mounts one scene per file in `compositions/` (`open`, `chrome`, `title`, `hook`, `snap`, `del`, `trim`, `click`, `land`). `chrome` draws the background, header and progress bar for the whole video. `assets/aws-logo.svg` is the AWS logo; the QR code in `compositions/land.html` is inline SVG, generated offline.

## Sources

Read on 2026-12-22 through the AWS Knowledge MCP server of the AWS agent toolkit.

* "No additional charge for TRIM" (Result scene): [Amazon EBS volumes TRIM support](https://docs.aws.amazon.com/ebs/latest/userguide/ebs-trim.html) says "There is no additional charge for TRIM." Cross-checked with the `aws-billing-and-cost-management` agent skill (pricing lookup and EBS optimization references), which sends EBS pricing questions to the [EBS pricing page](https://aws.amazon.com/ebs/pricing/); that page lists no TRIM charge.
* "AVAILABLE NOW" (Try it card): [Amazon EBS adds TRIM support for all volume types to reduce snapshot storage costs](https://aws.amazon.com/about-aws/whats-new/2026/11/ebs-trim-command-all-volume-types/), posted 30 November 2026, a general availability announcement.
* Snapshots taken after TRIM leave the trimmed blocks out, and the effect builds up over successive snapshots (the loop in Why it matters): [How EBS snapshots work, TRIM and snapshot size](https://docs.aws.amazon.com/ebs/latest/userguide/how_snapshots_work.html) says "as snapshots taken after TRIM become the majority of your snapshot history, the storage cost of your older snapshots declines". Snapshot billing: [EBS pricing](https://aws.amazon.com/ebs/pricing/).
