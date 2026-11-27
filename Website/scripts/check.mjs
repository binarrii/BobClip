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
  assert.ok(headers.includes(`${m.path}\n  Content-Language: ${m.lang}\n`));
  assert.ok(headers.includes(`${m.path}llms.txt\n  Content-Language: ${m.lang}\n  Content-Type: text/plain; charset=utf-8`));
  const html = fs.readFileSync(new URL(`${m.path.slice(1)}index.html`, root), 'utf8');
  const schema = JSON.parse(html.match(/<script type="application\/ld\+json">([\s\S]*?)<\/script>/)[1]);
  const app = schema['@graph'].find(item => item['@type'] === 'SoftwareApplication');
  const page = schema['@graph'].find(item => item['@type'] === 'WebPage');
  const website = schema['@graph'].find(item => item['@type'] === 'WebSite');
  const canonical = origin + m.path;

  assert.ok(html.includes(`<html lang="${m.lang}" dir="${m.dir}" data-locale="${locale}"`));
  assert.equal(plain(html.match(/<title>(.*?)<\/title>/)[1]), m.meta_title);
  assert.ok(html.includes(`<link rel="canonical" href="${canonical}">`));
  assert.ok(html.includes(`<meta property="og:url" content="${canonical}">`));
  assert.ok(html.includes(`<meta property="og:locale" content="${m.og}">`));
  assert.equal((html.match(/property="og:locale:alternate"/g) ?? []).length, locales.length - 1);
  for (const [lang, url] of Object.entries(expectedAlternates)) {
    assert.ok(html.includes(`<link rel="alternate" hreflang="${lang}" href="${url}">`), `${locale}: missing alternate ${lang}`);
  }
  assert.equal((html.match(/hreflang="x-default"/g) ?? []).length, 1);

  assert.equal(app.name, 'BobClip');
  assert.equal(app.softwareVersion, '0.1.0');
  assert.equal(app.inLanguage.length, 4);
  assert.equal(app.downloadUrl, 'https://github.com/binarrii/BobClip/releases/latest');
  assert.equal(app.releaseNotes, 'https://github.com/binarrii/BobClip/releases');
  assert.equal((html.split(`href="${app.downloadUrl}"`).length - 1), 3);
  assert.ok(!html.includes('{{'), `${locale}: unresolved template token`);
  assert.equal(page.url, canonical);
  assert.equal(page.inLanguage, m.lang);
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

  // Verify About website & GitHub links inside Studio
  assert.ok(html.includes('href="https://bobclip.skyviiew.com/"'), `${locale}: missing About website link`);
  assert.ok(html.includes('href="https://github.com/binarrii/BobClip"'), `${locale}: missing GitHub link`);

  const choices = Object.fromEntries([...html.matchAll(/data-language-choice="([^"]+)" href="([^"]+)"/g)].map(match => [match[1], match[2]]));
  assert.deepEqual(choices, { system: '/?lang=system', ...routes });

  const geo = fs.readFileSync(new URL(`${m.path.slice(1)}llms.txt`, root), 'utf8');
  assert.ok(geo.includes(app.downloadUrl));
  assert.ok(!forbiddenBrandPattern.test(geo));
  assert.ok(sitemap.includes(`<loc>${canonical}</loc>`));

  const runtime = scriptData(html, 'site-i18n');
  assert.equal(runtime.locale, locale);
  console.log(`PASS ${locale}: static HTML, GitHub release CTA, FAQ parity, GEO, zero legacy refs`);
}

assert.equal((sitemap.match(/<url>/g) ?? []).length, locales.length);
assert.ok(fs.readFileSync(new URL('robots.txt', root), 'utf8').includes(`${origin}/sitemap.xml`));
assert.ok(fs.readFileSync(new URL('404.html', root), 'utf8').includes('noindex'));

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
