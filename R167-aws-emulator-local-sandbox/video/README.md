# R167 video: a local AWS you can test against

`r167-aws-emulator-local-sandbox.mp4` is a 65-second, 16:9 (1920x1080, 30 fps) silent video for customer presentations. It opens with the re:Invent wordmark turning into re:Cap, then shows, in order:

1. Title card: "AWS Emulator", test AWS calls locally, no account needed.
2. Why it matters: you change one line, then wait for a deployment; with the Emulator there is no account, no deploy and no wait.
3. How it works, one idea per scene: the same SDK code points at a local endpoint; each Emulator keeps its own state; an operation that is not implemented returns 501 at once.
4. Result from the demo's expected run: 8/8 checks passed in 3.2 s, no additional service fee, state gone when stopped.
5. Closing card: "Try it in the re:Cap samples", with a QR code to this folder on GitHub. The commands to run the demo are in `../README.md`.

Every number comes from `../README.md` and `../demo-script.md`. The video does not run the demo.

## Scenes

| Time | Scene | Chapter label |
|---|---|---|
| 0.0-2.6 s | Opening (re:Invent to re:Cap) | |
| 2.6-6.6 s | Title card | Feature |
| 6.6-15.6 s | Why it matters | Why it matters |
| 15.6-26.6 s | Same code, local endpoint | How it works |
| 26.6-37.6 s | Each Emulator keeps its own state | How it works |
| 37.6-48.6 s | Not built yet? It says so. | How it works |
| 48.6-57.6 s | Result | Result |
| 57.6-65.4 s | Try it | Try it |

## Format

16:9, 1920x1080, 30 fps, no audio. Style: AWS Official, in the re:Invent recap reference format (see `DESIGN.md`). All reading text is 28 px or larger.

## Fonts

The font files are not in this repo because their license does not allow redistribution. Put these four files from the AWS brand kit in `assets/fonts/` before rendering, or the text falls back to a generic font:

* `AmazonEmberDisplay_Lt.woff2`
* `AmazonEmberDisplay_Rg.woff2`
* `AmazonEmberDisplay_He.woff2`
* `AmazonEmberMono_Rg.woff2`

## Re-render

Node.js 22 or later:

```bash
npx --yes hyperframes@0.10.60 check
npx --yes hyperframes@0.10.60 render --fps 30 --output r167-aws-emulator-local-sandbox.mp4
```

`index.html` mounts one scene per file in `compositions/` (`open`, `chrome`, `title`, `hook`, `run`, `iso`, `nope`, `res`, `land`). `chrome` draws the background, header and progress bar. The QR code in `compositions/land.html` is inline SVG, generated offline.

## Sources

Read on 2026-12-22 through the AWS Knowledge MCP server of the AWS agent toolkit, and checked against the `aws-emulator` skill (troubleshooting reference: unimplemented operations return 501 NotImplemented) and the `estimating-aws-workload-costs` skill (pricing).

* Status (now available, 11 Nov 2026): https://aws.amazon.com/about-aws/whats-new/2026/11/aws-emulator-now-available/
* No additional service fee: https://docs.aws.amazon.com/emulator/latest/userguide/what-is-service.html
* Announcement: https://aws.amazon.com/blogs/aws/test-your-applications-against-aws-locally-with-aws-emulator/
* Separate port, keys and in-memory state per copy: https://aws.amazon.com/products/developer-tools/emulator/
* Demo numbers (8/8, 3.2 s, timings): `../README.md`
