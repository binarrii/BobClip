# BobClip Website Validation Report

## Automated Checks Summary (Ko-fi & Release Verification)

- **Build, SEO, GEO & Ko-fi Integrity (`npm run check`)**:
  - Verified clean build of `en` (`/`), `es` (`/es/`), `zh-CN` (`/zh-CN/`), and `zh-Hant` (`/zh-Hant/`).
  - Verified 8-node Schema.org JSON-LD graph (`Organization`, `WebSite`, `ImageObject`, `BreadcrumbList`, `WebPage` with `dateModified` & `speakable`, `SoftwareApplication` with `$0 USD` `Offer` & 6-item `featureList`, `SoftwareSourceCode` with `Swift 6`, and 5-question `FAQPage` parity), `<link rel="canonical">`, `hreflang`, social metadata dimensions, localized `site.webmanifest`, both `llms.txt` and `llms-full.txt` feeds per locale (including `https://ko-fi.com/angelasimmons`), `sitemap.xml` with `<lastmod>` & `<image:image>`, `robots.txt` crawler allowances, HTTP `Link` / `X-Robots-Tag` / `Content-Language` `_headers`, language routing persistence, `/kofi.js` + `site-i18n.kofi` (`angelasimmons` + localized `support_me`), and zero forbidden legacy branding references.
- **Copy Lint (`copy-lint.mjs` across all 4 locales `--kind software`)**:
  - `public/index.html` (`302 words`, `20` sentences, mean `12.4` words): **`0 FAIL, 0 WARN`**.
  - `public/es/index.html` (`361 words`, `17` sentences, mean `17.9` words): **`0 FAIL, 0 WARN`**.
  - `public/zh-CN/index.html` (`158 words`): **`0 FAIL, 0 WARN`**.
  - `public/zh-Hant/index.html` (`158 words`): **`0 FAIL, 0 WARN`**.
- **Layout & Geometry (`layout/check.mjs` across `1440x900, 1024x768, 820x1180, 768x1024, 390x844`)**:
  - **`no findings`** across all 5 viewports.
- **Performance (`perf.mjs public/index.html --root public`)**:
  - **1440px**: **`0 FAIL, 1 WARN`** (non-blocking `below-fold images not lazy` on `app-icon.png`) — `963.7 KiB` total transfer, `51` requests (`49` by load), `2` font families (`Epilogue`, `JetBrains Mono`, `92.5 KiB`), `0` long tasks (WebGL off), `0 ms` blocking time, `236 ms` FCP, `256 ms` LCP, `0.010` CLS.
  - **390px**: **`0 FAIL, 1 WARN`** (non-blocking `below-fold images not lazy` on `app-icon.png`) — `759.5 KiB` total transfer, `50` requests (`48` by load), `2` font families (`Epilogue`, `JetBrains Mono`, `101.8 KiB`), `0` long tasks (WebGL off), `0 ms` blocking time, `240 ms` FCP, `256 ms` LCP, `0.000` CLS (`SUMMARY: 0 FAIL, 2 WARN -> WARN`).
- **Finish Gate (`gate.mjs public/index.html --root public`)**:
  - **`GATE: PASS`** (`no open FAIL`, `12` non-blocking WARNs, `1` waived finding in `.taste-skill/waivers.json`: `nav-covers` on `div.floatingchat-container-wrap-mobi` for the third-party Ko-fi floating tip widget fixed at bottom-left, with mobile footer clearance and `body.nav-locked` hiding handled in `site.css`).
- **Ko-fi Live Overlay Verification (headless Chrome on `/` and `/zh-CN/`)**:
  - Confirmed `window.kofiWidgetOverlay` renders the floating Ko-fi tip pill (`180x65` at `1440x900`, `180x50` at `390x844`) on `/` and `/zh-CN/`, and hides (`display: none`) when `body.nav-locked` is set at `390x844`.
