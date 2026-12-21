import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import vm from 'node:vm';
import { locales } from '../locales/registry.mjs';

const root = new URL('../public/', import.meta.url);
const origin = 'https://bobclip.skyviiew.com';
const sitemap = fs.readFileSync(new URL('sitemap.xml', root), 'utf8');
const headers = fs.readFileSync(new URL('_headers', root), 'utf8');
const plain = text => text
  .replace(/<[^>]*>/g, '')
  .replaceAll('&amp;', '&')
  .replaceAll('&lt;', '<')
  .replaceAll('&gt;', '>')
  .replaceAll('&quot;', '"')
  .replaceAll('&#39;', "'")
  .replace(/\s+/g, ' ')
  .trim();
const scriptData = (html, id) => JSON.parse(html.match(new RegExp(`<script id="${id}" type="application/json">([\\s\\S]*?)<\\/script>`))[1]);
const expectedAlternates = Object.fromEntries([...locales.map(({ lang, path: p }) => [lang, origin + p]), ['x-default', `${origin}/`]]);
const routes = Object.fromEntries(locales.map(({ id, path: p }) => [id, p]));

const forbiddenBrandPattern = new RegExp('pop' + 'clip', 'i');

// Enforce zero-mention branding rule across all files in Website/ (excluding node_modules & assets).
function assertNoLegacyBranding(dir) {
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    if (['node_modules', '.taste-skill', 'assets', 'shots'].includes(entry.name)) continue;
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) {
      assertNoLegacyBranding(full);
    } else if (/\.(html|css|js|mjs|json|txt|md|xml|jsonc)$/i.test(entry.name)) {
      const content = fs.readFileSync(full, 'utf8');
      assert.ok(!forbiddenBrandPattern.test(content), `Forbidden third-party brand reference found in ${full}`);
    }
  }
}
assertNoLegacyBranding(new URL('../', import.meta.url).pathname);

for (const entry of locales) {
  const locale = entry.id;
  const catalog = JSON.parse(fs.readFileSync(new URL(`../locales/${locale}.json`, import.meta.url), 'utf8'));
  const m = { ...catalog, ...entry, html_lang: entry.lang };
  const canonical = origin + m.path;
  assert.ok(headers.includes(`${m.path}\n  Content-Language: ${m.lang}\n`));
  assert.ok(headers.includes(`Link: <${canonical}llms.txt>; rel="alternate"; type="text/plain", <${canonical}llms-full.txt>; rel="service-doc"; type="text/plain"`));
  assert.ok(headers.includes(`${m.path}llms.txt\n  Content-Language: ${m.lang}\n  Content-Type: text/plain; charset=utf-8`));
  assert.ok(headers.includes(`${m.path}llms-full.txt\n  Content-Language: ${m.lang}\n  Content-Type: text/plain; charset=utf-8`));
  assert.ok(headers.includes(`${m.path}site.webmanifest\n  Content-Language: ${m.lang}\n  Content-Type: application/manifest+json; charset=utf-8`));
  const html = fs.readFileSync(new URL(`${m.path.slice(1)}index.html`, root), 'utf8');
  const schema = JSON.parse(html.match(/<script type="application\/ld\+json">([\s\S]*?)<\/script>/)[1]);
  const org = schema['@graph'].find(item => item['@type'] === 'Organization');
  const app = schema['@graph'].find(item => item['@type'] === 'SoftwareApplication');
  const source = schema['@graph'].find(item => item['@type'] === 'SoftwareSourceCode');
  const page = schema['@graph'].find(item => item['@type'] === 'WebPage');
  const website = schema['@graph'].find(item => item['@type'] === 'WebSite');
  const primaryImage = schema['@graph'].find(item => item['@type'] === 'ImageObject');
  const breadcrumb = schema['@graph'].find(item => item['@type'] === 'BreadcrumbList');

  assert.ok(html.includes(`<html lang="${m.lang}" dir="${m.dir}" data-locale="${locale}"`));
  assert.equal(plain(html.match(/<title>(.*?)<\/title>/)[1]), m.meta_title);
  assert.ok(html.includes(`<link rel="canonical" href="${canonical}">`));
  assert.ok(html.includes(`<meta name="keywords" content="${m.keywords}">`));
  assert.ok(html.includes('<meta property="og:site_name" content="BobClip">'));
  assert.ok(html.includes(`<meta property="og:url" content="${canonical}">`));
  assert.ok(html.includes(`<meta property="og:locale" content="${m.og}">`));
  assert.ok(html.includes('<meta property="og:image:type" content="image/jpeg">'));
  assert.ok(html.includes('<meta property="og:image:width" content="1440">'));
  assert.ok(html.includes('<meta property="og:image:height" content="900">'));
  assert.ok(html.includes('name="twitter:image:alt"'));
  assert.ok(html.includes(`<link rel="alternate" type="text/markdown" href="${canonical}llms-full.txt"`));
  assert.ok(html.includes(`<link rel="manifest" href="${m.path}site.webmanifest">`));
  assert.ok(html.includes('src="/media/app-icon.png" alt="" width="32" height="32" fetchpriority="high"'));
  assert.equal((html.match(/property="og:locale:alternate"/g) ?? []).length, locales.length - 1);
  for (const [lang, url] of Object.entries(expectedAlternates)) {
    assert.ok(html.includes(`<link rel="alternate" hreflang="${lang}" href="${url}">`), `${locale}: missing alternate ${lang}`);
  }
  assert.equal((html.match(/hreflang="x-default"/g) ?? []).length, 1);

  assert.equal(org.name, 'Skyviiew');
  assert.equal(app.name, 'BobClip');
  assert.equal(app.softwareVersion, '1.2.3');
  assert.equal(app.fileSize, '20387272 bytes');
  assert.equal(app.inLanguage.length, 4);
  assert.equal(app.downloadUrl, 'https://github.com/binarrii/BobClip/releases/download/v1.2.3/BobClip-1.2.3-universal.dmg');
  assert.equal(app.releaseNotes, 'https://github.com/binarrii/BobClip/releases/tag/v1.2.3');
  assert.equal(app.offers.price, '0');
  assert.equal(app.offers.priceCurrency, 'USD');
  assert.equal(app.featureList.length, 6);
  assert.equal(app.screenshot, `${canonical}share.jpg`);
  assert.equal(source.programmingLanguage, 'Swift 6');
  assert.equal(source.codeRepository, 'https://github.com/binarrii/BobClip');
  assert.equal(source.license, 'https://github.com/binarrii/BobClip/blob/main/LICENSE');
  assert.equal((html.split(`href="${app.downloadUrl}"`).length - 1), 3);
  assert.ok(!html.includes('{{'), `${locale}: unresolved template token`);
  assert.equal(page.url, canonical);
  assert.equal(page.inLanguage, m.lang);
  assert.ok(page.dateModified);
  assert.equal(page.speakable['@type'], 'SpeakableSpecification');
  assert.equal(primaryImage.width, 1440);
  assert.equal(primaryImage.height, 900);
  assert.equal(breadcrumb.itemListElement.length, m.path === '/' ? 1 : 2);
  assert.deepEqual(website.inLanguage, locales.map(item => item.lang));

  // Verify open FAQ parity with FAQPage JSON-LD
  const faq = schema['@graph'].find(item => item['@type'] === 'FAQPage');
  const visibleFaq = [...html.matchAll(/<div class="faq__item"><h3>(.*?)<\/h3><p>([\s\S]*?)<\/p><\/div>/g)];
  assert.equal(faq.mainEntity.length, 5);
  assert.equal(visibleFaq.length, 5);
  faq.mainEntity.forEach((question, index) => {
    assert.equal(question.name, plain(visibleFaq[index][1]));
    assert.equal(question.acceptedAnswer.text, plain(visibleFaq[index][2]));
  });

  // Verify all local assets resolve
  for (const match of html.matchAll(/(?:src|href)="([^"#][^"]*)"/g)) {
    const target = new URL(match[1], canonical);
    if (target.origin !== origin) continue;
    const localPath = target.pathname.endsWith('/') ? `${target.pathname}index.html` : target.pathname;
    assert.ok(fs.existsSync(new URL(localPath.slice(1), root)), `${locale}: missing asset ${target.pathname}`);
  }

  // Verify Hero dual-tab video showcase (Video Demo default first tab + 9 action chapter pills)
  assert.ok(html.includes('id="hero-tab-video" aria-selected="true"'), `${locale}: hero-tab-video must be default selected`);
  assert.ok(html.includes('id="hero-tab-interactive" aria-selected="false"'), `${locale}: missing hero-tab-interactive`);
  assert.ok(html.includes('src="/media/builtin-actions-demo.mp4?v=2"'), `${locale}: missing hero demo video source`);
  assert.ok(html.includes('poster="/media/builtin-actions-poster.jpg"'), `${locale}: missing hero demo video poster`);
  assert.equal((html.match(/class="bc-chapter-pill/g) ?? []).length, 9, `${locale}: expected 9 video chapter pills`);

  // Verify About website & GitHub links inside Studio and Ko-fi widget integration
  assert.ok(html.includes('href="https://bobclip.skyviiew.com/"'), `${locale}: missing About website link`);
  assert.ok(html.includes('href="https://github.com/binarrii/BobClip"'), `${locale}: missing GitHub link`);
  assert.ok(html.includes('href="https://ko-fi.com/angelasimmons"'), `${locale}: missing Ko-fi link`);
  assert.ok(html.includes('src="/kofi.js"'), `${locale}: missing /kofi.js script tag`);
  assert.ok(fs.existsSync(new URL('kofi.js', root)), `${locale}: missing public/kofi.js`);

  const choices = Object.fromEntries([...html.matchAll(/data-language-choice="([^"]+)" href="([^"]+)"/g)].map(match => [match[1], match[2]]));
  assert.deepEqual(choices, { system: '/?lang=system', ...routes });

  const geo = fs.readFileSync(new URL(`${m.path.slice(1)}llms.txt`, root), 'utf8');
  const geoFull = fs.readFileSync(new URL(`${m.path.slice(1)}llms-full.txt`, root), 'utf8');
  const manifest = JSON.parse(fs.readFileSync(new URL(`${m.path.slice(1)}site.webmanifest`, root), 'utf8'));
  assert.equal(manifest.lang, m.lang);
  assert.equal(manifest.start_url, m.path);
  for (const doc of [geo, geoFull]) {
    assert.ok(doc.includes(app.downloadUrl));
    assert.ok(doc.includes('https://github.com/binarrii/BobClip/releases/download/v1.2.3/SHA256SUMS.txt'));
    assert.ok(doc.includes('https://ko-fi.com/angelasimmons'));
    assert.ok(!forbiddenBrandPattern.test(doc));
    for (const edition of locales) {
      assert.ok(doc.includes(`](${origin + edition.path})`));
      assert.ok(doc.includes(`](${origin + edition.path}llms.txt)`));
      assert.ok(doc.includes(`](${origin + edition.path}llms-full.txt)`));
    }
  }
  assert.ok(geoFull.includes('com.bobclip.app'));
  assert.ok(geoFull.includes('BobClipScriptRunner.xpc'));
  assert.ok(geoFull.includes('BOBCLIP_TEXT'));
  const documentation = `https://github.com/binarrii/BobClip/blob/main/${entry.readme}`;
  assert.ok(fs.existsSync(new URL(`../../${entry.readme}`, import.meta.url)), `${locale}: missing ${entry.readme}`);
  assert.ok(html.includes(`href="${documentation}"`), `${locale}: missing HTML documentation link`);
  assert.ok(geo.includes(`](${documentation})`), `${locale}: missing llms.txt documentation link`);
  assert.ok(geoFull.includes(`](${documentation})`), `${locale}: missing llms-full.txt documentation link`);
  assert.ok(sitemap.includes(`<loc>${canonical}</loc>`));
  assert.ok(sitemap.includes(`<image:loc>${canonical}share.jpg</image:loc>`));

  const runtime = scriptData(html, 'site-i18n');
  assert.equal(runtime.locale, locale);
  assert.equal(runtime.kofi.handle, 'angelasimmons');
  assert.equal(runtime.kofi.label, m.support_me);
  console.log(`PASS ${locale}: static HTML, rich SEO/JSON-LD, GEO llms/llms-full, manifest, GitHub CTA, zero legacy refs`);
}

assert.equal((sitemap.match(/<url>/g) ?? []).length, locales.length);
assert.ok(fs.statSync(new URL('media/builtin-actions-demo.mp4', root)).size > 50_000, 'builtin-actions-demo.mp4 missing or too small');
assert.ok(fs.statSync(new URL('media/builtin-actions-poster.jpg', root)).size > 5_000, 'builtin-actions-poster.jpg missing or too small');
assert.equal((sitemap.match(/<lastmod>/g) ?? []).length, locales.length);
assert.ok(sitemap.includes('xmlns:image="http://www.google.com/schemas/sitemap-image/1.1"'));
const robotsTxt = fs.readFileSync(new URL('robots.txt', root), 'utf8');
for (const bot of ['GPTBot', 'OAI-SearchBot', 'PerplexityBot', 'Google-Extended', 'Applebot-Extended']) {
  assert.ok(robotsTxt.includes(`User-agent: ${bot}\nAllow: /`), `robots.txt missing Allow for ${bot}`);
}
for (const bot of ['ClaudeBot', 'Claude-Web', 'Claude-User', 'Claude-SearchBot', 'anthropic-ai']) {
  assert.ok(robotsTxt.includes(`User-agent: ${bot}\nDisallow: /`), `robots.txt missing Disallow for ${bot}`);
}
assert.ok(robotsTxt.includes(`${origin}/sitemap.xml`));
assert.ok(fs.readFileSync(new URL('404.html', root), 'utf8').includes('noindex, follow'));
assert.ok(headers.includes('X-Robots-Tag: index, follow'));

// Verify client language routing logic
const languageScript = fs.readFileSync(new URL('language.js', root), 'utf8');
const storageKey = 'bobclip.websiteLanguage';
function checkNavigation(pathName, primary, values = new Map(), blocked = false) {
  let onClick;
  let replaced;
  let cleaned;
  const window = {
    location: { href: origin + pathName, replace: value => { replaced = value; } },
    history: { replaceState: (_state, _unused, value) => { cleaned = value; } },
    get localStorage() { if (blocked) throw new Error('Storage blocked'); return values; },
  };
  values.getItem = key => values.get(key) ?? null;
  values.setItem = (key, value) => values.set(key, value);
  values.removeItem = key => values.delete(key);
  const document = {
    currentScript: { dataset: { routes: JSON.stringify(routes) } },
    addEventListener: (name, callback) => { if (name === 'click') onClick = callback; },
  };
  vm.runInNewContext(languageScript, { window, document, URL, navigator: primary ? { languages: [primary], language: primary } : { language: 'zh-TW' } });
  return {
    replaced,
    cleaned,
    choose(locale) {
      const link = { dataset: { languageChoice: locale }, href: origin + routes[locale] };
      onClick({ target: { closest: () => link } });
      return link.href;
    },
  };
}

for (const [browser, dest] of [['zh-CN', '/zh-CN/'], ['zh-TW', '/zh-Hant/'], ['zh-HK', '/zh-Hant/'], ['es-ES', '/es/']]) {
  assert.equal(checkNavigation('/', browser).replaced, origin + dest);
}
assert.equal(checkNavigation('/', 'en-US').replaced, undefined);
const saved = new Map();
checkNavigation('/zh-CN/', 'zh-CN', saved).choose('en');
assert.equal(saved.get(storageKey), 'en');
assert.equal(checkNavigation('/', 'zh-CN', saved).replaced, undefined);
assert.equal(checkNavigation('/?lang=system', 'es-ES', saved).replaced, origin + '/es/');
assert.ok(!saved.has(storageKey));
console.log('PASS language routing & preference persistence');

// Verify Worker RFC 9110 byte-range support for /media/*.mp4
const { default: worker } = await import('../src/worker.mjs');
const samplePayload = new Uint8Array(1024);
for (let i = 0; i < samplePayload.length; i++) samplePayload[i] = i % 251;
const mockEnv = {
  ASSETS: {
    async fetch() {
      return new Response(samplePayload.slice(), {
        status: 200,
        headers: { 'Content-Type': 'video/mp4', ETag: '"test-etag"' },
      });
    },
  },
};
const fullRes = await worker.fetch(new Request(`${origin}/media/builtin-actions-demo.mp4?v=2`), mockEnv);
assert.equal(fullRes.status, 200);
assert.equal(fullRes.headers.get('Accept-Ranges'), 'bytes');
assert.equal(fullRes.headers.get('Content-Length'), '1024');
assert.equal((await fullRes.arrayBuffer()).byteLength, 1024);

const partialRes = await worker.fetch(
  new Request(`${origin}/media/builtin-actions-demo.mp4?v=2`, { headers: { Range: 'bytes=100-199' } }),
  mockEnv,
);
assert.equal(partialRes.status, 206);
assert.equal(partialRes.headers.get('Accept-Ranges'), 'bytes');
assert.equal(partialRes.headers.get('Content-Range'), 'bytes 100-199/1024');
assert.equal(partialRes.headers.get('Content-Length'), '100');
const partialBytes = new Uint8Array(await partialRes.arrayBuffer());
assert.equal(partialBytes.byteLength, 100);
assert.equal(partialBytes[0], 100);
assert.equal(partialBytes[99], 199);

const invalidRangeRes = await worker.fetch(
  new Request(`${origin}/media/builtin-actions-demo.mp4?v=2`, { headers: { Range: 'bytes=2000-2500' } }),
  mockEnv,
);
assert.equal(invalidRangeRes.status, 416);
assert.equal(invalidRangeRes.headers.get('Content-Range'), 'bytes */1024');
console.log('PASS Worker 206 Partial Content byte-range handling');
