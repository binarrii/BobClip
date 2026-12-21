# BobClip Website

Static marketing site for **BobClip**, deployed to `https://bobclip.skyviiew.com/` via Cloudflare Workers static assets and built with the `design-taste-frontend` (`taste-skill 2.5.1`) system.

## Aesthetic System

- **Page kind**: `software` (`page-type="software"`, `site-kind="software"`)
- **Palette (`green-black-bone`)**: Deep slate-forest background `#161c1a`, elevated surface `#1f2725`, warm bone ink `#e3e2da`, sage accent `#9fc7b8`, paired with sage/mist light card grounds.
- **Typography (`epilogue`)**: `Epilogue` for display/UI/body + `JetBrains Mono` for code snippets and XPC identifiers (`--ly-scale: 0.97`).
- **Hero composition**: `hero-collage` with interactive `gradient-mesh` (seed 37), a dual-tab stage defaulting to the 60fps Built-in Actions + NextAI Translator showcase video (with 9 clickable chapter pills) alongside the interactive macOS `Draft.md` selection preview (`Prose` / `URL` / `Snippet`).
- **Visual craft**: Interactive Settings Studio (`General`, `Actions`, `Apps & Rules`, `About`) with live bar theme and size switching; `#extensions` featuring `liquid-type` interaction headline, `painterly-landscape` (still, seed 17) `#bobclip` YAML snippet card, and `hub` diagram of `BobClipScriptRunner.xpc`.
- **Download targets**: Primary CTAs across navigation, hero, and closing footer point uniformly to `https://github.com/binarrii/BobClip/releases/latest`, with Release notes pointing to `https://github.com/binarrii/BobClip/releases`.

## SEO & GEO Architecture

- **Rich Structured Data (`application/ld+json`)**: Every localized page ships an 8-node Schema.org `@graph` containing `Organization` (`Skyviiew` + `512x512` `ImageObject` logo), `WebSite`, `ImageObject` (`#primaryimage` `1440x900` social card), `BreadcrumbList`, `WebPage` (with `dateModified` and `SpeakableSpecification`), `SoftwareApplication` (free `$0 USD` `Offer`, `featureList`, `screenshot`, `softwareRequirements`), `SoftwareSourceCode` (`Swift 6`), and 5-question `FAQPage` synced with visible FAQ content.
- **Multilingual & Social Discovery**: Pre-rendered static routes with `<link rel="canonical">`, `hreflang` alternates (`en`, `es`, `zh-Hans`, `zh-Hant`, `x-default`), localized `keywords`, `og:site_name`, explicit `og:image:type`/`width`/`height`, `twitter:image:alt`, and localized `site.webmanifest`.
- **Machine-Readable GEO Feeds (`llms.txt` & `llms-full.txt`)**: Concise (`llms.txt`) and full technical reference (`llms-full.txt`, covering specs, built-in actions, inline `#bobclip` snippets, `BobClipScriptRunner.xpc` architecture, privacy model, and FAQs) generated per locale and advertised via both HTML `<link rel="alternate">` and HTTP `Link` response headers.
- **Crawl Budget, Sitemaps & Caching (`_headers`, `sitemap.xml`, `robots.txt`)**: `sitemap.xml` includes `<lastmod>`, `image:sitemap` entries for social cards + app icon, and `xhtml:link` alternates; `robots.txt` explicitly permits search and AI crawlers (`Googlebot`, `Google-Extended`, `Bingbot`, `Applebot`, `Applebot-Extended`, `OAI-SearchBot`, `GPTBot`, `ChatGPT-User`, `PerplexityBot`, `Perplexity-User`, `DuckDuckBot`, `DuckAssistBot`, `Amazonbot`, `YouBot`) while disallowing Anthropic crawlers (`ClaudeBot`, `Claude-Web`, `Claude-User`, `Claude-SearchBot`, `anthropic-ai`) per `MITNC-1.0`; `.assetsignore` excludes unused kit demo files from Cloudflare Workers uploads and search indexing; `_headers` configures `Content-Language`, `X-Robots-Tag`, strict security/privacy headers (`Referrer-Policy`, `Permissions-Policy`, `X-Frame-Options`, `nosniff`), and bfcache-safe `Cache-Control`.

## Localized Editions

Pre-rendered static routes match BobClip's four in-app display languages:

- `/` — English (`en`) · [llms.txt](https://bobclip.skyviiew.com/llms.txt) · [llms-full.txt](https://bobclip.skyviiew.com/llms-full.txt)
- `/es/` — Español (`es`) · [llms.txt](https://bobclip.skyviiew.com/es/llms.txt) · [llms-full.txt](https://bobclip.skyviiew.com/es/llms-full.txt)
- `/zh-CN/` — 简体中文 (`zh-Hans` / `zh-CN`) · [llms.txt](https://bobclip.skyviiew.com/zh-CN/llms.txt) · [llms-full.txt](https://bobclip.skyviiew.com/zh-CN/llms-full.txt)
- `/zh-Hant/` — 繁體中文 (`zh-HK` / `zh-Hant`) · [llms.txt](https://bobclip.skyviiew.com/zh-Hant/llms.txt) · [llms-full.txt](https://bobclip.skyviiew.com/zh-Hant/llms-full.txt)

## Ko-fi

The official Ko-fi floating tip widget (`angelasimmons`) is configured in `scripts/build.mjs` and loaded on idle by `public/kofi.js` from `storage.ko-fi.com`, using `#9fc7b8` background and `#161c1a` ink to match the `green-black-bone` palette. Its localized button label comes from each locale's `support_me` string, and the `Project` footer column plus `llms.txt` / `llms-full.txt` expose a direct `https://ko-fi.com/angelasimmons` fallback link if JavaScript is disabled or the CDN is blocked.

## Commands

```bash
npm run render:demo   # Render 60fps Built-in Actions MP4, poster, and README preview GIF
npm run build         # Build all 4 static editions, llms.txt, llms-full.txt, manifests, sitemap.xml, _headers
npm run check         # Build + verify SEO metadata, JSON-LD graph, GEO feeds, FAQ parity & clean branding
npm run check:deploy  # Run build + wrangler dry-run validation
npm run deploy        # Run npm run check + deploy public/ static assets to Cloudflare Workers
```
