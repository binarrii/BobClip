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

  // Hero mode tabs (default: Actions Video, secondary: Interactive Tryout) + video chapters.
  const heroTablist = document.querySelector('.bc-hero-tabs[role="tablist"]');
  const heroTabs = heroTablist ? [...heroTablist.querySelectorAll('button[role="tab"]')] : [];
  const heroVideoPanel = document.getElementById('hero-panel-video');
  const heroInteractivePanel = document.getElementById('hero-panel-interactive');
  const heroVideo = document.getElementById('hero-demo-video');
  const heroVideoToggle = document.getElementById('hero-video-toggle');
  const chapterPills = [...document.querySelectorAll('.bc-chapter-pill[data-seek]')];
  const prefersReducedMotion = window.matchMedia?.('(prefers-reduced-motion: reduce)').matches ?? false;
  let userPausedVideo = false;

  function syncPlayPauseUI() {
    if (!heroVideo || !heroVideoToggle) return;
    const paused = heroVideo.paused;
    const label = paused ? (data.videoPlay || 'Play') : (data.videoPause || 'Pause');
    heroVideoToggle.setAttribute('aria-label', label);
    heroVideoToggle.setAttribute('title', label);
    heroVideoToggle.setAttribute('aria-pressed', String(paused));
    const pauseIcon = heroVideoToggle.querySelector('.bc-video-ctrl__pause');
    const playIcon = heroVideoToggle.querySelector('.bc-video-ctrl__play');
    const labelEl = heroVideoToggle.querySelector('.bc-video-ctrl__label');
    if (pauseIcon) pauseIcon.hidden = paused;
    if (playIcon) playIcon.hidden = !paused;
    if (labelEl) labelEl.textContent = label;
  }

  function highlightChapterAt(timeSeconds) {
    if (!chapterPills.length) return;
    let activePill = chapterPills[0];
    for (const pill of chapterPills) {
      const start = Number(pill.dataset.seek || 0);
      const end = Number(pill.dataset.end || 999);
      if (timeSeconds >= start && timeSeconds < end) {
        activePill = pill;
        break;
      }
    }
    for (const pill of chapterPills) {
      const active = pill === activePill;
      pill.classList.toggle('is-active', active);
      pill.setAttribute('aria-pressed', String(active));
    }
  }

  function selectHeroTab(targetTab, focusTab = false) {
    const isVideo = targetTab.id === 'hero-tab-video';
    for (const tab of heroTabs) {
      const active = tab === targetTab;
      tab.setAttribute('aria-selected', String(active));
      tab.tabIndex = active ? 0 : -1;
    }
    if (heroVideoPanel) heroVideoPanel.hidden = !isVideo;
    if (heroInteractivePanel) heroInteractivePanel.hidden = isVideo;
    if (heroVideoToggle) heroVideoToggle.hidden = !isVideo;

    if (heroVideo) {
      if (isVideo) {
        if (!userPausedVideo && !prefersReducedMotion) {
          heroVideo.play().catch(() => {});
        }
      } else {
        heroVideo.pause();
      }
      syncPlayPauseUI();
    }
    if (focusTab) targetTab.focus();
  }

  if (heroTablist && heroTabs.length) {
    for (const tab of heroTabs) {
      tab.addEventListener('click', () => selectHeroTab(tab));
    }
    heroTablist.addEventListener('keydown', event => {
      const currentIndex = heroTabs.indexOf(document.activeElement);
      if (currentIndex < 0) return;
      let nextIndex = -1;
      if (event.key === 'ArrowRight' || event.key === 'ArrowLeft') {
        nextIndex = (currentIndex + 1) % heroTabs.length;
      } else if (event.key === 'Home') {
        nextIndex = 0;
      } else if (event.key === 'End') {
        nextIndex = heroTabs.length - 1;
      }
      if (nextIndex >= 0) {
        event.preventDefault();
        selectHeroTab(heroTabs[nextIndex], true);
      }
    });
  }

  if (heroVideo) {
    let seekLockUntil = 0;
    let pendingSeekTime = null;

    if (prefersReducedMotion) {
      heroVideo.pause();
      userPausedVideo = true;
    }

    heroVideo.addEventListener('loadedmetadata', () => {
      if (pendingSeekTime === null) return;
      const target = pendingSeekTime;
      pendingSeekTime = null;
      seekLockUntil = performance.now() + 400;
      heroVideo.currentTime = target;
      if (!userPausedVideo && heroVideo.paused) {
        heroVideo.play().catch(() => {});
      }
      highlightChapterAt(target + 0.05);
      syncPlayPauseUI();
    });

    heroVideo.addEventListener('timeupdate', () => {
      if (heroVideo.seeking || performance.now() < seekLockUntil) return;
      highlightChapterAt(heroVideo.currentTime);
    });
    heroVideo.addEventListener('play', syncPlayPauseUI);
    heroVideo.addEventListener('pause', syncPlayPauseUI);
    syncPlayPauseUI();

    heroVideoToggle?.addEventListener('click', () => {
      if (heroVideo.paused) {
        userPausedVideo = false;
        heroVideo.play().catch(() => {});
      } else {
        userPausedVideo = true;
        heroVideo.pause();
      }
      syncPlayPauseUI();
    });

    for (const pill of chapterPills) {
      pill.addEventListener('click', () => {
        const targetTime = Number(pill.dataset.seek || 0);
        userPausedVideo = false;
        seekLockUntil = performance.now() + 400;
        highlightChapterAt(targetTime + 0.05);
        if (heroVideo.readyState >= 1) {
          pendingSeekTime = null;
          heroVideo.currentTime = targetTime;
          if (heroVideo.paused) heroVideo.play().catch(() => {});
        } else {
          pendingSeekTime = targetTime;
          heroVideo.load();
        }
        syncPlayPauseUI();
      });
    }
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
