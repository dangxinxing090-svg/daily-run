const fs = require('fs');
const path = require('path');
const { chromium } = require('playwright');

const dir = __dirname;
const root = path.resolve(dir, '..');
const markup = fs.readFileSync(path.join(dir, 'v21-markup.js'), 'utf8');
const base = fs.readFileSync(path.join(dir, 'v21-base.css'), 'utf8');

const DIRS = [
  { key: 'a', name: 'A 计时牌', fonts: [
      ['Barlow Condensed', 500, 'BarlowCondensed-500.ttf'],
      ['Barlow Condensed', 600, 'BarlowCondensed-600.ttf'],
      ['Barlow Condensed', 700, 'BarlowCondensed-700.ttf'],
  ]},
  { key: 'b', name: 'B 杂志编辑', fonts: [
      ['Instrument Serif', 400, 'InstrumentSerif-400.ttf'],
      ['Instrument Serif', 400, 'InstrumentSerif-400i.ttf', 'italic'],
  ]},
  { key: 'c', name: 'C 仪表读数', fonts: [
      ['Big Shoulders Display', 600, 'BigShoulders-600.ttf'],
      ['Big Shoulders Display', 800, 'BigShoulders-800.ttf'],
      ['JetBrains Mono', 500, 'JetBrainsMono-500.ttf'],
  ]},
];

function fontFaces(fonts) {
  return fonts.map(([family, weight, file, style]) => {
    const b64 = fs.readFileSync(path.join(dir, 'fonts3', file)).toString('base64');
    return `@font-face{font-family:'${family}';font-weight:${weight};font-style:${style || 'normal'};src:url(data:font/ttf;base64,${b64}) format('truetype');}`;
  }).join('\n');
}

function buildHtml(d) {
  const css = fontFaces(d.fonts) + base +
    fs.readFileSync(path.join(dir, `v21-dir-${d.key}.css`), 'utf8');
  const runner = 'file://' + path.join(dir, 'assets', 'runner-white.png');
  const body = `<script>
${markup.replace(/RUNNER/g, runner)}
const NAMES = ${JSON.stringify(d.name)};
document.write('<div class="phone dir-${d.key}">' + todayScreen() + '</div>');
document.write('<div class="phone dir-${d.key}">' + liveScreen() + '</div>');
document.write('<div class="phone dir-${d.key}">' + historyScreen() + '</div>');
</script>`;
  return `<!DOCTYPE html><html lang="zh-CN"><head><meta charset="utf-8"><style>${css}</style></head><body>${body}</body></html>`;
}

(async () => {
  const browser = await chromium.launch({ headless: true, args: ['--no-sandbox'] });
  for (const d of DIRS) {
    const html = path.join(root, `v21-dir-${d.key}.html`);
    fs.writeFileSync(html, buildHtml(d));
    const page = await browser.newPage({
      viewport: { width: 1290, height: 924 },
      deviceScaleFactor: 2,
    });
    const errors = [];
    page.on('pageerror', e => errors.push(e.message));
    await page.goto('file://' + html, { waitUntil: 'load', timeout: 45000 });
    await page.evaluate(() => document.fonts.ready);
    await page.waitForTimeout(900);
    const out = path.join(root, `v21-dir-${d.key}.png`);
    await page.screenshot({ path: out });
    console.log('SHOT', out, 'errors:', errors.length, errors.slice(0, 2).join(' | '));
    await page.close();
  }
  await browser.close();
})();
