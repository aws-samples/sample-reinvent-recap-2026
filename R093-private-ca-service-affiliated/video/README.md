# R093 video: a private CA that one AWS service can use

`r093-private-ca-service-affiliated.mp4` is a 64-second, 16:9 (1920x1080, 30 fps) silent video for customer presentations. It opens with the re:Invent wordmark turning into re:Cap, then shows, in order:

1. Title card: "Service-affiliated CA" (CA is short for certificate authority), generally available.
2. Why it matters: a service needs a certificate, broad permission rules let it sign too much, and a service-affiliated CA sets the controls for you.
3. How it works, one idea per scene: the CA records which service it is for (`UsageMode` and `ServiceAffiliation`); you associate only the resources you choose, one resource per CA; the service sets validity, revocation, key and deletion settings.
4. Result from this demo's Emulator run: 4 behaviors the Emulator enforces and 3 it accepts without a check. Real AWS cost of a service-affiliated CA is shown here only.
5. Closing card: "Try it in the re:Cap samples", with a QR code to this folder on GitHub. The commands to run the demo are in `../README.md`.

The feature has no repeated-cycle behavior, so the video has no loop scene.

Every number comes from `../README.md` and `../demo-script.md`. The video does not run the demo.

## Scenes

| Time | Scene |
|---|---|
| 0.0 - 2.6 s | Opening, re:Invent to re:Cap |
| 2.6 - 7.1 s | Title card (Feature) |
| 7.1 - 16.1 s | Why it matters |
| 16.1 - 26.6 s | How it works 1: the CA records who it is for |
| 26.6 - 37.1 s | How it works 2: only your chosen resources |
| 37.1 - 47.6 s | How it works 3: the service sets the controls |
| 47.6 - 56.6 s | Result |
| 56.6 - 64.4 s | Try it |

## Format

Same layout as the R106 recap video: black opening with the wordmark, dark purple-and-orange background, header with the AWS logo, chapter label (`AWS PRIVATE CA / <section>`), a segmented progress bar (7 segments) and the re:Invent mark, then a rounded panel with a framed visual on the left and text on the right. No speaker badge, bottom caption bar or voice label. `DESIGN.md` is the AWS Official style guide plus a table of where the reference format overrides it.

## Fonts

All text is set in Amazon Ember Display and Amazon Ember Mono. The font files are not in this repo because their license does not allow redistribution. Put these four files from the AWS brand kit in `assets/fonts/` before rendering, or the text falls back to a generic font:

* `AmazonEmberDisplay_Lt.woff2`
* `AmazonEmberDisplay_Rg.woff2`
* `AmazonEmberDisplay_He.woff2`
* `AmazonEmberMono_Rg.woff2`

## Re-render

Node.js 22 or later:

```bash
npx --yes hyperframes@0.10.60 check
npx --yes hyperframes@0.10.60 render --fps 30 --output r093-private-ca-service-affiliated.mp4
```

Sources: `index.html` mounts one scene per file in `compositions/` (`open`, `chrome`, `title`, `hook`, `mode`, `assoc`, `ctrl`, `click`, `land`). `chrome` draws the background, header and progress bar. `assets/aws-logo.svg` is the AWS logo; the QR code in `compositions/land.html` is inline SVG, generated offline.

## Sources

Read 2026-12-22:

* Service-affiliated operating mode is now generally available for AWS Private CA (What's New): https://aws.amazon.com/about-aws/whats-new/2026/12/private-ca-service-affiliated-mode/ (status: generally available; used with AWS IAM for agents; every certificate issued for the service is recorded in AWS CloudTrail)
* Service-affiliated certificate authorities in AWS Private Certificate Authority: https://docs.aws.amazon.com/privateca/latest/userguide/service-affiliated-cas.html (mode and affiliation are fixed at creation; the affiliation presets the CA settings)
* Understand AWS Private CA CA modes: https://docs.aws.amazon.com/privateca/latest/userguide/ca-usage-mode.html
* AWS Private CA pricing: https://aws.amazon.com/private-ca/pricing/ ($20 per private CA per month for service-affiliated mode, pro-rated)
* Skill checked: `aws-billing-and-cost-management` (retrieved through the AWS Knowledge MCP server).
* Demo facts: `../README.md` and `../demo-script.md` (AWS IAM for agents and workloads is in preview).
