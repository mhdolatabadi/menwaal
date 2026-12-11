// Expects a served release build of tool/scrum_preview.dart.
const { chromium } = require('playwright-core');

async function main() {
  const url = process.argv[2] ?? 'http://127.0.0.1:8765/';
  const browser = await chromium.launch({
    executablePath: process.env.CHROMIUM_PATH ?? '/usr/bin/chromium',
  });
  const samples = [];
  try {
    for (const width of [390, 1440]) {
      const touch = width === 390;
      const page = await browser.newPage({
        viewport: { width, height: touch ? 844 : 900 },
        deviceScaleFactor: 1,
        hasTouch: touch,
        isMobile: touch,
      });
      const tabs = ['تقویم', 'عادت‌ها', 'کارها'];
      await page.goto(url);
      for (let round = 0; round < 4; round++) {
        for (const destination of tabs) {
          const tab = page.getByRole('button', { name: destination, exact: true }).first();
          await tab.waitFor({ timeout: 15000 });
          const bounds = await tab.boundingBox();
          if (!bounds) throw new Error(`No bounds for ${destination} at ${width}px`);
          const x = bounds.x + bounds.width / 2;
          const y = bounds.y + bounds.height / 2;
          await page.evaluate(() => {
            window.reviewFrames = [];
            window.addEventListener('pointerup', () => {
              const start = performance.now();
              let previous = start;
              function frame() {
                const now = performance.now();
                window.reviewFrames.push(now - previous);
                previous = now;
                if (now - start < 450) requestAnimationFrame(frame);
              }
              requestAnimationFrame(frame);
            }, { once: true, capture: true });
          });
          await (touch ? page.touchscreen.tap(x, y) : page.mouse.click(x, y));
          await page.waitForTimeout(600);
          const frames = await page.evaluate(() => window.reviewFrames);
          if (!frames.length) throw new Error(`No frames recorded for ${destination}`);
          if (round > 0) {
            samples.push({
              width, destination, round,
              firstFrameMs: frames[0],
              maxFrameGapMs: Math.max(...frames),
              gapsOver34ms: frames.filter((frame) => frame > 34).length,
            });
          }
        }
      }
      await page.close();
    }
    console.log(JSON.stringify(samples, null, 2));
  } finally {
    await browser.close();
  }
}

main().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
