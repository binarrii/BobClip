import { spawn, spawnSync } from 'node:child_process';
import { once } from 'node:events';
import fs from 'node:fs';
import http from 'node:http';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const scriptDir = path.dirname(fileURLToPath(import.meta.url));
const websiteDir = path.resolve(scriptDir, '..');
const repoRoot = path.resolve(websiteDir, '..');
const mediaDir = path.join(websiteDir, 'public', 'media');
const docsAssetsDir = path.join(repoRoot, 'docs', 'assets');

const mp4Path = path.join(mediaDir, 'builtin-actions-demo.mp4');
const posterPath = path.join(mediaDir, 'builtin-actions-poster.jpg');
const gifPath = path.join(docsAssetsDir, 'builtin-actions-demo.gif');
const appIconPath = path.join(mediaDir, 'app-icon.png');

const WIDTH = 1600;
const HEIGHT = 900;
const FPS = 60;
const DURATION_SECONDS = 45;
const TOTAL_FRAMES = FPS * DURATION_SECONDS;

const CHROME_CANDIDATES = [
  process.env.CHROME_PATH,
  '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
  '/Applications/Chromium.app/Contents/MacOS/Chromium',
].filter(Boolean);

function findChrome() {
  for (const candidate of CHROME_CANDIDATES) {
    if (fs.existsSync(candidate)) return candidate;
  }
  throw new Error('Google Chrome executable not found. Set CHROME_PATH to render the demo video.');
}

function buildStageHtml() {
  return `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>BobClip Built-in Actions Stage</title>
<style>
  html, body {
    margin: 0;
    padding: 0;
    width: ${WIDTH}px;
    height: ${HEIGHT}px;
    overflow: hidden;
    background: #161c1a;
  }
  canvas {
    display: block;
    width: ${WIDTH}px;
    height: ${HEIGHT}px;
  }
</style>
</head>
<body>
<canvas id="stage" width="${WIDTH}" height="${HEIGHT}"></canvas>
<script>
(() => {
  const W = ${WIDTH};
  const H = ${HEIGHT};
  const DURATION = ${DURATION_SECONDS};
  const canvas = document.getElementById('stage');
  const ctx = canvas.getContext('2d', { alpha: false });

  const SANS = '-apple-system, BlinkMacSystemFont, "PingFang SC", "SF Pro Display", "Helvetica Neue", system-ui, sans-serif';
  const MONO = '"SF Mono", "JetBrains Mono", ui-monospace, Menlo, Consolas, monospace';

  const appIconImg = new Image();
  const nextAiImg = new Image();
  let assetsLoaded = 0;
  window.__STAGE_READY = false;
  const markAssetReady = () => {
    assetsLoaded += 1;
    if (assetsLoaded >= 2) window.__STAGE_READY = true;
  };
  appIconImg.onload = markAssetReady;
  appIconImg.onerror = markAssetReady;
  nextAiImg.onload = markAssetReady;
  nextAiImg.onerror = markAssetReady;
  appIconImg.src = '/app-icon.png';
  nextAiImg.src = '/nextai-icon.png';

  const tintCanvas = document.createElement('canvas');
  tintCanvas.width = 64;
  tintCanvas.height = 64;
  const tintCtx = tintCanvas.getContext('2d');

  // ---- Math & easing helpers ----
  const clamp = (v, min = 0, max = 1) => Math.max(min, Math.min(max, v));
  const lerp = (a, b, t) => a + (b - a) * t;
  const invLerp = (a, b, v) => clamp((v - a) / (b - a));
  const easeOutCubic = t => 1 - Math.pow(1 - clamp(t), 3);
  const easeInOutCubic = t => {
    const x = clamp(t);
    return x < 0.5 ? 4 * x * x * x : 1 - Math.pow(-2 * x + 2, 3) / 2;
  };
  const easeOutBack = t => {
    const x = clamp(t);
    const c1 = 1.45;
    const c3 = c1 + 1;
    return 1 + c3 * Math.pow(x - 1, 3) + c1 * Math.pow(x - 1, 2);
  };

  function rrPath(x, y, w, h, r) {
    const rad = Math.min(r, w / 2, h / 2);
    ctx.beginPath();
    ctx.moveTo(x + rad, y);
    ctx.arcTo(x + w, y, x + w, y + h, rad);
    ctx.arcTo(x + w, y + h, x, y + h, rad);
    ctx.arcTo(x, y + h, x, y, rad);
    ctx.arcTo(x, y, x + w, y, rad);
    ctx.closePath();
  }

  function fillRoundRect(x, y, w, h, r, fill, stroke, strokeWidth = 1) {
    rrPath(x, y, w, h, r);
    if (fill) {
      ctx.fillStyle = fill;
      ctx.fill();
    }
    if (stroke) {
      ctx.strokeStyle = stroke;
      ctx.lineWidth = strokeWidth;
      ctx.stroke();
    }
  }

  // ---- Crisp SF-style Vector Icons for all 8 Built-in Actions ----
  function drawActionIcon(type, cx, cy, size, color) {
    ctx.save();
    ctx.translate(cx, cy);
    ctx.strokeStyle = color;
    ctx.fillStyle = color;
    ctx.lineCap = 'round';
    ctx.lineJoin = 'round';
    const s = size / 24;
    ctx.scale(s, s);
    ctx.lineWidth = 2.0;

    if (type === 'copy') {
      // doc.on.doc
      rrPath(-3.5, -5.5, 11, 13.5, 2.2);
      ctx.stroke();
      ctx.beginPath();
      ctx.moveTo(-3.5, 4.5);
      ctx.lineTo(-5.8, 4.5);
      ctx.quadraticCurveTo(-7.8, 4.5, -7.8, 2.5);
      ctx.lineTo(-7.8, -7.5);
      ctx.quadraticCurveTo(-7.8, -9.5, -5.8, -9.5);
      ctx.lineTo(2.5, -9.5);
      ctx.quadraticCurveTo(4.2, -9.5, 4.2, -7.8);
      ctx.stroke();
    } else if (type === 'cut') {
      // scissors
      ctx.beginPath();
      ctx.arc(-5.5, -5.2, 2.8, 0, Math.PI * 2);
      ctx.stroke();
      ctx.beginPath();
      ctx.arc(-5.5, 5.2, 2.8, 0, Math.PI * 2);
      ctx.stroke();
      ctx.beginPath();
      ctx.moveTo(-2.8, -3.5);
      ctx.lineTo(8.2, 4.5);
      ctx.moveTo(-2.8, 3.5);
      ctx.lineTo(8.2, -4.5);
      ctx.stroke();
    } else if (type === 'paste') {
      // doc.on.clipboard
      rrPath(-6.8, -6.5, 13.6, 15.2, 2.2);
      ctx.stroke();
      rrPath(-3.2, -9.2, 6.4, 4.0, 1.3);
      ctx.fillStyle = '#1E1E22';
      ctx.fill();
      ctx.stroke();
      ctx.beginPath();
      ctx.moveTo(-3.2, -0.5);
      ctx.lineTo(3.2, -0.5);
      ctx.moveTo(-3.2, 3.5);
      ctx.lineTo(1.8, 3.5);
      ctx.stroke();
    } else if (type === 'spelling') {
      // textformat.abc.dottedunderline
      ctx.font = '600 12.5px ' + SANS;
      ctx.textAlign = 'center';
      ctx.textBaseline = 'middle';
      ctx.fillText('abc', 0, -2.5);
      for (let i = -8; i <= 8; i += 4) {
        ctx.beginPath();
        ctx.arc(i, 6.8, 1.25, 0, Math.PI * 2);
        ctx.fill();
      }
    } else if (type === 'dictionary') {
      // character.book.closed
      rrPath(-6.5, -8.5, 13, 17, 2.0);
      ctx.stroke();
      ctx.beginPath();
      ctx.moveTo(-3.2, -8.5);
      ctx.lineTo(-3.2, 8.5);
      ctx.stroke();
      ctx.font = '700 9.5px ' + SANS;
      ctx.textAlign = 'center';
      ctx.textBaseline = 'middle';
      ctx.fillText('A', 1.8, -0.5);
    } else if (type === 'search') {
      // magnifyingglass
      ctx.beginPath();
      ctx.arc(-1.8, -1.8, 6.2, 0, Math.PI * 2);
      ctx.stroke();
      ctx.beginPath();
      ctx.moveTo(2.8, 2.8);
      ctx.lineTo(8.0, 8.0);
      ctx.stroke();
    } else if (type === 'open') {
      // link
      ctx.save();
      ctx.rotate(-Math.PI / 4);
      rrPath(-8.5, -3.2, 9.2, 6.4, 3.2);
      ctx.stroke();
      rrPath(-0.7, -3.2, 9.2, 6.4, 3.2);
      ctx.stroke();
      ctx.restore();
    } else if (type === 'reveal') {
      // doc.viewfinder
      ctx.beginPath();
      // 4 viewfinder corners
      ctx.moveTo(-8.5, -4.5); ctx.lineTo(-8.5, -8.5); ctx.lineTo(-4.5, -8.5);
      ctx.moveTo(4.5, -8.5); ctx.lineTo(8.5, -8.5); ctx.lineTo(8.5, -4.5);
      ctx.moveTo(-8.5, 4.5); ctx.lineTo(-8.5, 8.5); ctx.lineTo(-4.5, 8.5);
      ctx.moveTo(4.5, 8.5); ctx.lineTo(8.5, 8.5); ctx.lineTo(8.5, 4.5);
      ctx.stroke();
      rrPath(-4.2, -5.2, 8.4, 10.4, 1.5);
      ctx.stroke();
      ctx.beginPath();
      ctx.moveTo(-2.0, -1.2); ctx.lineTo(2.0, -1.2);
      ctx.moveTo(-2.0, 1.8); ctx.lineTo(1.2, 1.8);
      ctx.stroke();
    } else if (type === 'nextai') {
      if (nextAiImg.complete && nextAiImg.naturalWidth > 0) {
        tintCtx.clearRect(0, 0, 64, 64);
        tintCtx.globalCompositeOperation = 'source-over';
        tintCtx.drawImage(nextAiImg, 4, 4, 56, 56);
        tintCtx.globalCompositeOperation = 'source-in';
        tintCtx.fillStyle = color;
        tintCtx.fillRect(0, 0, 64, 64);
        tintCtx.globalCompositeOperation = 'source-over';
        ctx.drawImage(tintCanvas, -10.5, -10.5, 21, 21);
      } else {
        ctx.beginPath();
        ctx.arc(0, 0, 7.2, 0, Math.PI * 2);
        ctx.stroke();
        ctx.beginPath();
        ctx.moveTo(-4, 0); ctx.lineTo(4, 0);
        ctx.moveTo(0, -4); ctx.lineTo(0, 4);
        ctx.stroke();
      }
    } else if (type === 'back') {
      ctx.beginPath();
      ctx.moveTo(3, -5);
      ctx.lineTo(-3, 0);
      ctx.lineTo(3, 5);
      ctx.stroke();
    }
    ctx.restore();
  }

  // ---- Stage Background & Top Chrome ----
  const CHAPTERS = [
    { start: 0.0,  end: 5.5,  num: '01', name: 'Copy & Copy Plain',    act: 'Act 1 · Clipboard & Writing' },
    { start: 5.5,  end: 10.0, num: '02', name: 'Cut Selection',        act: 'Act 1 · Clipboard & Writing' },
    { start: 10.0, end: 15.0, num: '03', name: 'Paste Plain',          act: 'Act 1 · Clipboard & Writing' },
    { start: 15.0, end: 20.0, num: '04', name: 'Spelling Submenu',     act: 'Act 1 · Clipboard & Writing' },
    { start: 20.0, end: 25.5, num: '05', name: 'Dictionary & Copy',    act: 'Act 2 · Lookup, Translate & Search' },
    { start: 25.5, end: 31.0, num: '06', name: 'NextAI Translator',    act: 'Act 2 · Lookup, Translate & Search' },
    { start: 31.0, end: 35.5, num: '07', name: 'Web Search',           act: 'Act 2 · Lookup, Translate & Search' },
    { start: 35.5, end: 40.5, num: '08', name: 'Open & Copy Links',    act: 'Act 3 · Smart Links & Paths' },
    { start: 40.5, end: 45.0, num: '09', name: 'Reveal in Finder',     act: 'Act 3 · Smart Links & Paths' },
  ];

  function getChapter(t) {
    for (let i = 0; i < CHAPTERS.length; i++) {
      if (t < CHAPTERS[i].end) return { index: i, ...CHAPTERS[i] };
    }
    return { index: CHAPTERS.length - 1, ...CHAPTERS[CHAPTERS.length - 1] };
  }

  function drawBackground(t) {
    ctx.fillStyle = '#161c1a';
    ctx.fillRect(0, 0, W, H);

    // Subtle animated sage/ocean ambient glows matching Website/public/site.css
    const drift = Math.sin(t * 0.25) * 28;
    const g1 = ctx.createRadialGradient(290 + drift, 120, 40, 290 + drift, 120, 740);
    g1.addColorStop(0, 'rgba(159, 199, 184, 0.20)');
    g1.addColorStop(0.55, 'rgba(159, 199, 184, 0.05)');
    g1.addColorStop(1, 'rgba(22, 28, 26, 0)');
    ctx.fillStyle = g1;
    ctx.fillRect(0, 0, W, H);

    const g2 = ctx.createRadialGradient(1360 - drift, 840, 30, 1360 - drift, 840, 760);
    g2.addColorStop(0, 'rgba(14, 36, 51, 0.65)');
    g2.addColorStop(0.6, 'rgba(14, 36, 51, 0.18)');
    g2.addColorStop(1, 'rgba(22, 28, 26, 0)');
    ctx.fillStyle = g2;
    ctx.fillRect(0, 0, W, H);

    // Subtle dot matrix
    ctx.fillStyle = 'rgba(227, 226, 218, 0.045)';
    for (let x = 36; x < W; x += 40) {
      for (let y = 36; y < H; y += 40) {
        ctx.fillRect(x, y, 2, 2);
      }
    }
  }

  function drawHeaderAndProgress(t) {
    const ch = getChapter(t);

    // Top-left brand + Act pill
    const hx = 68;
    const hy = 28;
    if (appIconImg.complete && appIconImg.naturalWidth > 0) {
      ctx.save();
      rrPath(hx, hy + 2, 34, 34, 8);
      ctx.clip();
      ctx.drawImage(appIconImg, hx, hy + 2, 34, 34);
      ctx.restore();
    } else {
      fillRoundRect(hx, hy + 2, 34, 34, 8, '#9fc7b8');
    }

    ctx.font = '600 21px ' + SANS;
    ctx.fillStyle = '#e3e2da';
    ctx.textAlign = 'left';
    ctx.textBaseline = 'middle';
    ctx.fillText('BobClip', hx + 46, hy + 19);

    ctx.font = '500 18px ' + SANS;
    ctx.fillStyle = '#8e948d';
    ctx.fillText('·  ' + ch.act, hx + 132, hy + 19);

    // Top-right current step badge
    const badgeLabel = ch.num + ' / 09  ·  ' + ch.name;
    ctx.font = '600 17px ' + SANS;
    const textW = ctx.measureText(badgeLabel).width;
    const bw = textW + 46;
    const bx = W - 68 - bw;
    fillRoundRect(bx, hy + 1, bw, 36, 18, 'rgba(31, 39, 37, 0.92)', 'rgba(159, 199, 184, 0.32)', 1.2);
    ctx.beginPath();
    ctx.arc(bx + 19, hy + 19, 4.5, 0, Math.PI * 2);
    ctx.fillStyle = '#9fc7b8';
    ctx.fill();
    ctx.fillStyle = '#e3e2da';
    ctx.textAlign = 'left';
    ctx.fillText(badgeLabel, bx + 32, hy + 19.5);

    // Bottom subtle 8-segment chapter progress rail
    const railX = 68;
    const railY = H - 30;
    const railW = W - 136;
    const gap = 8;
    for (let i = 0; i < CHAPTERS.length; i++) {
      const seg = CHAPTERS[i];
      const sx = railX + (seg.start / DURATION) * railW + (i > 0 ? gap / 2 : 0);
      const sw = ((seg.end - seg.start) / DURATION) * railW - (i > 0 ? gap / 2 : 0) - (i < CHAPTERS.length - 1 ? gap / 2 : 0);
      fillRoundRect(sx, railY, sw, 5, 2.5, 'rgba(227, 226, 218, 0.14)');
      if (t >= seg.end) {
        fillRoundRect(sx, railY, sw, 5, 2.5, 'rgba(159, 199, 184, 0.55)');
      } else if (t > seg.start) {
        const p = clamp((t - seg.start) / (seg.end - seg.start));
        fillRoundRect(sx, railY, Math.max(5, sw * p), 5, 2.5, '#9fc7b8');
      }
    }
  }

  // ---- macOS Window Chrome ----
  function drawMacWindow({ x, y, w, h, title, sidebarItems, activeSidebar = 0, dark = false, alpha = 1, scale = 1 }) {
    ctx.save();
    ctx.globalAlpha = alpha;
    if (scale !== 1) {
      ctx.translate(x + w / 2, y + h / 2);
      ctx.scale(scale, scale);
      ctx.translate(-(x + w / 2), -(y + h / 2));
    }

    // Window drop shadow
    ctx.save();
    ctx.shadowColor = 'rgba(0, 0, 0, 0.48)';
    ctx.shadowBlur = 52;
    ctx.shadowOffsetY = 22;
    fillRoundRect(x, y, w, h, 16, dark ? '#1f2326' : '#f6f6f2');
    ctx.restore();

    // Clip to rounded window
    ctx.save();
    rrPath(x, y, w, h, 16);
    ctx.clip();

    // Title bar
    const barH = 48;
    ctx.fillStyle = dark ? '#272b2f' : '#ecece6';
    ctx.fillRect(x, y, w, barH);
    ctx.fillStyle = dark ? 'rgba(255,255,255,0.08)' : 'rgba(22,28,26,0.08)';
    ctx.fillRect(x, y + barH - 1, w, 1);

    // Traffic light dots
    const dotColors = ['#ec6a5e', '#f4bf4f', '#61c554'];
    for (let i = 0; i < 3; i++) {
      ctx.beginPath();
      ctx.arc(x + 24 + i * 20, y + barH / 2, 6.2, 0, Math.PI * 2);
      ctx.fillStyle = dotColors[i];
      ctx.fill();
    }

    // Window title
    ctx.font = '600 15.5px ' + SANS;
    ctx.fillStyle = dark ? '#d4d8dc' : '#464e4a';
    ctx.textAlign = 'center';
    ctx.textBaseline = 'middle';
    ctx.fillText(title, x + w / 2, y + barH / 2 + 0.5);

    // Optional sidebar
    if (sidebarItems && sidebarItems.length) {
      const sideW = 214;
      ctx.fillStyle = dark ? '#22262a' : '#efefea';
      ctx.fillRect(x, y + barH, sideW, h - barH);
      ctx.fillStyle = dark ? 'rgba(255,255,255,0.07)' : 'rgba(22,28,26,0.07)';
      ctx.fillRect(x + sideW - 1, y + barH, 1, h - barH);

      ctx.font = '600 12px ' + SANS;
      ctx.fillStyle = dark ? '#828a91' : '#7b837e';
      ctx.textAlign = 'left';
      ctx.fillText('WORKSPACE', x + 22, y + barH + 28);

      sidebarItems.forEach((item, idx) => {
        const iy = y + barH + 46 + idx * 42;
        if (idx === activeSidebar) {
          fillRoundRect(x + 12, iy, sideW - 24, 34, 8, dark ? 'rgba(159,199,184,0.16)' : 'rgba(22,28,26,0.08)');
        }
        ctx.beginPath();
        ctx.arc(x + 28, iy + 17, 4, 0, Math.PI * 2);
        ctx.fillStyle = idx === activeSidebar ? '#2a7b63' : (dark ? '#667077' : '#9ba39e');
        ctx.fill();
        ctx.font = (idx === activeSidebar ? '600' : '500') + ' 15px ' + SANS;
        ctx.fillStyle = idx === activeSidebar ? (dark ? '#f5f5f7' : '#161c1a') : (dark ? '#9aa2a8' : '#58605c');
        ctx.fillText(item, x + 42, iy + 17.5);
      });
    }

    ctx.restore();

    // Window crisp hairline border
    rrPath(x, y, w, h, 16);
    ctx.strokeStyle = dark ? 'rgba(255,255,255,0.16)' : 'rgba(255,255,255,0.35)';
    ctx.lineWidth = 1.2;
    ctx.stroke();

    ctx.restore();
  }

  // ---- Authentic BobClip Popup Bar ----
  // items: [{ id, icon, label?, badge?, active?, textOnly?, showLabel? }]
  function computePopupLayout(items, anchorX, anchorY) {
    const padX = 7;
    const padY = 6;
    const gap = 4;
    const barH = 54;
    const slotH = barH - padY * 2;
    const slots = [];
    let curX = padX;

    ctx.save();
    for (const item of items) {
      let sw = 50;
      if (item.textOnly) {
        ctx.font = '600 17px ' + SANS;
        sw = Math.ceil(ctx.measureText(item.label).width) + 28;
      } else if (item.showLabel && item.label) {
        ctx.font = '600 16.5px ' + SANS;
        const badgeW = item.badge ? 26 : 0;
        const iconW = item.icon ? 24 : 0;
        sw = Math.ceil(ctx.measureText(item.label).width) + badgeW + iconW + 26;
      }
      slots.push({ ...item, relX: curX, w: sw, h: slotH });
      curX += sw + gap;
    }
    ctx.restore();

    const barW = curX - gap + padX;
    const barX = clamp(anchorX - barW / 2, 120, W - 120 - barW);
    const barY = anchorY - barH - 12;
    const caretX = clamp(anchorX, barX + 24, barX + barW - 24);
    return {
      barX,
      barY,
      barW,
      barH,
      caretX,
      slots: slots.map(s => ({
        ...s,
        x: barX + s.relX,
        y: barY + padY,
        cx: barX + s.relX + s.w / 2,
        cy: barY + padY + s.h / 2,
      })),
    };
  }

  function drawPopupBar(layout, { progress = 1, hoveredId = null, pressedId = null }) {
    if (progress <= 0.01) return;
    const scale = lerp(0.90, 1.0, easeOutBack(progress));
    const alpha = clamp(progress * 1.4);

    ctx.save();
    ctx.globalAlpha = alpha;
    ctx.translate(layout.caretX, layout.barY + layout.barH + 8);
    ctx.scale(scale, scale);
    ctx.translate(-layout.caretX, -(layout.barY + layout.barH + 8));

    // Shadow + dark bar fill (#1E1E22F2 from PopupThemeStyles.swift)
    ctx.save();
    ctx.shadowColor = 'rgba(0, 0, 0, 0.42)';
    ctx.shadowBlur = 28;
    ctx.shadowOffsetY = 12;
    fillRoundRect(layout.barX, layout.barY, layout.barW, layout.barH, 12, 'rgba(30, 30, 34, 0.96)');
    ctx.restore();

    // Downward caret
    ctx.beginPath();
    ctx.moveTo(layout.caretX - 9, layout.barY + layout.barH - 1);
    ctx.lineTo(layout.caretX + 9, layout.barY + layout.barH - 1);
    ctx.lineTo(layout.caretX, layout.barY + layout.barH + 8);
    ctx.closePath();
    ctx.fillStyle = 'rgba(30, 30, 34, 0.96)';
    ctx.fill();

    // Border stroke
    rrPath(layout.barX, layout.barY, layout.barW, layout.barH, 12);
    ctx.strokeStyle = 'rgba(255, 255, 255, 0.18)';
    ctx.lineWidth = 1.2;
    ctx.stroke();

    // Slots
    for (let i = 0; i < layout.slots.length; i++) {
      const slot = layout.slots[i];
      const isHovered = slot.id === hoveredId;
      const isPressed = slot.id === pressedId;
      if (isHovered || isPressed || slot.highlight) {
        fillRoundRect(
          slot.x,
          slot.y,
          slot.w,
          slot.h,
          8,
          isPressed
            ? 'rgba(159, 199, 184, 0.32)'
            : slot.highlight
              ? 'rgba(159, 199, 184, 0.20)'
              : 'rgba(255, 255, 255, 0.14)',
        );
      }

      const fg = slot.highlight || isPressed ? '#b7e6d6' : '#f5f5f7';
      if (slot.textOnly) {
        ctx.font = '600 17px ' + SANS;
        ctx.fillStyle = fg;
        ctx.textAlign = 'center';
        ctx.textBaseline = 'middle';
        ctx.fillText(slot.label, slot.cx, slot.cy + 0.5);
      } else if (slot.showLabel && slot.label) {
        let cur = slot.x + 12;
        if (slot.badge) {
          fillRoundRect(cur, slot.cy - 11, 22, 22, 5, 'rgba(159, 199, 184, 0.25)', 'rgba(159, 199, 184, 0.55)', 1);
          ctx.font = '700 13px ' + SANS;
          ctx.fillStyle = '#b7e6d6';
          ctx.textAlign = 'center';
          ctx.textBaseline = 'middle';
          ctx.fillText(slot.badge, cur + 11, slot.cy + 0.5);
          cur += 28;
        }
        if (slot.icon) {
          drawActionIcon(slot.icon, cur + 9, slot.cy, 20, fg);
          cur += 25;
        }
        ctx.font = '600 16.5px ' + SANS;
        ctx.fillStyle = fg;
        ctx.textAlign = 'left';
        ctx.textBaseline = 'middle';
        ctx.fillText(slot.label, cur, slot.cy + 0.5);
      } else {
        drawActionIcon(slot.icon, slot.cx, slot.cy, 22, fg);
      }

      if (slot.separatorAfter && i < layout.slots.length - 1) {
        ctx.fillStyle = 'rgba(255, 255, 255, 0.16)';
        ctx.fillRect(slot.x + slot.w + 1.5, slot.y + 8, 1, slot.h - 16);
      }
    }

    ctx.restore();
  }

  // ---- Authentic StatusHUDController Toast ----
  function drawStatusHUD(message, x, y, progress) {
    if (progress <= 0.01) return;
    const enter = easeOutCubic(clamp(progress * 4));
    const exit = progress > 0.8 ? 1 - easeInOutCubic((progress - 0.8) / 0.2) : 1;
    const alpha = clamp(enter * exit);
    const dy = lerp(10, 0, enter) - lerp(0, 8, 1 - exit);

    ctx.save();
    ctx.globalAlpha = alpha;
    ctx.font = '600 18px ' + SANS;
    const tw = ctx.measureText(message).width;
    const pw = Math.max(146, tw + 64);
    const ph = 46;
    const px = x - pw / 2;
    const py = y + dy;

    ctx.save();
    ctx.shadowColor = 'rgba(0, 0, 0, 0.34)';
    ctx.shadowBlur = 24;
    ctx.shadowOffsetY = 10;
    fillRoundRect(px, py, pw, ph, ph / 2, 'rgba(24, 30, 28, 0.96)', 'rgba(159, 199, 184, 0.35)', 1.2);
    ctx.restore();

    // Green checkmark circle (#30D158)
    ctx.beginPath();
    ctx.arc(px + 25, py + ph / 2, 11, 0, Math.PI * 2);
    ctx.fillStyle = '#30D158';
    ctx.fill();
    ctx.beginPath();
    ctx.moveTo(px + 20, py + ph / 2 + 0.5);
    ctx.lineTo(px + 23.6, py + ph / 2 + 4.2);
    ctx.lineTo(px + 30.2, py + ph / 2 - 3.6);
    ctx.strokeStyle = '#102216';
    ctx.lineWidth = 2.6;
    ctx.lineCap = 'round';
    ctx.lineJoin = 'round';
    ctx.stroke();

    ctx.fillStyle = '#f5f5f7';
    ctx.textAlign = 'left';
    ctx.textBaseline = 'middle';
    ctx.fillText(message, px + 45, py + ph / 2 + 0.5);
    ctx.restore();
  }

  // ---- Modifier Keycap HUD (bottom-right) ----
  function drawKeycapHUD(keyText, descText, progress) {
    if (progress <= 0.01) return;
    const alpha = easeOutCubic(progress);
    const dy = lerp(14, 0, alpha);
    ctx.save();
    ctx.globalAlpha = alpha;

    ctx.font = '600 16px ' + SANS;
    const keyW = Math.ceil(ctx.measureText(keyText).width) + 26;
    ctx.font = '500 16px ' + SANS;
    const descW = Math.ceil(ctx.measureText(descText).width);
    const boxW = keyW + descW + 44;
    const boxH = 52;
    const bx = W - 112 - boxW;
    const by = H - 102 + dy;

    ctx.save();
    ctx.shadowColor = 'rgba(0, 0, 0, 0.38)';
    ctx.shadowBlur = 24;
    ctx.shadowOffsetY = 8;
    fillRoundRect(bx, by, boxW, boxH, 14, 'rgba(22, 28, 26, 0.94)', 'rgba(159, 199, 184, 0.45)', 1.3);
    ctx.restore();

    // Keycap pill
    fillRoundRect(bx + 12, by + 10, keyW, 32, 8, '#9fc7b8');
    ctx.font = '700 15.5px ' + SANS;
    ctx.fillStyle = '#161c1a';
    ctx.textAlign = 'center';
    ctx.textBaseline = 'middle';
    ctx.fillText(keyText, bx + 12 + keyW / 2, by + 26.5);

    // Description
    ctx.font = '500 16px ' + SANS;
    ctx.fillStyle = '#e3e2da';
    ctx.textAlign = 'left';
    ctx.fillText(descText, bx + 26 + keyW, by + 26.5);
    ctx.restore();
  }

  // ---- Crisp macOS Arrow Cursor + Click Ripple ----
  function drawCursor(x, y, clickAge = -1) {
    ctx.save();
    if (clickAge >= 0 && clickAge < 0.38) {
      const p = clickAge / 0.38;
      ctx.beginPath();
      ctx.arc(x, y, lerp(6, 32, easeOutCubic(p)), 0, Math.PI * 2);
      ctx.strokeStyle = 'rgba(159, 199, 184, ' + (1 - p) * 0.85 + ')';
      ctx.lineWidth = 3;
      ctx.stroke();
    }

    ctx.translate(x, y);
    ctx.shadowColor = 'rgba(0, 0, 0, 0.35)';
    ctx.shadowBlur = 8;
    ctx.shadowOffsetY = 3;

    ctx.beginPath();
    ctx.moveTo(0, 0);
    ctx.lineTo(0, 26);
    ctx.lineTo(6.4, 20.4);
    ctx.lineTo(11.4, 30.2);
    ctx.lineTo(15.2, 28.4);
    ctx.lineTo(10.2, 18.6);
    ctx.lineTo(18.6, 18.6);
    ctx.closePath();

    ctx.fillStyle = '#111416';
    ctx.fill();
    ctx.lineWidth = 2.0;
    ctx.strokeStyle = '#ffffff';
    ctx.lineJoin = 'round';
    ctx.stroke();
    ctx.restore();
  }

  function interpolatePath(keyframes, t) {
    if (t <= keyframes[0].t) return { x: keyframes[0].x, y: keyframes[0].y };
    for (let i = 0; i < keyframes.length - 1; i++) {
      const a = keyframes[i];
      const b = keyframes[i + 1];
      if (t <= b.t) {
        const p = easeInOutCubic((t - a.t) / (b.t - a.t));
        return { x: lerp(a.x, b.x, p), y: lerp(a.y, b.y, p) };
      }
    }
    const last = keyframes[keyframes.length - 1];
    return { x: last.x, y: last.y };
  }

  function drawSelectionHighlight(x, y, w, h, alpha = 1) {
    if (w <= 1 || alpha <= 0.01) return;
    ctx.save();
    ctx.globalAlpha = alpha;
    fillRoundRect(x - 4, y - h / 2 - 4, w + 8, h + 8, 6, 'rgba(84, 198, 255, 0.30)');
    ctx.restore();
  }

  function drawRedDottedUnderline(x, y, w) {
    ctx.save();
    ctx.fillStyle = '#e5484d';
    for (let dx = 0; dx < w; dx += 7) {
      ctx.beginPath();
      ctx.arc(x + dx + 2, y, 1.8, 0, Math.PI * 2);
      ctx.fill();
    }
    ctx.restore();
  }

  // ---- ACT 1 (0.0s - 20.0s): Editor — Copy/Copy Plain, Cut, Paste Plain, Spelling ----
  function renderAct1(t, fadeAlpha = 1) {
    ctx.save();
    ctx.globalAlpha = fadeAlpha;

    const winX = 112;
    const winY = 98;
    const winW = 1376;
    const winH = 720;
    drawMacWindow({
      x: winX,
      y: winY,
      w: winW,
      h: winH,
      title: 'Notes — Release Draft.md',
      sidebarItems: ['Release Draft.md', 'Architecture.md', 'Release Links.md', 'Build Log.txt'],
      activeSidebar: 0,
    });

    const bodyX = winX + 270;
    const contentTop = winY + 110;

    // Document Title
    ctx.font = '700 34px ' + SANS;
    ctx.fillStyle = '#161c1a';
    ctx.textAlign = 'left';
    ctx.textBaseline = 'middle';
    ctx.fillText('BobClip 1.2 Release Notes', bodyX, contentTop);

    ctx.font = '500 15px ' + SANS;
    ctx.fillStyle = '#6c7570';
    ctx.fillText('Edited just now  ·  Markdown  ·  macOS 13.5+', bodyX, contentTop + 36);

    // Subtle divider
    ctx.fillStyle = 'rgba(22, 28, 26, 0.08)';
    ctx.fillRect(bodyX, contentTop + 62, 1020, 1);

    // Line 1 (Rich text line used in Copy & Copy Plain)
    const line1Y = contentTop + 136;
    const line1Prefix = 'Overview:  ';
    const line1Phrase = 'BobClip 1.2 runs natively on Swift 6';
    ctx.font = '500 28px ' + SANS;
    const p1W = ctx.measureText(line1Prefix).width;
    ctx.font = '700 28px ' + SANS;
    const phrase1W = ctx.measureText(line1Phrase).width;

    // Selection highlight during Ch1
    if (t >= 0.25 && t < 5.3) {
      const selP = invLerp(0.25, 0.85, t);
      const fadeOut = t > 4.4 ? 1 - invLerp(4.4, 4.9, t) : 1;
      drawSelectionHighlight(bodyX + p1W, line1Y, phrase1W * easeOutCubic(selP), 34, fadeOut);
    }

    ctx.font = '500 28px ' + SANS;
    ctx.fillStyle = '#5b635f';
    ctx.fillText(line1Prefix, bodyX, line1Y);
    // Rich styled text (deep teal-indigo bold with subtle tint badge)
    ctx.font = '700 28px ' + SANS;
    ctx.fillStyle = '#175469';
    ctx.fillText(line1Phrase, bodyX + p1W, line1Y);

    // Subtle "Rich" format pill next to line 1 during Copy chapter
    if (t < 5.4) {
      fillRoundRect(bodyX + p1W + phrase1W + 18, line1Y - 14, 90, 28, 14, 'rgba(23, 84, 105, 0.12)');
      ctx.font = '600 13px ' + MONO;
      ctx.fillStyle = '#175469';
      ctx.textAlign = 'center';
      ctx.fillText('RTF Bold', bodyX + p1W + phrase1W + 63, line1Y + 0.5);
      ctx.textAlign = 'left';
    }

    // Line 2 (Scratch note cut in Ch2)
    const cutProgress = invLerp(7.65, 8.20, t);
    const cutCollapse = easeInOutCubic(cutProgress);
    const line2Offset = lerp(0, -56, cutCollapse);
    const line2Y = contentTop + 216;
    const line2Text = '[Temporary scratch note to relocate]';
    ctx.font = '500 26px ' + MONO;
    const line2W = ctx.measureText(line2Text).width;

    if (cutCollapse < 0.99) {
      ctx.save();
      ctx.globalAlpha = fadeAlpha * (1 - cutCollapse);
      if (t >= 5.75 && t < 8.0) {
        const sel2 = invLerp(5.75, 6.45, t);
        drawSelectionHighlight(bodyX, line2Y, line2W * easeOutCubic(sel2), 34);
      }
      ctx.font = '500 26px ' + MONO;
      ctx.fillStyle = '#7c5338';
      ctx.fillText(line2Text, bodyX, line2Y);
      ctx.restore();
    }

    // Line 3: Section heading + Paste target slot (shifts up smoothly after Cut)
    const headingY = contentTop + 312 + line2Offset;
    ctx.font = '700 24px ' + SANS;
    ctx.fillStyle = '#25312d';
    ctx.fillText('Key Highlights', bodyX, headingY);

    const pasteY = headingY + 62;
    const pasteBullet = '•  ';
    ctx.font = '500 27px ' + SANS;
    ctx.fillStyle = '#5b635f';
    ctx.fillText(pasteBullet, bodyX, pasteY);
    const bulletW = ctx.measureText(pasteBullet).width;

    const pasteReveal = invLerp(12.65, 13.15, t);
    if (pasteReveal > 0) {
      const pAlpha = easeOutCubic(pasteReveal);
      ctx.save();
      ctx.globalAlpha = fadeAlpha * pAlpha;
      ctx.font = '400 27px ' + SANS;
      ctx.fillStyle = '#1e2421';
      ctx.fillText(line1Phrase, bodyX + bulletW, pasteY);
      // Plain text badge
      const pw = ctx.measureText(line1Phrase).width;
      if (t >= 12.7 && t < 15.1) {
        fillRoundRect(bodyX + bulletW + pw + 18, pasteY - 14, 108, 28, 14, 'rgba(42, 123, 99, 0.14)');
        ctx.font = '600 13px ' + MONO;
        ctx.fillStyle = '#1e6650';
        ctx.textAlign = 'center';
        ctx.fillText('Plain UTF-8', bodyX + bulletW + pw + 72, pasteY + 0.5);
        ctx.textAlign = 'left';
      }
      ctx.restore();
    } else if (t >= 10.35 && t < 12.65) {
      // Blinking insertion caret
      const blink = Math.floor(t * 2.4) % 2 === 0 ? 1 : 0.25;
      ctx.fillStyle = 'rgba(23, 106, 179, ' + blink + ')';
      ctx.fillRect(bodyX + bulletW, pasteY - 17, 2.5, 34);
    } else {
      ctx.font = '400 25px ' + SANS;
      ctx.fillStyle = '#a2aaa5';
      ctx.fillText('Click to paste clean release summary...', bodyX + bulletW, pasteY);
    }

    // Line 4: Spelling check line
    const spellY = pasteY + 86;
    const spPre = '•  Pure ';
    const spFixed = t >= 18.12;
    const spWord = spFixed ? 'asynchronous' : 'asynchronus';
    const spPost = ' NSEvent global monitors.';
    ctx.font = '400 27px ' + SANS;
    const spPreW = ctx.measureText(spPre).width;
    const spWordW = ctx.measureText(spWord).width;

    if (t >= 15.65 && t < 18.25) {
      drawSelectionHighlight(bodyX + spPreW, spellY, spWordW, 34, t > 18.0 ? 1 - invLerp(18.0, 18.25, t) : 1);
    }

    ctx.fillStyle = '#1e2421';
    ctx.fillText(spPre, bodyX, spellY);
    ctx.fillStyle = spFixed && t < 19.6 ? '#14664a' : '#1e2421';
    ctx.fillText(spWord, bodyX + spPreW, spellY);
    ctx.fillStyle = '#1e2421';
    ctx.fillText(spPost, bodyX + spPreW + spWordW, spellY);

    if (!spFixed) {
      drawRedDottedUnderline(bodyX + spPreW, spellY + 17, spWordW);
    }

    // ---- Popups, HUDs, Keycaps & Cursor per sub-chapter ----
    let cursorPos = { x: 860, y: 520 };
    let clickAge = -1;

    if (t < 5.5) {
      // Chapter 1: Copy (0.0 - 2.9) & Shift Copy Plain (2.9 - 5.5)
      const shiftHeld = t >= 3.25 && t < 4.35;
      const anchorX = bodyX + p1W + phrase1W * 0.48;
      const anchorY = line1Y - 22;

      const items = [
        { id: 'copy', icon: 'copy', label: 'Copy Plain', badge: '⇧', showLabel: shiftHeld, highlight: shiftHeld },
        { id: 'cut', icon: 'cut' },
        { id: 'paste', icon: 'paste' },
        { id: 'dictionary', icon: 'dictionary' },
        { id: 'search', icon: 'search' },
      ];
      const layout = computePopupLayout(items, anchorX, anchorY);
      const copySlot = layout.slots[0];

      let popProg = 0;
      if (t >= 0.85 && t < 1.90) popProg = invLerp(0.85, 1.12, t);
      else if (t >= 2.95 && t < 4.30) popProg = invLerp(2.95, 3.20, t);

      const hoveredId = (t >= 1.35 && t < 1.90) || (t >= 3.55 && t < 4.30) ? 'copy' : null;
      const pressedId = (t >= 1.76 && t < 1.90) || (t >= 4.16 && t < 4.30) ? 'copy' : null;

      drawPopupBar(layout, { progress: popProg, hoveredId, pressedId });

      if (t >= 1.82 && t < 2.90) {
        drawStatusHUD('Copied', anchorX, anchorY - 46, invLerp(1.82, 2.90, t));
      }
      if (t >= 4.22 && t < 5.38) {
        drawStatusHUD('Copied Plain', anchorX, anchorY - 46, invLerp(4.22, 5.38, t));
      }
      if (shiftHeld) {
        const kp = t < 3.5 ? invLerp(3.25, 3.45, t) : 1 - invLerp(4.15, 4.35, t);
        drawKeycapHUD('⇧ Shift', 'Hold for Copy Plain (strips RTF)', kp);
      }

      cursorPos = interpolatePath([
        { t: 0.0,  x: bodyX + p1W - 24, y: line1Y + 26 },
        { t: 0.25, x: bodyX + p1W, y: line1Y + 4 },
        { t: 0.85, x: bodyX + p1W + phrase1W, y: line1Y + 4 },
        { t: 1.45, x: copySlot.cx, y: copySlot.cy },
        { t: 2.35, x: copySlot.cx + 12, y: copySlot.cy + 28 },
        { t: 3.15, x: copySlot.cx + 10, y: copySlot.cy + 14 },
        { t: 3.65, x: copySlot.cx, y: copySlot.cy },
        { t: 5.5,  x: bodyX - 8, y: line2Y + 8 },
      ], t);

      if (t >= 1.80 && t < 2.20) clickAge = t - 1.80;
      else if (t >= 4.20 && t < 4.60) clickAge = t - 4.20;
    } else if (t < 10.0) {
      // Chapter 2: Cut
      const anchorX = bodyX + line2W * 0.45;
      const anchorY = line2Y - 22;
      const items = [
        { id: 'copy', icon: 'copy' },
        { id: 'cut', icon: 'cut', highlight: t >= 7.05 && t < 7.70 },
        { id: 'paste', icon: 'paste' },
        { id: 'search', icon: 'search' },
      ];
      const layout = computePopupLayout(items, anchorX, anchorY);
      const cutSlot = layout.slots[1];
      const popProg = t >= 6.45 && t < 7.70 ? invLerp(6.45, 6.72, t) : 0;
      const hoveredId = t >= 7.05 && t < 7.70 ? 'cut' : null;
      const pressedId = t >= 7.56 && t < 7.70 ? 'cut' : null;
      drawPopupBar(layout, { progress: popProg, hoveredId, pressedId });

      if (t >= 7.62 && t < 9.55) {
        drawStatusHUD('Cut', anchorX, anchorY - 46, invLerp(7.62, 9.55, t));
      }

      cursorPos = interpolatePath([
        { t: 5.5,  x: bodyX - 8, y: line2Y + 8 },
        { t: 5.75, x: bodyX, y: line2Y + 4 },
        { t: 6.45, x: bodyX + line2W, y: line2Y + 4 },
        { t: 7.15, x: cutSlot.cx, y: cutSlot.cy },
        { t: 8.6,  x: cutSlot.cx + 22, y: cutSlot.cy + 36 },
        { t: 10.0, x: bodyX + bulletW + 16, y: pasteY + 6 },
      ], t);
      if (t >= 7.60 && t < 8.0) clickAge = t - 7.60;
    } else if (t < 15.0) {
      // Chapter 3: Paste & Shift Paste Plain
      const shiftHeld = t >= 11.55 && t < 12.75;
      const anchorX = bodyX + bulletW + 120;
      const anchorY = pasteY - 24;
      const items = [
        { id: 'paste', icon: 'paste', label: 'Paste Plain', badge: '⇧', showLabel: shiftHeld, highlight: shiftHeld },
      ];
      const layout = computePopupLayout(items, anchorX, anchorY);
      const pasteSlot = layout.slots[0];
      const popProg = t >= 10.60 && t < 12.70 ? invLerp(10.60, 10.88, t) : 0;
      const hoveredId = t >= 11.15 && t < 12.70 ? 'paste' : null;
      const pressedId = t >= 12.56 && t < 12.70 ? 'paste' : null;
      drawPopupBar(layout, { progress: popProg, hoveredId, pressedId });

      if (shiftHeld) {
        const kp = t < 11.8 ? invLerp(11.55, 11.75, t) : 1 - invLerp(12.55, 12.75, t);
        drawKeycapHUD('⇧ Shift', 'Hold for Paste Plain (matches destination style)', kp);
      }
      if (t >= 12.62 && t < 14.65) {
        drawStatusHUD('Pasted Plain', anchorX + 80, anchorY - 42, invLerp(12.62, 14.65, t));
      }

      cursorPos = interpolatePath([
        { t: 10.0, x: bodyX + bulletW + 16, y: pasteY + 6 },
        { t: 10.45, x: bodyX + bulletW + 10, y: pasteY + 2 },
        { t: 11.20, x: pasteSlot.cx, y: pasteSlot.cy },
        { t: 12.60, x: pasteSlot.cx, y: pasteSlot.cy },
        { t: 13.80, x: pasteSlot.cx + 30, y: pasteSlot.cy + 40 },
        { t: 15.0,  x: bodyX + spPreW + spWordW * 0.5, y: spellY + 6 },
      ], t);
      if (t >= 10.42 && t < 10.80) clickAge = t - 10.42;
      else if (t >= 12.60 && t < 13.00) clickAge = t - 12.60;
    } else {
      // Chapter 4: Spelling Submenu (15.0 - 20.0)
      const anchorX = bodyX + spPreW + spWordW * 0.5;
      const anchorY = spellY - 22;
      const inSubmenu = t >= 16.75 && t < 18.20;

      const mainItems = [
        { id: 'copy', icon: 'copy' },
        { id: 'cut', icon: 'cut' },
        { id: 'spelling', icon: 'spelling', highlight: t >= 16.10 && t < 16.75 },
        { id: 'search', icon: 'search' },
      ];
      const subItems = [
        { id: 'back', icon: 'back', separatorAfter: true },
        { id: 'guess1', label: 'asynchronous', textOnly: true, highlight: t >= 17.35 && t < 18.20 },
        { id: 'guess2', label: 'asynchronously', textOnly: true },
      ];

      const mainLayout = computePopupLayout(mainItems, anchorX, anchorY);
      const subLayout = computePopupLayout(subItems, anchorX + 34, anchorY);
      const spellSlot = mainLayout.slots[2];
      const guessSlot = subLayout.slots[1];

      if (!inSubmenu && t >= 15.72 && t < 16.75) {
        drawPopupBar(mainLayout, {
          progress: invLerp(15.72, 16.00, t),
          hoveredId: t >= 16.15 ? 'spelling' : null,
          pressedId: t >= 16.66 ? 'spelling' : null,
        });
      } else if (inSubmenu) {
        drawPopupBar(subLayout, {
          progress: invLerp(16.75, 17.00, t),
          hoveredId: t >= 17.35 ? 'guess1' : null,
          pressedId: t >= 18.06 ? 'guess1' : null,
        });
      }

      if (t >= 18.14 && t < 19.65) {
        drawStatusHUD('Fixed Spelling', anchorX + 30, anchorY - 46, invLerp(18.14, 19.65, t));
      }

      cursorPos = interpolatePath([
        { t: 15.0,  x: bodyX + spPreW + spWordW * 0.5, y: spellY + 6 },
        { t: 15.65, x: bodyX + spPreW + spWordW * 0.5, y: spellY + 2 },
        { t: 16.25, x: spellSlot.cx, y: spellSlot.cy },
        { t: 16.75, x: spellSlot.cx, y: spellSlot.cy },
        { t: 17.45, x: guessSlot.cx, y: guessSlot.cy },
        { t: 18.15, x: guessSlot.cx, y: guessSlot.cy },
        { t: 19.6,  x: guessSlot.cx + 40, y: guessSlot.cy + 40 },
      ], t);

      if (t >= 15.65 && t < 16.00) clickAge = t - 15.65;
      else if (t >= 16.70 && t < 17.05) clickAge = t - 16.70;
      else if (t >= 18.10 && t < 18.48) clickAge = t - 18.10;
    }

    drawCursor(cursorPos.x, cursorPos.y, clickAge);
    ctx.restore();
  }

  // ---- ACT 2 (20.0s - 35.5s): Dictionary + Shift Copy Definition, NextAI Translator, Web Search ----
  function renderAct2(t) {
    const enter = easeOutCubic(invLerp(20.0, 20.30, t));
    const exit = t > 35.15 ? 1 - easeInOutCubic(invLerp(35.15, 35.5, t)) : 1;
    const alpha = clamp(enter * exit);

    ctx.save();
    ctx.globalAlpha = alpha;

    // Shift main reader window slightly left when Safari Search window slides in (Ch7)
    const searchOpen = easeOutCubic(invLerp(32.58, 33.08, t));
    const winX = lerp(112, 68, searchOpen);
    const winY = 98;
    const winW = lerp(1376, 860, searchOpen);
    const winH = 720;

    drawMacWindow({
      x: winX,
      y: winY,
      w: winW,
      h: winH,
      title: 'Reader — Architecture.md',
      sidebarItems: searchOpen < 0.35 ? ['Release Draft.md', 'Architecture.md', 'Release Links.md', 'Build Log.txt'] : null,
      activeSidebar: 1,
    });

    const bodyX = winX + lerp(270, 56, searchOpen);
    const topY = winY + 114;

    ctx.save();
    rrPath(winX, winY + 48, winW, winH - 48, 16);
    ctx.clip();

    ctx.font = '700 32px ' + SANS;
    ctx.fillStyle = '#161c1a';
    ctx.textAlign = 'left';
    ctx.textBaseline = 'middle';
    ctx.fillText('Non-Blocking Event Architecture', bodyX, topY);

    ctx.font = '500 15px ' + SANS;
    ctx.fillStyle = '#6c7570';
    ctx.fillText('Technical Overview  ·  macOS Public SDK', bodyX, topY + 36);

    ctx.fillStyle = 'rgba(22, 28, 26, 0.08)';
    ctx.fillRect(bodyX, topY + 62, 740, 1);

    // Paragraph 1: Dictionary target word "ephemeral"
    const p1Y = topY + 132;
    const dPre = 'BobClip prefers ';
    const dWord = 'ephemeral';
    const dPost = ' async NSEvent monitors';
    ctx.font = '400 28px ' + SANS;
    const dPreW = ctx.measureText(dPre).width;
    ctx.font = '600 28px ' + SANS;
    const dWordW = ctx.measureText(dWord).width;

    if (t >= 20.42 && t < 25.35) {
      const fade = t > 24.5 ? 1 - invLerp(24.5, 25.1, t) : 1;
      drawSelectionHighlight(bodyX + dPreW, p1Y, dWordW, 34, fade);
    }

    ctx.font = '400 28px ' + SANS;
    ctx.fillStyle = '#1e2421';
    ctx.fillText(dPre, bodyX, p1Y);
    ctx.font = '600 28px ' + SANS;
    ctx.fillStyle = '#154e3c';
    ctx.fillText(dWord, bodyX + dPreW, p1Y);
    ctx.font = '400 28px ' + SANS;
    ctx.fillStyle = '#1e2421';
    ctx.fillText(dPost, bodyX + dPreW + dWordW, p1Y);
    ctx.fillText('that tear down immediately on permission revoke.', bodyX, p1Y + 46);

    // Paragraph 2: NextAI Translator (full sentence) & Web Search ("Swift 6 XPC Services")
    const p2Y = topY + 296;
    const p2Line2Y = p2Y + 46;
    const sPre = 'External scripts execute inside isolated ';
    const sPhrase = 'Swift 6 XPC Services';
    const sLine2 = 'so the main UI stays responsive at all times.';
    ctx.font = '400 28px ' + SANS;
    const sPreW = ctx.measureText(sPre).width;
    const sLine2W = ctx.measureText(sLine2).width;
    ctx.font = '600 28px ' + SANS;
    const sPhraseW = ctx.measureText(sPhrase).width;
    const sLine1FullW = sPreW + sPhraseW;

    if (t >= 25.65 && t < 30.95) {
      const sel1 = invLerp(25.65, 25.98, t);
      const sel2 = invLerp(25.98, 26.28, t);
      const fade = t > 30.55 ? 1 - invLerp(30.55, 30.95, t) : 1;
      drawSelectionHighlight(bodyX, p2Y, sLine1FullW * easeOutCubic(sel1), 34, fade);
      if (sel2 > 0) {
        drawSelectionHighlight(bodyX, p2Line2Y, sLine2W * easeOutCubic(sel2), 34, fade);
      }
    } else if (t >= 31.35 && t < 35.35) {
      const sp = invLerp(31.35, 31.85, t);
      drawSelectionHighlight(bodyX + sPreW, p2Y, sPhraseW * easeOutCubic(sp), 34);
    }

    ctx.font = '400 28px ' + SANS;
    ctx.fillStyle = '#1e2421';
    ctx.fillText(sPre, bodyX, p2Y);
    ctx.font = '600 28px ' + SANS;
    ctx.fillStyle = '#164d75';
    ctx.fillText(sPhrase, bodyX + sPreW, p2Y);
    ctx.font = '400 28px ' + SANS;
    ctx.fillStyle = '#1e2421';
    ctx.fillText(sLine2, bodyX, p2Line2Y);

    ctx.restore();

    let cursorPos = { x: bodyX + dPreW + dWordW / 2, y: p1Y + 6 };
    let clickAge = -1;

    if (t < 25.5) {
      // Chapter 5: Dictionary lookup popover + Shift Copy Definition
      const shiftHeld = t >= 23.45 && t < 24.35;
      const anchorX = bodyX + dPreW + dWordW * 0.5;
      const anchorY = p1Y - 22;
      const items = [
        { id: 'copy', icon: 'copy' },
        { id: 'dictionary', icon: 'dictionary', label: 'Copy Definition', badge: '⇧', showLabel: shiftHeld, highlight: shiftHeld || (t >= 21.05 && t < 21.48) },
        { id: 'nextai', icon: 'nextai' },
        { id: 'search', icon: 'search' },
      ];
      const layout = computePopupLayout(items, anchorX, anchorY);
      const dictSlot = layout.slots[1];

      let popProg = 0;
      if (t >= 20.52 && t < 21.48) popProg = invLerp(20.52, 20.80, t);
      else if (t >= 23.22 && t < 24.30) popProg = invLerp(23.22, 23.45, t);

      const hoveredId = (t >= 20.95 && t < 21.48) || (t >= 23.60 && t < 24.30) ? 'dictionary' : null;
      const pressedId = (t >= 21.36 && t < 21.48) || (t >= 24.16 && t < 24.30) ? 'dictionary' : null;

      // Native macOS Dictionary Popover Card (21.45 - 23.25)
      if (t >= 21.45 && t < 23.30) {
        const cardIn = easeOutBack(invLerp(21.45, 21.75, t));
        const cardOut = t > 23.0 ? 1 - invLerp(23.0, 23.30, t) : 1;
        const cardX = bodyX + dPreW - 24;
        const cardY = p1Y + 38;
        const cardW = 560;
        const cardH = 228;

        ctx.save();
        ctx.globalAlpha = alpha * clamp(cardIn) * cardOut;
        ctx.translate(cardX + 90, cardY);
        ctx.scale(lerp(0.94, 1, clamp(cardIn)), lerp(0.94, 1, clamp(cardIn)));
        ctx.translate(-(cardX + 90), -cardY);

        ctx.save();
        ctx.shadowColor = 'rgba(0, 0, 0, 0.28)';
        ctx.shadowBlur = 38;
        ctx.shadowOffsetY = 16;
        fillRoundRect(cardX, cardY, cardW, cardH, 16, '#ffffff', 'rgba(22, 28, 26, 0.12)', 1);
        ctx.restore();

        // Top Dictionary tab header
        fillRoundRect(cardX + 18, cardY + 16, 118, 26, 13, 'rgba(22, 28, 26, 0.06)');
        ctx.font = '600 12.5px ' + SANS;
        ctx.fillStyle = '#48524d';
        ctx.textAlign = 'center';
        ctx.fillText('Dictionary · macOS', cardX + 77, cardY + 29.5);

        ctx.textAlign = 'left';
        ctx.font = '700 28px ' + SANS;
        ctx.fillStyle = '#161c1a';
        ctx.fillText('ephemeral', cardX + 22, cardY + 76);

        ctx.font = '400 20px ' + SANS;
        ctx.fillStyle = '#6c7570';
        ctx.fillText('| əˈfem(ə)rəl |', cardX + 182, cardY + 78);

        ctx.font = 'italic 600 16px ' + SANS;
        ctx.fillStyle = '#2a7b63';
        ctx.fillText('adjective', cardX + 22, cardY + 114);

        ctx.font = '400 20px ' + SANS;
        ctx.fillStyle = '#262d2a';
        ctx.fillText('lasting for a very short time.', cardX + 22, cardY + 148);

        ctx.font = 'italic 400 17px ' + SANS;
        ctx.fillStyle = '#636c67';
        ctx.fillText('“transient monitors stay ephemeral and non-blocking.”', cardX + 22, cardY + 186);

        ctx.restore();
      }

      drawPopupBar(layout, { progress: popProg, hoveredId, pressedId });

      if (shiftHeld) {
        const kp = t < 23.65 ? invLerp(23.45, 23.65, t) : 1 - invLerp(24.15, 24.35, t);
        drawKeycapHUD('⇧ Shift', 'Hold to Copy Definition directly to clipboard', kp);
      }
      if (t >= 24.22 && t < 25.35) {
        drawStatusHUD('Copied Definition', anchorX + 40, anchorY - 46, invLerp(24.22, 25.35, t));
      }

      cursorPos = interpolatePath([
        { t: 20.0,  x: bodyX + dPreW + dWordW * 0.5, y: p1Y + 28 },
        { t: 20.42, x: bodyX + dPreW + dWordW * 0.5, y: p1Y + 2 },
        { t: 21.02, x: dictSlot.cx, y: dictSlot.cy },
        { t: 21.40, x: dictSlot.cx, y: dictSlot.cy },
        { t: 22.50, x: dictSlot.cx + 36, y: p1Y + 94 },
        { t: 23.65, x: dictSlot.cx, y: dictSlot.cy },
        { t: 24.25, x: dictSlot.cx, y: dictSlot.cy },
        { t: 25.5,  x: bodyX, y: p2Y + 8 },
      ], t);

      if (t >= 20.42 && t < 20.78) clickAge = t - 20.42;
      else if (t >= 21.40 && t < 21.78) clickAge = t - 21.40;
      else if (t >= 24.20 && t < 24.58) clickAge = t - 24.20;
    } else if (t < 31.0) {
      // Chapter 6: NextAI Translator (25.5 - 31.0)
      const anchorX = bodyX + sLine1FullW * 0.44;
      const anchorY = p2Y - 22;
      const items = [
        { id: 'copy', icon: 'copy' },
        { id: 'dictionary', icon: 'dictionary' },
        { id: 'nextai', icon: 'nextai', highlight: t >= 26.75 && t < 27.32 },
        { id: 'search', icon: 'search' },
      ];
      const layout = computePopupLayout(items, anchorX, anchorY);
      const nextAiSlot = layout.slots[2];
      const popProg = t >= 26.30 && t < 27.32 ? invLerp(26.30, 26.58, t) : 0;

      drawPopupBar(layout, {
        progress: popProg,
        hoveredId: t >= 26.78 && t < 27.32 ? 'nextai' : null,
        pressedId: t >= 27.20 && t < 27.32 ? 'nextai' : null,
      });

      const nx = 682;
      const ny = 190;
      const nw = 742;
      const nh = 472;
      const copyBtnX = nx + nw - 214;
      const copyBtnY = ny + nh - 62;
      const copyBtnW = 186;
      const copyBtnH = 38;

      if (t >= 27.28 && t < 30.88) {
        const winIn = easeOutBack(invLerp(27.28, 27.64, t));
        const winOut = t > 30.55 ? 1 - invLerp(30.55, 30.88, t) : 1;
        const wAlpha = alpha * clamp(winIn) * winOut;

        ctx.save();
        ctx.globalAlpha = wAlpha;
        ctx.translate(nx + nw / 2, ny + nh / 2);
        const wScale = lerp(0.94, 1.0, clamp(winIn));
        ctx.scale(wScale, wScale);
        ctx.translate(-(nx + nw / 2), -(ny + nh / 2));

        // Window frame
        ctx.save();
        ctx.shadowColor = 'rgba(0, 0, 0, 0.36)';
        ctx.shadowBlur = 46;
        ctx.shadowOffsetY = 18;
        fillRoundRect(nx, ny, nw, nh, 16, '#ffffff', 'rgba(22, 28, 26, 0.14)', 1.2);
        ctx.restore();

        // Top bar
        ctx.save();
        rrPath(nx, ny, nw, nh, 16);
        ctx.clip();
        ctx.fillStyle = '#f2f3ef';
        ctx.fillRect(nx, ny, nw, 52);
        ctx.fillStyle = 'rgba(22, 28, 26, 0.08)';
        ctx.fillRect(nx, ny + 51, nw, 1);

        // Traffic lights
        const dots = ['#ec6a5e', '#f4bf4f', '#61c554'];
        for (let i = 0; i < 3; i++) {
          ctx.beginPath();
          ctx.arc(nx + 24 + i * 19, ny + 26, 5.8, 0, Math.PI * 2);
          ctx.fillStyle = dots[i];
          ctx.fill();
        }

        // Full-color NextAI icon + Title
        if (nextAiImg.complete && nextAiImg.naturalWidth > 0) {
          ctx.drawImage(nextAiImg, nx + 90, ny + 14, 24, 24);
        }
        ctx.font = '700 16px ' + SANS;
        ctx.fillStyle = '#161c1a';
        ctx.textAlign = 'left';
        ctx.textBaseline = 'middle';
        ctx.fillText('NextAI Translator', nx + 122, ny + 26.5);

        // Right XPC isolation pill
        fillRoundRect(nx + nw - 216, ny + 13, 194, 26, 13, 'rgba(42, 123, 99, 0.14)');
        ctx.font = '600 12px ' + MONO;
        ctx.fillStyle = '#195f49';
        ctx.textAlign = 'center';
        ctx.fillText('BobClipScriptRunner.xpc', nx + nw - 119, ny + 26.5);

        // Language direction selector row
        const langY = ny + 76;
        fillRoundRect(nx + 24, langY - 16, 112, 32, 8, '#f1f3ef', 'rgba(22,28,26,0.1)', 1);
        ctx.font = '600 14px ' + SANS;
        ctx.fillStyle = '#1f2725';
        ctx.fillText('English ▾', nx + 80, langY + 0.5);

        ctx.font = '600 16px ' + SANS;
        ctx.fillStyle = '#2a7b63';
        ctx.fillText('→', nx + 154, langY + 0.5);

        fillRoundRect(nx + 172, langY - 16, 118, 32, 8, '#e3f1ec', 'rgba(42,123,99,0.28)', 1);
        ctx.font = '600 14px ' + SANS;
        ctx.fillStyle = '#145340';
        ctx.fillText('简体中文 ▾', nx + 231, langY + 0.5);

        ctx.textAlign = 'right';
        ctx.font = '500 12.5px ' + MONO;
        ctx.fillStyle = '#6c7570';
        ctx.fillText('Unix Socket · Streaming', nx + nw - 26, langY + 0.5);

        // Source text card
        const srcY = ny + 108;
        fillRoundRect(nx + 24, srcY, nw - 48, 96, 12, '#f7f8f5', 'rgba(22,28,26,0.08)', 1);
        ctx.textAlign = 'left';
        ctx.font = '600 11.5px ' + MONO;
        ctx.fillStyle = '#757e79';
        ctx.fillText('SOURCE', nx + 40, srcY + 22);
        ctx.font = '400 16.5px ' + SANS;
        ctx.fillStyle = '#363f3b';
        ctx.fillText('External scripts execute inside isolated Swift 6 XPC Services', nx + 40, srcY + 50);
        ctx.fillText('so the main UI stays responsive at all times.', nx + 40, srcY + 74);

        // Target Chinese streaming translation card
        const tgtY = ny + 220;
        fillRoundRect(nx + 24, tgtY, nw - 48, 164, 12, '#eef6f3', 'rgba(42,123,99,0.28)', 1.2);
        ctx.font = '600 11.5px ' + MONO;
        ctx.fillStyle = '#1c634d';
        ctx.fillText('TRANSLATION', nx + 40, tgtY + 24);

        const zhLine1 = '外部脚本在隔离的 Swift 6 XPC 服务中运行，';
        const zhLine2 = '确保主界面始终保持流畅响应。';
        const totalChars = zhLine1.length + zhLine2.length;
        const streamP = invLerp(27.52, 28.92, t);
        const visibleCount = Math.floor(easeOutCubic(streamP) * totalChars);
        const show1 = zhLine1.slice(0, Math.min(zhLine1.length, visibleCount));
        const show2 = visibleCount > zhLine1.length ? zhLine2.slice(0, visibleCount - zhLine1.length) : '';
        const isStreaming = streamP > 0 && streamP < 0.99;

        ctx.font = '600 22.5px ' + SANS;
        ctx.fillStyle = '#13241e';
        ctx.fillText(show1, nx + 40, tgtY + 68);
        if (show2) {
          ctx.fillText(show2, nx + 40, tgtY + 108);
        }
        if (isStreaming) {
          const cursorLineY = visibleCount <= zhLine1.length ? tgtY + 68 : tgtY + 108;
          const cursorText = visibleCount <= zhLine1.length ? show1 : show2;
          const cw = ctx.measureText(cursorText).width;
          ctx.fillStyle = '#2a7b63';
          ctx.fillRect(nx + 42 + cw, cursorLineY - 13, 8, 26);
        }

        // Bottom footer inside NextAI Translator
        ctx.font = '500 13px ' + SANS;
        ctx.fillStyle = '#6c7570';
        ctx.fillText('Bundled Extension  ·  Zero setup required in BobClip', nx + 26, copyBtnY + copyBtnH / 2);

        const copyHover = t >= 29.35 && t < 30.1;
        const copyPressed = t >= 29.70 && t < 29.90;
        fillRoundRect(
          copyBtnX,
          copyBtnY,
          copyBtnW,
          copyBtnH,
          9,
          copyPressed ? '#17523f' : copyHover ? '#1f6a52' : '#161c1a',
        );
        ctx.font = '600 14.5px ' + SANS;
        ctx.fillStyle = '#f5f5f1';
        ctx.textAlign = 'center';
        ctx.fillText(t >= 29.76 ? '✓ Copied' : 'Copy Translation', copyBtnX + copyBtnW / 2, copyBtnY + copyBtnH / 2 + 0.5);

        ctx.restore();
        ctx.restore();
      }

      if (t >= 29.78 && t < 30.85) {
        drawStatusHUD('Copied Translation', nx + nw / 2, ny - 54, invLerp(29.78, 30.85, t));
      }

      cursorPos = interpolatePath([
        { t: 25.5,  x: bodyX, y: p2Y + 8 },
        { t: 25.65, x: bodyX, y: p2Y + 2 },
        { t: 25.98, x: bodyX + sLine1FullW, y: p2Y + 2 },
        { t: 26.28, x: bodyX + sLine2W, y: p2Line2Y + 2 },
        { t: 26.82, x: nextAiSlot.cx, y: nextAiSlot.cy },
        { t: 27.28, x: nextAiSlot.cx, y: nextAiSlot.cy },
        { t: 28.60, x: nx + nw * 0.55, y: ny + 320 },
        { t: 29.45, x: copyBtnX + copyBtnW / 2, y: copyBtnY + copyBtnH / 2 },
        { t: 30.10, x: copyBtnX + copyBtnW / 2, y: copyBtnY + copyBtnH / 2 },
        { t: 31.0,  x: bodyX + sPreW, y: p2Y + 8 },
      ], t);

      if (t >= 27.25 && t < 27.63) clickAge = t - 27.25;
      else if (t >= 29.75 && t < 30.13) clickAge = t - 29.75;
    } else {
      // Chapter 7: Web Search (31.0 - 35.5)
      const anchorX = bodyX + sPreW + sPhraseW * 0.5;
      const anchorY = p2Y - 22;
      const items = [
        { id: 'copy', icon: 'copy' },
        { id: 'dictionary', icon: 'dictionary' },
        { id: 'nextai', icon: 'nextai' },
        { id: 'search', icon: 'search', highlight: t >= 32.12 && t < 32.58 },
      ];
      const layout = computePopupLayout(items, anchorX, anchorY);
      const searchSlot = layout.slots[3];
      const popProg = t >= 31.85 && t < 32.58 ? invLerp(31.85, 32.10, t) : 0;

      drawPopupBar(layout, {
        progress: popProg,
        hoveredId: t >= 32.15 && t < 32.58 ? 'search' : null,
        pressedId: t >= 32.46 && t < 32.58 ? 'search' : null,
      });

      // Browser search results window sliding in from right
      if (searchOpen > 0.01) {
        const bw = 690;
        const bh = 620;
        const bx = lerp(W + 40, W - 72 - bw, searchOpen);
        const by = 148;
        drawMacWindow({
          x: bx,
          y: by,
          w: bw,
          h: bh,
          title: 'Safari — Google Search',
          dark: true,
          alpha: alpha * clamp(searchOpen * 1.3),
        });

        ctx.save();
        ctx.globalAlpha = alpha * clamp(searchOpen * 1.3);
        // URL Bar
        fillRoundRect(bx + 26, by + 66, bw - 52, 42, 10, '#161a1d', 'rgba(255,255,255,0.12)', 1);
        ctx.font = '500 15px ' + MONO;
        ctx.fillStyle = '#9fc7b8';
        ctx.textAlign = 'left';
        ctx.textBaseline = 'middle';
        ctx.fillText('https://google.com/search?q=Swift+6+XPC+Services', bx + 44, by + 87.5);

        // Search engine preset badge
        fillRoundRect(bx + 26, by + 124, 240, 30, 15, 'rgba(159, 199, 184, 0.14)');
        ctx.font = '600 13.5px ' + SANS;
        ctx.fillStyle = '#9fc7b8';
        ctx.fillText('Search  ·  12 Presets + Custom URL', bx + 40, by + 139.5);

        // Result cards
        const results = [
          {
            domain: 'developer.apple.com › documentation › xpc',
            title: 'Creating XPC Services — Apple Developer',
            snippet: 'Isolate helper processes for fault tolerance and security on macOS.',
          },
          {
            domain: 'swift.org › documentation › swift-6',
            title: 'Swift 6 Concurrency & Sendable Boundaries',
            snippet: 'Data-race safety across asynchronous event handlers and background tasks.',
          },
          {
            domain: 'bobclip.skyviiew.com',
            title: 'BobClipScriptRunner.xpc Architecture',
            snippet: 'Runs JavaScriptCore, Shell, AppleScript, and Shortcuts outside the UI.',
          },
        ];

        results.forEach((res, idx) => {
          const ry = by + 178 + idx * 134;
          fillRoundRect(bx + 26, ry, bw - 52, 118, 12, 'rgba(255,255,255,0.04)', 'rgba(255,255,255,0.08)', 1);
          ctx.font = '500 13px ' + MONO;
          ctx.fillStyle = '#8e948d';
          ctx.fillText(res.domain, bx + 44, ry + 26);
          ctx.font = '600 20px ' + SANS;
          ctx.fillStyle = '#9fc7b8';
          ctx.fillText(res.title, bx + 44, ry + 56);
          ctx.font = '400 15.5px ' + SANS;
          ctx.fillStyle = '#d3d7d4';
          ctx.fillText(res.snippet, bx + 44, ry + 88);
        });
        ctx.restore();
      }

      cursorPos = interpolatePath([
        { t: 31.0,  x: bodyX + sPreW, y: p2Y + 8 },
        { t: 31.35, x: bodyX + sPreW, y: p2Y + 2 },
        { t: 31.85, x: bodyX + sPreW + sPhraseW, y: p2Y + 2 },
        { t: 32.22, x: searchSlot.cx, y: searchSlot.cy },
        { t: 32.55, x: searchSlot.cx, y: searchSlot.cy },
        { t: 33.90, x: 1180, y: 360 },
        { t: 35.5,  x: 1180, y: 360 },
      ], t);

      if (t >= 32.50 && t < 32.88) clickAge = t - 32.50;
    }

    drawCursor(cursorPos.x, cursorPos.y, clickAge);
    ctx.restore();
  }

  // ---- ACT 3 (35.5s - 45.0s): Open Link + Option Copy Links, Reveal File ----
  function renderAct3(t) {
    const enter = easeOutCubic(invLerp(35.5, 35.78, t));
    // Seamless cross-dissolve back into Act 1 during 44.55 -> 45.0
    const loopFade = t > 44.55 ? 1 - easeInOutCubic(invLerp(44.55, 45.0, t)) : 1;

    if (t > 44.55) {
      renderAct1(0.0, 1 - loopFade);
    }

    ctx.save();
    ctx.globalAlpha = clamp(enter * loopFade);

    const isReveal = t >= 40.5;
    const winX = 112;
    const winY = 98;
    const winW = 1376;
    const winH = 720;

    drawMacWindow({
      x: winX,
      y: winY,
      w: winW,
      h: winH,
      title: isReveal ? 'Build Log.txt — Workspace' : 'Release Links.md — Workspace',
      sidebarItems: ['Release Draft.md', 'Architecture.md', 'Release Links.md', 'Build Log.txt'],
      activeSidebar: isReveal ? 3 : 2,
    });

    const bodyX = winX + 270;
    const topY = winY + 114;

    let cursorPos = { x: bodyX + 100, y: topY + 140 };
    let clickAge = -1;

    if (!isReveal) {
      // Chapter 8: Open Link & Option Copy Links (35.5 - 40.5)
      ctx.font = '700 32px ' + SANS;
      ctx.fillStyle = '#161c1a';
      ctx.textAlign = 'left';
      ctx.textBaseline = 'middle';
      ctx.fillText('Distribution Links', bodyX, topY);

      ctx.font = '500 15px ' + SANS;
      ctx.fillStyle = '#6c7570';
      ctx.fillText('Dynamic URL Detection  ·  Opens up to 25 unique links', bodyX, topY + 36);

      ctx.fillStyle = 'rgba(22, 28, 26, 0.08)';
      ctx.fillRect(bodyX, topY + 62, 1020, 1);

      const u1Y = topY + 146;
      const u2Y = topY + 206;
      const url1 = 'https://bobclip.skyviiew.com';
      const url2 = 'https://github.com/binarrii/BobClip';
      ctx.font = '500 26px ' + MONO;
      const u1W = ctx.measureText(url1).width;
      const u2W = ctx.measureText(url2).width;

      if (t >= 35.80 && t < 40.35) {
        const s1 = invLerp(35.80, 36.08, t);
        const s2 = invLerp(36.08, 36.35, t);
        drawSelectionHighlight(bodyX + 140, u1Y, u1W * easeOutCubic(s1), 32);
        if (s2 > 0) drawSelectionHighlight(bodyX + 140, u2Y, u2W * easeOutCubic(s2), 32);
      }

      ctx.font = '500 24px ' + SANS;
      ctx.fillStyle = '#5b635f';
      ctx.fillText('Website:', bodyX, u1Y);
      ctx.fillText('GitHub:', bodyX, u2Y);

      ctx.font = '500 26px ' + MONO;
      ctx.fillStyle = '#14628c';
      ctx.fillText(url1, bodyX + 140, u1Y);
      ctx.fillText(url2, bodyX + 140, u2Y);

      const optionHeld = t >= 38.55 && t < 39.50;
      const anchorX = bodyX + 140 + u1W * 0.5;
      const anchorY = u1Y - 24;
      const items = [
        { id: 'open', icon: 'open', label: 'Copy Links', badge: '⌥', showLabel: optionHeld, highlight: optionHeld || (t >= 36.70 && t < 37.16) },
        { id: 'copy', icon: 'copy' },
        { id: 'search', icon: 'search' },
      ];
      const layout = computePopupLayout(items, anchorX, anchorY);
      const openSlot = layout.slots[0];

      let popProg = 0;
      if (t >= 36.38 && t < 37.16) popProg = invLerp(36.38, 36.62, t);
      else if (t >= 38.36 && t < 39.48) popProg = invLerp(38.36, 38.58, t);

      // Opened browser preview sheet (37.14 - 38.40)
      if (t >= 37.14 && t < 38.40) {
        const sheetIn = easeOutBack(invLerp(37.14, 37.42, t));
        const sheetOut = t > 38.14 ? 1 - invLerp(38.14, 38.40, t) : 1;
        const sx = bodyX + 260;
        const sy = topY + 250;
        const sw = 680;
        const sh = 310;
        drawMacWindow({
          x: sx,
          y: sy,
          w: sw,
          h: sh,
          title: 'Safari — bobclip.skyviiew.com',
          dark: true,
          alpha: clamp(enter * loopFade * clamp(sheetIn) * sheetOut),
          scale: lerp(0.93, 1.0, clamp(sheetIn)),
        });

        ctx.save();
        ctx.globalAlpha = clamp(enter * loopFade * clamp(sheetIn) * sheetOut);
        fillRoundRect(sx + 24, sy + 64, sw - 48, 36, 9, '#161c1a', 'rgba(159, 199, 184, 0.28)', 1);
        ctx.font = '500 14px ' + MONO;
        ctx.fillStyle = '#9fc7b8';
        ctx.fillText('https://bobclip.skyviiew.com/', sx + 40, sy + 82.5);

        ctx.font = '700 26px ' + SANS;
        ctx.fillStyle = '#e3e2da';
        ctx.fillText('Text-selection actions for your Mac', sx + 28, sy + 148);

        ctx.font = '400 16px ' + SANS;
        ctx.fillStyle = '#9aa39d';
        ctx.fillText('Opened directly via NSWorkspace · 2 URLs detected in selection', sx + 28, sy + 184);

        fillRoundRect(sx + 28, sy + 216, 178, 40, 20, '#9fc7b8');
        ctx.font = '600 15px ' + SANS;
        ctx.fillStyle = '#161c1a';
        ctx.textAlign = 'center';
        ctx.fillText('Download BobClip →', sx + 117, sy + 236.5);
        ctx.textAlign = 'left';
        ctx.restore();
      }

      drawPopupBar(layout, {
        progress: popProg,
        hoveredId: (t >= 36.70 && t < 37.16) || (t >= 38.80 && t < 39.48) ? 'open' : null,
        pressedId: (t >= 37.06 && t < 37.16) || (t >= 39.36 && t < 39.48) ? 'open' : null,
      });

      if (optionHeld) {
        const kp = t < 38.75 ? invLerp(38.55, 38.75, t) : 1 - invLerp(39.30, 39.50, t);
        drawKeycapHUD('⌥ Option', 'Hold to Copy All Unique URLs', kp);
      }
      if (t >= 39.42 && t < 40.42) {
        drawStatusHUD('Copied 2 URL(s)', anchorX + 36, anchorY - 46, invLerp(39.42, 40.42, t));
      }

      cursorPos = interpolatePath([
        { t: 35.5,  x: bodyX + 120, y: u1Y + 10 },
        { t: 35.80, x: bodyX + 140, y: u1Y + 2 },
        { t: 36.08, x: bodyX + 140 + u1W, y: u1Y + 2 },
        { t: 36.35, x: bodyX + 140 + u2W, y: u2Y + 2 },
        { t: 36.78, x: openSlot.cx, y: openSlot.cy },
        { t: 37.14, x: openSlot.cx, y: openSlot.cy },
        { t: 37.80, x: openSlot.cx + 42, y: u2Y + 90 },
        { t: 38.85, x: openSlot.cx, y: openSlot.cy },
        { t: 39.42, x: openSlot.cx, y: openSlot.cy },
        { t: 40.5,  x: bodyX + 220, y: topY + 150 },
      ], t);

      if (t >= 37.10 && t < 37.48) clickAge = t - 37.10;
      else if (t >= 39.40 && t < 39.78) clickAge = t - 39.40;
    } else {
      // Chapter 9: Reveal File (40.5 - 45.0)
      ctx.font = '700 32px ' + SANS;
      ctx.fillStyle = '#161c1a';
      ctx.textAlign = 'left';
      ctx.textBaseline = 'middle';
      ctx.fillText('Swift Package Verification', bodyX, topY);

      ctx.font = '500 15px ' + SANS;
      ctx.fillStyle = '#6c7570';
      ctx.fillText('Dynamic Path Detection  ·  Verifies tilde & filesystem paths on disk', bodyX, topY + 36);

      ctx.fillStyle = 'rgba(22, 28, 26, 0.08)';
      ctx.fillRect(bodyX, topY + 62, 1020, 1);

      const logY = topY + 152;
      const logPre = 'Manifest:  ';
      const filePath = '~/Workspaces/BobClip/Package.swift';
      ctx.font = '500 25px ' + MONO;
      const logPreW = ctx.measureText(logPre).width;
      const pathW = ctx.measureText(filePath).width;

      if (t >= 40.85) {
        const sp = invLerp(40.85, 41.45, t);
        drawSelectionHighlight(bodyX + logPreW, logY, pathW * easeOutCubic(sp), 34);
      }

      ctx.fillStyle = '#5b635f';
      ctx.fillText(logPre, bodyX, logY);
      ctx.fillStyle = '#154e3c';
      ctx.fillText(filePath, bodyX + logPreW, logY);

      ctx.font = '400 22px ' + MONO;
      ctx.fillStyle = '#6b746f';
      ctx.fillText('Status:    OK · 6 modular Swift 6 targets resolved', bodyX, logY + 54);

      const anchorX = bodyX + logPreW + pathW * 0.5;
      const anchorY = logY - 24;
      const items = [
        { id: 'reveal', icon: 'reveal', highlight: t >= 41.75 && t < 42.36 },
        { id: 'copy', icon: 'copy' },
        { id: 'search', icon: 'search' },
      ];
      const layout = computePopupLayout(items, anchorX, anchorY);
      const revealSlot = layout.slots[0];
      const popProg = t >= 41.48 && t < 42.36 ? invLerp(41.48, 41.74, t) : 0;

      drawPopupBar(layout, {
        progress: popProg,
        hoveredId: t >= 41.78 && t < 42.36 ? 'reveal' : null,
        pressedId: t >= 42.26 && t < 42.36 ? 'reveal' : null,
      });

      // macOS Finder window springing open (42.34 - 44.6)
      if (t >= 42.34) {
        const fOpen = easeOutBack(invLerp(42.34, 42.74, t));
        const fx = 520;
        const fy = 330;
        const fw = 860;
        const fh = 420;
        drawMacWindow({
          x: fx,
          y: fy,
          w: fw,
          h: fh,
          title: 'Finder — BobClip',
          sidebarItems: ['Desktop', 'Documents', 'Workspaces', 'BobClip'],
          activeSidebar: 3,
          alpha: clamp(enter * loopFade * clamp(fOpen)),
          scale: lerp(0.93, 1.0, clamp(fOpen)),
        });

        ctx.save();
        ctx.globalAlpha = clamp(enter * loopFade * clamp(fOpen));
        const listX = fx + 236;
        const rows = [
          { name: 'README.md', kind: 'Markdown', size: '5.2 KB', selected: false },
          { name: 'Package.swift', kind: 'Swift Source', size: '3.9 KB', selected: true },
          { name: 'project.yml', kind: 'YAML Document', size: '10.0 KB', selected: false },
          { name: 'Sources', kind: 'Folder', size: '11 items', selected: false },
          { name: 'Website', kind: 'Folder', size: '15 items', selected: false },
        ];

        // Column header
        ctx.font = '600 13px ' + SANS;
        ctx.fillStyle = '#7b837e';
        ctx.textAlign = 'left';
        ctx.fillText('Name', listX + 16, fy + 74);
        ctx.fillText('Kind', listX + 320, fy + 74);
        ctx.fillText('Size', listX + 510, fy + 74);
        ctx.fillStyle = 'rgba(22, 28, 26, 0.08)';
        ctx.fillRect(listX, fy + 88, fw - 256, 1);

        rows.forEach((row, idx) => {
          const ry = fy + 102 + idx * 54;
          if (row.selected) {
            fillRoundRect(listX + 4, ry, fw - 264, 46, 9, '#0A84FF');
          } else if (idx % 2 === 1) {
            fillRoundRect(listX + 4, ry, fw - 264, 46, 9, 'rgba(22, 28, 26, 0.035)');
          }

          // File icon badge
          fillRoundRect(
            listX + 18,
            ry + 11,
            22,
            24,
            4,
            row.selected ? 'rgba(255,255,255,0.24)' : 'rgba(22,28,26,0.08)',
          );
          ctx.font = '700 10px ' + MONO;
          ctx.fillStyle = row.selected ? '#ffffff' : '#4a524d';
          ctx.textAlign = 'center';
          ctx.fillText(row.kind === 'Folder' ? 'D' : 'S', listX + 29, ry + 23.5);

          ctx.textAlign = 'left';
          ctx.font = (row.selected ? '600' : '500') + ' 17px ' + SANS;
          ctx.fillStyle = row.selected ? '#ffffff' : '#1c2220';
          ctx.fillText(row.name, listX + 52, ry + 23.5);

          ctx.font = '400 15px ' + SANS;
          ctx.fillStyle = row.selected ? 'rgba(255,255,255,0.88)' : '#656e69';
          ctx.fillText(row.kind, listX + 320, ry + 23.5);
          ctx.fillText(row.size, listX + 510, ry + 23.5);
        });
        ctx.restore();
      }

      if (t >= 42.38 && t < 44.45) {
        drawStatusHUD('Revealed in Finder', 950, 266, invLerp(42.38, 44.45, t));
      }

      cursorPos = interpolatePath([
        { t: 40.5,  x: bodyX + logPreW - 14, y: logY + 8 },
        { t: 40.85, x: bodyX + logPreW, y: logY + 2 },
        { t: 41.45, x: bodyX + logPreW + pathW, y: logY + 2 },
        { t: 41.85, x: revealSlot.cx, y: revealSlot.cy },
        { t: 42.35, x: revealSlot.cx, y: revealSlot.cy },
        { t: 43.6,  x: 920, y: 495 },
        { t: 45.0,  x: 920, y: 495 },
      ], t);

      if (t >= 42.30 && t < 42.68) clickAge = t - 42.30;
    }

    drawCursor(cursorPos.x, cursorPos.y, clickAge);
    ctx.restore();
  }

  function renderFrame(t) {
    const time = ((t % DURATION) + DURATION) % DURATION;
    drawBackground(time);

    if (time < 20.0) {
      const exitFade = time > 19.65 ? 1 - easeInOutCubic(invLerp(19.65, 20.0, time)) : 1;
      renderAct1(time, exitFade);
    } else if (time < 35.5) {
      renderAct2(time);
    } else {
      renderAct3(time);
    }

    drawHeaderAndProgress(time);
  }

  window.renderFrameJPEG = function renderFrameJPEG(t) {
    renderFrame(t);
    return canvas.toDataURL('image/jpeg', 0.94);
  };
})();
</script>
</body>
</html>`;
}

class CDPClient {
  constructor(wsUrl) {
    this.wsUrl = wsUrl;
    this.ws = null;
    this.nextId = 1;
    this.pending = new Map();
  }

  async connect() {
    this.ws = new WebSocket(this.wsUrl);
    await new Promise((resolve, reject) => {
      const onOpen = () => {
        cleanup();
        resolve();
      };
      const onError = err => {
        cleanup();
        reject(err);
      };
      const cleanup = () => {
        this.ws.removeEventListener('open', onOpen);
        this.ws.removeEventListener('error', onError);
      };
      this.ws.addEventListener('open', onOpen);
      this.ws.addEventListener('error', onError);
    });

    this.ws.addEventListener('message', event => {
      const msg = JSON.parse(event.data);
      if (msg.id && this.pending.has(msg.id)) {
        const { resolve, reject } = this.pending.get(msg.id);
        this.pending.delete(msg.id);
        if (msg.error) reject(new Error(`CDP error ${msg.error.code}: ${msg.error.message}`));
        else resolve(msg.result);
      }
    });
  }

  send(method, params = {}) {
    const id = this.nextId++;
    return new Promise((resolve, reject) => {
      this.pending.set(id, { resolve, reject });
      this.ws.send(JSON.stringify({ id, method, params }));
    });
  }

  close() {
    if (this.ws && this.ws.readyState === WebSocket.OPEN) {
      this.ws.close();
    }
  }
}

function loadBundledNextAiIcon() {
  const extDir = path.join(repoRoot, 'Resources', 'Extensions');
  if (!fs.existsSync(extDir)) return null;
  const archiveName = fs.readdirSync(extDir).find(name => name.startsWith('nextai-translator'));
  if (!archiveName) return null;
  const archivePath = path.join(extDir, archiveName);
  const listRes = spawnSync('unzip', ['-Z1', archivePath], { encoding: 'utf8' });
  if (listRes.status !== 0) return null;
  const iconEntry = listRes.stdout
    .split('\n')
    .map(line => line.trim())
    .find(line => line.endsWith('/icon.png'));
  if (!iconEntry) return null;
  const extractRes = spawnSync('unzip', ['-p', archivePath, iconEntry]);
  if (extractRes.status !== 0 || !extractRes.stdout?.length) return null;
  return extractRes.stdout;
}

async function startStaticServer(html) {
  const iconData = fs.existsSync(appIconPath) ? fs.readFileSync(appIconPath) : null;
  const nextAiIconData = loadBundledNextAiIcon();
  const server = http.createServer((req, res) => {
    if (req.url === '/app-icon.png' && iconData) {
      res.writeHead(200, { 'Content-Type': 'image/png' });
      res.end(iconData);
      return;
    }
    if (req.url === '/nextai-icon.png' && nextAiIconData) {
      res.writeHead(200, { 'Content-Type': 'image/png' });
      res.end(nextAiIconData);
      return;
    }
    res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8' });
    res.end(html);
  });
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  const { port } = server.address();
  return { server, url: `http://127.0.0.1:${port}/stage.html` };
}

async function launchChrome(chromePath, userDataDir) {
  const chrome = spawn(
    chromePath,
    [
      '--headless=new',
      '--no-sandbox',
      '--disable-gpu',
      '--hide-scrollbars',
      '--disable-background-timer-throttling',
      '--disable-renderer-backgrounding',
      `--window-size=${WIDTH},${HEIGHT}`,
      '--remote-debugging-port=0',
      `--user-data-dir=${userDataDir}`,
      'about:blank',
    ],
    { stdio: ['ignore', 'ignore', 'pipe'] },
  );

  const port = await new Promise((resolve, reject) => {
    let stderr = '';
    const timer = setTimeout(() => {
      reject(new Error(`Timed out waiting for headless Chrome DevTools endpoint.\n${stderr}`));
    }, 15_000);

    chrome.stderr.on('data', chunk => {
      stderr += chunk.toString('utf8');
      const match = stderr.match(/DevTools listening on ws:\/\/127\.0\.0\.1:(\d+)\//);
      if (match) {
        clearTimeout(timer);
        resolve(Number(match[1]));
      }
    });
    chrome.once('exit', code => {
      clearTimeout(timer);
      reject(new Error(`Chrome exited prematurely with code ${code}.\n${stderr}`));
    });
  });

  const targetsRes = await fetch(`http://127.0.0.1:${port}/json/list`);
  const targets = await targetsRes.json();
  let pageTarget = targets.find(item => item.type === 'page' && item.webSocketDebuggerUrl);
  if (!pageTarget) {
    const newRes = await fetch(`http://127.0.0.1:${port}/json/new?about:blank`, { method: 'PUT' });
    pageTarget = await newRes.json();
  }
  return { chrome, wsUrl: pageTarget.webSocketDebuggerUrl };
}

function runFfmpegChecked(args, label) {
  const result = spawnSync('ffmpeg', args, { stdio: ['ignore', 'pipe', 'pipe'] });
  if (result.status !== 0) {
    throw new Error(`ffmpeg failed (${label}):\n${result.stderr.toString('utf8')}`);
  }
}

async function main() {
  fs.mkdirSync(mediaDir, { recursive: true });
  fs.mkdirSync(docsAssetsDir, { recursive: true });

  const chromePath = findChrome();
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'bobclip-demo-render-'));
  const { server, url } = await startStaticServer(buildStageHtml());
  let chrome = null;
  let cdp = null;

  try {
    const launched = await launchChrome(chromePath, tmpDir);
    chrome = launched.chrome;
    cdp = new CDPClient(launched.wsUrl);
    await cdp.connect();

    await cdp.send('Page.enable');
    await cdp.send('Runtime.enable');
    await cdp.send('Emulation.setDeviceMetricsOverride', {
      width: WIDTH,
      height: HEIGHT,
      deviceScaleFactor: 1,
      mobile: false,
    });
    await cdp.send('Page.navigate', { url });

    // Wait for stage & app icon to load
    for (let attempt = 0; attempt < 100; attempt++) {
      const check = await cdp.send('Runtime.evaluate', {
        expression: 'Boolean(window.__STAGE_READY && typeof window.renderFrameJPEG === "function")',
        returnByValue: true,
      });
      if (check.result?.value === true) break;
      await new Promise(resolve => setTimeout(resolve, 50));
    }

    console.log(`Rendering ${TOTAL_FRAMES} frames (${WIDTH}x${HEIGHT} @ ${FPS}fps, ${DURATION_SECONDS}s)...`);
    const ffmpeg = spawn(
      'ffmpeg',
      [
        '-y',
        '-f', 'image2pipe',
        '-vcodec', 'mjpeg',
        '-framerate', String(FPS),
        '-i', '-',
        '-vf', 'format=yuv420p',
        '-color_range', 'tv',
        '-c:v', 'libx264',
        '-preset', 'slow',
        '-crf', '20',
        '-g', '60',
        '-keyint_min', '30',
        '-force_key_frames', '0,5.5,10,15,20,25.5,31,35.5,40.5',
        '-pix_fmt', 'yuv420p',
        '-movflags', '+faststart',
        '-an',
        mp4Path,
      ],
      { stdio: ['pipe', 'ignore', 'pipe'] },
    );

    let ffmpegStderr = '';
    ffmpeg.stderr.on('data', chunk => {
      ffmpegStderr += chunk.toString('utf8');
    });

    const startTime = Date.now();
    for (let i = 0; i < TOTAL_FRAMES; i++) {
      const t = i / FPS;
      const evalRes = await cdp.send('Runtime.evaluate', {
        expression: `window.renderFrameJPEG(${t.toFixed(6)})`,
        returnByValue: true,
      });
      if (evalRes.exceptionDetails) {
        throw new Error(`Stage render error at frame ${i}: ${JSON.stringify(evalRes.exceptionDetails)}`);
      }
      const dataUrl = evalRes.result?.value;
      if (typeof dataUrl !== 'string' || !dataUrl.startsWith('data:image/jpeg;base64,')) {
        throw new Error(`Unexpected frame payload at frame ${i}`);
      }
      const frameBuf = Buffer.from(dataUrl.slice('data:image/jpeg;base64,'.length), 'base64');
      if (!ffmpeg.stdin.write(frameBuf)) {
        await once(ffmpeg.stdin, 'drain');
      }
      if ((i + 1) % 300 === 0 || i === TOTAL_FRAMES - 1) {
        const pct = Math.round(((i + 1) / TOTAL_FRAMES) * 100);
        const elapsed = ((Date.now() - startTime) / 1000).toFixed(1);
        console.log(`  [${pct}%] Frame ${i + 1}/${TOTAL_FRAMES} (${elapsed}s)`);
      }
    }

    ffmpeg.stdin.end();
    const [ffmpegCode] = await once(ffmpeg, 'close');
    if (ffmpegCode !== 0) {
      throw new Error(`ffmpeg MP4 encode failed with code ${ffmpegCode}:\n${ffmpegStderr}`);
    }

    console.log('Extracting poster frame...');
    runFfmpegChecked(
      ['-y', '-ss', '1.45', '-i', mp4Path, '-frames:v', '1', '-q:v', '3', posterPath],
      'poster',
    );

    console.log('Encoding optimized README preview GIF...');
    runFfmpegChecked(
      [
        '-y',
        '-i', mp4Path,
        '-vf', 'fps=12,scale=960:-1:flags=lanczos,split[s0][s1];[s0]palettegen=max_colors=192:stats_mode=diff[p];[s1][p]paletteuse=dither=bayer:bayer_scale=5:diff_mode=rectangle',
        '-loop', '0',
        gifPath,
      ],
      'gif-12fps',
    );

    const gifStat = fs.statSync(gifPath);
    if (gifStat.size > 6 * 1024 * 1024) {
      console.log(`GIF size ${(gifStat.size / 1024 / 1024).toFixed(2)} MB > 6 MB; re-encoding at 10fps 840px...`);
      runFfmpegChecked(
        [
          '-y',
          '-i', mp4Path,
          '-vf', 'fps=10,scale=840:-1:flags=lanczos,split[s0][s1];[s0]palettegen=max_colors=160:stats_mode=diff[p];[s1][p]paletteuse=dither=bayer:bayer_scale=5:diff_mode=rectangle',
          '-loop', '0',
          gifPath,
        ],
        'gif-10fps',
      );
    }

    const mp4MB = (fs.statSync(mp4Path).size / 1024 / 1024).toFixed(2);
    const posterKB = (fs.statSync(posterPath).size / 1024).toFixed(1);
    const finalGifMB = (fs.statSync(gifPath).size / 1024 / 1024).toFixed(2);
    console.log(`Done!`);
    console.log(`  MP4:    ${path.relative(repoRoot, mp4Path)} (${mp4MB} MB)`);
    console.log(`  Poster: ${path.relative(repoRoot, posterPath)} (${posterKB} KB)`);
    console.log(`  GIF:    ${path.relative(repoRoot, gifPath)} (${finalGifMB} MB)`);
  } finally {
    cdp?.close();
    if (chrome && chrome.exitCode === null) {
      chrome.kill('SIGTERM');
      await Promise.race([
        once(chrome, 'exit').catch(() => {}),
        new Promise(resolve => setTimeout(resolve, 2000)),
      ]);
    }
    server.close();
    fs.rmSync(tmpDir, { recursive: true, force: true, maxRetries: 5, retryDelay: 150 });
  }
}

main().catch(err => {
  console.error(err);
  process.exit(1);
});
