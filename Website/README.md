# BobClip Website

Static marketing site for **BobClip**, deployed to `https://bobclip.skyviiew.com/` via Cloudflare Workers static assets and built with the `design-taste-frontend` (`taste-skill 2.5.1`) system.

## Aesthetic System

- **Page kind**: `software` (`page-type="software"`, `site-kind="software"`)
- **Palette (`green-black-bone`)**: Deep slate-forest background `#161c1a`, elevated surface `#1f2725`, warm bone ink `#e3e2da`, sage accent `#9fc7b8`, paired with sage/mist light card grounds.
- **Typography (`epilogue`)**: `Epilogue` for display/UI/body + `JetBrains Mono` for code snippets and XPC identifiers (`--ly-scale: 0.97`).
- **Hero composition**: `hero-collage` with interactive `gradient-mesh` (seed 37), live macOS document selection preview (`Prose` / `URL` / `Snippet`), and `Draft.md` action popover.
- **Visual craft**: Interactive Settings Studio (`General`, `Actions`, `Apps & Rules`, `About`) with live bar theme and size switching; `#extensions` featuring `liquid-type` interaction headline, `painterly-landscape` (still, seed 17) `#bobclip` YAML snippet card, and `hub` diagram of `BobClipScriptRunner.xpc`.
- **Download targets**: Primary CTAs across navigation, hero, and closing footer point uniformly to `https://github.com/binarrii/BobClip/releases/latest`, with Release notes pointing to `https://github.com/binarrii/BobClip/releases`.

## Localized Editions

Pre-rendered static routes match BobClip's four in-app display languages:

- `/` — English (`en`)
- `/es/` — Español (`es`)
- `/zh-CN/` — 简体中文 (`zh-Hans` / `zh-CN`)
- `/zh-Hant/` — 繁體中文 (`zh-HK` / `zh-Hant`)

Each route ships dedicated Open Graph / Twitter `summary_large_image` social cards (`share.jpg`), JSON-LD `SoftwareApplication` + `FAQPage` structured data, `<link rel="alternate" hreflang="...">`, and `/llms.txt` discovery metadata.

## Commands

```bash
npm run build         # Build all 4 static editions, sitemap.xml, _headers, llms.txt
npm run check         # Build + run localization, CTA, GEO, FAQ parity & clean branding checks
npm run check:deploy  # Run build checks + wrangler dry-run validation
npm run deploy        # Deploy public/ static assets to Cloudflare Workers (bobclip.skyviiew.com)
```
