// Ordered to match BobClip's supported languages in Sources/BobClipCore/Utilities/Localization.swift.
export const locales = [
  { id: 'en', name: 'English', flag: '🇺🇸', system: 'System Default', og: 'en_US', apple: 'en-us', path: '/', readme: 'README.md' },
  { id: 'es', name: 'Español', flag: '🇪🇸', system: 'Predeterminado del sistema', og: 'es_ES', apple: 'es-es', readme: 'docs/readmes/README.es.md' },
  { id: 'zh-CN', name: '简体中文', flag: '🇨🇳', system: '跟随系统', og: 'zh_CN', apple: 'zh-cn', lang: 'zh-Hans', readme: 'docs/readmes/README.zh-Hans.md' },
  { id: 'zh-Hant', name: '繁體中文', flag: '🇭🇰', system: '跟隨系統', og: 'zh_HK', apple: 'zh-hk', lang: 'zh-Hant', readme: 'docs/readmes/README.zh-Hant.md' },
].map(locale => ({ path: `/${locale.id}/`, lang: locale.id, dir: 'ltr', ...locale }));
