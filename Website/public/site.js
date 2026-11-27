(() => {
  const i18nEl = document.getElementById('site-i18n');
  if (!i18nEl) return;
  const data = JSON.parse(i18nEl.textContent);

  // Language picker: close on Escape or outside click.
  const picker = document.querySelector('.language-picker');
  if (picker) {
    document.addEventListener('click', event => {
      if (picker.open && !picker.contains(event.target)) picker.open = false;
    });
    picker.addEventListener('keydown', event => {
      if (event.key === 'Escape' && picker.open) {
        picker.open = false;
        picker.querySelector('summary')?.focus();
      }
    });
  }

  // Hero collage: interactive sample selector & BobClip action toolbar.
  const samplePrefix = document.getElementById('hero-sample-prefix');
  const sampleText = document.getElementById('hero-sample-text');
  const sampleBtns = [...document.querySelectorAll('.bc-sample-btn')];
  const toolbar = document.querySelector('[role="toolbar"][aria-controls="hero-sample-text"]');
  const toolbarButtons = toolbar ? [...toolbar.querySelectorAll('button[data-hero-action]')] : [];
  const toolbarStatus = document.getElementById('hero-toolbar-status');
  const resultTitle = document.getElementById('hero-result-title');
  const resultChip = document.getElementById('hero-result-chip');
  const resultLines = [
    document.getElementById('hero-result-1'),
    document.getElementById('hero-result-2'),
    document.getElementById('hero-result-3'),
  ];

  let activeSample = 'prose';

  function updateResult(title, chip, steps) {
    if (resultTitle) resultTitle.textContent = title;
    if (resultChip) resultChip.textContent = chip;
    resultLines.forEach((el, index) => {
      if (el && steps[index]) el.textContent = steps[index];
    });
    if (toolbarStatus) toolbarStatus.textContent = `${title}: ${steps[0] || chip}`;
  }

  for (const btn of sampleBtns) {
    btn.addEventListener('click', () => {
      const key = btn.dataset.sample;
      const sample = data.samples?.[key];
      if (!sample) return;
      activeSample = key;
      for (const other of sampleBtns) {
        const selected = other === btn;
        other.classList.toggle('is-on', selected);
        other.setAttribute('aria-pressed', String(selected));
      }
      if (samplePrefix) samplePrefix.textContent = sample.prefix;
      if (sampleText) sampleText.textContent = sample.text;
      updateResult(sample.readyTitle, data.readyChip, sample.steps);
    });
  }

  for (const btn of toolbarButtons) {
    btn.addEventListener('click', () => {
      const actionKey = btn.dataset.heroAction;
      const feedback = data.heroActions?.[actionKey];
      if (!feedback) return;
      const selectedSnippet = sampleText?.textContent || '';
      if (actionKey === 'copy' && navigator.clipboard?.writeText) {
        navigator.clipboard.writeText(selectedSnippet).catch(() => {});
      }
      updateResult(feedback.title, feedback.chip, [
        feedback.step1.replace('{sample}', activeSample),
        feedback.step2,
        feedback.step3,
      ]);
    });
  }

  // Fallback roving tabindex for focusgroup="toolbar" when unsupported (matches modern-web-guidance toolbar guide).
  if (toolbar && toolbarButtons.length && !('focusGroup' in HTMLElement.prototype)) {
    toolbarButtons.forEach((button, index) => {
      button.tabIndex = index === 0 ? 0 : -1;
    });
    toolbar.addEventListener('focusin', ({ target }) => {
      if (!toolbarButtons.includes(target)) return;
      for (const button of toolbarButtons) button.tabIndex = button === target ? 0 : -1;
    });
    toolbar.addEventListener('keydown', event => {
      const currentIndex = toolbarButtons.indexOf(document.activeElement);
      if (currentIndex < 0) return;
      const rtl = getComputedStyle(toolbar).direction === 'rtl';
      const deltaMap = { ArrowRight: rtl ? -1 : 1, ArrowLeft: rtl ? 1 : -1 };
      let nextIndex = -1;
      if (event.key === 'Home') nextIndex = 0;
      else if (event.key === 'End') nextIndex = toolbarButtons.length - 1;
      else if (Object.hasOwn(deltaMap, event.key)) {
        nextIndex = (currentIndex + deltaMap[event.key] + toolbarButtons.length) % toolbarButtons.length;
      }
      if (nextIndex >= 0) {
        event.preventDefault();
        toolbarButtons[nextIndex].focus();
      }
    });
  }

  // Settings Studio: accessible tabs + live theme/size/action bar preview.
  const tablist = document.querySelector('#studio [role="tablist"]');
  const tabs = tablist ? [...tablist.querySelectorAll('button[role="tab"]')] : [];
  const panels = [...document.querySelectorAll('#studio [role="tabpanel"]')];

  function selectTab(targetTab, focusTab = false) {
    for (const tab of tabs) {
      const active = tab === targetTab;
      tab.setAttribute('aria-selected', String(active));
      tab.toggleAttribute('focusgroupstart', active);
      if (!('focusGroup' in HTMLElement.prototype)) tab.tabIndex = active ? 0 : -1;
    }
    for (const panel of panels) {
      const active = panel.getAttribute('aria-labelledby') === targetTab.id;
      panel.hidden = !active;
      if (active) panel.setAttribute('tabindex', '0');
      else panel.removeAttribute('tabindex');
    }
    if (focusTab) targetTab.focus();
  }

  for (const tab of tabs) {
    tab.addEventListener('click', () => selectTab(tab));
    tab.addEventListener('focus', () => selectTab(tab));
  }

  if (tablist && tabs.length && !('focusGroup' in HTMLElement.prototype)) {
    tabs.forEach((tab, index) => {
      tab.tabIndex = index === 0 ? 0 : -1;
    });
    tablist.addEventListener('keydown', event => {
      const currentIndex = tabs.indexOf(document.activeElement);
      if (currentIndex < 0) return;
      const rtl = getComputedStyle(tablist).direction === 'rtl';
      const stepMap = { ArrowRight: rtl ? -1 : 1, ArrowLeft: rtl ? 1 : -1 };
      let nextIndex = -1;
      if (event.key === 'Home') nextIndex = 0;
      else if (event.key === 'End') nextIndex = tabs.length - 1;
      else if (Object.hasOwn(stepMap, event.key)) {
        nextIndex = (currentIndex + stepMap[event.key] + tabs.length) % tabs.length;
      }
      if (nextIndex >= 0) {
        event.preventDefault();
        selectTab(tabs[nextIndex], true);
      }
    });
  }

  // Live Settings bar preview synced with PopupThemeStyles metrics & toggle switches.
  const themeSelect = document.getElementById('studio-theme');
  const sizeSelect = document.getElementById('studio-size');
  const actionChecks = [...document.querySelectorAll('[data-preview-action]')];
  const liveBar = document.getElementById('studio-live-bar');

  function renderLiveBar() {
    if (!liveBar) return;
    const theme = themeSelect?.value || 'auto';
    liveBar.dataset.theme = theme === 'light' ? 'light' : 'dark';
    liveBar.dataset.size = sizeSelect?.value || 'normal';
    const enabled = actionChecks.filter(box => box.checked).map(box => box.dataset.previewAction);
    const list = enabled.length ? enabled : ['copy'];
    liveBar.replaceChildren(
      ...list.map(id => {
        const chip = document.createElement('span');
        chip.className = 'studio-live-bar__item';
        chip.textContent = data.actionLabels?.[id] || id;
        return chip;
      }),
    );
  }

  themeSelect?.addEventListener('change', renderLiveBar);
  sizeSelect?.addEventListener('change', renderLiveBar);
  for (const box of actionChecks) box.addEventListener('change', renderLiveBar);
  renderLiveBar();
})();
