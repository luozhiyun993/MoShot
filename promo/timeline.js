// Builds one paused GSAP timeline for the whole video. Everything on screen is a function of
// the timeline time, so the renderer can ask for any frame with MOSHOT.seek(t).
(async () => {
  const $ = (s, r = document) => r.querySelector(s);
  const $$ = (s, r = document) => [...r.querySelectorAll(s)];
  const clamp = (v, a = 0, b = 1) => Math.min(b, Math.max(a, v));
  const seg = (t, a, b) => clamp((t - a) / (b - a));
  const EASE = { io: gsap.parseEase('power2.inOut'), out: gsap.parseEase('power3.out'), lin: t => t };

  const DUR = 52;
  const CUES = [];
  const cue = (t, type, gain = 1) => CUES.push({ t: Math.round(t * 1000) / 1000, type, gain });
  const ticks = [];

  // Keyframe interpolation for values that are easier to describe as a path than as tweens.
  function kf(t, frames) {
    if (t <= frames[0][0]) return frames[0][1];
    for (let i = 1; i < frames.length; i++) {
      if (t <= frames[i][0]) {
        const [t0, v0] = frames[i - 1], [t1, v1, e] = frames[i];
        const k = EASE[e || 'io']((t - t0) / (t1 - t0));
        return v0.map((a, j) => a + (v1[j] - a) * k);
      }
    }
    return frames[frames.length - 1][1];
  }

  await Promise.all([
    document.fonts.load('700 40px "SF Rounded"'), document.fonts.load('500 40px "SF Mono X"'),
    document.fonts.load('700 40px "Yuanti SC"'), document.fonts.load('500 40px "PingFang SC"'),
    ...$$('img').map(i => i.decode().catch(() => {})),
  ]);
  await document.fonts.ready;

  // ---------- recorded clip instances ----------
  const main = KB.make({ framed: false, cursor: false });
  $('#main-rec').append(main.el);
  const mini = (slot, width, dx = 0) => {
    const k = KB.make();
    k.el.style.position = 'absolute';
    k.el.style.transform = `translate(${dx}px,0) scale(${width / KB.W})`;
    $(slot).prepend(k.el);
    return k;
  };
  const preview = mini('#preview-slot', 320, 16);
  const bubble = mini('#bubble-slot', 340);
  const ghost = mini('#ghost', 176);

  // ---------- timing (seconds; 120 BPM, so a beat is 0.5 s and a bar is 2 s) ----------
  const T = {
    logo: 4, demo: 8, keyA: 9.0, keyB: 9.25, keyC: 9.5, select: 10.5, dragA: 11.3, dragB: 12.7, toolbar: 12.9,
    start: 15.5, count: 16, rec: 17.5, clipA: 17.8, clipLen: 5, stop: 23.5,
    card: 24, ready: 25, mp4: 26.2, mp4Ready: 27, gif: 28.2, copy: 29.6,
    share: 32, grab: 33.6, dragOutA: 33.75, dragOutB: 35.0, drop: 35.2, typing: 36.6, reply: 37.5,
    feat: 40, cta: 46, typeA: 48.0, typeB: 49.4,
  };
  const SEL = { x: 212, y: 70, w: KB.W, h: KB.H };

  // ---------- measure click targets (before any tween changes a transform) ----------
  const desk = $('#desk');
  const center = el => {
    const r = el.getBoundingClientRect(), d = desk.getBoundingClientRect();
    return [r.left + r.width / 2 - d.left, r.top + r.height / 2 - d.top];
  };
  $('.cb-count').style.display = 'none';
  $('#btn-cancel-export').style.display = 'none';
  $('#card-progress').style.display = 'none';
  const P = {
    start: center($('#btn-start')), stop: center($('#btn-stop')), mp4: center($('#seg-mp4')),
    gif: center($('#seg-gif')), copy: center($('#btn-copy')), preview: center($('#preview-slot')),
  };
  const DROP = [608, 440];
  const clipStart = KB.cursorAt(0).map((v, i) => v + (i ? SEL.y : SEL.x));
  const clipEnd = KB.cursorAt(1).map((v, i) => v + (i ? SEL.y : SEL.x));

  const tl = gsap.timeline({ paused: true });
  gsap.set(['#sel', '#rec-border', '#countdown', '#toolbar', '#ctrlbar', '#card', '#chat', '#cursor', '.key',
    '#chip', '#msg-gif', '#msg-typing', '#msg-a', '.si-rec', '#ghost', '.fmt-tile'], { autoAlpha: 0 });

  // ---------- backdrop ----------
  const doodles = $$('.dd');
  ticks.push(t => doodles.forEach((d, i) => {
    d.style.transform = `translate(${Math.sin(t * 0.7 + i * 1.7) * 7}px,${Math.cos(t * 0.55 + i * 2.3) * 7}px)`;
  }));
  tl.to('#doodles', { opacity: 0, duration: 0.3 }, 7.6).to('#doodles', { opacity: 0.75, duration: 0.5 }, T.cta);

  // ---------- 1. hook ----------
  tl.set('#hook', { autoAlpha: 1 }, 0);
  const lines = $$('.hook-line');
  lines.forEach((ln, i) => {
    const t = i * 1.0;
    tl.from($('.q', ln), { duration: 0.4, scale: 0.4, opacity: 0, y: 50, ease: 'back.out(2.2)', transformOrigin: '0% 85%' }, t);
    tl.from($('.a', ln), { duration: 0.35, x: -50, opacity: 0, ease: 'power3.out' }, t + 0.38);
    cue(t, 'hit', 1 + i * 0.1);
    tl.to($('.strike path', ln), { strokeDashoffset: 0, duration: 0.26, ease: 'power2.out' }, 3.0 + i * 0.14);
    cue(3.0 + i * 0.14, 'scratch');
  });
  tl.to(lines, { x: -220, opacity: 0, duration: 0.3, stagger: 0.05, ease: 'power2.in' }, 3.62);
  cue(3.62, 'whoosh');
  tl.set('#hook', { autoAlpha: 0 }, T.logo);

  // ---------- 2. logo ----------
  tl.set('#logo', { autoAlpha: 1 }, T.logo);
  tl.from('.logo-icon', { duration: 0.7, scale: 0, rotation: -28, ease: 'back.out(1.7)' }, T.logo);
  cue(T.logo, 'pop', 1.3);
  tl.from('.wordmark span', { duration: 0.5, y: 100, opacity: 0, stagger: 0.05, ease: 'back.out(2)' }, T.logo + 0.3);
  tl.from('.tagline', { duration: 0.45, y: 34, opacity: 0, ease: 'power3.out' }, T.logo + 1.1);
  tl.to('.underline path', { strokeDashoffset: 0, duration: 0.45, ease: 'power2.out' }, T.logo + 1.5);
  cue(T.logo + 1.5, 'scratch');
  tl.from('.logo-sub', { duration: 0.5, y: 24, opacity: 0, ease: 'power3.out' }, T.logo + 2.0);
  tl.to('.logo-icon', { rotation: 4, y: -10, duration: 2.6, ease: 'sine.inOut' }, T.logo + 0.8);
  tl.to('#logo', { duration: 0.4, scale: 0.9, opacity: 0, y: -70, ease: 'power2.in' }, T.demo - 0.45);
  cue(T.demo - 0.5, 'whoosh');
  tl.set('#logo', { autoAlpha: 0 }, T.demo);

  // ---------- 3–7. demo ----------
  tl.set('#demo', { autoAlpha: 1 }, T.demo - 0.05);
  tl.from('#frame', { duration: 0.75, y: 1000, ease: 'power3.out' }, T.demo - 0.05);

  function header(num, title, sub, t0, t1) {
    const el = document.createElement('div');
    el.className = 'hdr';
    el.innerHTML = `<div class="num h">${num}</div><div><div class="ttl h">${title}</div><div class="sub">${sub}</div></div>`;
    $('#headers').append(el);
    gsap.set(el, { autoAlpha: 0 });
    tl.fromTo(el, { autoAlpha: 0, y: 34 }, { autoAlpha: 1, y: 0, duration: 0.4, ease: 'power3.out' }, t0);
    tl.to(el, { autoAlpha: 0, y: -26, duration: 0.24, ease: 'power2.in' }, t1 - 0.26);
  }
  header(1, '按下 ⌃⌘R', '像截图一样，随时唤起', T.demo + 0.25, T.select);
  header(2, '框选要录的区域', '拖拽框选 · 单击选窗口 · 空格选全屏', T.select, T.count - 0.1);
  header(3, '开始录制', '再按一次 ⌃⌘R，或者点「停止」，录制就结束', T.count - 0.1, T.card - 0.1);
  header(4, 'GIF 还是 MP4，录完再定', '每次录制保留一份母带，两种格式随时切换，不用重录', T.card - 0.1, T.share - 0.1);
  header(5, '拖进聊天，直接发出去', '把预览图拖进聊天窗口；也可以点「复制」再粘贴', T.share - 0.1, T.feat - 0.35);

  // key caps
  const PRESSED = '0 0 0 2px rgba(45,50,80,.16), 0 4px 0 #C9CCDA, 0 10px 16px rgba(30,40,70,.3)';
  tl.fromTo('.key', { autoAlpha: 0, y: 90, scale: 0.8 },
    { autoAlpha: 1, y: 0, scale: 1, duration: 0.4, stagger: 0.07, ease: 'back.out(1.8)' }, T.demo + 0.35);
  $$('.key').forEach((k, i) => {
    const t = [T.keyA, T.keyB, T.keyC][i];
    tl.to(k, { y: 12, boxShadow: PRESSED, duration: 0.07, ease: 'power2.out' }, t);
    cue(t, 'key', i === 2 ? 1.3 : 1);
  });
  tl.to('.key', { color: '#E7756A', duration: 0.1 }, T.keyC);
  tl.to('#sel', { autoAlpha: 1, duration: 0.3 }, T.keyC);
  tl.to('.key', { autoAlpha: 0, scale: 0.7, y: -40, duration: 0.3, stagger: 0.04, ease: 'power2.in' }, T.keyC + 0.5);

  // selection
  const sel = $('#sel'), selSize = $('#sel-size'), handles = $$('.hd');
  ticks.push(t => {
    const e = EASE.io(seg(t, T.dragA, T.dragB));
    const w = SEL.w * e, h = SEL.h * e;
    sel.style.width = w + 'px';
    sel.style.height = h + 'px';
    sel.style.setProperty('--o', e > 0 ? 1 : 0);
    selSize.textContent = `${Math.round(w)} × ${Math.round(h)}`;
    selSize.style.opacity = e > 0.03 ? 1 : 0;
    const ho = t >= T.dragB + 0.08 ? 1 : 0;
    handles.forEach(hd => { hd.style.opacity = ho; });
  });
  cue(T.dragA, 'click');
  cue(T.dragB, 'click', 0.8);
  tl.fromTo('#toolbar', { autoAlpha: 0, y: 18, scale: 0.9 },
    { autoAlpha: 1, y: 0, scale: 1, duration: 0.35, ease: 'back.out(2)', transformOrigin: '50% 0%' }, T.toolbar);
  cue(T.toolbar, 'pop');
  tl.to('#btn-start', { scale: 0.92, duration: 0.07, yoyo: true, repeat: 1 }, T.start - 0.03);
  tl.to(['#toolbar', '#sel'], { autoAlpha: 0, duration: 0.16 }, T.start + 0.08);

  // countdown and recording
  tl.to('#rec-border', { autoAlpha: 1, duration: 0.15 }, T.start + 0.2);
  tl.fromTo('#ctrlbar', { autoAlpha: 0, y: 12 }, { autoAlpha: 1, y: 0, duration: 0.25, ease: 'power3.out' }, T.start + 0.22);
  tl.set('#countdown', { autoAlpha: 1 }, T.count);
  [0, 1, 2].forEach(i => {
    tl.fromTo('#countdown span', { scale: 1.6, opacity: 0.1 }, { scale: 1, opacity: 1, duration: 0.24, ease: 'power3.out' }, T.count + i * 0.5);
    cue(T.count + i * 0.5, 'tick');
  });
  tl.set('#countdown', { autoAlpha: 0 }, T.rec);
  tl.set('.si-rec', { autoAlpha: 1 }, T.rec).set('.si-idle', { autoAlpha: 0 }, T.rec);
  tl.fromTo('#rec-border', { boxShadow: '0 0 0 0px rgba(255,59,48,.55)' },
    { boxShadow: '0 0 0 26px rgba(255,59,48,0)', duration: 0.7, ease: 'power2.out' }, T.rec);
  cue(T.rec, 'go');
  const countNum = $('#countdown span'), timer = $('#timer'), recDot = $('.rec-dot');
  const cbCount = $('.cb-count'), cbRec = $('.cb-rec');
  ticks.push(t => {
    countNum.textContent = String(clamp(3 - Math.floor((t - T.count) / 0.5), 1, 3));
    const recording = t >= T.rec;
    cbCount.style.display = recording ? 'none' : 'flex';
    cbRec.style.display = recording ? 'flex' : 'none';
    const s = clamp(Math.floor(t - T.rec), 0, 59);
    timer.textContent = `00:${String(s).padStart(2, '0')}`;
    recDot.style.opacity = 0.35 + 0.65 * (Math.cos((t - T.rec) * Math.PI * 2) + 1) / 2;
    main.update(seg(t, T.clipA, T.clipA + T.clipLen));
  });
  cue(T.clipA + T.clipLen * 0.18, 'click', 0.8);
  cue(T.clipA + T.clipLen * 0.63, 'click', 0.7);
  cue(T.clipA + T.clipLen * 0.65, 'ding', 0.6);
  tl.to('#btn-stop', { scale: 0.92, duration: 0.07, yoyo: true, repeat: 1 }, T.stop - 0.03);
  tl.to(['#rec-border', '#ctrlbar'], { autoAlpha: 0, duration: 0.15 }, T.stop + 0.08);
  tl.set('.si-rec', { autoAlpha: 0 }, T.stop + 0.08).set('.si-idle', { autoAlpha: 1 }, T.stop + 0.08);

  // result card
  tl.fromTo('#card', { autoAlpha: 0, y: 70, scale: 0.88 },
    { autoAlpha: 1, y: 0, scale: 1, duration: 0.5, ease: 'back.out(1.6)', transformOrigin: '100% 100%' }, T.card);
  cue(T.card, 'pop', 1.2);
  const cardStatus = $('#card-status'), cardDetail = $('#card-detail'), cardProgress = $('#card-progress');
  const cardBar = $('#card-progress i'), cardCheck = $('#card-check');
  const segGif = $('#seg-gif'), segMp4 = $('#seg-mp4');
  const readyButtons = [$('#btn-copy'), $('#btn-save'), $('#btn-folder')], cancelButton = $('#btn-cancel-export');
  const GIF_DETAIL = 'GIF · 720 × 427 · 5秒 · 486 KB', MP4_DETAIL = 'MP4 · 1112 × 660 · 5秒 · 204 KB';
  ticks.push(t => {
    const mp4 = t >= T.mp4 && t < T.gif;
    const exporting = t < T.ready ? seg(t, T.card + 0.25, T.ready - 0.05)
      : (t >= T.mp4 && t < T.mp4Ready ? seg(t, T.mp4 + 0.05, T.mp4Ready - 0.05) : -1);
    segGif.className = mp4 ? '' : 'on';
    segMp4.className = mp4 ? 'on' : '';
    const busy = exporting >= 0;
    cardProgress.style.display = busy ? 'block' : 'none';
    cardDetail.style.display = busy ? 'none' : 'block';
    cardCheck.style.display = busy ? 'none' : 'block';
    cancelButton.style.display = busy ? 'flex' : 'none';
    readyButtons.forEach(b => { b.style.display = busy ? 'none' : 'flex'; });
    cardBar.style.width = (busy ? exporting * 100 : 0) + '%';
    cardStatus.textContent = busy ? (mp4 ? '正在生成视频…' : '正在生成 GIF…')
      : (t >= T.copy ? '已复制，按 ⌘V 粘贴' : '已生成，点复制或直接拖走');
    cardDetail.textContent = mp4 ? MP4_DETAIL : GIF_DETAIL;
    const loop = t >= T.ready ? ((t - T.ready) / 3.6) % 1 : 0;
    preview.update(loop);
    bubble.update(loop);
    ghost.update(loop);
  });
  [T.ready, T.mp4Ready].forEach(t => {
    tl.fromTo('#card-check', { scale: 0 }, { scale: 1, duration: 0.3, ease: 'back.out(3)' }, t);
    cue(t, 'ding');
  });
  // why there are two formats, next to the card
  const tiles = [$('#fmt-gif'), $('#fmt-mp4')];
  tl.fromTo(tiles, { autoAlpha: 0, x: -70 }, { autoAlpha: 1, x: 0, duration: 0.45, stagger: 0.12, ease: 'back.out(1.5)' }, T.ready + 0.15);
  cue(T.ready + 0.15, 'pop', 0.8);
  [[T.ready + 0.15, 0], [T.mp4, 1], [T.gif, 0]].forEach(([t, on]) => {
    tl.to(tiles[on], { scale: 1.04, duration: 0.3, ease: 'back.out(2.5)' }, t + (t === T.ready + 0.15 ? 0.5 : 0));
    tl.to(tiles[1 - on], { scale: 0.95, duration: 0.3, ease: 'power2.out' }, t + (t === T.ready + 0.15 ? 0.5 : 0));
  });
  ticks.push(t => {
    const mp4 = t >= T.mp4 && t < T.gif;
    tiles[0].className = 'fmt-tile' + (mp4 ? '' : ' on');
    tiles[1].className = 'fmt-tile' + (mp4 ? ' on' : '');
  });
  tl.to(tiles, { autoAlpha: 0, x: -50, duration: 0.25, stagger: 0.05, ease: 'power2.in' }, T.copy - 0.35);
  tl.to('#btn-copy', { scale: 0.9, duration: 0.07, yoyo: true, repeat: 1 }, T.copy - 0.03);
  cue(T.copy + 0.05, 'ding', 0.8);
  tl.fromTo('#chip', { autoAlpha: 0, x: -40 }, { autoAlpha: 1, x: 0, duration: 0.4, ease: 'back.out(1.8)' }, T.copy + 0.3);
  tl.to('#chip', { autoAlpha: 0, x: -30, duration: 0.25, ease: 'power2.in' }, T.share - 0.4);

  // share
  tl.fromTo('#chat', { autoAlpha: 0, x: -700 }, { autoAlpha: 1, x: 0, duration: 0.6, ease: 'power3.out' }, T.share);
  cue(T.share, 'whoosh', 0.8);
  const ghostEl = $('#ghost'), chatMain = $('.chat-main');
  tl.set(ghostEl, { autoAlpha: 0.88 }, T.grab + 0.1).set(ghostEl, { autoAlpha: 0 }, T.drop);
  tl.fromTo('#msg-gif', { autoAlpha: 0, scale: 0.5 }, { autoAlpha: 1, scale: 1, duration: 0.4, ease: 'back.out(1.8)' }, T.drop);
  cue(T.drop, 'pop', 1.2);
  tl.set('#msg-typing', { autoAlpha: 1 }, T.typing).set('#msg-typing', { autoAlpha: 0 }, T.reply);
  tl.fromTo('#msg-a', { autoAlpha: 0, scale: 0.5 }, { autoAlpha: 1, scale: 1, duration: 0.35, ease: 'back.out(1.8)' }, T.reply);
  cue(T.reply, 'pop');
  const dots = $$('.dots i');
  ticks.push(t => {
    dots.forEach((d, i) => { d.style.transform = `translateY(${-4 * Math.max(0, Math.sin((t - T.typing) * 9 - i * 0.9))}px)`; });
    const over = t > T.dragOutB - 0.45 && t < T.drop;
    chatMain.style.boxShadow = over ? 'inset 0 0 0 3px #0A7AFF' : '';
    chatMain.style.background = over ? '#EEF5FF' : '';
  });

  // cursor
  const CLICKS = [
    [T.start, P.start], [T.stop, P.stop], [T.mp4, P.mp4], [T.gif, P.gif], [T.copy, P.copy], [T.grab, P.preview],
  ];
  const CUR = [
    [10.6, [430, 330]], [11.2, [SEL.x, SEL.y]], [T.dragA, [SEL.x, SEL.y]],
    [T.dragB, [SEL.x + SEL.w, SEL.y + SEL.h]], [13.3, [SEL.x + SEL.w, SEL.y + SEL.h]],
    [14.3, P.start], [T.start + 0.15, P.start], [T.start + 0.5, [P.start[0] + 60, 600]], [T.clipA - 0.3, clipStart], [T.clipA, clipStart],
    [T.clipA + T.clipLen, clipEnd], [T.stop - 0.15, P.stop], [T.stop + 0.3, P.stop],
    [25.2, [P.stop[0] + 250, P.stop[1] - 20]], [25.5, [P.stop[0] + 250, P.stop[1] - 20]],
    [T.mp4 - 0.1, P.mp4], [27.6, P.mp4], [T.gif - 0.1, P.gif], [28.9, P.gif], [T.copy - 0.1, P.copy],
    [32.9, P.copy], [T.grab - 0.15, P.preview], [T.dragOutA, P.preview], [T.dragOutB, DROP], [T.drop + 0.3, DROP],
    [36.3, [880, 600]],
  ];
  const cursor = $('#cursor'), arrow = $('#cursor .arrow'), cross = $('#cursor .cross');
  tl.to(cursor, { autoAlpha: 1, duration: 0.2 }, 10.6);
  ticks.push(t => {
    let [x, y] = kf(t, CUR);
    if (t >= T.clipA && t <= T.clipA + T.clipLen) {
      const c = KB.cursorAt((t - T.clipA) / T.clipLen);
      x = c[0] + SEL.x; y = c[1] + SEL.y;
    }
    let press = 0;
    CLICKS.forEach(([ct]) => { press = Math.max(press, 1 - Math.abs(t - ct) / 0.12); });
    cursor.style.transform = `translate(${x}px,${y}px) scale(${1 - 0.16 * Math.max(0, press)})`;
    const crosshair = t < T.toolbar;
    cross.style.display = crosshair ? 'block' : 'none';
    arrow.style.display = crosshair ? 'none' : 'block';
    ghostEl.style.transform = `translate(${x - 88}px,${y - 52}px) rotate(-5deg)`;
  });
  CLICKS.forEach(([t, [x, y]]) => {
    const ring = document.createElement('div');
    ring.className = 'ring';
    ring.style.left = x + 'px';
    ring.style.top = y + 'px';
    $('#clicks').append(ring);
    gsap.set(ring, { autoAlpha: 0 });
    tl.fromTo(ring, { autoAlpha: 0.9, scale: 0.3 }, { autoAlpha: 0, scale: 1.4, duration: 0.45, ease: 'power2.out', immediateRender: false }, t);
    cue(t, 'click');
  });

  // camera: [time, [scale, focusX, focusY]]
  const CAM = [
    [8, [1, 768, 432]], [13.1, [1, 768, 432]], [14.2, [1.4, 768, 700]], [T.start + 0.1, [1.4, 768, 700]],
    [16.3, [1.06, 768, 424]], [T.stop, [1.1, 768, 424]], [T.card, [1.1, 768, 424]], [24.9, [1.75, 1322, 681]],
    [T.share - 0.1, [1.8, 1322, 681]], [32.8, [1.13, 921, 475]], [39.6, [1.15, 921, 475]],
  ];
  const cam = $('#cam');
  ticks.push(t => {
    const [s, fx, fy] = kf(t, CAM);
    const tx = clamp(768 - fx * s, 1536 - 1536 * s, 0), ty = clamp(432 - fy * s, 864 - 864 * s, 0);
    cam.style.transform = `translate(${tx}px,${ty}px) scale(${s})`;
  });

  tl.to('#frame', { duration: 0.36, scale: 0.88, autoAlpha: 0, y: -30, ease: 'power2.in' }, T.feat - 0.4);
  cue(T.feat - 0.4, 'whoosh');
  tl.set('#demo', { autoAlpha: 0 }, T.feat);

  // ---------- 8. features ----------
  tl.set('#features', { autoAlpha: 1 }, T.feat - 0.05);
  tl.from('.feat-title', { duration: 0.5, y: -70, opacity: 0, ease: 'back.out(1.6)' }, T.feat - 0.05);
  $$('.feat').forEach((f, i) => {
    const t = T.feat + i * 0.5;
    tl.from(f, { duration: 0.5, scale: 0.4, opacity: 0, y: 90, rotation: i % 2 ? 6 : -6, ease: 'back.out(1.7)' }, t);
    tl.from($('.fi', f), { duration: 0.5, scale: 0, rotation: -40, ease: 'back.out(2.4)' }, t + 0.15);
    cue(t, 'pop', 1 + i * 0.06);
  });
  tl.to('.feat', { y: -14, duration: 0.25, stagger: { each: 0.12, yoyo: true, repeat: 1 }, ease: 'sine.inOut' }, T.feat + 3.5);
  tl.to('.feat', { duration: 0.3, y: -140, opacity: 0, stagger: { each: 0.035, from: 'end' }, ease: 'power2.in' }, T.cta - 0.5);
  tl.to('.feat-title', { duration: 0.3, y: -60, opacity: 0, ease: 'power2.in' }, T.cta - 0.45);
  cue(T.cta - 0.45, 'whoosh');
  tl.set('#features', { autoAlpha: 0 }, T.cta);

  // ---------- 9. call to action ----------
  tl.set('#cta', { autoAlpha: 1 }, T.cta - 0.02);
  tl.from('.cta-icon', { duration: 0.7, scale: 0, rotation: -30, ease: 'back.out(1.8)' }, T.cta);
  cue(T.cta, 'pop', 1.4);
  tl.from('.cta-name', { duration: 0.5, y: 70, opacity: 0, ease: 'back.out(1.8)' }, T.cta + 0.25);
  tl.from('.cta-tag', { duration: 0.45, y: 30, opacity: 0, ease: 'power3.out' }, T.cta + 0.6);
  tl.from('.badges span', { duration: 0.4, scale: 0.5, opacity: 0, stagger: 0.12, ease: 'back.out(2.2)' }, T.cta + 1.0);
  tl.from('.term', { duration: 0.5, y: 50, opacity: 0, ease: 'power3.out' }, T.cta + 1.5);
  tl.from('.repo', { duration: 0.5, y: 24, opacity: 0, ease: 'power3.out' }, T.typeB + 0.3);
  cue(T.typeB + 0.3, 'ding');
  const COMMAND = 'brew install --cask luozhiyun993/tap/moshot';
  const cmd = $('#cmd'), caret = $('#caret');
  for (let i = 0; i < COMMAND.length; i += 2) cue(T.typeA + (T.typeB - T.typeA) * (i / COMMAND.length), 'type', 0.6);
  ticks.push(t => {
    cmd.textContent = COMMAND.slice(0, Math.round(seg(t, T.typeA, T.typeB) * COMMAND.length));
    caret.style.opacity = t > T.typeB && Math.floor((t - T.typeB) * 2) % 2 ? 0 : 1;
  });

  // ---------- public interface ----------
  const seek = t => { tl.time(t, false); ticks.forEach(f => f(t)); };
  seek(0);
  window.MOSHOT = { DUR, CUES: CUES.sort((a, b) => a.t - b.t), T, seek };

  if (location.hash !== '#render') {
    // Opened directly in a browser: scale to the window and play. Click to restart.
    const stage = $('#stage');
    const fit = () => {
      const k = Math.min(innerWidth / 1920, innerHeight / 1080);
      stage.style.transformOrigin = '0 0';
      stage.style.transform = `scale(${k})`;
    };
    fit();
    addEventListener('resize', fit);
    gsap.ticker.add(() => ticks.forEach(f => f(tl.time())));
    addEventListener('click', () => tl.restart());
    tl.play();
  }
})();
