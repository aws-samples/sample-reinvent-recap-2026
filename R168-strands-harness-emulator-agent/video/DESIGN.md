# Strands Agents — Video Design System

## Identity

Clean, technical, open-source-native. The Strands Agents visual language centers on a near-black or white surface with a single green accent, soft blurred wave patterns flowing diagonally behind content, and code-forward presentation. Heavy use of glassmorphism (translucent cards with backdrop-blur) and ambient radial gradients. The energy is precise and developer-focused — confident without being flashy. Same components work in light and dark modes via CSS variable swaps.

---

## Colors

### Brand Greens (same in both modes)

| Name           | Hex       | CSS Variable              | Where it's used                                                                                          |
| -------------- | --------- | ------------------------- | -------------------------------------------------------------------------------------------------------- |
| Strands Green  | `#00CC5F` | `--strands-green`         | **Primary brand color.** Hero highlight text, primary buttons, stat numbers, links, focus rings, the "S" |
| Green Bright   | `#00FF77` | `--strands-green-bright`  | Wave SVG fill color, primary button hover state                                                          |
| Green Hover    | `#00D965` | `--strands-green-hover`   | Reserved for hover states                                                                                |
| Green Active   | `#00B353` | `--strands-green-active`  | Reserved for pressed states                                                                              |
| Accent Low     | `#0A2E12` | `--sl-color-accent-low`   | Subtle green tint for backgrounds (rare)                                                                 |

**Critical rule:** `#00CC5F` is the brand green. `#00FF77` only appears in the wave SVGs (where it's reduced to 20% opacity + blurred) and as the button hover color. Don't use bright green for stats, headlines, or general accents.

### Light Mode

| Name        | Hex       | CSS Variable      | Usage                                  |
| ----------- | --------- | ----------------- | -------------------------------------- |
| White       | `#FFFFFF` | `--surface`       | Page background                        |
| Near Black  | `#0E0E0E` | `--text`          | Headings, body text, logo wordmark    |
| Gray 1      | `#E0E0E0` | `--sl-color-gray-1` | Body text on light                     |
| Gray 2      | `#c8d0d8` | `--sl-color-gray-2` | Secondary text                         |
| Gray 3      | `#a0a8b0` | `--sl-color-gray-3` | Subtitles, code filenames              |
| Gray 4      | `#777777` | `--sl-color-gray-4` | Muted captions                         |

### Dark Mode

| Name        | Hex       | CSS Variable      | Usage                                  |
| ----------- | --------- | ----------------- | -------------------------------------- |
| Near Black  | `#0E0E0E` | `--surface`       | Page background                        |
| White       | `#FFFFFF` | `--text`          | Headings, body text                    |
| Gray 5      | `#333333` | `--sl-color-gray-5` | Subtle dividers                        |
| Gray 6      | `#1F1F1F` | `--sl-color-gray-6` | Raised dark surfaces                   |

### Translucent Surfaces (the glassmorphism layer)

These show through to whatever's behind them — wave background, page color, etc.

| Token                  | Dark mode value              | Light mode value             | Used for                         |
| ---------------------- | ---------------------------- | ---------------------------- | -------------------------------- |
| Card background        | `rgba(255,255,255,0.05)`     | `rgba(0,0,0,0.02)`          | Quote cards, Labs cards          |
| Card border            | `rgba(255,255,255,0.08)`     | `rgba(0,0,0,0.08)`          | Card borders                     |
| Code block background  | `rgba(0,0,0,0.6)` (`#0009`)  | `rgba(0,0,0,0.03)`          | Code blocks                      |
| Code block border      | `rgba(255,255,255,0.08)`     | `rgba(0,0,0,0.1)`           | Code blocks                      |
| Pill button background | `rgba(255,255,255,0.05)`     | `rgba(0,0,0,0.04)`          | Install commands, hero pills     |

All cards use `backdrop-filter: blur(30px)` to make the wave visible through them but blurred.

### Color Don'ts

- DON'T use `#00FF77` for text or stats — that's `#00CC5F`
- DON'T use solid backgrounds on cards — use the translucent layer + backdrop-blur
- DON'T use gradients on text
- DON'T put green text on light backgrounds for body copy (accessibility)
- DON'T introduce new accent colors — green is the only brand color

---

## Typography

### Primary: Figtree (variable font)

Variable font, weights 400–700 in a single file. Loaded as a single `@font-face` with `font-weight: 400 700`.

**Usage and sizing (all responsive with `clamp()`):**

| Role                | Size                              | Weight | Letter-spacing |
| ------------------- | --------------------------------- | ------ | -------------- |
| Hero H1             | `clamp(36px, 5vw, 56px)`          | 600    | `-0.03em`      |
| Section H2          | `clamp(28px, 4vw, 40px)`          | 600    | `-0.02em`      |
| Use-case H3         | `clamp(24px, 3vw, 32px)`          | 600    | `-0.02em`      |
| Card title (Labs)   | 20px (`1.25rem`)                  | 600    | normal         |
| Hero subtitle       | 18px (`1.125rem`)                 | 400    | normal         |
| Section description | 18px (`1.125rem`)                 | 400    | normal         |
| Body / CTA          | 15–16px                           | 600 (button) / 400 (body) | normal |
| Stat label          | 18px (`1.125rem`)                 | 400    | normal         |
| Caption / muted     | 13–14px (`0.85rem`)               | 400    | normal         |
| Uppercase label     | 12px (`0.75rem`)                  | 500    | `0.1em`        |

Hero line-height: `1.1` (tight). Body line-height: `1.6–1.7`.

### Stat numbers

Figtree weight 700 (only place 700 is used). Size `clamp(48px, 8vw, 72px)`. Color `#00CC5F`. Letter-spacing `-0.03em`. Line-height `1`.

### Secondary: System Monospace

Stack: `ui-monospace, 'SF Mono', 'Cascadia Code', monospace`. No web font — uses whatever monospace is installed.

**Usage:** code blocks, install commands, deploy target chips, filenames, inline code.
**Sizes:** code blocks 14px (`0.875rem`), inline code 13–14px, filenames 13px (`0.8rem`).

### Typography Rules

- Headings always weight 600. Stat numbers are the only place 700 is used.
- Tight letter-spacing on large headings (`-0.02em` to `-0.03em`)
- No italics except inside quote text
- No all-caps except for small labels (12px, `letter-spacing: 0.1em`) like "TRUSTED BY" or "PYTHON ONLY"
- Code blocks line-height 1.6, body line-height 1.6–1.7

---

## Layout

- **16x9 (1920×1080):** Hero is a 1fr/1fr grid: text left, code right. Max-width 1200px. Section content max-width 800px (centered single-column for body sections, 1000px for use-cases).
- **9x16 (1080×1920):** Stack everything vertically. Code blocks fill width.
- Section vertical padding: `5rem` (80px) top/bottom in 16:9, `3rem` (48px) on smaller screens.
- Use-case sections alternate: even-numbered use cases reverse direction (text right / code left) using `direction: rtl`.

---

## Motion & Animation

### Wave Background (signature element)

Two narrow SVG strips that tile vertically, rotated 110°, scaled up, blurred, and faded:

- **Container:** `position: fixed`, `filter: blur(12px)` (dark) or `blur(20px)` (light), `opacity: 0.2`, `overflow: hidden`, `z-index: -1`
- **Primary curve:** 290px wide strip, `rotate(110deg) scale(1.5)`, `repeat-y` background, `animation: scroll-primary 36s linear infinite`
- **Secondary curve:** 291px wide strip, `rotate(110deg) scale(2)`, `repeat-y` background, `animation: scroll-secondary 90s linear infinite` (larger, slower, behind primary)
- The rotation makes them flow diagonally
- Optional: JS scroll-linked parallax via `--scroll-offset` CSS variable (primary at 0.3× scroll, secondary at 0.15×)

### Quote Carousel

- `animation: scroll-quotes 90s linear infinite`
- `transform: translate(0)` → `translate(-50%)`
- Pause on hover: `animation-play-state: paused`
- Edge fade-out: 80px linear gradients on left and right edges of the carousel container
- Each quote is a glass card (380px wide, `backdrop-filter: blur(30px)`)

### Hero Ambient Gradients

The hero has two faint radial gradient orbs sitting behind the content (z-index 0):

```css
background:
  radial-gradient(ellipse at 30% 20%, rgba(0,204,95,0.12) 0%, transparent 50%),
  radial-gradient(ellipse at 70% 80%, rgba(0,255,119,0.08) 0%, transparent 50%);
```

This adds a subtle green ambient glow around the hero text and code.

### General Motion

- All transitions: `0.2s ease` or `0.3s ease`
- Button hover: `translateY(-1px)` plus optional green box-shadow glow
- Card hover: border-color shift to green tint (`rgba(0,204,95,0.3)`)
- Respect `prefers-reduced-motion: reduce` — disable wave animation and carousel

---

## Signature Visual Patterns

### 1. The wave background (described above)

### 2. Glassmorphism cards

Translucent backgrounds + heavy backdrop-blur + thin borders. Lets the wave show through but blurred. Used for quote cards, Labs/Evals cards, install pills.

### 3. Code blocks with inline dots

The macOS-style three dots are NOT a separate chrome bar — they're a `:before` pseudo-element on the filename, drawn with three radial gradients in a 44×12px box. Filename sits next to the dots, left-aligned. Dot colors: `#ff5f57`, `#febc2e`, `#28c840`.

### 4. Stat box with radial gradient

Stats sit in a centered box with a green radial gradient glow at top center fading down, plus a subtle green tint base color, plus a green-tinted border. The stat number itself is `#00CC5F` weight 700.

### 5. Logo strip (grayscale)

Customer logos are displayed at 26px tall, `filter: grayscale(100%)`, `opacity: 0.55`. On hover: `opacity: 0.9`, `filter: grayscale(0%)`. Always above an uppercase "TRUSTED BY" label.

### 6. Logo

Two SVG variants:
- **Light mode** (`logo-light.svg`): Green strand `#00FF77` + dark strand `#0E0E0E` + black "STRANDS AGENTS" wordmark + gray "SDK" badge
- **Dark mode** (`logo-dark.svg`): Green strand `#00FF77` + muted strand `#989898` + white "STRANDS AGENTS" wordmark + gray "SDK" badge

Note: the bright green `#00FF77` IS used in the logo (this is one of the few non-wave places it appears at full opacity).

---

## Component Inventory

| Component               | Variants                                     | Key Properties                                    |
| ----------------------- | -------------------------------------------- | ------------------------------------------------- |
| Wave background         | Primary + secondary stack                    | Fixed, blurred, opacity 0.2, rotated 110°         |
| Hero                    | With ambient gradient orbs                   | 1fr/1fr grid, max-width 1200px                    |
| Code block              | Plain, with badge                            | Translucent bg, inline dots in `:before`, no chrome bar |
| Install pill            | Side-by-side (pip + npm)                     | Glassmorphism, copy button, 6px radius            |
| CTA button              | Primary (green), Secondary (outline)         | 8px radius, weight 600, 0.95rem                   |
| Section heading + body  | Centered, max 640px description              | Responsive `clamp()` sizing                       |
| Stat box                | Number + label + comparison                  | Radial green gradient bg, green border            |
| Use-case row            | Alternating L/R (`direction: rtl` on even)   | 1fr / 1.2fr grid                                  |
| Quote card              | In auto-scrolling carousel with edge fades   | 380px, glassmorphism, `backdrop-filter: blur(30px)` |
| Logo strip              | "Trusted by" + grayscale logos               | 26px tall, opacity 0.55                           |
| Labs/Evals card         | 2-column grid                                | Glassmorphism, green hover border + shadow       |
| Logo                    | Light, Dark variants                         | SVG, scales via container                         |

---

## Light/Dark Mode Switching

Set `data-theme="light"` or `data-theme="dark"` on the root composition element.

```css
:root {
  --strands-green: #00CC5F;
  --strands-green-bright: #00FF77;
  --strands-green-hover: #00D965;
}

[data-theme="light"] {
  --surface: #FFFFFF;
  --text: #0E0E0E;
  --muted: #a0a8b0;
  --dim: #777777;
  --card-bg: rgba(0,0,0,0.02);
  --card-border: rgba(0,0,0,0.08);
  --code-bg: rgba(0,0,0,0.03);
  --wave-blur: 20px;
}

[data-theme="dark"] {
  --surface: #0E0E0E;
  --text: #FFFFFF;
  --muted: #a0a8b0;
  --dim: #777777;
  --card-bg: rgba(255,255,255,0.05);
  --card-border: rgba(255,255,255,0.08);
  --code-bg: rgba(0,0,0,0.6);
  --wave-blur: 12px;
}
```

---

## File Structure

```
strands-agents/
├── DESIGN.md              ← this file
├── components.md          ← HTML/CSS patterns
├── fonts/
│   ├── Figtree-Latin.woff2       (variable font, weights 400–700)
│   └── Figtree-LatinExt.woff2    (extended character set)
└── assets/
    ├── curve-primary.svg
    ├── curve-secondary.svg
    ├── logo-light.svg
    └── logo-dark.svg
```

For component HTML/CSS patterns, see `components.md`.

---

## Brooke Mode (Personal 9×16 Overlay Layout)

A specialized layout for vertical short-form content where the animation sits above talent footage (background-removed). The composition is 1080×1920 but all visual content lives in a constrained box near the top of frame, within IG safe zones.

### Frame Geometry

```
┌───────────────────────────────┐  0px
│         flat bg color         │
│                               │
├──┬─────────────────────────┬──┤  220px
│  │                         │  │
│  │      CONTENT BOX        │  │
│35│      1010 × 640px       │35│
│px│      MINIMAL padding    │px│
│  │                         │  │
├──┴─────────────────────────┴──┤  860px
│                               │
│         flat bg color         │
│    (talent footage goes       │
│     here in final edit)       │
│                               │
└───────────────────────────────┘  1920px
         1080px total
```

- **Full frame:** 1080 × 1920
- **Content box:** 1010 × 640, `top: 220px`, `left: 35px`
- **Padding inside box:** 16–24px max
- **Outside the box:** Solid `var(--surface)` color

### Design Rules (Strands rules + these overrides)

- Maximize text size within 1010×640 — push to edges
- All Strands color and font rules apply
- Background outside content box = `var(--surface)`
- Wave background: confine to content box OR full-frame (your call)
- Code blocks scale down: 16px font minimum

### Usage in HyperFrames

```
Layout: Brooke Mode
- Full composition: 1080x1920
- Content area: 1010x640, offset top: 220px, centered
- Minimize all padding — text fills the content box edge-to-edge
- Background outside content area: solid var(--surface)
- Wave background: confined to content box or full-frame
```

---

## Inline SVG Assets

### Wave Pattern — Primary (`#00FF77`, full opacity)

```svg
<svg width="290" height="344" viewBox="0 0 290 344" fill="none" xmlns="http://www.w3.org/2000/svg">
  <defs>
    <pattern id="repeatingWave" x="0" y="0" width="290" height="344" patternUnits="userSpaceOnUse">
      <path d="M266.088 -366.072L65.2325 -307.7142C14.4682 -292.9648 8.60691 -223.495 56.188 -200.46L231.784 -115.45C279.305 -92.444 273.535 -22.984 222.87 -8.135L195.456 0M195.456 687.868L222.87 679.833C273.535 664.984 279.305 595.524 231.784 572.517L57.2958 488.044C9.5758 464.942 15.6501 395.118 66.6425 380.603L199 343.93M195.456 343.868L222.87 335.833C273.535 320.984 279.305 251.524 231.784 228.517L57.2897 144.041C9.57049 120.939 15.6435 51.117 66.6348 36.601L195.456 0" stroke="#00FF77" stroke-width="46.1648" stroke-linecap="round"/>
    </pattern>
  </defs>
  <rect x="0" y="0" width="290" height="344" fill="url(#repeatingWave)"/>
</svg>
```

### Wave Pattern — Secondary (`#00FF77` at 25% opacity)

```svg
<svg width="291" height="344" viewBox="0 0 291 344" fill="none" xmlns="http://www.w3.org/2000/svg">
  <defs>
    <pattern id="repeatingWaveGreen" x="0" y="0" width="291" height="344" patternUnits="userSpaceOnUse">
      <path d="M24.0001 -366.072L224.855 -307.7142C275.62 -292.9648 281.481 -223.495 233.9 -200.46L58.3038 -115.45C10.7826 -92.444 16.5524 -22.984 67.2182 -8.135L94.6322 0M94.6322 687.868L67.2182 679.833C16.5524 664.984 10.7826 595.524 58.3038 572.517L232.792 488.044C280.512 464.942 274.438 395.118 223.445 380.603L91.0882 343.93M94.6322 343.868L67.2182 335.833C16.5524 320.984 10.7826 251.524 58.3038 228.517L232.798 144.041C280.517 120.939 274.444 51.117 223.453 36.601L94.6322 0" stroke="#00FF7740" stroke-width="46.1648" stroke-linecap="round"/>
    </pattern>
  </defs>
  <rect x="0" y="0" width="291" height="344" fill="url(#repeatingWaveGreen)"/>
</svg>
```

### Logos

Use `logo-light.svg` and `logo-dark.svg` from the `assets/` folder. Don't reproduce inline — they're complex SVGs with the wordmark.

---

## Content Structure — The Four-Beat Arc

Every video composed in this style MUST tell its story in four beats, in order. The goal is not
making the complicated simple — it is making the viewer curious enough to want the explanation.

1. **THE HOOK** — never open with the concept, product name, or logo. Open with something the
   viewer has experienced and can picture. Create a curiosity gap and leave it open.
2. **THE MECHANISM** — spend most of the runtime on cause and effect, one link at a time,
   one idea per scene.
3. **THE CLICK** — the satisfying reveal: what the viewer assumed was happening is not what is
   happening. Align it with the video's visible payoff.
4. **LAND SMALL** — end smaller than you started: a small joke, an observation, a practical
   tip. Never a grand inspirational takeaway.

Timing guide (scale to duration): hook ~20%, mechanism ~40–45%, click ~25%, landing ~10–15%.
For a 15s piece: 3s / 6s / 4s / 2s.

**Beat-to-component mapping for this style:** waves and ambient orbs are atmosphere, never the
hook; code blocks and glass cards carry mechanism beats one at a time; the green radial stat box
is a natural click; the logo strip or a quiet install-pill line is the small landing.

## Frames — align to the channel, not the template

Frame choice follows `docs/video-production.md` § Best frame per channel.

| Frame | Resolution | Serves | Guidance in this style |
|---|---|---|---|
| 9:16 | 1080x1920 | Shorts, Reels, Stories, TikTok (candidate) | Existing 9x16 vertical-stack rules (and Brooke Mode) apply. Keep the middle 4:5 band center-safe — waves and orbs may bleed outside it, text and code blocks may not. |
| 4:5 | 1080x1350 | LinkedIn feed, Instagram feed | Center-crop of the 9:16 master, or compose native: vertical stack with at most two content blocks (e.g. one code block + one stat box). |
| 16:9 | 1920x1080 | YouTube long-form, Twitch assets | Existing 16x9 hero/section grid applies. |
| 1:1 | 1080x1080 | Bluesky thumbnail (candidate) | Center-crop of 4:5; not a primary target. |

---

## R168 video: re:Cap format overrides

This video uses the Strands Agents style inside the shared re:Cap demo-video format (16:9, 1920x1080, 30 fps). Where the format and this guide disagree, the format wins:

| Guide says | re:Cap format says | Used in this video |
|---|---|---|
| Green `#00CC5F` is the only accent | Opening wordmark with an orange colon, identical in every re:Cap video | Orange `#FF6200` only on the colon of the 2.6 s opening; green everywhere else (chapter label, progress bar, frame borders, folder name on the Try it card) |
| Figtree for all type | Opening in Amazon Ember Display Heavy; "AWS re:Invent" header mark in Ember Display | Ember Display only for the opening and the header mark; Figtree for everything else |
| System monospace, no web font | Deterministic render | JetBrains Mono (bundled with HyperFrames) stands in for the system monospace |
| Never open on a logo or wordmark (four-beat arc) | Black opening with the re:Invent wordmark | Format wins for the first 2.6 s; the hook is the Why it matters scene |
| Web sizes (12 to 56 px) | All reading text at least 28 px | Labels and code 28 px, headlines 64 px, title 160 px |
| CSS keyframe wave animation | Everything is a function of timeline time | The wave strips drift through GSAP `backgroundPosition` tweens at the guide's speeds (344 px per 36 s and per 90 s) |

Layout from the format: header chrome (AWS logo, chapter label `STRANDS AGENTS / <section>`, segmented progress bar, re:Invent mark), then a glass panel with a framed visual on the left and text on the right. No speaker badge, caption bar or voice label.
