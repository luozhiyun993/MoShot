// Renders the 3:4 introduction images: out/slides/moshot-1.jpg … (2160×2880).
// First it captures the demo frames they show from full.html, then it renders slides.html.
// `node slides.mjs long` renders the set for scrolling screenshots and text recognition
// instead, from long.html, to out/slides-long/moshot-long-1.jpg …
// Add `--xhs` for the Xiaohongshu version (no repository address): it goes to out/slides-xhs/
// or out/slides-long-xhs/, with the words on the images in text.txt so they can be checked.
import puppeteer from 'puppeteer-core';
import { mkdir, writeFile } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const args = process.argv.slice(2);
const LONG = args.includes('long'), XHS = args.includes('--xhs');
const frames = path.join(here, 'out', LONG ? 'slides-long' : 'slides', 'frames');
const out = path.join(here, 'out', (LONG ? 'slides-long' : 'slides') + (XHS ? '-xhs' : ''));
const CHROME = process.env.CHROME || '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
// Moments of full.html (seconds). The recording demo starts at 40 s.
const FRAMES = LONG
  ? { scroll: 17.2, whole: 22.2, words: 28.75, panel: 31.8, paste: 38.6 }
  : { snap: 12.7, annotate: 23.95, chat: 30.2, pin: 39.3, record: 52.6, formats: 59.4, share: 70.2 };

await mkdir(frames, { recursive: true });
await mkdir(out, { recursive: true });
const browser = await puppeteer.launch({
  executablePath: CHROME, headless: true,
  args: ['--allow-file-access-from-files', '--force-color-profile=srgb', '--hide-scrollbars', '--font-render-hinting=none'],
});

const video = await browser.newPage();
video.on('pageerror', e => console.error('page error:', e.message));
await video.setViewport({ width: 1920, height: 1080, deviceScaleFactor: 2 });
await video.goto(pathToFileURL(path.join(here, LONG ? 'long.html' : 'full.html')).href + '#render');
await video.waitForFunction('window.MOSHOT', { timeout: 30000 });
for (const [name, t] of Object.entries(FRAMES)) {
  await video.evaluate(time => window.MOSHOT.seek(time), t);
  await video.screenshot({ path: path.join(frames, `${name}.png`), clip: { x: 192, y: 168, width: 1536, height: 864 } });
}
await video.close();

const page = await browser.newPage();
page.on('pageerror', e => console.error('page error:', e.message));
await page.setViewport({ width: 1080, height: 1440, deviceScaleFactor: 2 });
let count = 1;
const words = [];
for (let n = 1; n <= count; n++) {
  await page.goto(`${pathToFileURL(path.join(here, 'slides.html')).href}?n=${n}${LONG ? '&set=long' : ''}${XHS ? '&xhs=1' : ''}`);
  await page.waitForFunction('window.READY', { timeout: 30000 });
  count = await page.evaluate(() => window.COUNT);
  words.push(`[${n}]\n${await page.evaluate(() => window.TEXT)}`);
  const file = path.join(out, `moshot-${LONG ? 'long-' : ''}${n}.jpg`);
  await page.screenshot({ path: file, type: 'jpeg', quality: 93 });
  console.log(file);
}
if (XHS) await writeFile(path.join(out, 'text.txt'), words.join('\n\n') + '\n');
await browser.close();
process.exit(0);
