# R166 video: one plain web server, many open streams

`r166-lambda-web-functions.mp4` is a 65-second, 16:9 (1920x1080, 30 fps) silent video for customer presentations. It opens with the re:Invent wordmark turning into re:Cap, then shows, in order:

1. Title card: "Lambda Web Functions" (Node.js 24 on Arm64).
2. Why it matters: 200 people watch a live dashboard and each one mostly waits, so one environment that serves many open connections matters.
3. How it works, one idea per scene: your server listens on the address in `AWS_LAMBDA_HTTP_ENDPOINT`; one environment serves many requests (a two-burst loop: the first load after a deploy spread 10 environments with 20 streams each, the second packed 5 environments with up to 64 each); updates stream over one open connection with server-sent events.
4. Result from this demo's real run in us-east-1 (7 December 2026): 300 streams held by 5 execution environments, 1.07 s of CPU in total. Billing is on active CPU and memory.
5. Closing card: "Try it in the re:Cap samples", with a QR code to this folder on GitHub. The commands to run the demo are in `../README.md`.

Every number comes from `../README.md` and `../demo-script.md`. The video does not run the demo.

## Scenes

| Time (s) | Scene |
|---|---|
| 0.0 - 2.6 | Opening: re:Invent turns into re:Cap |
| 2.6 - 6.6 | Title: Lambda Web Functions |
| 6.6 - 15.6 | Why it matters |
| 15.6 - 26.1 | How it works 1: listen on a port |
| 26.1 - 38.1 | How it works 2: many requests per environment (two bursts) |
| 38.1 - 48.6 | How it works 3: streaming updates |
| 48.6 - 57.6 | Result: 300 streams, 5 environments, 1.07 s of CPU |
| 57.6 - 65.4 | Try it (available now) |

## Format

16:9, 1920x1080, 30 fps, no audio. The layout follows the re:Invent recap reference format (header with the AWS logo, chapter label `AWS LAMBDA / <section>`, segmented progress bar, re:Invent mark, framed visual on the left, text on the right). `DESIGN.md` is the AWS Official style guide plus a table of where the reference format overrides it.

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
npx --yes hyperframes@0.10.60 render --fps 30 --output r166-lambda-web-functions.mp4
```

Sources: `index.html` mounts one scene per file in `compositions/` (`open`, `chrome`, `title`, `hook`, `port`, `many`, `strm`, `click`, `land`). `chrome` draws the background, header and progress bar. `assets/aws-logo.svg` is the AWS logo; the QR code in `compositions/land.html` is inline SVG, generated offline.

## Sources

Read 2026-12-22.

* AWS Lambda announces Lambda Web Functions (What's New, 12 Oct 2026; status "available today" in five Regions, billing on active CPU time and memory): https://aws.amazon.com/about-aws/whats-new/2026/10/aws-lambda-web-functions/
* AWS Lambda FAQs, "How am I billed for a Web Function?": https://aws.amazon.com/lambda/faqs/
* Lambda Web Functions product page, pricing: https://aws.amazon.com/lambda/lambda-web-functions/
* Agent skills checked through the AWS Knowledge MCP server: `aws-lambda-web-functions`, `aws-billing-and-cost-management`.
* Demo numbers: `../README.md` and `../demo-script.md`.
