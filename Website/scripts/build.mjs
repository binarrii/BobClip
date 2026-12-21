import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { locales } from '../locales/registry.mjs';

const project = fileURLToPath(new URL('../', import.meta.url));
const publicDir = path.join(project, 'public');
const template = fs.readFileSync(path.join(project, 'templates/index.html'), 'utf8');
const origin = 'https://bobclip.skyviiew.com';
const repo = 'https://github.com/binarrii/BobClip';
const kofiHandle = 'angelasimmons';
const kofiUrl = 'https://ko-fi.com/angelasimmons';
const version = '1.2.4';
const build = 11;
const dmgBytes = 20405357;
const lastModified = '2026-12-20';
const release = `${repo}/releases/tag/v${version}`;
const releaseAssets = `${repo}/releases/download/v${version}`;
const download = `${releaseAssets}/BobClip-${version}-universal.dmg`;
const checksums = `${releaseAssets}/SHA256SUMS.txt`;
const appIcon = `${origin}/media/app-icon.png`;
const languageTags = locales.map(locale => locale.lang);
const routes = Object.fromEntries(locales.map(locale => [locale.id, locale.path]));

const escape = value => String(value)
  .replaceAll('&', '&amp;')
  .replaceAll('<', '&lt;')
  .replaceAll('>', '&gt;')
  .replaceAll('"', '&quot;')
  .replaceAll("'", '&#39;');
const json = value => JSON.stringify(value).replaceAll('<', '\\u003c');

const catalogs = locales.map(locale => ({
  ...JSON.parse(fs.readFileSync(path.join(project, `locales/${locale.id}.json`), 'utf8')),
  ...locale,
}));

function runtimeSamples(id) {
  if (id === 'es') {
    return {
      readyChip: 'Listo',
      samples: {
        prose: { prefix: 'Notas de lanzamiento:', text: 'BobClip funciona en macOS 13.5+ con monitores NSEvent asíncronos.', readyTitle: 'Portapapeles actualizado', steps: ['Selección capturada en 4 ms', 'Ejecución en núcleo Swift 6', 'Monitor NSEvent sin bloqueo'] },
        url: { prefix: 'Documentación:', text: 'https://bobclip.skyviiew.com/es/', readyTitle: 'Enlace detectado', steps: ['URL válida para Safari o Chrome', 'Modo de regla por navegador listo', 'Copia directa al portapapeles'] },
        snippet: { prefix: 'Fragmento YAML:', text: '#bobclip name: Trim -> echo "$BOBCLIP_TEXT"', readyTitle: 'Fragmento #bobclip válido', steps: ['Encabezado #bobclip detectado', 'Variable BOBCLIP_TEXT asignada', 'Listo para BobClipScriptRunner.xpc'] },
      },
      heroActions: {
        copy: { title: 'Copiar selección', chip: 'Portapapeles', step1: 'Texto copiado ({sample}) sin formato extra', step2: 'NSPasteboard actualizado en Swift 6', step3: 'Sin bloquear la entrada del sistema' },
        plain: { title: 'Copiar texto plano', chip: 'Plano', step1: 'Estilos RTF eliminados ({sample})', step2: 'Solo UTF-8 escrito al portapapeles', step3: 'Listo para pegar limpio' },
        search: { title: 'Búsqueda web', chip: 'Navegador', step1: 'Consulta preparada desde {sample}', step2: 'Apertura en navegador predeterminado', step3: 'URL codificada con seguridad' },
        lookup: { title: 'Diccionario macOS', chip: 'Definición', step1: 'Consulta nativa en panel Dictionary', step2: 'Ventana sin robo de foco', step3: 'Motor macOS 13.5+ nativo' },
        open: { title: 'Abrir enlace', chip: 'URL', step1: 'Esquema http/https verificado', step2: 'Envío a NSWorkspace.shared', step3: 'Sin procesos hijos pendientes' },
        translate: { title: 'NextAI Translator', chip: 'Extensión', step1: 'Texto enviado a BobClipScriptRunner.xpc', step2: 'Salida formateada bajo selección', step3: 'Copia con un clic disponible' },
      },
    };
  }
  if (id === 'zh-CN') {
    return {
      readyChip: '完成',
      samples: {
        prose: { prefix: '更新日志：', text: 'BobClip 基于 macOS 13.5+ 纯异步 NSEvent 监听运行。', readyTitle: '剪贴板已更新', steps: ['4 ms 捕获选中文本', 'Swift 6 原生引擎执行', '纯异步 NSEvent 安全监听'] },
        url: { prefix: '产品官网：', text: 'https://bobclip.skyviiew.com/zh-CN/', readyTitle: '已识别网页链接', steps: ['可一键用默认浏览器打开', '已匹配浏览器域名触发规则', '可作为纯文本直接复制'] },
        snippet: { prefix: 'YAML 片段：', text: '#bobclip name: Trim -> echo "$BOBCLIP_TEXT"', readyTitle: '检测到 #bobclip 片段', steps: ['已解析内联片段头声明', '注入 BOBCLIP_TEXT 环境变量', '由 BobClipScriptRunner.xpc 隔离运行'] },
      },
      heroActions: {
        copy: { title: '复制选中文本', chip: '已复制', step1: '已将「{sample}」选区写入剪贴板', step2: '通过 Swift 6 Pasteboard 接口完成', step3: '全程不阻塞全局键盘与鼠标' },
        plain: { title: '纯文本复制', chip: '纯文本', step1: '已剥离「{sample}」富文本格式', step2: '仅保留纯净 UTF-8 字符', step3: '可直接粘贴至代码编辑器' },
        search: { title: '网页搜索', chip: '浏览器', step1: '已编码「{sample}」搜索关键词', step2: '调用 macOS 默认浏览器打开', step3: '不驻留额外后台标签页' },
        lookup: { title: '系统词典查询', chip: '词典', step1: '唤醒 macOS 原生词典弹窗', step2: '保留当前文档窗口焦点', step3: '零网络延迟离线查阅' },
        open: { title: '打开网页链接', chip: '打开', step1: '已校验安全协议链接', step2: '交由 NSWorkspace 调起应用', step3: '无需手动选中整行复制' },
        translate: { title: 'NextAI 翻译', chip: '扩展运行', step1: '安全传入 BobClipScriptRunner.xpc', step2: '支持 JavaScriptCore 异步返回', step3: '结果悬停显示或一键覆盖' },
      },
    };
  }
  if (id === 'zh-Hant') {
    return {
      readyChip: '完成',
      samples: {
        prose: { prefix: '更新紀錄：', text: 'BobClip 基於 macOS 13.5+ 純非同步 NSEvent 監聽執行。', readyTitle: '剪貼簿已更新', steps: ['4 ms 擷取選取文字', 'Swift 6 原生核心執行', '純非同步 NSEvent 安全監聽'] },
        url: { prefix: '產品網站：', text: 'https://bobclip.skyviiew.com/zh-Hant/', readyTitle: '已辨識網頁連結', steps: ['可一鍵透過預設瀏覽器開啟', '已符合瀏覽器網域觸發規則', '支援純文字快速複製'] },
        snippet: { prefix: 'YAML 片段：', text: '#bobclip name: Trim -> echo "$BOBCLIP_TEXT"', readyTitle: '偵測到 #bobclip 片段', steps: ['已解析內嵌片段宣告', '注入 BOBCLIP_TEXT 環境變數', '透過 BobClipScriptRunner.xpc 隔離執行'] },
      },
      heroActions: {
        copy: { title: '複製選取文字', chip: '已複製', step1: '已將「{sample}」寫入系統剪貼簿', step2: '透過 Swift 6 Pasteboard API 完成', step3: '絕不阻塞系統輸入事件' },
        plain: { title: '純文字複製', chip: '純文字', step1: '已清除「{sample}」富文本樣式', step2: '僅寫入純淨 UTF-8 文字', step3: '適合貼入終端機與編輯器' },
        search: { title: '網頁搜尋', chip: '瀏覽器', step1: '已編碼「{sample}」搜尋字串', step2: '交由 macOS 預設瀏覽器開啟', step3: '無多餘背景處理序' },
        lookup: { title: '辭典查詢', chip: '辭典', step1: '顯示 macOS 原生辭典面板', step2: '維持原本文件編輯焦點', step3: '本機離線即時顯示釋義' },
        open: { title: '開啟網頁連結', chip: '開啟', step1: '已驗證網址格式', step2: '透過 NSWorkspace 直接開啟', step3: '免去手動複製與切換視窗' },
        translate: { title: 'NextAI 翻譯', chip: '擴充執行', step1: '安全送往 BobClipScriptRunner.xpc', step2: '由 JavaScriptCore 非同步處理', step3: '結果即時呈現並支援複製' },
      },
    };
  }
  return {
    readyChip: 'Ready',
    samples: {
      prose: { prefix: 'Release notes:', text: 'BobClip runs on macOS 13.5+ with pure async NSEvent monitors.', readyTitle: 'Pasteboard ready', steps: ['Selected text captured in 4 ms', 'Action ran via Swift 6 core', 'Non-blocking NSEvent active'] },
      url: { prefix: 'Project URL:', text: 'https://bobclip.skyviiew.com/', readyTitle: 'Link detected', steps: ['Valid URL ready for NSWorkspace', 'Browser domain filter rules apply', 'One-click Open Link enabled'] },
      snippet: { prefix: 'Inline YAML:', text: '#bobclip name: Trim -> echo "$BOBCLIP_TEXT"', readyTitle: '#bobclip snippet ready', steps: ['Header #bobclip parsed inline', 'BOBCLIP_TEXT variable bound', 'Dispatched to BobClipScriptRunner.xpc'] },
    },
    heroActions: {
      copy: { title: 'Copy Selection', chip: 'Copied', step1: 'Captured {sample} selection to pasteboard', step2: 'Handled natively in Swift 6 core', step3: 'Zero input blocking on revoke' },
      plain: { title: 'Plain Text Copy', chip: 'Plain UTF-8', step1: 'Stripped rich styling from {sample}', step2: 'Wrote clean UTF-8 string', step3: 'Ready for code editors and terminals' },
      search: { title: 'Web Search', chip: 'Browser', step1: 'Encoded {sample} search query', step2: 'Launched default macOS browser', step3: 'No background webviews spawned' },
      lookup: { title: 'Dictionary Lookup', chip: 'macOS', step1: 'Opened system Dictionary popover', step2: 'Preserved active window focus', step3: 'Powered by local macOS APIs' },
      open: { title: 'Open Link', chip: 'URL', step1: 'Verified http/https URL target', step2: 'Forwarded to NSWorkspace.shared', step3: 'Respects browser rule settings' },
      translate: { title: 'NextAI Translator', chip: 'XPC Extension', step1: 'Sent payload to BobClipScriptRunner.xpc', step2: 'Executed safely in JavaScriptCore', step3: 'Result ready to inspect or copy' },
    },
  };
}

function diagramSpec(m) {
  const isZh = m.id.startsWith('zh');
  const isEs = m.id === 'es';
  const labels = isZh
    ? (m.id === 'zh-CN'
      ? { center: 'XPC 引擎', s1: '划词选区', s2: 'JavaScriptCore', s3: 'Shell 脚本', s4: 'AppleScript', s5: '快捷指令' }
      : { center: 'XPC 核心', s1: '劃詞選區', s2: 'JavaScriptCore', s3: 'Shell 腳本', s4: 'AppleScript', s5: '捷徑' })
    : isEs
      ? { center: 'Motor XPC', s1: 'Selección', s2: 'JavaScriptCore', s3: 'Shell', s4: 'AppleScript', s5: 'Atajos' }
      : { center: 'XPC Runner', s1: 'Selection', s2: 'JavaScriptCore', s3: 'Shell Script', s4: 'AppleScript', s5: 'Shortcuts' };

  return {
    layout: 'hub',
    ground: 'rings',
    alt: m.diagram_alt,
    center: { label: labels.center, icon: 'ui:cpu' },
    spokes: [
      { label: labels.s1, icon: 'ui:mouse-pointer-click' },
      { label: labels.s2, icon: 'ui:file-code', meta: 'XPC', done: true },
      { label: labels.s3, icon: 'ui:terminal', meta: 'XPC', done: true },
      { label: labels.s4, icon: 'ui:check', meta: 'macOS', done: true },
      { label: labels.s5, icon: 'ui:zap', meta: 'macOS', done: true },
    ],
  };
}

function links(m) {
  return {
    documentation: `${repo}/blob/main/${m.readme}`,
    apple: `https://support.apple.com/${m.apple}/102445`,
  };
}

function seoHead(m) {
  const url = origin + m.path;
  const sharePath = fs.existsSync(path.join(publicDir, m.path.slice(1), 'share.jpg')) ? `${url}share.jpg` : appIcon;
  const isCard = sharePath.endsWith('share.jpg');
  const sourceLinks = links(m);
  const breadcrumbItems = m.path === '/'
    ? [{ '@type': 'ListItem', position: 1, name: 'BobClip', item: `${origin}/` }]
    : [
        { '@type': 'ListItem', position: 1, name: 'BobClip', item: `${origin}/` },
        { '@type': 'ListItem', position: 2, name: m.name, item: url },
      ];
  const faq = ['compat', 'free', 'perm', 'ext', 'warning'].map(key => ({
    '@type': 'Question',
    name: m[`faq_${key}_question`],
    acceptedAnswer: {
      '@type': 'Answer',
      text: key === 'warning'
        ? `${m.faq_warning_answer} ${m.apple_guidance}${m.sentence_end}`
        : m[`faq_${key}_answer`],
      ...(key === 'warning' ? { url: sourceLinks.apple } : {}),
    },
  }));
  const graph = {
    '@context': 'https://schema.org',
    '@graph': [
      {
        '@type': 'Organization',
        '@id': `${origin}/#organization`,
        name: 'Skyviiew',
        url: `${origin}/`,
        logo: {
          '@type': 'ImageObject',
          '@id': `${origin}/#logo`,
          url: appIcon,
          contentUrl: appIcon,
          width: 512,
          height: 512,
        },
        sameAs: ['https://github.com/binarrii', repo],
      },
      {
        '@type': 'WebSite',
        '@id': `${origin}/#website`,
        url: `${origin}/`,
        name: 'BobClip',
        publisher: { '@id': `${origin}/#organization` },
        inLanguage: languageTags,
      },
      {
        '@type': 'ImageObject',
        '@id': `${url}#primaryimage`,
        url: sharePath,
        contentUrl: sharePath,
        width: isCard ? 1440 : 512,
        height: isCard ? 900 : 512,
        caption: m.hero_art_aria,
        inLanguage: m.lang,
      },
      {
        '@type': 'BreadcrumbList',
        '@id': `${url}#breadcrumb`,
        itemListElement: breadcrumbItems,
      },
      {
        '@type': 'WebPage',
        '@id': `${url}#webpage`,
        url,
        name: m.meta_title,
        description: m.meta_description,
        isPartOf: { '@id': `${origin}/#website` },
        about: { '@id': `${origin}/#app` },
        mainEntity: { '@id': `${origin}/#app` },
        publisher: { '@id': `${origin}/#organization` },
        primaryImageOfPage: { '@id': `${url}#primaryimage` },
        breadcrumb: { '@id': `${url}#breadcrumb` },
        inLanguage: m.lang,
        dateModified: lastModified,
        speakable: {
          '@type': 'SpeakableSpecification',
          cssSelector: ['h1', '.hero__lead', '#questions .faq__item'],
        },
      },
      {
        '@type': 'SoftwareApplication',
        '@id': `${origin}/#app`,
        name: 'BobClip',
        url,
        description: m.app_description,
        applicationCategory: 'UtilitiesApplication',
        applicationSubCategory: 'Productivity',
        operatingSystem: 'macOS 13.5+',
        softwareRequirements: 'macOS 13.5 or later',
        processorRequirements: 'Apple silicon, Intel',
        softwareVersion: version,
        fileSize: `${dmgBytes} bytes`,
        downloadUrl: download,
        installUrl: download,
        releaseNotes: release,
        isAccessibleForFree: true,
        offers: {
          '@type': 'Offer',
          price: '0',
          priceCurrency: 'USD',
          availability: 'https://schema.org/InStock',
          url: download,
        },
        featureList: m.geo_features,
        image: appIcon,
        screenshot: sharePath,
        author: { '@id': `${origin}/#organization` },
        publisher: { '@id': `${origin}/#organization` },
        sameAs: repo,
        inLanguage: languageTags,
      },
      {
        '@type': 'SoftwareSourceCode',
        '@id': `${origin}/#source`,
        name: 'BobClip',
        codeRepository: repo,
        license: `${repo}/blob/main/LICENSE`,
        programmingLanguage: 'Swift 6',
        runtimePlatform: 'macOS 13.5+',
        targetProduct: { '@id': `${origin}/#app` },
        author: { '@id': `${origin}/#organization` },
      },
      {
        '@type': 'FAQPage',
        '@id': `${url}#questions`,
        isPartOf: { '@id': `${url}#webpage` },
        inLanguage: m.lang,
        mainEntity: faq,
      },
    ],
  };

  return `<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<title>${escape(m.meta_title)}</title>
<meta name="description" content="${escape(m.meta_description)}">
<meta name="keywords" content="${escape(m.keywords)}">
<meta name="author" content="Skyviiew">
<meta name="application-name" content="BobClip">
<meta name="apple-mobile-web-app-title" content="BobClip">
<meta name="color-scheme" content="dark">
<meta name="theme-color" content="#161c1a">
<meta name="robots" content="index, follow, max-image-preview:large, max-snippet:-1, max-video-preview:-1">
<meta name="googlebot" content="index, follow, max-image-preview:large, max-snippet:-1, max-video-preview:-1">
<link rel="canonical" href="${url}">
${locales.map(item => `<link rel="alternate" hreflang="${item.lang}" href="${origin + item.path}">`).join('\n')}
<link rel="alternate" hreflang="x-default" href="${origin}/">
<link rel="alternate" type="text/plain" href="${url}llms.txt" title="${escape(m.facts_label)}">
<link rel="alternate" type="text/markdown" href="${url}llms-full.txt" title="${escape(m.full_facts_label)}">
<link rel="manifest" href="${m.path}site.webmanifest">
<meta property="og:type" content="website">
<meta property="og:site_name" content="BobClip">
<meta property="og:url" content="${url}">
<meta property="og:title" content="${escape(m.meta_title)}">
<meta property="og:description" content="${escape(m.og_description)}">
<meta property="og:locale" content="${m.og}">
${locales.filter(item => item.id !== m.id).map(item => `<meta property="og:locale:alternate" content="${item.og}">`).join('\n')}
<meta property="og:image" content="${sharePath}">
<meta property="og:image:type" content="${isCard ? 'image/jpeg' : 'image/png'}">
<meta property="og:image:width" content="${isCard ? '1440' : '512'}">
<meta property="og:image:height" content="${isCard ? '900' : '512'}">
<meta property="og:image:alt" content="${escape(isCard ? m.hero_title : 'BobClip')}">
<meta name="twitter:card" content="${isCard ? 'summary_large_image' : 'summary'}">
<meta name="twitter:title" content="${escape(m.meta_title)}">
<meta name="twitter:description" content="${escape(m.og_description)}">
<meta name="twitter:image" content="${sharePath}">
<meta name="twitter:image:alt" content="${escape(isCard ? m.hero_title : 'BobClip')}">
<link rel="icon" type="image/png" href="/media/app-icon.png">
<link rel="apple-touch-icon" href="/media/app-icon.png">
<script type="application/ld+json">${json(graph)}</script>`;
}

function geoSources(m) {
  const sourceLinks = links(m);
  const url = origin + m.path;
  return [
    [m.facts_label, url],
    [m.full_facts_label, `${url}llms-full.txt`],
    [m.documentation, sourceLinks.documentation],
    [m.download, download],
    ['SHA256SUMS.txt', checksums],
    [m.release_notes, release],
    [m.source, repo],
    [m.issue, `${repo}/issues`],
    [m.support_me, kofiUrl],
    [m.apple_guidance, sourceLinks.apple],
  ];
}

function geoEditions() {
  return catalogs.map(
    item => `- [${item.name}](${origin + item.path}) · [${item.facts_label}](${origin + item.path}llms.txt) · [${item.full_facts_label}](${origin + item.path}llms-full.txt)`,
  );
}

function geoText(m) {
  const facts = [
    m.geo_specs[0],
    ...m.geo_features,
    m.faq_warning_answer,
  ];
  return [
    '# BobClip',
    '',
    `> ${m.geo_summary}`,
    '',
    `## ${m.language}`,
    '',
    ...geoEditions(),
    '',
    `## ${m.facts_heading}`,
    '',
    ...facts.map(f => `- ${f}`),
    '',
    `## ${m.sources_heading}`,
    '',
    ...geoSources(m).map(([label, href]) => `- [${label}](${href})`),
    '',
  ].join('\n');
}

function geoFullText(m) {
  const actions = [
    m.action_copy,
    m.action_cut,
    m.action_paste,
    m.action_lookup,
    m.action_open,
    m.action_reveal,
    m.action_search,
    m.action_spelling,
    m.action_translator,
  ];
  const sourceLinks = links(m);
  const faqPairs = [
    [m.faq_compat_question, m.faq_compat_answer],
    [m.faq_free_question, m.faq_free_answer],
    [m.faq_perm_question, m.faq_perm_answer],
    [m.faq_ext_question, m.faq_ext_answer],
    [m.faq_warning_question, `${m.faq_warning_answer} [${m.apple_guidance}](${sourceLinks.apple})${m.sentence_end}`],
  ];
  return [
    `# BobClip — ${m.full_facts_label}`,
    '',
    `> ${m.geo_summary}`,
    '',
    `## ${m.geo_specs_heading}`,
    '',
    ...m.geo_specs.map(spec => `- ${spec}`),
    '',
    `## ${m.facts_heading}`,
    '',
    ...m.geo_features.map(feature => `- ${feature}`),
    '',
    `## ${m.geo_actions_heading}`,
    '',
    ...actions.map(action => `- ${action}`),
    '',
    `## ${m.geo_extensions_heading}`,
    '',
    `- ${m.extensions_lead}`,
    `- ${m.card_snippet_body}`,
    `- ${m.card_xpc_body}`,
    '',
    '```yaml',
    '#bobclip',
    'name: Word Count',
    'shell script: |',
    '  echo "$BOBCLIP_TEXT" | wc -w',
    'after: show-result',
    '```',
    '',
    `## ${m.geo_architecture_heading}`,
    '',
    ...m.geo_architecture.map(item => `- ${item}`),
    '',
    `## ${m.geo_faq_heading}`,
    '',
    ...faqPairs.flatMap(([q, a]) => [`### ${q}`, '', a, '']),
    `## ${m.language}`,
    '',
    ...geoEditions(),
    '',
    `## ${m.sources_heading}`,
    '',
    ...geoSources(m).map(([label, href]) => `- [${label}](${href})`),
    '',
  ].join('\n');
}

function webManifest(m) {
  return JSON.stringify(
    {
      name: 'BobClip',
      short_name: 'BobClip',
      description: m.app_description,
      lang: m.lang,
      dir: m.dir,
      start_url: m.path,
      scope: m.path,
      display: 'standalone',
      background_color: '#161c1a',
      theme_color: '#161c1a',
      icons: [
        {
          src: '/media/app-icon.png',
          sizes: '512x512',
          type: 'image/png',
          purpose: 'any',
        },
      ],
    },
    null,
    2,
  ) + '\n';
}

function languagePicker(m) {
  const label = m.id === 'en' ? 'Language' : m.language;
  const displayName = item => `<span class="language-picker__flag" aria-hidden="true">${escape(item.flag)}</span> <bdi dir="${item.dir}">${escape(item.name)}</bdi>`;
  return `<details class="language-picker">
  <summary class="nav__link" aria-label="${escape(`${label} · ${m.name}`)}">${displayName(m)} <span class="language-picker__chevron" aria-hidden="true"></span></summary>
  <ul class="language-picker__options">
    <li><a data-language-choice="system" href="/?lang=system">${escape(m.system)}</a></li>
    ${locales.map(item => `<li><a data-language-choice="${item.id}" href="${item.path}" lang="${item.lang}" hreflang="${item.lang}"${item.id === m.id ? ' aria-current="page"' : ''}>${displayName(item)}</a></li>`).join('\n    ')}
  </ul>
</details>`;
}

for (const m of catalogs) {
  const sentenceEnd = ['zh-CN', 'zh-Hant'].includes(m.id) ? '。' : '.';
  const enriched = { ...m, sentence_end: sentenceEnd };
  const sourceLinks = links(enriched);
  const rs = runtimeSamples(m.id);
  const runtimePayload = {
    locale: m.id,
    readyChip: rs.readyChip,
    videoPause: m.video_pause,
    videoPlay: m.video_play,
    samples: rs.samples,
    heroActions: rs.heroActions,
    actionLabels: {
      copy: m.act_copy,
      cut: m.action_cut,
      paste: m.action_paste,
      lookup: m.act_lookup,
      open: m.act_open,
      reveal: m.action_reveal,
      search: m.act_search,
      translator: m.act_translate,
    },
    kofi: {
      handle: kofiHandle,
      label: m.support_me,
      background: '#9fc7b8',
      textColor: '#161c1a',
    },
  };
  const raw = {
    seo_head: seoHead(enriched),
    language_picker: languagePicker(enriched),
    xpc_diagram_json: json(diagramSpec(enriched)),
    runtime_messages: json(runtimePayload),
  };
  const values = {
    ...enriched,
    html_lang: m.lang,
    locale: m.id,
    locale_routes: JSON.stringify(routes),
    documentation_url: sourceLinks.documentation,
    apple_guidance_url: sourceLinks.apple,
    download_url: download,
    release_url: release,
    kofi_url: kofiUrl,
  };
  const html = template.replace(/\{\{([a-z0-9_]+)\}\}/g, (_, key) => {
    if (Object.hasOwn(raw, key)) return raw[key];
    if (!Object.hasOwn(values, key) || typeof values[key] !== 'string' || !values[key].trim()) {
      throw new Error(`Missing template key: ${m.id}.${key}`);
    }
    return escape(values[key]);
  });
  const dir = path.join(publicDir, m.path);
  fs.mkdirSync(dir, { recursive: true });
  fs.writeFileSync(path.join(dir, 'index.html'), html);
  fs.writeFileSync(path.join(dir, 'llms.txt'), geoText(enriched));
  fs.writeFileSync(path.join(dir, 'llms-full.txt'), geoFullText(enriched));
  fs.writeFileSync(path.join(dir, 'site.webmanifest'), webManifest(enriched));
  console.log(`Built ${m.id} (${version} build ${build}): ${m.path}`);
}

const alternates = [...locales, { lang: 'x-default', path: '/' }]
  .map(m => `    <xhtml:link rel="alternate" hreflang="${m.lang}" href="${origin + m.path}"/>`)
  .join('\n');
const sitemapUrls = catalogs.map(m => {
  const pageUrl = origin + m.path;
  const sharePath = fs.existsSync(path.join(publicDir, m.path.slice(1), 'share.jpg')) ? `${pageUrl}share.jpg` : appIcon;
  return `  <url>
    <loc>${pageUrl}</loc>
    <lastmod>${lastModified}</lastmod>
    <image:image>
      <image:loc>${sharePath}</image:loc>
      <image:title>${escape(m.meta_title)}</image:title>
      <image:caption>${escape(m.hero_art_aria)}</image:caption>
    </image:image>
    <image:image>
      <image:loc>${appIcon}</image:loc>
      <image:title>BobClip</image:title>
    </image:image>
${alternates}
  </url>`;
}).join('\n');
fs.writeFileSync(
  path.join(publicDir, 'sitemap.xml'),
  `<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9" xmlns:xhtml="http://www.w3.org/1999/xhtml" xmlns:image="http://www.google.com/schemas/sitemap-image/1.1">\n${sitemapUrls}\n</urlset>\n`,
);
const headerBase = fs.readFileSync(path.join(project, 'templates/headers.txt'), 'utf8').trimEnd();
const localizedHeaders = locales
  .map(m => {
    const pageUrl = origin + m.path;
    return [
      `${m.path}`,
      `  Content-Language: ${m.lang}`,
      `  Cache-Control: public, max-age=0, must-revalidate`,
      `  X-Robots-Tag: index, follow, max-image-preview:large, max-snippet:-1, max-video-preview:-1`,
      `  Link: <${pageUrl}llms.txt>; rel="alternate"; type="text/plain", <${pageUrl}llms-full.txt>; rel="service-doc"; type="text/plain"`,
      '',
      `${m.path}llms.txt`,
      `  Content-Language: ${m.lang}`,
      `  Content-Type: text/plain; charset=utf-8`,
      `  Cache-Control: public, max-age=3600`,
      `  X-Robots-Tag: index, follow`,
      '',
      `${m.path}llms-full.txt`,
      `  Content-Language: ${m.lang}`,
      `  Content-Type: text/plain; charset=utf-8`,
      `  Cache-Control: public, max-age=3600`,
      `  X-Robots-Tag: index, follow`,
      '',
      `${m.path}site.webmanifest`,
      `  Content-Language: ${m.lang}`,
      `  Content-Type: application/manifest+json; charset=utf-8`,
      `  Cache-Control: public, max-age=86400`,
    ].join('\n');
  })
  .join('\n\n');
fs.writeFileSync(path.join(publicDir, '_headers'), `${headerBase}\n\n${localizedHeaders}\n`);
