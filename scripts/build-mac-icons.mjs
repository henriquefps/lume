#!/usr/bin/env node
// Builds Lume's macOS icon files (copied from AppShot's script, hfps kit) from the glyph (scripts/glyph.svg), with the same keyline rules as
// the hfps kit's build-icons.mjs (repo-assets/GUIDE.md), measured against the macOS tile instead of
// the full canvas.
//
//   NODE_PATH=/tmp/hfps-sharp/node_modules node scripts/build-mac-icons.mjs [options]
//
//   --glyph <svg>        full glyph (default scripts/glyph.svg)
//   --small <svg>        simplified glyph for 16-48 px (default scripts/glyph-small.svg)
//   --menubar <svg>      menu-bar glyph, drawn for 18 pt (default scripts/glyph-menubar.svg)
//   --tile <#hex>        tile colour (default #2063b0, hfps blue)
//   --appiconset <dir>   macOS AppIcon.appiconset: 16 to 512 @1x/@2x + Contents.json
//   --logo <png>         1024 macOS icon (build-app.sh makes the .icns from it)
//   --logo-svg <svg>     the same macOS icon as SVG
//   --runtime <png>      512 macOS icon for the `swift run` fallback (Resources/AppIcon.png)
//   --marketing <jpg>    1024 opaque full-bleed square (App Store marketing icon)
//   --menubar-out <dir>  LumeMenuBar.png (18 px) and LumeMenuBar@2x.png (36 px), template images
//   --render <png> --size <n> [--bg <#hex>]   one icon at n px (for review sheets)
//
// macOS shape (macOS 11 to 15, and the legacy path on 26): macOS does not mask app icons, so the
// tile is drawn into the image: Apple's grid on a 1024 canvas is an 824 x 824 continuous-corner
// rounded rectangle (radius 185.4) at 100,100, with a drop shadow. The squircle below is SwiftUI's
// RoundedRectangle(cornerRadius: 185.4, style: .continuous) on that rect; the shadow (black 25%,
// blur sigma 15, 8 down) was fitted to the shadow macOS 26 draws on its own icons (Preview, Notes,
// Finder rendered by NSWorkspace), so the app sits in the Dock like they do.
// Needs `sharp`, like the kit's script: `npm i sharp` in a scratch folder, run with NODE_PATH.
import { readFile, writeFile, mkdir } from 'node:fs/promises';
import { dirname, join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import { createRequire } from 'node:module';

const sharp = (() => {
  for (const base of [import.meta.url, pathToFileURL(resolve('package.json')).href, pathToFileURL(join(process.env.NODE_PATH ?? '.', 'x')).href]) {
    try { return createRequire(base)('sharp'); } catch {}
  }
  console.error('sharp not found: run `npm i sharp` in a scratch folder and set NODE_PATH to its node_modules');
  process.exit(1);
})();

const args = process.argv.slice(2);
const flag = (name, def = null) => { const i = args.indexOf(name); return i < 0 ? def : args.splice(i, 2)[1]; };
const root = resolve(dirname(new URL(import.meta.url).pathname), '..');
const glyphPath = flag('--glyph', join(root, 'scripts/glyph.svg'));
const smallPath = flag('--small', join(root, 'scripts/glyph-small.svg'));
const menuPath = flag('--menubar', join(root, 'scripts/glyph-menubar.svg'));
const TILE = flag('--tile', '#2063b0');
const out = {
  appiconset: flag('--appiconset'), logo: flag('--logo'), runtime: flag('--runtime'),
  marketing: flag('--marketing'), logoSvg: flag('--logo-svg'), menubar: flag('--menubar-out'), render: flag('--render'),
};
const renderSize = Number(flag('--size', '1024'));
const renderBg = flag('--bg');

// ---- Keylines: same numbers as build-icons.mjs (fractions of the visible tile T) ----
const KEYLINE = { circle: 0.64, square: 0.60, wide: 0.68, tall: 0.68 };
const SMALL_FILL = 0.76; // 16-48 px
const SMALL_MAX_PX = 48;

const CANVAS = 1024, BODY = 824, INSET = 100;
const SQUIRCLE = 'M924 512 L924 640.59 C924 722.19 924 763 910.11 806.92 C892.66 854.88 854.88 892.66 806.92 910.11 C763 924 722.19 924 640.59 924 L383.41 924 C301.81 924 261 924 217.08 910.11 C169.12 892.66 131.34 854.88 113.89 806.92 C100 763 100 722.19 100 640.59 L100 383.41 C100 301.81 100 261 113.89 217.08 C131.34 169.12 169.12 131.34 217.08 113.89 C261 100 301.81 100 383.41 100 L640.59 100 C722.19 100 763 100 806.92 113.89 C854.88 131.34 892.66 169.12 910.11 217.08 C924 261 924 301.81 924 383.41 Z';
const SHADOW = { opacity: 0.25, sigma: 15, dy: 8 };

const clean = (s) => s.replace(/<!--[\s\S]*?-->/g, '').replace(/<\?xml[^>]*>/, '').replace(/^\s*<svg[^>]*>/, '').replace(/<\/svg>\s*$/, '').trim();
const load = async (p) => clean(await readFile(p, 'utf8'));

async function inkBox(src) {
  const px = 2048, span = 256;
  const svg = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="-64 -64 ${span} ${span}" width="${px}" height="${px}">${src.replaceAll('currentColor', '#000')}</svg>`;
  const { data, info } = await sharp(Buffer.from(svg)).ensureAlpha().raw().toBuffer({ resolveWithObject: true });
  let x0 = px, y0 = px, x1 = -1, y1 = -1, ink = 0;
  for (let y = 0; y < px; y++) for (let x = 0; x < px; x++) {
    const a = data[(y * px + x) * info.channels + 3];
    if (a > 24) { ink += a / 255; if (x < x0) x0 = x; if (x > x1) x1 = x; if (y < y0) y0 = y; if (y > y1) y1 = y; }
  }
  if (x1 < 0) throw new Error('glyph has no visible ink');
  const u = span / px;
  return { x: x0 * u - 64, y: y0 * u - 64, w: (x1 - x0 + 1) * u, h: (y1 - y0 + 1) * u, inkArea: ink * u * u };
}
const shapeOf = (b) => (b.w / b.h >= 1.2 ? 'wide' : b.w / b.h <= 0.83 ? 'tall' : 'square');
function fit(box, T, fill, ox = 0, oy = 0) {
  const s = (fill * T) / Math.max(box.w, box.h);
  return `translate(${(ox + T / 2 - (box.x + box.w / 2) * s).toFixed(3)} ${(oy + T / 2 - (box.y + box.h / 2) * s).toFixed(3)}) scale(${s.toFixed(5)})`;
}

const big = { src: await load(glyphPath) }; big.box = await inkBox(big.src); big.fill = KEYLINE[shapeOf(big.box)];
const small = { src: await load(smallPath).catch(() => big.src) }; small.box = await inkBox(small.src); small.fill = SMALL_FILL;

// The macOS icon on its 1024 canvas, glyph fitted to T = the 824 body.
const macSvg = (g, { shadow = true, bg = null } = {}) =>
  `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${CANVAS} ${CANVAS}" width="${CANVAS}" height="${CANVAS}">` +
  (bg ? `<rect width="${CANVAS}" height="${CANVAS}" fill="${bg}"/>` : '') +
  (shadow ? `<defs><filter id="s" x="-20%" y="-20%" width="140%" height="140%"><feGaussianBlur stdDeviation="${SHADOW.sigma}"/></filter></defs>` +
    `<path d="${SQUIRCLE}" fill="#000" opacity="${SHADOW.opacity}" filter="url(#s)" transform="translate(0 ${SHADOW.dy})"/>` : '') +
  `<path d="${SQUIRCLE}" fill="${TILE}"/>` +
  `<g transform="${fit(g.box, BODY, g.fill, INSET, INSET)}">${g.src.replaceAll('currentColor', '#ffffff')}</g></svg>`;
const glyphFor = (px) => (px <= SMALL_MAX_PX ? small : big);
const macPng = (px, opts) => sharp(Buffer.from(macSvg(glyphFor(px), opts)), { density: 72 * Math.max(1, px / CANVAS) * 4 }).resize(px, px).png().toBuffer();

const write = async (p, data) => { await mkdir(dirname(p), { recursive: true }); await writeFile(p, data); console.log('wrote', p); };

if (out.appiconset) {
  const images = [];
  for (const pt of [16, 32, 128, 256, 512]) for (const scale of [1, 2]) {
    const name = `icon_${pt}x${pt}${scale === 2 ? '@2x' : ''}.png`;
    await write(join(out.appiconset, name), await macPng(pt * scale));
    images.push({ filename: name, idiom: 'mac', scale: `${scale}x`, size: `${pt}x${pt}` });
  }
  await write(join(out.appiconset, 'Contents.json'), JSON.stringify({ images, info: { author: 'xcode', version: 1 } }, null, 2) + '\n');
}
if (out.logo) await write(out.logo, await macPng(1024));
if (out.logoSvg) await write(out.logoSvg, macSvg(big) + '\n');
if (out.runtime) await write(out.runtime, await macPng(512));
if (out.marketing) {
  // Opaque, full bleed: the store applies its own shape. Same keyline on T = 1024.
  const svg = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 128 128" width="1024" height="1024"><rect width="128" height="128" fill="${TILE}"/><g transform="${fit(big.box, 128, big.fill)}">${big.src.replaceAll('currentColor', '#ffffff')}</g></svg>`;
  await write(out.marketing, await sharp(Buffer.from(svg)).resize(1024, 1024).flatten({ background: TILE }).jpeg({ quality: 95 }).toBuffer());
}
if (out.menubar) {
  // Template image: black on transparency, AppKit tints it. Drawn in an 18 x 18 pt box, no padding
  // around the glyph's own box beyond what glyph-menubar.svg sets (it is already sized for 18 pt).
  const src = await load(menuPath);
  const svg = (px) => `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 18 18" width="${px}" height="${px}">${src.replaceAll('currentColor', '#000000')}</svg>`;
  await write(join(out.menubar, 'LumeMenuBar.png'), await sharp(Buffer.from(svg(18)), { density: 72 * 8 }).resize(18, 18).png().withMetadata({ density: 72 }).toBuffer());
  await write(join(out.menubar, 'LumeMenuBar@2x.png'), await sharp(Buffer.from(svg(36)), { density: 72 * 8 }).resize(36, 36).png().withMetadata({ density: 144 }).toBuffer());
}
if (out.render) await write(out.render, await macPng(renderSize, { bg: renderBg }));

// ---- Report: the keyline numbers on T = 824 ----
for (const [name, g] of [['full', big], ['small', small]]) {
  const s = (g.fill * BODY) / Math.max(g.box.w, g.box.h);
  const w = (g.box.w * s) / BODY, h = (g.box.h * s) / BODY, ink = (g.box.inkArea * s * s) / (BODY * BODY);
  console.log(`${name} glyph (${shapeOf(g.box)}): ${(w * 100).toFixed(0)}% x ${(h * 100).toFixed(0)}% of the macOS tile, ink ${(ink * 100).toFixed(1)}%` +
    (name === 'full' && (ink < 0.08 || ink > 0.32) ? '  ! ink outside 8-32%' : ''));
}
