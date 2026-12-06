// Renders the cover images from cover.html: out/cover-4x3.png (1600×1200 @2x) and out/cover-3x4.png.
// `node cover.mjs long` renders cover-long.html to out/cover-long-4x3.png and out/cover-long-3x4.png;
// run `node slides.mjs long` first, which captures the frames that cover shows.
import puppeteer from 'puppeteer-core';
import { mkdir } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const out = path.join(here, 'out');
const CHROME = process.env.CHROME || '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
const SCALE = Number(process.env.SCALE || 2);
const NAME = process.argv[2] === 'long' ? 'cover-long' : 'cover';
const SIZES = { '4x3': [1600, 1200], '3x4': [1200, 1600] };

await mkdir(out, { recursive: true });
const browser = await puppeteer.launch({
  executablePath: CHROME, headless: true,
  args: ['--allow-file-access-from-files', '--force-color-profile=srgb', '--hide-scrollbars'],
});
for (const [ratio, [width, height]] of Object.entries(SIZES)) {
  const page = await browser.newPage();
  await page.setViewport({ width, height, deviceScaleFactor: SCALE });
  await page.goto(`${pathToFileURL(path.join(here, `${NAME}.html`)).href}?r=${ratio}`);
  await page.waitForFunction('window.READY', { timeout: 30000 });
  const file = path.join(out, `${NAME}-${ratio}.png`);
  await page.screenshot({ path: file });
  await page.close();
  console.log(`${file}  ${width * SCALE}×${height * SCALE}`);
}
await browser.close();
process.exit(0);
