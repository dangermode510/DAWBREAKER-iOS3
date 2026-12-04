// Draws render.py's pages to PNG with the preinstalled Chromium. Usage: node shot.js <dir>
const { chromium } = require('playwright');
(async () => {
  const d = process.argv[2];
  const b = await chromium.launch();
  const page = await b.newPage({ deviceScaleFactor: 2 });
  for (const name of ['level', 'sample', 'lissajous']) {
    await page.goto('file://' + d + '/' + name + '.html');
    await page.locator('svg').screenshot({ path: d + '/' + name + '.png' });
  }
  await b.close();
})();
