# AWS Official Brand — Video Design System

## Identity

The broader AWS brand visual language. Used for marketing-adjacent content, launch announcements, keynote-style videos, explainer content targeting executives or general audiences, and any video that needs to feel "official AWS" rather than developer-native. This style embraces gradients, brand illustrations, the full Ember Display font family, and the complete 2025 AWS color system.

This is distinct from the DevEx (Developer Experience) style guide, which restricts to solid colors, pixel iconography, and a narrower palette. Use this guide when content represents AWS broadly, not the developer community specifically.

---

## Colors

The 2025 AWS Brand Palette contains 20 color families, each with 12 shades (50–1000). The full spectrum is available. Key primaries:

### Core Brand Colors

| Name         | Hex       | CSS Variable        | Usage                              |
| ------------ | --------- | ------------------- | ---------------------------------- |
| Amber 400    | `#FF9900` | `--aws-orange`      | AWS signature orange               |
| Gray 1000    | `#06080A` | `--aws-black`       | Deep backgrounds, text             |
| Gray 800     | `#1B232D` | `--aws-dark`        | Dark UI, secondary backgrounds     |
| Gray 50      | `#FCFCFD` | `--aws-white`       | Light backgrounds                  |
| Indigo 600   | `#295EFF` | `--aws-indigo`      | Links, highlights, CTAs            |
| Cyan 300     | `#3DEFFF` | `--aws-cyan`        | Tech accent, data visualization    |
| Purple 600   | `#962EFF` | `--aws-purple`      | AI/ML, innovation themes           |
| Green 300    | `#62FF57` | `--aws-green`       | Success, builder, sustainability   |

### Extended Palette (key shades for video work)

| Family   | Light (200) | Mid (500)   | Dark (800)  | Themes                        |
| -------- | ----------- | ----------- | ----------- | ----------------------------- |
| Lime     | `#D1FF8A`   | `#31B800`   | `#005700`   | Growth, sustainability        |
| Green    | `#AEFFA8`   | `#2BB534`   | `#005C26`   | Builder, open source          |
| Mint     | `#8FFFCE`   | `#00BD6B`   | `#005237`   | Fresh, startup                |
| Teal     | `#8FFFF8`   | `#00ADA2`   | `#00524C`   | Data, IoT                     |
| Cyan     | `#99F7FF`   | `#00A4BD`   | `#004761`   | Cloud, infrastructure         |
| Blue     | `#B8E7FF`   | `#0099FF`   | `#003B8F`   | Trust, enterprise             |
| Indigo   | `#C2D1FF`   | `#5C7FFF`   | `#0033CC`   | Compute, core services        |
| Violet   | `#D2CCFF`   | `#8575FF`   | `#4200DB`   | Innovation, new features      |
| Purple   | `#E8D1FF`   | `#AD5CFF`   | `#5900B2`   | AI/ML, Bedrock                |
| Fuchsia  | `#F8C7FF`   | `#E433FF`   | `#78008A`   | Creative, media               |
| Magenta  | `#FFCCF8`   | `#FF1AE0`   | `#8F0072`   | Bold, attention               |
| Pink     | `#FFC7E3`   | `#FF3399`   | `#8F0047`   | Community, engagement         |
| Rose     | `#FFC2D1`   | `#FF386A`   | `#940025`   | Events, energy                |
| Red      | `#FFC2C2`   | `#FF3D3D`   | `#990000`   | Urgency, warnings, security   |
| Orange   | `#FFC0AD`   | `#FF4B14`   | `#8A2000`   | Warm, action                  |
| Amber    | `#FFD78A`   | `#FA6F00`   | `#7A2B00`   | AWS brand, commerce           |
| Yellow   | `#FEF571`   | `#FBD332`   | `#9E6900`   | Optimism, highlights          |

### Animated Gradient Backgrounds (Social Toolkit)

The official AWS Social Toolkit provides 6 animated gradient backgrounds (6 seconds each, loopable). These are the approved gradient styles for social video content. Available in 9×16 and 1×1.

| Option | Mood              | Dominant Colors                        | Best For                        |
| ------ | ----------------- | -------------------------------------- | ------------------------------- |
| 1      | Dark, bold        | Deep purple → dark magenta             | Tech announcements, AI/ML       |
| 2      | Dark, premium     | Dark indigo → deep purple              | Enterprise, security, trust     |
| 3      | Dark, organic     | Dark teal/green → rosy pink            | Sustainability, migration       |
| 4      | Light, airy       | Soft blue → lavender → light green     | General, broad audience         |
| 5      | Light, warm       | Light pink → soft magenta              | Community, events, culture      |
| 6      | Light, soft       | Soft pink-purple → lavender            | Announcements, celebrations     |

**In HyperFrames:** Recreate these as animated CSS gradients that shift hue/position over 6 seconds (see `components.md` for patterns). Or reference the pre-rendered MP4 as a video background layer.

### Animated End Cards (Social Toolkit)

6 end card animations (5 seconds each), available in 9×16 and 1×1. Each features the AWS logo with a different gradient reveal/transition style. Use as the final scene in any official AWS social video.

### Animated Logo

An animated AWS Cloud Branding logo (MOV with alpha) available in 9×16 and 1×1. Use for intros or end cards where a standalone logo animation is needed.

### UI Safe Zone Overlays

Platform-specific safe zone guides available as PNGs:
- Instagram Reel
- Instagram Story
- TikTok
- Facebook Reel

Use these during composition to ensure text stays within visible areas on each platform.

### Static Gradient Backgrounds (Brand Graphic Elements)

For non-social content (16×9 presentations, website videos, long-form), three static gradient palette families are also available as pre-rendered PNGs:

- **ColorPalette01:** Cool gradients (blues, cyans, indigos) — Dark and Light variants, 8 shapes each
- **ColorPalette02:** Warm gradients (oranges, ambers, magentas) — Dark and Light variants
- **ColorPalette03:** Mixed/vibrant gradients (purples, greens, multi-hue) — Dark and Light variants

### Color Rules

- Maintain WCAG AA contrast for text over gradients (use dark text on light gradients, white text on dark gradients).
- AWS Orange (`#FF9900`) is reserved for the AWS logo and primary brand moments. Don't use it as a general accent.
- Multi-color palettes are acceptable — use 2–3 colors from the same family (e.g., Indigo 300 + Indigo 600 + Indigo 900) for depth.
- Dark mode preference: most AWS official video content uses dark backgrounds (Gray 800–1000) with light text and colored accents.

---

## Typography

The full Amazon Ember Display family is available, plus Ember Mono.

### Primary: Amazon Ember Display

- **Weights available:** Light, Regular, Medium, Bold, Heavy (plus italics for each)
- **Font files:**
  - `AmazonEmberDisplay_Lt.woff2` — Light
  - `AmazonEmberDisplay_Rg.woff2` — Regular
  - `AmazonEmberDisplay_Md.woff2` — Medium
  - `AmazonEmberDisplay_Bd.woff2` — Bold
  - `AmazonEmberDisplay_He.woff2` — Heavy
- **Usage:** Headlines, titles, body text, all general-purpose typography
- **Preferred weights for video (confirmed from official toolkits):**
  - Headlines: **Regular** (both Social and Broadcast toolkits use Regular only)
  - Names/speakers: Regular
  - Titles/roles: Regular at smaller size
  - Bold/Heavy are available but NOT used in official templates — use for custom non-toolkit content only

### Secondary: Amazon Ember Mono

- **Weights:** Regular, Bold
- **Font files:**
  - `AmazonEmberMono_Rg.woff2` — Regular
  - `AmazonEmberMono_Bd.woff2` — Bold
- **Usage:** Eyebrow headlines (uppercase @40px), code snippets, technical labels

### Typography Rules

- Standard kerning (not optical — unlike DevEx)
- All-caps for Ember Mono eyebrow labels only
- The official toolkits do NOT use bold — Regular weight for all video text
- Italic is available but avoided in video contexts (readability at speed)
- No text shadows in the official templates
- Minimum font size: 30px at 1080p (smallest used in toolkits is @30 for role titles)

---

## Illustrations

The AWS brand illustration library uses a flat, geometric style with layered shapes. Available themes:

- **Connectivity** (7 variants) — networking, IoT, data transit
- **Data** (AIML, Analytics, Storage, Transit, Warehouses)
- **Security** (3 variants) — shields, locks, compliance
- **Innovation** (3 variants + Acceleration, Product Ideation)
- **Community** (3 variants + Builder Community, Culture)
- **Growth** (3 variants + Cost Savings, Outcomes)
- **Expertise** (3 variants)
- **Cloud Computing, Cloud Migration, Cloud Flexibility**
- **Building Securely, Code Matching, End-to-End**
- **Sustainability**
- **7-Layers, Agility**

### Illustration Usage in HyperFrames

- Use as background layers (with overlay/opacity) behind text
- Use as hero elements in title cards or section dividers
- Use as supporting visuals during explanatory sections
- Apply subtle Ken Burns (scale + pan) animation for visual interest
- Never crop illustrations below 60% of their original composition — the visual balance depends on the full shape

### Pattern Backgrounds

Three pattern types available for textured backgrounds:

- **Abstract** — organic flowing shapes (Light/Medium/Dark × Green/Orange/Blue/Purple/Magenta)
- **Code** — stylized code-block patterns (same color variants)
- **Modular** — geometric grid patterns

Use patterns at 20–40% opacity as texture behind primary content. They add depth without competing with foreground elements.

---

## Social Video Structure (from AWS Social Toolkit)

Official AWS social videos follow this composition formula:

```
Animated Gradient BG (6s loop) → Content overlaid → Animated End Card (5s)
```

- **Background:** One of the 6 animated gradients running behind all content. Loops for the video duration.
- **Text:** Amazon Ember Display Regular for headlines, Ember Mono Regular for labels/captions. White text on dark gradients, dark text on light gradients.
- **Content:** Overlaid on the gradient — can include stock footage, text cards, or both.
- **End card:** One of the 6 animated end cards appended as the final 5 seconds.
- **Formats:** 9×16 (Reels/TikTok/Stories) and 1×1 (Feed posts). NOT 16×9 — this toolkit is social-first.

### Color Rules (updated from Social Toolkit)

- Gradients are the ONLY backgrounds. No solid color backgrounds for official social content.
- Text must be white (`#FFFFFF`) on dark gradient options (1, 2, 3) and dark (`#06080A` or `#1B232D`) on light options (4, 5, 6).
- AWS Orange (`#FF9900`) is reserved for the AWS logo only. Don't use it as a text or accent color.
- No additional accent colors beyond what's in the gradient — the gradient IS the color palette for that video.

---

## Grid & Layout

Less rigid than DevEx. Compositions should feel spacious and editorial.

- **16×9 (1920×1080):** Primary format for official content. 80px safe margin on all sides minimum.
- **9×16 (1080×1920):** For official Instagram/TikTok content. More formal than DevEx shorts.
- Large type, generous whitespace, let the content breathe.
- Illustrations and gradient backgrounds can bleed to edges (no padding required for decorative elements).
- Text containers should have consistent internal padding (40–80px).

---

## Motion & Animation

More cinematic than DevEx. Slower easing, more depth.

- **Entrances:** Fade + subtle scale (0.95 → 1.0) with `power2.out` easing, 0.6–0.8s duration
- **Text reveals:** Word-by-word or line-by-line with gentle stagger (0.1–0.15s between lines)
- **Illustrations:** Ken Burns (slow zoom 1.0 → 1.05 over 4–6s) or gentle parallax
- **Transitions:** Crossfades (0.5–1s), soft wipes, or gradient reveals — NOT hard cuts or pixel transitions
- **Data/metrics:** Count-up animations for numbers, bar chart grows
- **Background motion:** Subtle gradient shift or pattern parallax to prevent static feeling
- **Pacing:** Slower than DevEx. Hold on key frames 1.5–2s for readability.

---

## Component Inventory

### Social (9×16, 1×1) — from Social Toolkit

| Component              | Style                                                    |
| ---------------------- | -------------------------------------------------------- |
| Animated Gradient BG   | 6 options (3 dark, 3 light), 6s looping                  |
| End Card               | 6 options matching gradient palette, 5s animated         |
| Animated Logo          | AWS logo reveal with alpha                               |

### Broadcast (16×9) — from Broadcast Toolkit

| Component              | Key Properties                                           |
| ---------------------- | -------------------------------------------------------- |
| Open Card              | Gradient BG, eyebrow (Ember Mono @40), headline (Ember Display @86), optional speaker names, logo, transition out |
| Lower Third (Text)     | 1–2 speakers, name (Ember Display @48) + title (@30), Y-position adjustable, light/dark text toggle |
| Lower Third (Gradient) | Same as text but with animated gradient background behind the names |
| End Card               | 6 gradient colorsets, optional URL, copyright, transition in |
| Background Gradient    | 6 options (same palette as social), 16×9 format          |
| PiPs (Animated)        | 2–5 speakers or speaker+content layouts, gradient border, logo optional |
| PiPs (Static)          | Same layouts without animation                           |
| Text & Logo            | Standalone title card — eyebrow (Mono @40) + headline (Display @86), dark/light mode, logo |
| UI Guide               | Safe zone overlays (universal + YouTube)                 |

### Typography (confirmed from both toolkits)

- **Headlines:** AmazonEmberDisplay-Regular @ 86px (broadcast) — note: Regular weight, NOT Bold
- **Eyebrows:** AmazonEmberMono-Regular @ 40px, uppercase
- **Names:** AmazonEmberDisplay-Regular @ 48px
- **Titles/roles:** AmazonEmberDisplay-Regular @ 30px
- **URLs/small text:** AmazonEmberDisplay-Regular @ 80px (end card)

**Important difference from what I assumed earlier:** The official broadcast toolkit uses Ember Display **Regular** for everything, not Bold. Bold is not used in these templates. This matches the social toolkit fonts (also Regular only). The full weight range (Light through Heavy) is available in the font family but the official templates stick to Regular weight.

See `components.md` for HTML/CSS implementation patterns.

---

## File Structure

This style guide is fully self-contained — all referenced assets are bundled.

```
aws-official/
├── DESIGN.md               ← this file
├── components.md           ← HTML/CSS patterns
├── fonts/                  ← all 5 Display weights + Mono Regular/Bold
│   ├── AmazonEmberDisplay_Lt.woff2
│   ├── AmazonEmberDisplay_Rg.woff2
│   ├── AmazonEmberDisplay_Md.woff2
│   ├── AmazonEmberDisplay_Bd.woff2
│   ├── AmazonEmberDisplay_He.woff2
│   ├── AmazonEmberMono_Rg.woff2
│   └── AmazonEmberMono_Bd.woff2
└── assets/                 ← curated brand graphics (1920×—px max, video-ready)
    ├── illustrations/      ← 10 curated AWS illustrations (JPG q80)
    │   ├── AWS_Blocks_RGB_Dark.jpg
    │   ├── AWS_Blocks_RGB_Light.jpg
    │   ├── AWS_Illustration_RGB_Flat_AI-Code_1.jpg
    │   ├── AWS_Illustration_RGB_Flat_Builder-Community_1.jpg
    │   ├── AWS_Illustration_RGB_Flat_Building-Securely_1.jpg
    │   ├── AWS_Illustration_RGB_Flat_Cloud-Computing_1.jpg
    │   ├── AWS_Illustration_RGB_Flat_Code-Matching_1.jpg
    │   ├── AWS_Illustration_RGB_Flat_Connectivity_1.jpg
    │   ├── AWS_Illustration_RGB_Flat_Data_1.jpg
    │   └── AWS_Illustration_RGB_Flat_Innovation_1.jpg
    ├── gradients/          ← 12 gradients across 3 brand palettes (JPG q85)
    │   ├── AWS_GradientLibrary_RGB_ColorPalette01_CP01_{Dark,Light}_{A-1,B-1}.jpg
    │   ├── AWS_GradientLibrary_RGB_ColorPalette02_CP02_{Dark,Light}_{A-1,B-1}.jpg
    │   └── AWS_GradientLibrary_RGB_ColorPalette03_CP03_{Dark,Light}_{A-1,B-1}.jpg
    └── patterns/           ← 9 pattern backgrounds across 3 categories
        ├── AWS_PatternLibrary_RGB_Abstract_{1A_LightGreen,2C_MediumBlue,3D_DarkPurple}.jpg
        ├── AWS_PatternLibrary_RGB_Code_{1A_LightGreen,2C_MediumBlue,3D_DarkPurple}.png
        └── AWS_PatternLibrary_RGB_Modular_{1A,2C,3D}.png
```

The bundled assets cover the most common AWS branded scenarios. The full agency-delivered library has 60+ illustrations, 144 gradients, and 36 patterns — if you need a specific illustration that isn't bundled, source it from the original AWS brand kit.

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

**Beat-to-component mapping for this style:** gradient backgrounds set mood but never carry the
hook alone — the hook is a picturable line or moment; illustrations and count-up metrics carry
mechanism beats; hold the click frame 1.5–2s; the animated end card IS the small landing (the
AWS logo appears there, not at the open).

## Frames — align to the channel, not the template

Frame choice follows `docs/video-production.md` § Best frame per channel.

| Frame | Resolution | Serves | Guidance in this style |
|---|---|---|---|
| 9:16 | 1080x1920 | Reels, Stories, TikTok (candidate) | Toolkit-native: gradients, end cards, and logo animations ship in 9×16. Keep the middle 4:5 band center-safe. |
| 4:5 | 1080x1350 | LinkedIn feed, Instagram feed | **Preferred feed format** (outperforms 1×1). The toolkit does not ship 4:5 assets — center-crop the 9×16 animated gradients/end cards, which are safe to crop (gradients have no fixed subject; keep the AWS logo fully inside the band on end cards). |
| 1:1 | 1080x1080 | Feed fallback | Toolkit-native. Acceptable when using stock toolkit assets unmodified; 4:5 is preferred when composing. |
| 16:9 | 1920x1080 | YouTube long-form, presentations, broadcast | Broadcast toolkit rules apply (80px safe margins). |

This amends the earlier "Feed posts = 1×1" note: 1×1 remains supported (toolkit-native),
but 4:5 is the performance-preferred feed frame.

---

## R043 video: reference-format overrides

This video follows the format of the re:Invent recap reference video (16:9, 1920x1080, 30 fps). Where that format and this guide disagree, the reference wins. Conflicts and how they were resolved:

| Guide says | Reference format says | Used in this video |
|---|---|---|
| Orange `#FF9900` is for the AWS logo only; no orange as a text or accent color | Orange `#FF6200` chapter label, progress bar, frame border, colon in the wordmark | Reference wins: `#FF6200` accent, `#80DF67` green for allowed and the preview chip. The AWS logo keeps its own supplied colors |
| Regular weight only, "official toolkits do not use bold" | Bold headlines, bold spaced-caps chapter label | Reference wins: Ember Display Heavy for headlines, wordmark and label; Regular for subtitles |
| Gradient backgrounds from the six toolkit options | Black base, purple glow bottom left, orange glow top right, faint dot grid | Reference wins: drawn in CSS |
| Never open on a logo or wordmark (four-beat arc) | Black opening with the re:Invent wordmark | Reference wins for the first 2.6 s; the hook (scene 3) is a picturable problem |
| Minimum text size 30 px | Small mono tags and chapter label | Chapter label, mono tags and policy lines 28 px |
| 9x16 and 1x1 for social | 16:9 for customer presentations | 16:9 |

Not used from the reference: the "NOW SPEAKING" badge, the bottom transcript bar, the "AI-GENERATED VOICES" label. The panel is 720 px tall instead of 640 px because the transcript bar is gone.
