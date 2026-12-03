import fs from 'node:fs';
import path from 'node:path';
import { execFileSync } from 'node:child_process';

const ROOT = '/Users/mac/DEV/PERSONAL/mynotch';
const RES_DIR = path.join(ROOT, 'Sources/MyNotch/Resources');
const COMP_DIR = path.join(RES_DIR, 'Companion');
const FONT_PATH = path.join(RES_DIR, 'Fonts/PixelifySans.ttf');
const OUT_DIR = path.join(ROOT, 'docs/slides');
const CHROME = '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';

fs.mkdirSync(OUT_DIR, { recursive: true });

function toDataUri(filePath, mime) {
  const buf = fs.readFileSync(filePath);
  return `data:${mime};base64,${buf.toString('base64')}`;
}

const fontDataUri = toDataUri(FONT_PATH, 'font/ttf');

const sprites = {};
for (const name of [
  'keffiyeh_back',
  'keffiyeh_front',
  'head_base',
  'nose_mouth',
  'eye_l',
  'eye_r',
  'ear_l',
  'ear_r',
  'agal',
  'walk_0',
  'walk_2',
  'walk_4',
]) {
  sprites[name] = toDataUri(path.join(COMP_DIR, `${name}.png`), 'image/png');
}

// Exact pixel-art bitmap glyphs from Sources/MyNotch/Views/Components/NotchPixelIcon.swift + matching retro set
const PIXEL_GLYPHS = {
  timer: [
    '....#####....',
    '......#......',
    '...#######...',
    '..##.....##..',
    '.##...#...##.',
    '.#....#....#.',
    '##....#....##',
    '##....###..##',
    '##.........##',
    '.#.........#.',
    '.##.......##.',
    '..##.....##..',
    '...#######...',
  ],
  calendar: [
    '..#.......#..',
    '#############',
    '#############',
    '#...........#',
    '#.##.##.##..#',
    '#.##.##.##..#',
    '#...........#',
    '#.##.##.##..#',
    '#.##.##.##..#',
    '#...........#',
    '#.##.##.....#',
    '#.##.##.....#',
    '#############',
  ],
  note: [
    '#########..',
    '#.......##.',
    '#.......#.#',
    '#.......###',
    '#.........#',
    '#.#######.#',
    '#.........#',
    '#.#######.#',
    '#.........#',
    '#.#####...#',
    '#.........#',
    '###########',
  ],
  agent: [
    '......#......',
    '......#......',
    '.....###.....',
    '.....###.....',
    '....#####....',
    '#############',
    '.###########.',
    '....#####....',
    '.....###.....',
    '.....###.....',
    '......#......',
    '......#......',
    '......#......',
  ],
  catIcon: [
    '.##.....##.',
    '.###...###.',
    '.#########.',
    '.#########.',
    '###########',
    '###########',
    '###.###.###',
    '###.###.###',
    '.####.####.',
    '..#######..',
  ],
  music: [
    '......#######',
    '......#######',
    '......#.....#',
    '......#.....#',
    '......#.....#',
    '......#.....#',
    '......#.....#',
    '...####..####',
    '..#####.#####',
    '..#####.#####',
    '...###...###.',
  ],
  clips: [
    '...#####...',
    '..##...##..',
    '.#########.',
    '##.......##',
    '#..#####..#',
    '#.........#',
    '#..#####..#',
    '#.........#',
    '#..###....#',
    '#.........#',
    '###########',
  ],
  shelf: [
    '.....###.....',
    '.....###.....',
    '...#######...',
    '....#####....',
    '.....###.....',
    '......#......',
    '##.........##',
    '##.........##',
    '##..#####..##',
    '#############',
    '.###########.',
  ],
  convert: [
    '.....###.....',
    '....####.....',
    '...#####.....',
    '..##########.',
    '.###########.',
    '......#####..',
    '.....#####...',
    '....#####....',
    '...#####.....',
    '..####.......',
    '..###........',
  ],
  monitor: [
    '...#######...',
    '.##.......##.',
    '#....#......#',
    '#.....#.....#',
    '#......#....#',
    '#......##...#',
    '#.....####..#',
    '#...........#',
    '.##.......##.',
    '..#########..',
  ],
  airdrop: [
    '....#####....',
    '..##.....##..',
    '.#...###...#.',
    '#..##...##..#',
    '#.#...#...#.#',
    '#.#..###..#.#',
    '#....###....#',
    '.#...###...#.',
    '....#####....',
  ],
  lock: [
    '...#####...',
    '..##...##..',
    '..#.....#..',
    '.#########.',
    '.####.####.',
    '.###...###.',
    '.####.####.',
    '.#########.',
    '.#########.',
  ],
  gear: [
    '....###....',
    '.#..###..#.',
    '.#########.',
    '..##...##..',
    '####...####',
    '..##...##..',
    '.#########.',
    '.#..###..#.',
    '....###....',
  ],
  chip: [
    '..#..#..#..',
    '.#########.',
    '##.......##',
    '.#..###..#.',
    '##..###..##',
    '.#..###..#.',
    '##.......##',
    '.#########.',
    '..#..#..#..',
  ],
  grid: [
    '####..####',
    '####..####',
    '####..####',
    '####..####',
    '..........',
    '..........',
    '####..####',
    '####..####',
    '####..####',
    '####..####',
  ],
  hand: [
    '...#.#.#...',
    '..##.#.##..',
    '..#######..',
    '#.#######..',
    '##########.',
    '.########..',
    '..######...',
    '..######...',
  ],
  check: [
    '.........##',
    '........###',
    '.......###.',
    '##....###..',
    '###..###...',
    '.######....',
    '..####.....',
    '...##......',
  ],
};

function renderPixelSvg(name, cellSize = 6, color = 'currentColor', className = '') {
  const rows = PIXEL_GLYPHS[name];
  const cols = Math.max(...rows.map((r) => r.length));
  const w = Number((cols * cellSize).toFixed(2));
  const h = Number((rows.length * cellSize).toFixed(2));
  let rects = '';
  for (let y = 0; y < rows.length; y++) {
    for (let x = 0; x < rows[y].length; x++) {
      if (rows[y][x] === '#') {
        rects += `<rect x="${(x * cellSize).toFixed(2)}" y="${(y * cellSize).toFixed(2)}" width="${cellSize}" height="${cellSize}" fill="${color}"/>`;
      }
    }
  }
  return `<svg class="${className}" width="${w}" height="${h}" viewBox="0 0 ${w} ${h}" shape-rendering="crispEdges" style="flex-shrink:0;display:inline-block;" xmlns="http://www.w3.org/2000/svg">${rects}</svg>`;
}

// Exact layered cat rig from PixelCompanionView.swift (244x225 design canvas)
function renderCatHeadRig(scale = 0.88, lookX = 0.25, lookY = -0.1, extraStyle = '') {
  const layers = [
    { name: 'keffiyeh_back', x: 2.5, y: 6, w: 242, h: 213, dx: -1.5, dy: -0.8 },
    { name: 'keffiyeh_front', x: 25.5, y: 4, w: 194, h: 123, dx: 1.0, dy: 0.6 },
    { name: 'head_base', x: 47, y: 94, w: 153, h: 98, dx: 4.0, dy: 3.0 },
    { name: 'nose_mouth', x: 106.5, y: 145, w: 39, h: 33, dx: 7.0, dy: 5.0 },
    { name: 'eye_l', x: 68.2, y: 114, w: 37, h: 30, dx: 7.0, dy: 5.0 },
    { name: 'eye_r', x: 141.8, y: 114, w: 37, h: 30, dx: 7.0, dy: 5.0 },
    { name: 'ear_l', x: 31, y: 20, w: 37, h: 38, dx: 2.0, dy: 1.2 },
    { name: 'ear_r', x: 176, y: 20, w: 37, h: 38, dx: 2.0, dy: 1.2 },
    { name: 'agal', x: 21, y: 37.5, w: 201, h: 48, dx: 1.0, dy: 0.6 },
  ];
  const W = Math.round(244 * scale);
  const H = Math.round(225 * scale);
  const imgs = layers
    .map((l) => {
      const left = ((l.x + lookX * l.dx) * scale).toFixed(2);
      const top = ((l.y + lookY * l.dy) * scale).toFixed(2);
      const width = (l.w * scale).toFixed(2);
      const height = (l.h * scale).toFixed(2);
      return `<img src="${sprites[l.name]}" style="position:absolute;left:${left}px;top:${top}px;width:${width}px;height:${height}px;image-rendering:pixelated;" alt="">`;
    })
    .join('\n');

  return `<div class="cat-rig" style="position:relative;width:${W}px;height:${H}px;transform:rotate(${(lookX * 3.5).toFixed(1)}deg);transform-origin:bottom center;${extraStyle}">${imgs}</div>`;
}

// Common CSS matching SUMBUL's exact Ember Glass + NotchTheme + NotchCard design tokens
const COMMON_CSS = `
@font-face {
  font-family: 'Pixelify Sans';
  src: url('${fontDataUri}') format('truetype');
  font-weight: 400 700;
  font-style: normal;
  font-display: block;
}

* {
  box-sizing: border-box;
  margin: 0;
  padding: 0;
}

:root {
  --cream: #FFF1D6;
  --cream-edge: #E3C99A;
  --cream-muted: #6B5446;
  --ink: #1B1210;

  --red: #C8202F;
  --red-edge: #8F1420;
  --red-muted: #FFE4D2;

  --saffron: #F6B73C;
  --saffron-edge: #C98B14;
  --saffron-muted: #5A3E12;

  --teal: #0A6F66;
  --teal-edge: #064A44;
  --teal-muted: #CFECE3;

  --ember: #F58220;

  --graphite: #2A2A2D;
  --graphite-edge: #161618;
  --graphite-muted: #BEB9B5;

  --cream-dim: rgba(255, 241, 214, 0.72);
  --divider: rgba(255, 241, 214, 0.16);
}

html, body {
  width: 1200px;
  height: 900px;
  overflow: hidden;
  background: #0D0B0C;
  color: var(--cream);
  font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "Helvetica Neue", sans-serif;
  -webkit-font-smoothing: antialiased;
}

.pixel {
  font-family: 'Pixelify Sans', monospace;
  letter-spacing: 0.02em;
}

/* Full 4:3 Stage */
.stage {
  position: relative;
  width: 1200px;
  height: 900px;
  overflow: hidden;
  display: flex;
  flex-direction: column;
  background:
    radial-gradient(ellipse 75% 42% at 50% 102%, rgba(245, 130, 32, 0.24) 0%, rgba(245, 130, 32, 0.06) 45%, transparent 72%),
    radial-gradient(ellipse 55% 40% at 14% 8%, rgba(42, 62, 42, 0.42) 0%, transparent 65%),
    radial-gradient(ellipse 50% 35% at 88% 12%, rgba(120, 38, 28, 0.22) 0%, transparent 65%),
    linear-gradient(180deg, #161813 0%, #100E0F 48%, #0E0B0B 100%);
}

/* Subtle retro pixel dot grid */
.stage::before {
  content: '';
  position: absolute;
  inset: 0;
  background-image: radial-gradient(rgba(255, 241, 214, 0.055) 1px, transparent 1px);
  background-size: 20px 20px;
  pointer-events: none;
}

/* Subtle retro CRT scanline whisper */
.stage::after {
  content: '';
  position: absolute;
  inset: 0;
  background: repeating-linear-gradient(
    0deg,
    rgba(0, 0, 0, 0.055) 0px,
    rgba(0, 0, 0, 0.055) 1px,
    transparent 1px,
    transparent 4px
  );
  pointer-events: none;
}

/* Top macOS Menu Bar with authentic physical MacBook Notch */
.menubar {
  position: relative;
  z-index: 5;
  height: 38px;
  padding: 0 32px;
  display: flex;
  align-items: center;
  justify-content: space-between;
  font-size: 13px;
  color: rgba(255, 241, 214, 0.85);
}

.menubar-left, .menubar-right {
  display: flex;
  align-items: center;
  gap: 14px;
}

.menubar-brand {
  display: flex;
  align-items: center;
  gap: 8px;
  font-weight: 700;
  color: var(--cream);
}

.menubar-item {
  font-size: 12px;
  color: rgba(255, 241, 214, 0.54);
  font-weight: 500;
}

.physical-notch {
  position: absolute;
  top: 0;
  left: 50%;
  transform: translateX(-50%);
  width: 210px;
  height: 31px;
  background: #050505;
  border-bottom-left-radius: 14px;
  border-bottom-right-radius: 14px;
  display: flex;
  align-items: center;
  justify-content: center;
  box-shadow: 0 4px 18px rgba(0, 0, 0, 0.7);
  border: 1px solid rgba(255, 255, 255, 0.05);
  border-top: none;
  z-index: 6;
}

.camera-dot {
  width: 8px;
  height: 8px;
  border-radius: 50%;
  background: radial-gradient(circle at 35% 35%, #24344d, #0a0c10 70%);
  border: 1px solid rgba(255,255,255,0.08);
}

.notch-pill-mini {
  position: absolute;
  top: 5px;
  display: flex;
  align-items: center;
  gap: 6px;
  height: 24px;
  padding: 0 11px;
  background: #080708;
  border-radius: 999px;
  border: 1px solid rgba(255, 241, 214, 0.14);
  font-size: 11px;
  color: var(--cream);
  box-shadow: 0 2px 10px rgba(0,0,0,0.5);
  z-index: 5;
}

.notch-pill-mini.left {
  right: calc(50% + 114px);
}

.notch-pill-mini.right {
  left: calc(50% + 114px);
}

.waveform {
  display: flex;
  align-items: flex-end;
  gap: 2px;
  height: 11px;
}
.waveform span {
  width: 2.5px;
  border-radius: 1px;
  background: var(--saffron);
}

/* Main Ember Glass Dashboard Shell */
.shell-wrap {
  position: relative;
  z-index: 4;
  flex: 1;
  padding: 12px 32px 14px;
  display: flex;
  flex-direction: column;
}

.ember-shell {
  position: relative;
  flex: 1;
  border-radius: 28px;
  padding: 20px 24px 22px;
  display: flex;
  flex-direction: column;
  gap: 16px;
  background:
    linear-gradient(
      0deg,
      rgba(245, 130, 32, 0.30) 0%,
      rgba(245, 130, 32, 0.14) 10%,
      rgba(245, 130, 32, 0.04) 24%,
      rgba(245, 130, 32, 0.00) 42%
    ),
    rgba(22, 20, 21, 0.88);
  box-shadow:
    0 24px 60px rgba(0, 0, 0, 0.72),
    0 0 0 1px rgba(0, 0, 0, 0.55),
    inset 0 1px 0 rgba(255, 255, 255, 0.15),
    inset 0 -1.5px 0 rgba(245, 130, 32, 0.72),
    inset 1px 0 0 rgba(255, 255, 255, 0.07),
    inset -1px 0 0 rgba(255, 255, 255, 0.07);
  overflow: hidden;
}

/* Tab Bar inside Ember Glass */
.tab-bar {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  padding-bottom: 2px;
}

.tabs-left {
  display: flex;
  align-items: center;
  gap: 10px;
}

.tab-pill-active {
  display: inline-flex;
  align-items: center;
  gap: 8px;
  height: 36px;
  padding: 0 16px;
  border-radius: 999px;
  background: var(--cream);
  color: var(--ink);
  font-family: 'Pixelify Sans', monospace;
  font-weight: 700;
  font-size: 16px;
  box-shadow: 0 3px 0 var(--cream-edge);
}

.tab-icon-row {
  display: flex;
  align-items: center;
  gap: 8px;
  margin-left: 4px;
}

.tab-chip {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  height: 30px;
  padding: 0 11px;
  border-radius: 999px;
  background: rgba(255, 241, 214, 0.055);
  border: 1px solid rgba(255, 241, 214, 0.10);
  color: var(--cream-dim);
  font-family: 'Pixelify Sans', monospace;
  font-size: 12.5px;
  font-weight: 600;
}

.tab-chip.lit {
  background: rgba(246, 183, 60, 0.15);
  border-color: rgba(246, 183, 60, 0.42);
  color: var(--saffron);
}

.slide-badge-wrap {
  display: flex;
  align-items: center;
  gap: 10px;
}

.slide-tag {
  display: inline-flex;
  align-items: center;
  gap: 7px;
  height: 32px;
  padding: 0 13px;
  border-radius: 999px;
  background: var(--graphite);
  color: var(--cream);
  font-family: 'Pixelify Sans', monospace;
  font-size: 13px;
  font-weight: 700;
  box-shadow: 0 2.5px 0 var(--graphite-edge);
  border: 1px solid rgba(255, 241, 214, 0.12);
}

.slide-tag .dot {
  width: 7px;
  height: 7px;
  border-radius: 2px;
  background: var(--ember);
}

/* Signature Retro Notch Cards (exact NotchCardStyle + hard bottom shade!) */
.card {
  position: relative;
  border-radius: 18px;
  padding: 16px 18px;
  overflow: hidden;
  display: flex;
  flex-direction: column;
}

.card-red {
  background: rgba(200, 32, 47, 0.94);
  color: var(--cream);
  box-shadow: 0 5px 0 rgba(143, 20, 32, 0.95);
}
.card-red .muted { color: var(--red-muted); }
.card-red .label { color: var(--cream); }

.card-saffron {
  background: rgba(246, 183, 60, 0.96);
  color: var(--ink);
  box-shadow: 0 5px 0 rgba(201, 139, 20, 0.96);
}
.card-saffron .muted { color: var(--saffron-muted); }
.card-saffron .label { color: var(--ink); }

.card-teal {
  background: rgba(10, 111, 102, 0.94);
  color: var(--cream);
  box-shadow: 0 5px 0 rgba(6, 74, 68, 0.96);
}
.card-teal .muted { color: var(--teal-muted); }
.card-teal .label { color: var(--cream); }

.card-cream {
  background: rgba(255, 241, 214, 0.97);
  color: var(--ink);
  box-shadow: 0 5px 0 rgba(227, 201, 154, 0.96);
}
.card-cream .muted { color: var(--cream-muted); }
.card-cream .label { color: var(--red); }

.card-graphite {
  background: rgba(42, 42, 45, 0.94);
  color: var(--cream);
  box-shadow: 0 5px 0 rgba(22, 22, 24, 0.98);
  border: 1px solid rgba(255, 241, 214, 0.08);
}
.card-graphite .muted { color: var(--graphite-muted); }
.card-graphite .label { color: var(--saffron); }

.watermark {
  position: absolute;
  right: 10px;
  bottom: -6px;
  pointer-events: none;
  z-index: 0;
}

.card > *:not(.watermark) {
  position: relative;
  z-index: 1;
}

.card-header {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  margin-bottom: 8px;
}

.card-label-row {
  display: flex;
  align-items: center;
  gap: 8px;
}

.card-label {
  font-family: 'Pixelify Sans', monospace;
  font-weight: 700;
  font-size: 16px;
  letter-spacing: 0.04em;
  text-transform: uppercase;
}

.chip {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  padding: 4px 10px;
  border-radius: 999px;
  font-family: 'Pixelify Sans', monospace;
  font-weight: 700;
  font-size: 11.5px;
  letter-spacing: 0.03em;
}

.circle-btn {
  width: 34px;
  height: 34px;
  border-radius: 50%;
  display: flex;
  align-items: center;
  justify-content: center;
  flex-shrink: 0;
}

.feature-list {
  list-style: none;
  display: flex;
  flex-direction: column;
  gap: 6px;
}

.feature-list li {
  display: flex;
  align-items: flex-start;
  gap: 7px;
  font-size: 12.8px;
  line-height: 1.38;
  font-weight: 500;
}

.feature-list li .px-bullet {
  font-family: 'Pixelify Sans', monospace;
  font-weight: 700;
  font-size: 13px;
  line-height: 1.35;
  flex-shrink: 0;
}

/* Footer strip below Ember Shell */
.footer-bar {
  position: relative;
  z-index: 5;
  height: 40px;
  padding: 0 38px 10px;
  display: flex;
  align-items: center;
  justify-content: space-between;
  font-size: 12.5px;
  color: rgba(255, 241, 214, 0.62);
}

.footer-left, .footer-right {
  display: flex;
  align-items: center;
  gap: 10px;
}

.footer-pill {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  padding: 4px 12px;
  border-radius: 999px;
  background: rgba(255, 241, 214, 0.07);
  border: 1px solid rgba(255, 241, 214, 0.12);
  font-family: 'Pixelify Sans', monospace;
  font-size: 12px;
  font-weight: 600;
  color: var(--cream);
}
`;

// ==========================================
// SLIDE 1: Hero Cat Companion + Core Modules
// ==========================================
const slide1Html = `<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="UTF-8">
<title>SUMBUL — Slide 1 (Core Features)</title>
<style>
${COMMON_CSS}

.s1-grid {
  flex: 1;
  display: grid;
  grid-template-columns: 300px 1fr;
  gap: 16px;
  min-height: 0;
}

/* Left Hero Companion Column */
.hero-col {
  position: relative;
  border-radius: 20px;
  padding: 20px 18px 18px;
  background:
    radial-gradient(circle at 50% 34%, rgba(245, 130, 32, 0.22) 0%, rgba(200, 32, 47, 0.08) 42%, transparent 72%),
    rgba(12, 11, 12, 0.72);
  border: 1px solid rgba(255, 241, 214, 0.10);
  box-shadow: inset 0 -1px 0 rgba(245, 130, 32, 0.35);
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: space-between;
  text-align: center;
}

.keffiyeh-strip {
  position: absolute;
  top: 0;
  left: 24px;
  right: 24px;
  height: 5px;
  border-bottom-left-radius: 4px;
  border-bottom-right-radius: 4px;
  background: repeating-linear-gradient(
    90deg,
    var(--red) 0px,
    var(--red) 8px,
    var(--cream) 8px,
    var(--cream) 16px
  );
  opacity: 0.92;
}

.cat-stage {
  position: relative;
  margin-top: 8px;
  display: flex;
  flex-direction: column;
  align-items: center;
}

.cat-halo {
  position: absolute;
  width: 210px;
  height: 185px;
  top: 12px;
  border-radius: 50%;
  background: radial-gradient(circle, rgba(246, 183, 60, 0.24) 0%, rgba(245, 130, 32, 0.06) 55%, transparent 75%);
  filter: blur(8px);
}

.follow-chip {
  margin-top: 10px;
  display: inline-flex;
  align-items: center;
  gap: 6px;
  padding: 5px 12px;
  border-radius: 999px;
  background: rgba(255, 241, 214, 0.09);
  border: 1px solid rgba(255, 241, 214, 0.16);
  font-family: 'Pixelify Sans', monospace;
  font-size: 12px;
  font-weight: 600;
  color: var(--cream);
}

.hero-title-block {
  margin-top: 6px;
}

.hero-title {
  font-family: 'Pixelify Sans', monospace;
  font-weight: 700;
  font-size: 46px;
  line-height: 1.0;
  color: var(--cream);
  letter-spacing: 0.04em;
  text-shadow: 0 4px 0 var(--red-edge), 0 8px 20px rgba(0,0,0,0.6);
}

.hero-sub {
  margin-top: 8px;
  font-size: 13px;
  line-height: 1.42;
  color: var(--cream-dim);
  padding: 0 4px;
}

.hero-highlights {
  width: 100%;
  margin-top: 10px;
  padding: 12px 13px;
  border-radius: 14px;
  background: rgba(42, 42, 45, 0.72);
  border: 1px solid rgba(255, 241, 214, 0.10);
  text-align: left;
  display: flex;
  flex-direction: column;
  gap: 7px;
}

.hero-hl-row {
  display: flex;
  align-items: center;
  gap: 8px;
  font-size: 12.2px;
  color: var(--cream);
  font-weight: 500;
}

.hero-hl-dot {
  width: 7px;
  height: 7px;
  border-radius: 2px;
  flex-shrink: 0;
}

.hero-badges {
  width: 100%;
  display: flex;
  flex-wrap: wrap;
  justify-content: center;
  gap: 6px;
  margin-top: 8px;
}

.mini-pill {
  padding: 4px 9px;
  border-radius: 8px;
  font-family: 'Pixelify Sans', monospace;
  font-size: 11px;
  font-weight: 700;
  letter-spacing: 0.03em;
}

/* Right Bento Column */
.right-bento {
  display: flex;
  flex-direction: column;
  gap: 15px;
  min-height: 0;
}

/* Top Music Card (Red) */
.music-card {
  padding: 16px 20px;
}

.music-top {
  display: flex;
  align-items: center;
  gap: 16px;
}

.pixel-art-cover {
  width: 66px;
  height: 66px;
  border-radius: 12px;
  flex-shrink: 0;
  border: 2px solid var(--red-edge);
  overflow: hidden;
  display: grid;
  grid-template-columns: repeat(4, 1fr);
  grid-template-rows: repeat(4, 1fr);
}

.music-info {
  flex: 1;
  min-width: 0;
}

.music-headline {
  display: flex;
  align-items: center;
  gap: 10px;
}

.music-title {
  font-family: 'Pixelify Sans', monospace;
  font-weight: 700;
  font-size: 22px;
  color: var(--cream);
  line-height: 1.1;
}

.music-desc {
  margin-top: 5px;
  font-size: 13px;
  line-height: 1.4;
  color: var(--red-muted);
}

.music-controls {
  display: flex;
  align-items: center;
  gap: 10px;
  flex-shrink: 0;
}

.music-pills {
  margin-top: 10px;
  display: flex;
  flex-wrap: nowrap;
  gap: 6px;
}

.music-chip {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  padding: 4px 8.5px;
  border-radius: 8px;
  background: rgba(143, 20, 32, 0.68);
  border: 1px solid rgba(255, 241, 214, 0.22);
  color: var(--cream);
  font-family: 'Pixelify Sans', monospace;
  font-size: 11px;
  font-weight: 600;
  white-space: nowrap;
}

/* Middle Signature Trio: Calendar / Timer / Notes */
.trio-row {
  flex: 1;
  display: grid;
  grid-template-columns: 1fr 1fr 1fr;
  gap: 14px;
  min-height: 0;
}

.trio-card {
  padding: 15px 16px 15px;
  justify-content: space-between;
}

.trio-big-num {
  font-family: 'Pixelify Sans', monospace;
  font-weight: 700;
  font-size: 36px;
  line-height: 1;
}

.trio-sub-row {
  display: flex;
  align-items: baseline;
  gap: 8px;
  margin-top: 4px;
}

.trio-mini-tag {
  font-family: 'Pixelify Sans', monospace;
  font-size: 11.5px;
  font-weight: 700;
  padding: 2.5px 7px;
  border-radius: 6px;
}

/* Mini visual accents inside Trio cards */
.mini-cal-week {
  margin-top: 10px;
  display: grid;
  grid-template-columns: repeat(7, 1fr);
  gap: 3px;
  padding: 7px 6px;
  border-radius: 10px;
  background: rgba(27, 18, 16, 0.09);
  border: 1px solid rgba(27, 18, 16, 0.12);
  text-align: center;
}

.cal-day {
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 2px;
  font-family: 'Pixelify Sans', monospace;
  font-size: 10px;
  font-weight: 700;
  color: var(--saffron-muted);
  padding: 3px 0;
  border-radius: 6px;
}

.cal-day strong {
  font-size: 12px;
  color: var(--ink);
}

.cal-day.today {
  background: var(--ink);
  color: var(--saffron);
}

.cal-day.today strong {
  color: var(--cream);
}

.preset-row {
  margin-top: 10px;
  display: grid;
  grid-template-columns: repeat(4, 1fr);
  gap: 5px;
}

.preset-pill {
  text-align: center;
  padding: 5px 0;
  border-radius: 8px;
  font-family: 'Pixelify Sans', monospace;
  font-size: 12px;
  font-weight: 700;
  background: rgba(6, 74, 68, 0.72);
  color: var(--teal-muted);
  border: 1px solid rgba(255, 241, 214, 0.16);
}

.preset-pill.active {
  background: var(--cream);
  color: var(--teal);
  border-color: var(--cream);
  box-shadow: 0 2px 0 var(--teal-edge);
}

.sticky-preview {
  margin-top: 10px;
  padding: 8px 10px;
  border-radius: 10px;
  background: rgba(227, 201, 154, 0.42);
  border: 1px solid rgba(200, 32, 47, 0.20);
  display: flex;
  flex-direction: column;
  gap: 4px;
}

.sticky-top {
  display: flex;
  align-items: center;
  justify-content: space-between;
  font-family: 'Pixelify Sans', monospace;
  font-size: 11px;
  font-weight: 700;
  color: var(--red);
}

.tag-dots {
  display: flex;
  gap: 4px;
}
.tag-dots span {
  width: 7px;
  height: 7px;
  border-radius: 50%;
}

.sticky-text {
  font-size: 11.5px;
  color: var(--ink);
  font-weight: 600;
}

/* Bottom Clips Card (Graphite) */
.clips-card {
  padding: 15px 20px;
}

.clips-body {
  display: grid;
  grid-template-columns: 1.15fr 1fr;
  gap: 18px;
  align-items: center;
  margin-top: 4px;
}

.clips-filter-bar {
  display: flex;
  align-items: center;
  gap: 6px;
}

.clips-filter {
  padding: 3px 10px;
  border-radius: 999px;
  font-family: 'Pixelify Sans', monospace;
  font-size: 11.5px;
  font-weight: 700;
}

.clips-filter.active {
  background: var(--cream);
  color: var(--ink);
}

.clips-filter.inactive {
  background: rgba(255, 241, 214, 0.08);
  color: var(--graphite-muted);
}

.clips-preview-stack {
  display: flex;
  flex-direction: column;
  gap: 7px;
}

.clip-row {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  padding: 7px 11px;
  border-radius: 10px;
  background: rgba(255, 241, 214, 0.06);
  border: 1px solid rgba(255, 241, 214, 0.09);
  font-size: 12px;
}

.clip-row-left {
  display: flex;
  align-items: center;
  gap: 8px;
  min-width: 0;
}

.clip-thumb {
  width: 28px;
  height: 22px;
  border-radius: 5px;
  display: flex;
  align-items: center;
  justify-content: center;
  font-family: 'Pixelify Sans', monospace;
  font-size: 10px;
  font-weight: 700;
  flex-shrink: 0;
}

.clip-actions {
  display: flex;
  gap: 5px;
  flex-shrink: 0;
}

.clip-btn {
  padding: 2.5px 7px;
  border-radius: 6px;
  font-family: 'Pixelify Sans', monospace;
  font-size: 10.5px;
  font-weight: 700;
}
</style>
</head>
<body>
<div class="stage">
  <!-- macOS Menu Bar + Physical Notch -->
  <div class="menubar">
    <div class="menubar-left">
      <div class="menubar-brand">
        ${renderPixelSvg('catIcon', 1.6, '#FFF1D6')}
        <span class="pixel" style="font-size:14px;">Sumbul</span>
      </div>
      <span class="menubar-item">Home</span>
      <span class="menubar-item">Music</span>
      <span class="menubar-item">Calendar</span>
      <span class="menubar-item">Notes</span>
    </div>

    <div class="notch-pill-mini left">
      ${renderPixelSvg('agent', 0.95, '#F6B73C')}
      <span class="pixel" style="font-size:11px;">2 agents</span>
    </div>

    <div class="physical-notch">
      <div class="camera-dot"></div>
    </div>

    <div class="notch-pill-mini right">
      <div class="waveform">
        <span style="height:5px;"></span>
        <span style="height:11px;"></span>
        <span style="height:7px;"></span>
        <span style="height:10px;"></span>
      </div>
      <span class="pixel" style="font-size:11px;color:var(--cream-dim);">25:00</span>
    </div>

    <div class="menubar-right">
      <span class="pixel" style="font-size:12px;color:var(--saffron);">macOS 26 · Apple Silicon</span>
      <span class="pixel" style="font-size:12px;color:var(--cream);">01 / 02</span>
    </div>
  </div>

  <!-- Main Ember Glass Dashboard -->
  <div class="shell-wrap">
    <div class="ember-shell">
      <!-- Top Notch Tab Bar -->
      <div class="tab-bar">
        <div class="tabs-left">
          <div class="tab-pill-active">
            ${renderPixelSvg('grid', 1.4, '#1B1210')}
            <span>Home &amp; Core</span>
          </div>

          <div class="tab-icon-row">
            <span class="tab-chip lit">${renderPixelSvg('music', 1.0, '#F6B73C')} Music</span>
            <span class="tab-chip lit">${renderPixelSvg('calendar', 0.95, '#F6B73C')} Calendar</span>
            <span class="tab-chip lit">${renderPixelSvg('timer', 0.95, '#F6B73C')} Timer</span>
            <span class="tab-chip lit">${renderPixelSvg('note', 1.0, '#F6B73C')} Notes</span>
            <span class="tab-chip lit">${renderPixelSvg('clips', 1.0, '#F6B73C')} Clips</span>
            <span class="tab-chip">${renderPixelSvg('shelf', 1.0, 'rgba(255,241,214,0.62)')} Shelf</span>
            <span class="tab-chip">${renderPixelSvg('agent', 0.95, 'rgba(255,241,214,0.62)')} Agents</span>
          </div>
        </div>

        <div class="slide-badge-wrap">
          <div class="slide-tag">
            <span class="dot"></span>
            <span>SLIDE 01 / 02</span>
          </div>
        </div>
      </div>

      <!-- Main Asymmetric Grid -->
      <div class="s1-grid">
        <!-- LEFT: Pixel Cat Companion Hero -->
        <div class="hero-col">
          <div class="keffiyeh-strip"></div>

          <div class="cat-stage">
            <div class="cat-halo"></div>
            ${renderCatHeadRig(0.84, 0.35, -0.1)}
            <div class="follow-chip">
              <span style="color:var(--saffron);">◉</span>
              <span>Click to Follow</span>
            </div>
          </div>

          <div class="hero-title-block">
            <div class="hero-title">SUMBUL</div>
            <div class="hero-sub">Dynamic retro notch dashboard for macOS — tucked behind your notch, one hover away.</div>
          </div>

          <div class="hero-highlights">
            <div class="hero-hl-row">
              <span class="hero-hl-dot" style="background:var(--ember);"></span>
              <span>Pixel companion tracks cursor live</span>
            </div>
            <div class="hero-hl-row">
              <span class="hero-hl-dot" style="background:var(--saffron);"></span>
              <span>Click <strong>Follow</strong> — walks with pointer</span>
            </div>
            <div class="hero-hl-row">
              <span class="hero-hl-dot" style="background:var(--teal);"></span>
              <span>Hover to peek · Click to expand</span>
            </div>
            <div class="hero-hl-row">
              <span class="hero-hl-dot" style="background:var(--red);"></span>
              <span>Toggle any tab to save memory</span>
            </div>
          </div>

          <div class="hero-badges">
            <span class="mini-pill" style="background:var(--cream);color:var(--ink);">EMBER GLASS</span>
            <span class="mini-pill" style="background:rgba(245,130,32,0.18);color:var(--saffron);border:1px solid rgba(245,130,32,0.4);">PIXEL UI</span>
            <span class="mini-pill" style="background:rgba(10,111,102,0.35);color:var(--teal-muted);border:1px solid rgba(10,111,102,0.6);">FREE</span>
          </div>
        </div>

        <!-- RIGHT: Bento Feature Cards -->
        <div class="right-bento">
          <!-- 1. MUSIC (Keffiyeh Red) -->
          <div class="card card-red music-card">
            <div class="watermark" style="right:14px;bottom:-10px;opacity:0.13;">
              ${renderPixelSvg('music', 7, '#1B1210')}
            </div>

            <div class="music-top">
              <div class="pixel-art-cover">
                <div style="background:#f6d4c4"></div><div style="background:#e9a28d"></div><div style="background:#f9e3d8"></div><div style="background:#fff1e8"></div>
                <div style="background:#e69b88"></div><div style="background:#f7d9cc"></div><div style="background:#dfa090"></div><div style="background:#f4cdc0"></div>
                <div style="background:#d97f6c"></div><div style="background:#eeb4a3"></div><div style="background:#c95f54"></div><div style="background:#f2c9bc"></div>
                <div style="background:#b95249"></div><div style="background:#e39382"></div><div style="background:#f3cfc2"></div><div style="background:#d87f6e"></div>
              </div>

              <div class="music-info">
                <div class="music-headline">
                  <span class="music-title">MUSIC &amp; DYNAMIC PILL</span>
                  <span class="chip" style="background:var(--cream);color:var(--red);">UNIVERSAL NOW PLAYING</span>
                </div>
                <div class="music-desc">
                  Controls <strong>Spotify, Apple Music, YouTube, Chrome, Arc, Safari, Brave &amp; VLC</strong> — with album art, <strong>synced lyrics</strong>, pitch-black collapsed Music Pill (mini art + live waveform), plus built-in <strong>Focus Synth</strong> &amp; local audio.
                </div>
              </div>

              <div class="music-controls">
                <div class="circle-btn" style="background:var(--cream);color:var(--red);width:42px;height:42px;box-shadow:0 3px 0 var(--red-edge);">
                  <svg width="16" height="16" viewBox="0 0 16 16" fill="currentColor">
                    <path d="M4.5 2.8L13 8L4.5 13.2V2.8Z"/>
                  </svg>
                </div>
                <svg width="24" height="16" viewBox="0 0 24 16" fill="#FFF1D6">
                  <path d="M1 2.5L11 8L1 13.5V2.5ZM12.5 2.5L22.5 8L12.5 13.5V2.5Z"/>
                </svg>
              </div>
            </div>

            <div class="music-pills">
              <span class="music-chip">${renderPixelSvg('music', 0.85, '#FFF1D6')} Spotify &amp; Apple Music</span>
              <span class="music-chip">▸ Browser Audio</span>
              <span class="music-chip">${renderPixelSvg('agent', 0.8, '#F6B73C')} Synced Lyrics</span>
              <span class="music-chip">〰 Waveform Pill</span>
              <span class="music-chip">◈ Focus Synth</span>
            </div>
          </div>

          <!-- 2. TRIO ROW: CALENDAR / TIMER / NOTES -->
          <div class="trio-row">
            <!-- CALENDAR (Saffron) -->
            <div class="card card-saffron trio-card">
              <div class="watermark" style="opacity:0.13;right:6px;bottom:-6px;">
                ${renderPixelSvg('calendar', 8, '#1B1210')}
              </div>

              <div>
                <div class="card-header" style="margin-bottom:4px;">
                  <div class="card-label-row">
                    ${renderPixelSvg('calendar', 1.35, '#1B1210')}
                    <span class="card-label">CALENDAR</span>
                  </div>
                  <span class="trio-mini-tag" style="background:var(--cream);color:var(--ink);">SYNCED</span>
                </div>

                <div class="trio-sub-row">
                  <span class="trio-big-num" style="color:var(--ink);">04</span>
                  <span class="pixel" style="font-size:15px;font-weight:700;color:var(--saffron-muted);">WED · NOV</span>
                </div>

                <div class="mini-cal-week">
                  <div class="cal-day">M<strong>2</strong></div>
                  <div class="cal-day">T<strong>3</strong></div>
                  <div class="cal-day today">W<strong>4</strong></div>
                  <div class="cal-day">T<strong>5</strong></div>
                  <div class="cal-day">F<strong>6</strong></div>
                  <div class="cal-day">S<strong>7</strong></div>
                  <div class="cal-day">S<strong>8</strong></div>
                </div>
              </div>

              <ul class="feature-list">
                <li><span class="px-bullet">▸</span><span>Full month grid with live <strong>macOS Calendar</strong> events</span></li>
                <li><span class="px-bullet">▸</span><span>Quick local <strong>reminders</strong>: add, tick off &amp; delete</span></li>
                <li><span class="px-bullet">▸</span><span>Today's date card right on your Home view</span></li>
              </ul>
            </div>

            <!-- TIMER (Oasis Teal) -->
            <div class="card card-teal trio-card">
              <div class="watermark" style="opacity:0.17;right:6px;bottom:-6px;">
                ${renderPixelSvg('timer', 8, '#042A27')}
              </div>

              <div>
                <div class="card-header" style="margin-bottom:4px;">
                  <div class="card-label-row">
                    ${renderPixelSvg('timer', 1.35, '#FFF1D6')}
                    <span class="card-label">TIMER</span>
                  </div>
                  <div class="circle-btn" style="background:var(--cream);color:var(--teal);width:26px;height:26px;">
                    <svg width="10" height="10" viewBox="0 0 16 16" fill="currentColor">
                      <path d="M4.5 2.8L13 8L4.5 13.2V2.8Z"/>
                    </svg>
                  </div>
                </div>

                <div class="trio-sub-row">
                  <span class="trio-big-num" style="color:var(--cream);letter-spacing:0.04em;">25:00</span>
                </div>

                <div class="preset-row">
                  <div class="preset-pill">1m</div>
                  <div class="preset-pill">5m</div>
                  <div class="preset-pill">15m</div>
                  <div class="preset-pill active">25m</div>
                </div>
              </div>

              <ul class="feature-list">
                <li><span class="px-bullet" style="color:var(--saffron);">▸</span><span><strong>Pomodoro</strong> presets (1, 5, 15, 25m) + fine steps</span></li>
                <li><span class="px-bullet" style="color:var(--saffron);">▸</span><span>Millisecond <strong>stopwatch</strong> with lap recording</span></li>
                <li><span class="px-bullet" style="color:var(--saffron);">▸</span><span>Live timer badge beside the closed notch</span></li>
              </ul>
            </div>

            <!-- NOTES (Cream) -->
            <div class="card card-cream trio-card">
              <div class="watermark" style="opacity:0.14;right:6px;bottom:-6px;">
                ${renderPixelSvg('note', 8.5, '#C88D48')}
              </div>

              <div>
                <div class="card-header" style="margin-bottom:4px;">
                  <div class="card-label-row">
                    ${renderPixelSvg('note', 1.4, '#C8202F')}
                    <span class="card-label" style="color:var(--red);">NOTES</span>
                  </div>
                  <span class="trio-mini-tag" style="background:var(--red);color:var(--cream);">STICKY</span>
                </div>

                <div class="pixel" style="font-size:18.5px;font-weight:700;color:var(--ink);margin-top:4px;line-height:1.15;">
                  Drag Out &amp; Pin<br><span style="color:var(--red);font-size:14.5px;">Float Across Spaces</span>
                </div>

                <div class="sticky-preview">
                  <div class="sticky-top">
                    <span>PINNED NOTE</span>
                    <div class="tag-dots">
                      <span style="background:var(--red);"></span>
                      <span style="background:var(--saffron);"></span>
                      <span style="background:var(--teal);"></span>
                    </div>
                  </div>
                  <div class="sticky-text">• Hover notch to peek &amp; pop out</div>
                </div>
              </div>

              <ul class="feature-list">
                <li><span class="px-bullet" style="color:var(--red);">▸</span><span>Searchable notes with <strong>pins</strong>, <strong>color tags</strong> &amp; undo</span></li>
                <li><span class="px-bullet" style="color:var(--red);">▸</span><span><strong>Tear off</strong> into a floating sticky window</span></li>
                <li><span class="px-bullet" style="color:var(--red);">▸</span><span>Positions auto-restored on next launch</span></li>
              </ul>
            </div>
          </div>

          <!-- 3. RICH CLIPS (Graphite) -->
          <div class="card card-graphite clips-card">
            <div class="watermark" style="opacity:0.08;right:12px;bottom:-8px;">
              ${renderPixelSvg('clips', 7.5, '#FFF1D6')}
            </div>

            <div class="card-header" style="margin-bottom:6px;">
              <div class="card-label-row">
                ${renderPixelSvg('clips', 1.5, '#F6B73C')}
                <span class="card-label" style="color:var(--saffron);">RICH CLIPS · CLIPBOARD HISTORY</span>
                <span class="chip" style="background:rgba(246,183,60,0.16);color:var(--saffron);border:1px solid rgba(246,183,60,0.35);">LAST 30 ITEMS</span>
              </div>

              <div class="clips-filter-bar">
                <span class="clips-filter active">All</span>
                <span class="clips-filter inactive">Img</span>
                <span class="clips-filter inactive">Text</span>
              </div>
            </div>

            <div class="clips-body">
              <ul class="feature-list">
                <li><span class="px-bullet" style="color:var(--saffron);">▸</span><span>Captures <strong>screenshots &amp; images</strong> (disk PNG previews), URLs, code &amp; text</span></li>
                <li><span class="px-bullet" style="color:var(--saffron);">▸</span><span>One-click <strong>Convert</strong> or <strong>+ Shelf</strong> directly from clipboard history</span></li>
                <li><span class="px-bullet" style="color:var(--saffron);">▸</span><span>Privacy-first: <strong>password managers are never recorded</strong></span></li>
              </ul>

              <div class="clips-preview-stack">
                <div class="clip-row">
                  <div class="clip-row-left">
                    <div class="clip-thumb" style="background:var(--teal);color:var(--cream);">PNG</div>
                    <span style="color:var(--cream);font-weight:600;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;">Screenshot 2400×1800.png</span>
                  </div>
                  <div class="clip-actions">
                    <span class="clip-btn" style="background:var(--red);color:var(--cream);">Convert</span>
                    <span class="clip-btn" style="background:var(--cream);color:var(--ink);">+ Shelf</span>
                  </div>
                </div>

                <div class="clip-row">
                  <div class="clip-row-left">
                    <div class="clip-thumb" style="background:var(--saffron);color:var(--ink);">TXT</div>
                    <span style="color:var(--graphite-muted);white-space:nowrap;overflow:hidden;text-overflow:ellipsis;">swift build -c release &amp;&amp; ./build-app.sh</span>
                  </div>
                  <div class="clip-actions">
                    <span class="clip-btn" style="background:rgba(255,241,214,0.14);color:var(--cream);">Pin</span>
                    <span class="clip-btn" style="background:rgba(255,241,214,0.14);color:var(--cream);">Copy</span>
                  </div>
                </div>
              </div>
            </div>
          </div>
        </div>
      </div>
    </div>
  </div>

  <!-- Bottom Footer Strip -->
  <div class="footer-bar">
    <div class="footer-left">
      ${renderPixelSvg('catIcon', 1.6, '#F58220')}
      <span class="pixel" style="color:var(--cream);font-size:13px;">SUMBUL · RETRO EMBER GLASS UI</span>
      <span>•</span>
      <span>Home · Music · Calendar · Timer · Notes · Clips</span>
    </div>
    <div class="footer-right">
      <span class="footer-pill">NEXT: SHELF, CONVERTER, MONITOR &amp; AI AGENTS →</span>
    </div>
  </div>
</div>
</body>
</html>`;

// =======================================================
// SLIDE 2: Power Tools, Offline Converter, Monitor, Agents + Walking Cat
// =======================================================
const slide2Html = `<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="UTF-8">
<title>SUMBUL — Slide 2 (Power Tools &amp; AI Agents)</title>
<style>
${COMMON_CSS}

.s2-main {
  flex: 1;
  display: flex;
  flex-direction: column;
  gap: 15px;
  min-height: 0;
}

.s2-grid {
  flex: 1;
  display: grid;
  grid-template-columns: 1fr 1fr;
  grid-template-rows: 1fr 1fr;
  gap: 15px;
  min-height: 0;
}

.s2-card {
  padding: 18px 20px 17px;
  justify-content: space-between;
}

.s2-card .feature-list {
  gap: 8px;
}

.s2-card .feature-list li {
  font-size: 13.1px;
  line-height: 1.4;
}

/* Drop pads inside Shelf Card */
.drop-pads {
  display: grid;
  grid-template-columns: repeat(3, 1fr);
  gap: 8px;
  margin: 4px 0 9px;
}

.drop-pad {
  border-radius: 12px;
  padding: 8px 10px;
  text-align: center;
  font-family: 'Pixelify Sans', monospace;
  font-weight: 700;
  font-size: 12.5px;
  letter-spacing: 0.03em;
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 3px;
}

.drop-pad-title {
  display: inline-flex;
  align-items: center;
  gap: 5px;
}

.drop-pad small {
  font-family: -apple-system, BlinkMacSystemFont, sans-serif;
  font-size: 10px;
  font-weight: 600;
  opacity: 0.85;
}

.shelf-tray-preview {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  padding: 7px 11px;
  border-radius: 10px;
  background: rgba(227, 201, 154, 0.45);
  border: 1px solid rgba(27, 18, 16, 0.12);
  margin-bottom: 8px;
}

.shelf-file-chips {
  display: flex;
  align-items: center;
  gap: 6px;
}

.shelf-file {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  padding: 3px 8px;
  border-radius: 7px;
  background: rgba(255, 241, 214, 0.9);
  border: 1px solid rgba(27, 18, 16, 0.14);
  font-size: 11px;
  font-weight: 600;
  color: var(--ink);
}

.shelf-ext {
  font-family: 'Pixelify Sans', monospace;
  font-size: 9.5px;
  font-weight: 700;
  padding: 1px 4px;
  border-radius: 4px;
  background: var(--red);
  color: var(--cream);
}

.shelf-batch-btns {
  display: flex;
  gap: 4px;
}

.shelf-btn {
  padding: 3px 7px;
  border-radius: 6px;
  font-family: 'Pixelify Sans', monospace;
  font-size: 10.5px;
  font-weight: 700;
  background: var(--ink);
  color: var(--cream);
}

/* Format Grid inside Converter Card */
.fmt-groups {
  display: flex;
  flex-direction: column;
  gap: 8px;
  margin-top: 2px;
  flex: 1;
  justify-content: space-between;
}

.fmt-row {
  display: flex;
  align-items: center;
  gap: 10px;
  padding: 8px 11px;
  border-radius: 11px;
  background: rgba(143, 20, 32, 0.58);
  border: 1px solid rgba(255, 241, 214, 0.16);
}

.fmt-cat {
  font-family: 'Pixelify Sans', monospace;
  font-size: 11.5px;
  font-weight: 700;
  color: var(--saffron);
  width: 78px;
  flex-shrink: 0;
  text-transform: uppercase;
}

.fmt-list {
  font-size: 12.2px;
  font-weight: 600;
  color: var(--cream);
  line-height: 1.32;
}

/* Telemetry meters inside Monitor Card */
.meter-grid {
  display: grid;
  grid-template-columns: repeat(4, 1fr);
  gap: 8px;
  margin: 4px 0 8px;
}

.meter-box {
  border-radius: 11px;
  padding: 8px 10px;
  background: rgba(6, 74, 68, 0.74);
  border: 1px solid rgba(255, 241, 214, 0.16);
}

.meter-lbl {
  font-family: 'Pixelify Sans', monospace;
  font-size: 10.5px;
  font-weight: 700;
  color: var(--teal-muted);
}

.meter-val {
  font-family: 'Pixelify Sans', monospace;
  font-size: 20px;
  font-weight: 700;
  color: var(--cream);
  margin: 2px 0 5px;
  line-height: 1;
}

.px-bar {
  display: flex;
  gap: 2px;
  height: 6px;
}

.px-bar span {
  flex: 1;
  border-radius: 1px;
  background: rgba(255, 241, 214, 0.18);
}

.px-bar span.on { background: var(--saffron); }
.px-bar span.on-cream { background: var(--cream); }

.core-strip {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  padding: 6px 11px;
  border-radius: 10px;
  background: rgba(4, 42, 39, 0.55);
  border: 1px solid rgba(255, 241, 214, 0.12);
  margin-bottom: 8px;
}

.core-bars {
  display: flex;
  align-items: flex-end;
  gap: 3px;
  height: 18px;
}

.core-bars span {
  width: 6px;
  border-radius: 1.5px;
}

/* Agent Status Pills inside Agents Card */
.agent-pills {
  display: flex;
  align-items: center;
  gap: 8px;
  margin: 4px 0 9px;
  flex-wrap: wrap;
}

.agent-pill {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  padding: 5px 11px;
  border-radius: 999px;
  background: var(--ink);
  color: var(--cream);
  font-family: 'Pixelify Sans', monospace;
  font-size: 12px;
  font-weight: 700;
  box-shadow: 0 2.5px 0 rgba(27, 18, 16, 0.32);
}

.agent-live-row {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  padding: 7px 11px;
  border-radius: 10px;
  background: rgba(27, 18, 16, 0.10);
  border: 1px solid rgba(27, 18, 16, 0.16);
  margin-bottom: 9px;
  font-size: 12px;
  font-weight: 600;
}

.agent-roster {
  display: flex;
  flex-wrap: nowrap;
  gap: 5px;
  margin-top: 6px;
}

.agent-badge {
  padding: 3.5px 7.5px;
  border-radius: 7px;
  background: rgba(27, 18, 16, 0.11);
  border: 1px solid rgba(27, 18, 16, 0.18);
  font-family: 'Pixelify Sans', monospace;
  font-size: 11px;
  font-weight: 700;
  color: var(--ink);
  white-space: nowrap;
}

/* Bottom Walking Cat & Platform Strip */
.cat-parade-card {
  height: 124px;
  padding: 12px 20px;
  flex-direction: row;
  align-items: center;
  justify-content: space-between;
  gap: 18px;
  background:
    radial-gradient(ellipse 35% 120% at 14% 55%, rgba(245, 130, 32, 0.24) 0%, transparent 72%),
    rgba(42, 42, 45, 0.94);
}

.cat-walk-stage {
  position: relative;
  display: flex;
  align-items: flex-end;
  gap: 12px;
  padding: 4px 16px 8px 6px;
  border-right: 1px solid rgba(255, 241, 214, 0.14);
  flex-shrink: 0;
}

.walk-track {
  position: absolute;
  left: 4px;
  right: 16px;
  bottom: 4px;
  height: 3px;
  background: repeating-linear-gradient(
    90deg,
    var(--ember) 0px,
    var(--ember) 8px,
    transparent 8px,
    transparent 15px
  );
  opacity: 0.72;
}

.walk-cat {
  height: 84px;
  width: auto;
  image-rendering: pixelated;
  filter: drop-shadow(0 4px 6px rgba(0,0,0,0.55));
}

.walk-speech {
  display: flex;
  flex-direction: column;
  gap: 4px;
  padding-bottom: 10px;
}

.speech-bubble {
  display: inline-block;
  padding: 4px 10px;
  border-radius: 10px;
  background: var(--cream);
  color: var(--ink);
  font-family: 'Pixelify Sans', monospace;
  font-weight: 700;
  font-size: 12.5px;
  box-shadow: 0 2.5px 0 var(--cream-edge);
}

.pillars {
  flex: 1;
  display: grid;
  grid-template-columns: repeat(3, 1fr);
  gap: 13px;
}

.pillar {
  padding: 10px 13px;
  border-radius: 13px;
  background: rgba(18, 17, 18, 0.64);
  border: 1px solid rgba(255, 241, 214, 0.10);
  display: flex;
  flex-direction: column;
  gap: 5px;
}

.pillar-title {
  font-family: 'Pixelify Sans', monospace;
  font-weight: 700;
  font-size: 13.5px;
  color: var(--saffron);
  display: flex;
  align-items: center;
  gap: 7px;
}

.pillar-desc {
  font-size: 11.8px;
  line-height: 1.35;
  color: var(--graphite-muted);
}

/* Peeking pixel cat head right next to the physical notch (exact Sumbul Peek mode!) */
.notch-peek-wrap {
  position: absolute;
  top: 2px;
  left: calc(50% + 96px);
  height: 31px;
  display: flex;
  align-items: center;
  padding: 0 9px 0 18px;
  background: #050505;
  border-bottom-right-radius: 14px;
  border-right: 1px solid rgba(255, 241, 214, 0.12);
  border-bottom: 1px solid rgba(255, 241, 214, 0.12);
  z-index: 5;
  gap: 6px;
}
</style>
</head>
<body>
<div class="stage">
  <!-- macOS Menu Bar + Physical Notch with Sumbul Peek Cat! -->
  <div class="menubar">
    <div class="menubar-left">
      <div class="menubar-brand">
        ${renderPixelSvg('catIcon', 1.6, '#FFF1D6')}
        <span class="pixel" style="font-size:14px;">Sumbul</span>
      </div>
      <span class="menubar-item">Shelf</span>
      <span class="menubar-item">Convert ⌘K</span>
      <span class="menubar-item">Agents</span>
    </div>

    <div class="notch-pill-mini left">
      ${renderPixelSvg('agent', 0.95, '#F6B73C')}
      <span class="pixel" style="font-size:11px;">Claude · Working</span>
    </div>

    <div class="physical-notch">
      <div class="camera-dot"></div>
    </div>

    <div class="notch-peek-wrap">
      ${renderCatHeadRig(0.115, 0.4, 0.1)}
      <span class="pixel" style="font-size:10.5px;color:var(--cream-dim);">Peek</span>
    </div>

    <div class="menubar-right">
      <span class="pixel" style="font-size:12px;color:var(--saffron);">100% Local · Offline</span>
      <span class="pixel" style="font-size:12px;color:var(--cream);">02 / 02</span>
    </div>
  </div>

  <!-- Main Ember Glass Dashboard -->
  <div class="shell-wrap">
    <div class="ember-shell">
      <!-- Top Notch Tab Bar -->
      <div class="tab-bar">
        <div class="tabs-left">
          <div class="tab-pill-active">
            ${renderPixelSvg('agent', 1.25, '#1B1210')}
            <span>Power Tools &amp; AI</span>
          </div>

          <div class="tab-icon-row">
            <span class="tab-chip">${renderPixelSvg('grid', 1.0, 'rgba(255,241,214,0.62)')} Home</span>
            <span class="tab-chip lit">${renderPixelSvg('shelf', 1.0, '#F6B73C')} Shelf</span>
            <span class="tab-chip lit">${renderPixelSvg('convert', 1.0, '#F6B73C')} Converter</span>
            <span class="tab-chip lit">${renderPixelSvg('monitor', 1.0, '#F6B73C')} Monitor</span>
            <span class="tab-chip lit">${renderPixelSvg('agent', 0.95, '#F6B73C')} Agents</span>
            <span class="tab-chip">${renderPixelSvg('gear', 1.0, 'rgba(255,241,214,0.62)')} Settings</span>
          </div>
        </div>

        <div class="slide-badge-wrap">
          <div class="slide-tag">
            <span class="dot"></span>
            <span>SLIDE 02 / 02</span>
          </div>
        </div>
      </div>

      <!-- Main 2x2 Bento + Bottom Cat Walk Strip -->
      <div class="s2-main">
        <div class="s2-grid">
          <!-- 1. FILE SHELF (Cream) -->
          <div class="card card-cream s2-card">
            <div class="watermark" style="opacity:0.13;right:12px;bottom:-8px;">
              ${renderPixelSvg('shelf', 8.5, '#C88D48')}
            </div>

            <div>
              <div class="card-header">
                <div class="card-label-row">
                  ${renderPixelSvg('shelf', 1.5, '#C8202F')}
                  <span class="card-label" style="color:var(--red);">FILE SHELF &amp; DROP TRAY</span>
                </div>
                <span class="chip" style="background:var(--red);color:var(--cream);">MULTI-SELECT ⌘A</span>
              </div>

              <div class="drop-pads">
                <div class="drop-pad" style="background:var(--graphite);color:var(--cream);box-shadow:0 3px 0 var(--graphite-edge);">
                  <span class="drop-pad-title">${renderPixelSvg('shelf', 1.0, '#F6B73C')} SHELF</span>
                  <small style="color:var(--saffron);">Park Files</small>
                </div>
                <div class="drop-pad" style="background:var(--red);color:var(--cream);box-shadow:0 3px 0 var(--red-edge);">
                  <span class="drop-pad-title">${renderPixelSvg('convert', 1.0, '#FFF1D6')} CONVERT</span>
                  <small style="color:var(--red-muted);">Instant Grid</small>
                </div>
                <div class="drop-pad" style="background:var(--teal);color:var(--cream);box-shadow:0 3px 0 var(--teal-edge);">
                  <span class="drop-pad-title">${renderPixelSvg('airdrop', 1.1, '#FFF1D6')} AIRDROP</span>
                  <small style="color:var(--teal-muted);">Quick Share</small>
                </div>
              </div>

              <div class="shelf-tray-preview">
                <div class="shelf-file-chips">
                  <span class="shelf-file"><span class="shelf-ext">PNG</span> slide-1.png</span>
                  <span class="shelf-file"><span class="shelf-ext" style="background:var(--teal);">PDF</span> deck.pdf</span>
                </div>
                <div class="shelf-batch-btns">
                  <span class="shelf-btn">Zip</span>
                  <span class="shelf-btn">Copy</span>
                  <span class="shelf-btn" style="background:var(--teal);">AirDrop</span>
                </div>
              </div>
            </div>

            <ul class="feature-list">
              <li><span class="px-bullet" style="color:var(--red);">▸</span><span>Drag any file onto the notch to drop onto <strong>Shelf</strong>, <strong>Convert</strong>, or <strong>AirDrop</strong></span></li>
              <li><span class="px-bullet" style="color:var(--red);">▸</span><span>Batch mode (<strong>Select / ⌘A</strong>): multi-drag, <strong>Zip</strong>, <strong>Copy</strong>, or <strong>AirDrop</strong> together</span></li>
              <li><span class="px-bullet" style="color:var(--red);">▸</span><span>Bookmark-aware, non-destructive &amp; persists across launches</span></li>
            </ul>
          </div>

          <!-- 2. OFFLINE CONVERTER (Keffiyeh Red) -->
          <div class="card card-red s2-card">
            <div class="watermark" style="opacity:0.14;right:12px;bottom:-8px;">
              ${renderPixelSvg('convert', 8.5, '#1B1210')}
            </div>

            <div class="card-header" style="margin-bottom:8px;">
              <div class="card-label-row">
                ${renderPixelSvg('convert', 1.5, '#FFF1D6')}
                <span class="card-label">NOTCH FILE CONVERTER</span>
              </div>
              <span class="chip" style="background:var(--cream);color:var(--red);">100% OFFLINE · ⌘K</span>
            </div>

            <div class="fmt-groups">
              <div class="fmt-row">
                <span class="fmt-cat">Images</span>
                <span class="fmt-list">JPG · PNG · WEBP (native VP8L) · HEIC · AVIF · TIFF · BMP · PDF · DOCX</span>
              </div>
              <div class="fmt-row">
                <span class="fmt-cat">PDF &amp; Data</span>
                <span class="fmt-list">PDF → PNG / JPG / TXT / HTML / RTF · DOCX · ODT · JSON ↔ CSV ↔ PLIST</span>
              </div>
              <div class="fmt-row">
                <span class="fmt-cat">Media</span>
                <span class="fmt-list">MP4 · MOV · HEVC · GIF · M4A · WAV · FLAC · AAC · ZIP · TAR.GZ · SHA256</span>
              </div>
              <div class="fmt-row">
                <span class="fmt-cat">Tools</span>
                <span class="fmt-list">Compress · 50% Resize · Strip EXIF · Rotate · B&amp;W · .icns · PDF Split/Merge</span>
              </div>
            </div>
          </div>

          <!-- 3. SYSTEM MONITOR (Oasis Teal) -->
          <div class="card card-teal s2-card">
            <div class="watermark" style="opacity:0.16;right:10px;bottom:-8px;">
              ${renderPixelSvg('monitor', 8.5, '#042A27')}
            </div>

            <div>
              <div class="card-header">
                <div class="card-label-row">
                  ${renderPixelSvg('monitor', 1.5, '#FFF1D6')}
                  <span class="card-label">SYSTEM MONITOR</span>
                </div>
                <span class="chip" style="background:var(--cream);color:var(--teal);">LIVE TELEMETRY</span>
              </div>

              <div class="meter-grid">
                <div class="meter-box">
                  <div class="meter-lbl">CPU E+P</div>
                  <div class="meter-val">24%</div>
                  <div class="px-bar">
                    <span class="on"></span><span class="on"></span><span class="on"></span><span></span><span></span><span></span><span></span><span></span>
                  </div>
                </div>
                <div class="meter-box">
                  <div class="meter-lbl">GPU</div>
                  <div class="meter-val">18%</div>
                  <div class="px-bar">
                    <span class="on-cream"></span><span class="on-cream"></span><span></span><span></span><span></span><span></span><span></span><span></span>
                  </div>
                </div>
                <div class="meter-box">
                  <div class="meter-lbl">RAM</div>
                  <div class="meter-val">11.4G</div>
                  <div class="px-bar">
                    <span class="on"></span><span class="on"></span><span class="on"></span><span class="on"></span><span class="on"></span><span></span><span></span><span></span>
                  </div>
                </div>
                <div class="meter-box">
                  <div class="meter-lbl">POWER</div>
                  <div class="meter-val">12.6W</div>
                  <div class="px-bar">
                    <span class="on-cream"></span><span class="on-cream"></span><span class="on-cream"></span><span></span><span></span><span></span><span></span><span></span>
                  </div>
                </div>
              </div>

              <div class="core-strip">
                <div style="display:flex;align-items:center;gap:8px;">
                  <span class="pixel" style="font-size:11px;color:var(--saffron);">CORES</span>
                  <div class="core-bars">
                    <span style="height:8px;background:var(--teal-muted);"></span>
                    <span style="height:12px;background:var(--teal-muted);"></span>
                    <span style="height:6px;background:var(--teal-muted);"></span>
                    <span style="height:10px;background:var(--teal-muted);"></span>
                    <span style="height:16px;background:var(--saffron);"></span>
                    <span style="height:14px;background:var(--saffron);"></span>
                    <span style="height:18px;background:var(--ember);"></span>
                    <span style="height:11px;background:var(--saffron);"></span>
                  </div>
                </div>
                <span class="pixel" style="font-size:11px;color:var(--teal-muted);">TEMP 48°C · NET ↓ 18 MB/s · BAT 94%</span>
              </div>
            </div>

            <ul class="feature-list">
              <li><span class="px-bullet" style="color:var(--saffron);">▸</span><span>Per-core <strong>CPU</strong> (Efficiency vs. Performance) &amp; <strong>GPU</strong> load</span></li>
              <li><span class="px-bullet" style="color:var(--saffron);">▸</span><span>Live <strong>Memory &amp; Swap</strong>, wattage power draw, thermals &amp; battery</span></li>
              <li><span class="px-bullet" style="color:var(--saffron);">▸</span><span>Real-time <strong>Network</strong> speed &amp; <strong>Disk</strong> throughput inside the notch</span></li>
            </ul>
          </div>

          <!-- 4. AI CODING AGENTS (Saffron) -->
          <div class="card card-saffron s2-card">
            <div class="watermark" style="opacity:0.13;right:10px;bottom:-10px;">
              ${renderPixelSvg('agent', 8.5, '#1B1210')}
            </div>

            <div>
              <div class="card-header">
                <div class="card-label-row">
                  ${renderPixelSvg('agent', 1.45, '#1B1210')}
                  <span class="card-label">AI CODING AGENTS</span>
                </div>
                <span class="chip" style="background:var(--ink);color:var(--saffron);">LIVE NOTCH PILL</span>
              </div>

              <div class="agent-pills">
                <span class="agent-pill">${renderPixelSvg('agent', 0.9, '#F6B73C')} Working</span>
                <span class="agent-pill">${renderPixelSvg('hand', 1.05, '#F58220')} Needs Input</span>
                <span class="agent-pill">${renderPixelSvg('check', 1.05, '#6EE7B7')} Finished</span>
              </div>

              <div class="agent-live-row">
                <div style="display:flex;align-items:center;gap:7px;">
                  <span style="width:8px;height:8px;border-radius:2px;background:var(--teal);display:inline-block;"></span>
                  <span><strong>Claude Code</strong> · mynotch · Editing SwiftUI</span>
                </div>
                <span class="pixel" style="font-size:11px;padding:2px 8px;border-radius:6px;background:var(--cream);color:var(--ink);">Focus →</span>
              </div>

              <ul class="feature-list">
                <li><span class="px-bullet">▸</span><span>Auto-detects active sessions, project &amp; app — click to bring forward</span></li>
                <li><span class="px-bullet">▸</span><span>Universal <strong>sumbul-agent</strong> hook CLI — tracks state only, never prompts</span></li>
              </ul>
            </div>

            <div class="agent-roster">
              <span class="agent-badge">Claude Code</span>
              <span class="agent-badge">Codex</span>
              <span class="agent-badge">Gemini CLI</span>
              <span class="agent-badge">Antigravity</span>
              <span class="agent-badge">Copilot</span>
              <span class="agent-badge">Cursor</span>
              <span class="agent-badge">+15 More</span>
            </div>
          </div>
        </div>

        <!-- BOTTOM SHOWCASE STRIP: Walking Sumbul Cat + Platform Pillars -->
        <div class="card card-graphite cat-parade-card">
          <div class="cat-walk-stage">
            <div class="walk-track"></div>
            <img class="walk-cat" src="${sprites.walk_2}" alt="Sumbul walking cat">
            <div class="walk-speech">
              <span class="speech-bubble">Meow! Follow me~</span>
              <span class="pixel" style="font-size:11.5px;color:var(--saffron);margin-top:2px;">6-FRAME PIXEL WALK</span>
              <span style="font-size:11px;color:var(--graphite-muted);">Lives in notch &amp; menu bar</span>
            </div>
          </div>

          <div class="pillars">
            <div class="pillar">
              <div class="pillar-title">${renderPixelSvg('gear', 1.35, '#F6B73C')} SETTINGS ISLAND (⌘,)</div>
              <div class="pillar-desc">Standalone floating settings: toggle modules, 5 glass materials &amp; Open at Login.</div>
            </div>
            <div class="pillar">
              <div class="pillar-title">${renderPixelSvg('lock', 1.35, '#F6B73C')} 100% PRIVATE &amp; LOCAL</div>
              <div class="pillar-desc">No accounts, no analytics, no telemetry. Everything stays safely on your Mac.</div>
            </div>
            <div class="pillar">
              <div class="pillar-title">${renderPixelSvg('chip', 1.35, '#F6B73C')} NATIVE SWIFTUI</div>
              <div class="pillar-desc">Apple Silicon · macOS 26 Tahoe. Adapts to MacBook notch or floating pill.</div>
            </div>
          </div>
        </div>
      </div>
    </div>
  </div>

  <!-- Bottom Footer Strip -->
  <div class="footer-bar">
    <div class="footer-left">
      ${renderPixelSvg('catIcon', 1.6, '#F58220')}
      <span class="pixel" style="color:var(--cream);font-size:13px;">SUMBUL · GITHUB.COM/SAYEVVV/SUMBUL</span>
    </div>
    <div class="footer-right">
      <span class="footer-pill">9 MODULES · 1 PIXEL CAT · 0 BLOAT</span>
    </div>
  </div>
</div>
</body>
</html>`;

const slide1HtmlPath = path.join(OUT_DIR, 'slide-1.html');
const slide2HtmlPath = path.join(OUT_DIR, 'slide-2.html');
const slide1PngPath = path.join(OUT_DIR, 'sumbul-slide-1.png');
const slide2PngPath = path.join(OUT_DIR, 'sumbul-slide-2.png');

fs.writeFileSync(slide1HtmlPath, slide1Html, 'utf8');
fs.writeFileSync(slide2HtmlPath, slide2Html, 'utf8');

function renderToPng(htmlPath, pngPath) {
  execFileSync(
    CHROME,
    [
      '--headless=new',
      '--disable-gpu',
      '--hide-scrollbars',
      '--force-device-scale-factor=2',
      '--window-size=1200,900',
      '--virtual-time-budget=2000',
      `--screenshot=${pngPath}`,
      `file://${htmlPath}`,
    ],
    { stdio: 'pipe' }
  );
}

console.log('Rendering Slide 1...');
renderToPng(slide1HtmlPath, slide1PngPath);
console.log('Rendering Slide 2...');
renderToPng(slide2HtmlPath, slide2PngPath);
console.log('Done!');
