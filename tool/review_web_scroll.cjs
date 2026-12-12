// Expects a served release build of tool/scrum_preview.dart with REVIEW_DENSE.
const { chromium } = require('playwright-core');

async function main() {
  const browser = await chromium.launch({
    executablePath: process.env.CHROMIUM_PATH ?? '/usr/bin/chromium',
  });
  const result = [];
  try {
    const page = await browser.newPage({
      viewport: { width: 390, height: 844 },
      deviceScaleFactor: 1,
      isMobile: true,
      hasTouch: true,
    });
    const input = await page.context().newCDPSession(page);
    await page.goto(process.argv[2] ?? 'http://127.0.0.1:8765/');
    for (const [label, name, x, y, dx, dy] of [
      ['کارها', 'tasks', 230, 460, 0, -235],
      ['تقویم', 'calendar', 220, 485, 0, -200],
      ['عادت‌ها', 'habits-vertical', 225, 455, 0, -220],
      ['عادت‌ها', 'habits-horizontal', 104, 190, 92, 0],
    ]) {
      const tab = page.getByRole('button', { name: label, exact: true }).first();
      await tab.waitFor({ timeout: 20000 });
      const rect = await tab.boundingBox();
      await page.touchscreen.tap(rect.x + rect.width / 2, rect.y + rect.height / 2);
      await page.waitForTimeout(600);
      // The second habits workload starts on the same initial vertical rows.
      for (let round = 0; round < 8; round++) {
        const direction = round % 2 === 0 ? 1 : -1;
        const startX = direction === 1 ? x : x + dx;
        const startY = direction === 1 ? y : y + dy;
        const before = round === 0 ? await page.screenshot() : null;
        await page.evaluate(() => {
          const samples = [];
          window.scrollReviewFrames = samples;
          let previous = performance.now();
          const start = previous;
          function frame() {
            const now = performance.now();
            samples.push(now - previous);
            previous = now;
            if (now - start < 800) requestAnimationFrame(frame);
          }
          requestAnimationFrame(frame);
        });
        await input.send('Input.synthesizeScrollGesture', {
          x: startX,
          y: startY,
          xDistance: dx * direction,
          yDistance: dy * direction,
          speed: Math.round(Math.abs(dx || dy) / 0.36),
          preventFling: true,
          gestureSourceType: 'touch',
        });
        await page.waitForTimeout(500);
        if (before && before.equals(await page.screenshot())) {
          throw new Error(`The first gesture did not move ${name}`);
        }
        const frames = await page.evaluate(() => window.scrollReviewFrames);
        if (!frames.length) throw new Error(`No frames recorded for ${name}`);
        if (round >= 2) {
          result.push({
            surface: name,
            frameCount: frames.length,
            slowFrames: frames.filter((frame) => frame > 34).length,
            maxFrameGapMs: Math.max(...frames),
          });
        }
      }
    }
    console.log(JSON.stringify(result, null, 2));
  } finally {
    await browser.close();
  }
}

main().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
