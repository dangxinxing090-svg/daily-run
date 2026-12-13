const fs = require('fs');
const path = require('path');
const { chromium } = require('playwright');

const dir = __dirname;
const root = path.resolve(dir, '..');
const markup = fs.readFileSync(path.join(dir, 'v22-markup.js'), 'utf8');
const base = fs.readFileSync(path.join(dir, 'v22-base.css'), 'utf8');

const DIRS = [
  { key: 'd', name: 'D 湖蓝色场', track: '#0d74ce', fonts: [
      ['Outfit', 500, 'Outfit-500.ttf', 'fonts4'],
      ['Outfit', 600, 'Outfit-600.ttf', 'fonts4'],
      ['Outfit', 700, 'Outfit-700.ttf', 'fonts4'],
  ]},
  { key: 'e', name: 'E 暖橙日出', track: '#0d74ce', fonts: [
      ['Nunito', 600, 'Nunito-600.ttf', 'fonts4'],
      ['Nunito', 700, 'Nunito-700.ttf', 'fonts4'],
      ['Nunito', 800, 'Nunito-800.ttf', 'fonts4'],
  ]},
  { key: 'f', name: 'F 青瓷晨雾', track: '#0d74ce', fonts: [
      ['Outfit', 500, 'Outfit-500.ttf', 'fonts4'],
      ['Outfit', 600, 'Outfit-600.ttf', 'fonts4'],
      ['Outfit', 700, 'Outfit-700.ttf', 'fonts4'],
  ]},
];

function fontFaces(fonts) {
  return fonts.map(([family, weight, file, sub]) => {
    const b64 = fs.readFileSync(path.join(dir, sub, file)).toString('base64');
    return `@font-face{font-family:'${family}';font-weight:${weight};font-style:normal;src:url(data:font/ttf;base64,${b64}) format('truetype');}`;
  }).join('\n');
}

function buildHtml(d) {
  const css = fontFaces(d.fonts) + base +
    fs.readFileSync(path.join(dir, `v22-dir-${d.key}.css`), 'utf8');
  const runner = 'file://' + path.join(dir, 'assets', 'runner-white.png');
  const body = `<script>
${markup.replace(/RUNNER/g, runner).replace(/TRACKCOLOR/g, d.track)}
document.write('<div class="phone dir-${d.key}">' + todayScreen() + '</div>');
document.write('<div class="phone dir-${d.key}">' + liveScreen() + '</div>');
document.write('<div class="phone dir-${d.key}">' + historyScreen() + '</div>');
</script>`;
  return `<!DOCTYPE html><html lang="zh-CN"><head><meta charset="utf-8"><style>${css}</style></head><body>${body}</body></html>`;
}

(async () => {
  const browser = await chromium.launch({ headless: true, args: ['--no-sandbox'] });
  for (const d of DIRS) {
    const html = path.join(root, `v22-dir-${d.key}.html`);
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
    const out = path.join(root, `v22-dir-${d.key}.png`);
    await page.screenshot({ path: out });
    console.log('SHOT', out, 'errors:', errors.length, errors.slice(0, 2).join(' | '));
    await page.close();
  }
  await browser.close();
})();
