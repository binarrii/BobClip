# BobClip Website Validation Report

## Automated Checks Summary

- **Build & Localization Integrity (`npm run check`)**:
  - Verified clean build of `en` (`/`), `es` (`/es/`), `zh-CN` (`/zh-CN/`), and `zh-Hant` (`/zh-Hant/`).
  - Passed static HTML, GitHub Releases download CTA, FAQ parity, GEO (`/llms.txt`, `sitemap.xml`, `robots.txt`), language routing preference persistence, and zero forbidden legacy branding checks across all four locales.
- **Copy Lint (`copy-lint.mjs public/index.html --kind software`)**:
  - `0 FAIL, 0 WARN` (`300 words`, mean `12.4` words per sentence).
- **Multi-Viewport Consistency (`consistency.mjs`)**:
  - Full un-skipped 5-width sweep (`1440, 1024, 820, 768, 390` + rhythm `1440, 820, 768, 390`, plus first-screen checks at `1280, 1152, 896` and `320x640` mobile walk): **`0 FAIL`** (after fixing `#extensions` XPC hub contrast).
  - Post-mobile-padding refinement quick sweep (`--quick --widths 390 --rhythm-widths 390`): **`0 FAIL`** (6 non-blocking WARNs), `320x640` `0 FAIL`, first screens `1280, 1152, 1024, 896, 768` `0 FAIL, 0 WARN`.
- **Layout Geometry (`layout/check.mjs`)**:
  - Verified across `1440x900`, `1024x768`, `820x1180`, `768x1024`, and `390x844`: **`no findings`** on all 5 viewports (`heights 1 1 1 1 1` across `en`, `es`, `zh-CN`, `zh-Hant`, and `390` mobile tiles).
- **Performance (`perf.mjs public/index.html --root public`)**:
  - **1440px**: `0 FAIL` — `706.7 KiB` total transfer, `38` requests, `2` font families (`Epilogue`, `JetBrains Mono`, `66.1 KiB`), `0` long tasks (WebGL off), `0 ms` blocking time, `260 ms` FCP, `276 ms` LCP, `0.010` CLS.
  - **390px**: `0 FAIL` — `493.1 KiB` total transfer, `37` requests, `0` long tasks (WebGL off), `252 ms` FCP, `272 ms` LCP, `0.000` CLS (`0 FAIL, 2 WARN` total, both non-blocking `below-fold images not lazy` on reused `app-icon.png`).
- **Final Finish Gate (`gate.mjs public/index.html --root public`)**:
  - **`GATE: PASS`** (`no open FAIL`, 12 non-blocking WARNs).
