# BobClip Website Validation Report

## Automated Checks Summary (SEO & GEO Release)

- **Build, SEO & GEO Integrity (`npm run check`)**:
  - Verified clean build of `en` (`/`), `es` (`/es/`), `zh-CN` (`/zh-CN/`), and `zh-Hant` (`/zh-Hant/`).
  - Verified 8-node Schema.org JSON-LD graph (`Organization`, `WebSite`, `ImageObject`, `BreadcrumbList`, `WebPage` with `dateModified` & `speakable`, `SoftwareApplication` with `$0 USD` `Offer` & 6-item `featureList`, `SoftwareSourceCode` with `Swift 6`, and 5-question `FAQPage` parity), `<link rel="canonical">`, `hreflang`, social metadata dimensions, localized `site.webmanifest`, both `llms.txt` and `llms-full.txt` feeds per locale, `sitemap.xml` with `<lastmod>` & `<image:image>`, `robots.txt` crawler allowances, HTTP `Link` / `X-Robots-Tag` / `Content-Language` `_headers`, language routing persistence, and zero forbidden legacy branding references.
- **Copy Lint (`copy-lint.mjs` across all 4 locales `--kind software`)**:
  - `public/index.html` (`300 words`, mean `12.4` words/sentence): **`0 FAIL, 0 WARN`**.
  - `public/es/index.html` (`360 words`, mean `17.9` words/sentence): **`0 FAIL, 0 WARN`**.
  - `public/zh-CN/index.html` (`157 words`): **`0 FAIL, 0 WARN`**.
  - `public/zh-Hant/index.html` (`157 words`): **`0 FAIL, 0 WARN`**.
- **Performance (`perf.mjs public/index.html --root public`)**:
  - **1440px**: **`0 FAIL`** — `922 KiB` total transfer, `40` requests, `2` font families (`Epilogue`, `JetBrains Mono`, `66.1 KiB`), `0` long tasks (WebGL off), `0 ms` blocking time, `256 ms` FCP, `272 ms` LCP, `0.010` CLS.
  - **390px**: **`0 FAIL`** — `708.4 KiB` total transfer, `39` requests, `0` long tasks (WebGL off), `0 ms` blocking time, `236 ms` FCP, `252 ms` LCP, `0.000` CLS (`0 FAIL, 2 WARN` total, both non-blocking `below-fold images not lazy` on reused `app-icon.png`).
- **Finish Gate (`gate.mjs public/index.html --root public`)**:
  - **`GATE: PASS`** (`no open FAIL`, 13 non-blocking WARNs).
- **Prior Visual & Geometry Verification (preserved with zero visible layout/CSS changes)**:
  - Full 5-width `consistency.mjs` (`1440, 1024, 820, 768, 390` + rhythm + `1280/1152/896` + `320x640`) & `390` quick post-padding sweep: `0 FAIL`; `layout/check.mjs` across `1440x900, 1024x768, 820x1180, 768x1024, 390x844`: `no findings`.
