const { chromium } = require('playwright');
const path = require('path');

const OUT = '/Users/gaozhenzhen/Desktop/每日跑步/design-demos';
const URL = 'http://127.0.0.1:8899/index.html';

(async () => {
  const browser = await chromium.launch({ headless: true, args: ['--no-sandbox'] });
  const page = await browser.newPage({
    viewport: { width: 390, height: 844 },
    deviceScaleFactor: 3,
    isMobile: true,
    hasTouch: true,
  });
  const errors = [];
  page.on('pageerror', e => errors.push(e.message));
  page.on('console', m => { if (m.type() === 'error') errors.push(m.text()); });

  await page.addInitScript(() => {
    window.__long = [];
    try {
      new PerformanceObserver(list => {
        for (const e of list.getEntries()) window.__long.push(Math.round(e.duration));
      }).observe({ entryTypes: ['longtask'] });
    } catch (_) {}
  });

  await page.goto(URL, { waitUntil: 'load', timeout: 60000 });
  await page.waitForSelector('flutter-view', { timeout: 60000 });
  await page.waitForTimeout(4000);
  await page.screenshot({ path: path.join(OUT, 'v19-today.png') });

  // 开跑
  await page.mouse.click(195, 425);
  await page.waitForTimeout(5000);
  await page.screenshot({ path: path.join(OUT, 'v19-live.png') });

  // 结束
  await page.mouse.click(285, 757);
  await page.waitForTimeout(2200);
  await page.screenshot({ path: path.join(OUT, 'v19-result.png') });

  // 关闭弹窗
  await page.keyboard.press('Escape');
  await page.waitForTimeout(600);

  // 切到记录页，统计切换期间的 long task
  await page.evaluate(() => { window.__long = []; window.__t = performance.now(); });
  await page.mouse.click(328, 818);
  await page.waitForTimeout(700);
  const longTasks = await page.evaluate(() => ({ long: window.__long, dt: Math.round(performance.now() - window.__t) }));
  await page.screenshot({ path: path.join(OUT, 'v19-history.png') });
  console.log('switch long tasks', JSON.stringify(longTasks));

  console.log('errors', errors.length, errors.slice(0, 5).join(' | '));
  await browser.close();
})();
