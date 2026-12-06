// Renders index.html to video frames with headless Chrome.
//
//   node render.mjs                     full video -> out/video.mp4, cue list -> out/cues.json
//   node render.mjs --stills 1,5.2,12   half-size PNG stills -> out/stills/
//   FPS=30 WORKERS=4 node render.mjs
//   PAGE=shot.html OUT=out/shot node render.mjs     another page, into another folder
import puppeteer from 'puppeteer-core';
import { spawn } from 'node:child_process';
import { mkdir, writeFile, rm } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const out = path.join(here, process.env.OUT || 'out');
const FPS = Number(process.env.FPS || 60);
const WORKERS = Number(process.env.WORKERS || 5);
const CHROME = process.env.CHROME || '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
const url = pathToFileURL(path.join(here, process.env.PAGE || 'index.html')).href + '#render';
const stillsAt = process.argv.includes('--stills') ? process.argv[process.argv.indexOf('--stills') + 1].split(',').map(Number) : null;

await mkdir(out, { recursive: true });
// One browser per page: tabs that share a browser are throttled while they are in the background.
const browsers = [];
async function openPage(scale = 1) {
  const browser = await puppeteer.launch({
    executablePath: CHROME, headless: true,
    args: ['--allow-file-access-from-files', '--force-color-profile=srgb', '--hide-scrollbars', '--font-render-hinting=none'],
  });
  browsers.push(browser);
  const page = await browser.newPage();
  page.on('pageerror', e => console.error('page error:', e.message));
  page.on('console', m => { if (m.type() === 'error') console.error('console:', m.text()); });
  await page.setViewport({ width: 1920, height: 1080, deviceScaleFactor: scale });
  await page.goto(url);
  await page.waitForFunction('window.MOSHOT', { timeout: 30000 });
  return page;
}

if (stillsAt) {
  const dir = path.join(out, 'stills');
  await rm(dir, { recursive: true, force: true });
  await mkdir(dir, { recursive: true });
  const page = await openPage(0.5);
  for (const t of stillsAt) {
    await page.evaluate(time => window.MOSHOT.seek(time), t);
    await page.screenshot({ path: path.join(dir, `t${t.toFixed(2).padStart(5, '0')}.png`) });
  }
  await Promise.all(browsers.map(b => b.close()));
  console.log(`wrote ${stillsAt.length} stills to ${dir}`);
  process.exit(0);
}

const probe = await openPage();
const { DUR, CUES, STRUCTURE } = await probe.evaluate(() => ({ DUR: window.MOSHOT.DUR, CUES: window.MOSHOT.CUES, STRUCTURE: window.MOSHOT.STRUCTURE }));
await writeFile(path.join(out, 'cues.json'), JSON.stringify({ duration: DUR, ...(STRUCTURE ? { structure: STRUCTURE } : {}), cues: CUES }, null, 1));

const total = Math.round(DUR * FPS);
const per = Math.ceil(total / WORKERS);
const started = Date.now();
let done = 0;

async function renderPart(index) {
  const first = index * per, last = Math.min(total, first + per);
  const file = path.join(out, `part${index}.mp4`);
  const ffmpeg = spawn('ffmpeg', ['-y', '-loglevel', 'error', '-f', 'image2pipe', '-framerate', String(FPS), '-c:v', 'png', '-i', '-',
    '-c:v', 'libx264', '-preset', 'medium', '-crf', '15', '-pix_fmt', 'yuv420p',
    '-color_primaries', 'bt709', '-color_trc', 'bt709', '-colorspace', 'bt709', '-movflags', '+faststart', file],
  { stdio: ['pipe', 'inherit', 'inherit'] });
  const closed = new Promise((resolve, reject) => ffmpeg.on('close', code => (code ? reject(new Error(`ffmpeg exited ${code}`)) : resolve())));
  const page = await openPage();
  for (let f = first; f < last; f++) {
    await page.evaluate(time => window.MOSHOT.seek(time), f / FPS);
    const png = await page.screenshot({ type: 'png', optimizeForSpeed: true });
    if (!ffmpeg.stdin.write(png)) await new Promise(r => ffmpeg.stdin.once('drain', r));
    if (++done % 300 === 0) console.log(`${done}/${total} frames, ${((Date.now() - started) / 1000).toFixed(0)} s`);
  }
  ffmpeg.stdin.end();
  await closed;
  return file;
}

const parts = await Promise.all(Array.from({ length: WORKERS }, (_, i) => renderPart(i)));
await Promise.all(browsers.map(b => b.close()));

const list = path.join(out, 'parts.txt');
await writeFile(list, parts.map(p => `file '${p}'`).join('\n'));
await new Promise((resolve, reject) => spawn('ffmpeg', ['-y', '-loglevel', 'error', '-f', 'concat', '-safe', '0', '-i', list, '-c', 'copy',
  '-movflags', '+faststart', path.join(out, 'video.mp4')], { stdio: 'inherit' })
  .on('close', code => (code ? reject(new Error(`concat exited ${code}`)) : resolve())));
await Promise.all([...parts, list].map(p => rm(p)));
console.log(`video: ${path.join(out, 'video.mp4')} (${total} frames at ${FPS} fps, ${((Date.now() - started) / 1000).toFixed(0)} s)`);
process.exit(0);
