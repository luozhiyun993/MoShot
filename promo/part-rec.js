// The recording demo: press ⌃⌘R, drag a region, record, pick GIF or MP4, drop it into a chat.
// It lasts 32 seconds from t0. `root` is the scene that holds the demo's markup (see index.html).
MO.rec = (v, root, t0 = 8, opts = {}) => {
  const { tl, ticks, cue } = v;
  const { clamp, seg, kf, EASE } = MO;
  const { $, $$, all } = MO.scope(root);
  const at = t => t + t0 - 8;                    // the times below were written for a demo starting at 8 s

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
  const T = Object.fromEntries(Object.entries({
    demo: 8, keyA: 9.0, keyB: 9.25, keyC: 9.5, select: 10.5, dragA: 11.3, dragB: 12.7, toolbar: 12.9,
    start: 15.5, count: 16, rec: 17.5, clipA: 17.8, stop: 23.5,
    card: 24, ready: 25, mp4: 26.2, mp4Ready: 27, gif: 28.2, copy: 29.6,
    share: 32, grab: 33.6, dragOutA: 33.75, dragOutB: 35.0, drop: 35.2, typing: 36.6, reply: 37.5, end: 40,
  }).map(([name, t]) => [name, at(t)]));
  T.clipLen = 5;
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
  const clipStart = KB.cursorAt(0).map((n, i) => n + (i ? SEL.y : SEL.x));
  const clipEnd = KB.cursorAt(1).map((n, i) => n + (i ? SEL.y : SEL.x));

  gsap.set(all('#sel', '#rec-border', '#countdown', '#toolbar', '#ctrlbar', '#card', '#chat', '#cursor', '.key',
    '#chip', '#msg-gif', '#msg-typing', '#msg-a', '.si-rec', '#ghost', '.fmt-tile'), { autoAlpha: 0 });

  const leave = MO.frameInOut(v, root, T.demo, T.end);

  const header = MO.headers(v, root);
  const TEXT = opts.headers || [
    ['按下 ⌃⌘R', '像截图一样，随时唤起'],
    ['框选要录的区域', '拖拽框选 · 单击选窗口 · 空格选全屏'],
    ['开始录制', '再按一次 ⌃⌘R，或者点「停止」，录制就结束'],
    ['GIF 还是 MP4，录完再定', '每次录制保留一份母带，两种格式随时切换，不用重录'],
    ['拖进聊天，直接发出去', '把预览图拖进聊天窗口；也可以点「复制」再粘贴'],
  ];
  const SPANS = [[T.demo + 0.25, T.select], [T.select, T.count - 0.1], [T.count - 0.1, T.card - 0.1],
    [T.card - 0.1, T.share - 0.1], [T.share - 0.1, T.end - 0.35]];
  TEXT.forEach(([title, sub], i) => header(i + 1, title, sub, SPANS[i][0], SPANS[i][1]));

  // key caps
  MO.keys(v, $$('.key'), T.demo + 0.35, [T.keyA, T.keyB, T.keyC], T.keyC + 0.5);
  tl.to($('#sel'), { autoAlpha: 1, duration: 0.3 }, T.keyC);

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
  tl.fromTo($('#toolbar'), { autoAlpha: 0, y: 18, scale: 0.9 },
    { autoAlpha: 1, y: 0, scale: 1, duration: 0.35, ease: 'back.out(2)', transformOrigin: '50% 0%' }, T.toolbar);
  cue(T.toolbar, 'pop');
  tl.to($('#btn-start'), { scale: 0.92, duration: 0.07, yoyo: true, repeat: 1 }, T.start - 0.03);
  tl.to(all('#toolbar', '#sel'), { autoAlpha: 0, duration: 0.16 }, T.start + 0.08);

  // countdown and recording
  const border = $('#rec-border'), countdown = $('#countdown'), countNum = $('#countdown span');
  tl.to(border, { autoAlpha: 1, duration: 0.15 }, T.start + 0.2);
  tl.fromTo($('#ctrlbar'), { autoAlpha: 0, y: 12 }, { autoAlpha: 1, y: 0, duration: 0.25, ease: 'power3.out' }, T.start + 0.22);
  tl.set(countdown, { autoAlpha: 1 }, T.count);
  [0, 1, 2].forEach(i => {
    tl.fromTo(countNum, { scale: 1.6, opacity: 0.1 }, { scale: 1, opacity: 1, duration: 0.24, ease: 'power3.out' }, T.count + i * 0.5);
    cue(T.count + i * 0.5, 'tick');
  });
  tl.set(countdown, { autoAlpha: 0 }, T.rec);
  tl.set($('.si-rec'), { autoAlpha: 1 }, T.rec).set($('.si-idle'), { autoAlpha: 0 }, T.rec);
  tl.fromTo(border, { boxShadow: '0 0 0 0px rgba(255,59,48,.55)' },
    { boxShadow: '0 0 0 26px rgba(255,59,48,0)', duration: 0.7, ease: 'power2.out' }, T.rec);
  cue(T.rec, 'go');
  const timer = $('#timer'), recDot = $('.rec-dot');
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
  tl.to($('#btn-stop'), { scale: 0.92, duration: 0.07, yoyo: true, repeat: 1 }, T.stop - 0.03);
  tl.to(all('#rec-border', '#ctrlbar'), { autoAlpha: 0, duration: 0.15 }, T.stop + 0.08);
  tl.set($('.si-rec'), { autoAlpha: 0 }, T.stop + 0.08).set($('.si-idle'), { autoAlpha: 1 }, T.stop + 0.08);

  // result card
  tl.fromTo($('#card'), { autoAlpha: 0, y: 70, scale: 0.88 },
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
    tl.fromTo(cardCheck, { scale: 0 }, { scale: 1, duration: 0.3, ease: 'back.out(3)' }, t);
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
  tl.to($('#btn-copy'), { scale: 0.9, duration: 0.07, yoyo: true, repeat: 1 }, T.copy - 0.03);
  cue(T.copy + 0.05, 'ding', 0.8);
  tl.fromTo($('#chip'), { autoAlpha: 0, x: -40 }, { autoAlpha: 1, x: 0, duration: 0.4, ease: 'back.out(1.8)' }, T.copy + 0.3);
  tl.to($('#chip'), { autoAlpha: 0, x: -30, duration: 0.25, ease: 'power2.in' }, T.share - 0.4);

  // share
  tl.fromTo($('#chat'), { autoAlpha: 0, x: -700 }, { autoAlpha: 1, x: 0, duration: 0.6, ease: 'power3.out' }, T.share);
  cue(T.share, 'whoosh', 0.8);
  const ghostEl = $('#ghost'), chatMain = $('.chat-main');
  tl.set(ghostEl, { autoAlpha: 0.88 }, T.grab + 0.1).set(ghostEl, { autoAlpha: 0 }, T.drop);
  tl.fromTo($('#msg-gif'), { autoAlpha: 0, scale: 0.5 }, { autoAlpha: 1, scale: 1, duration: 0.4, ease: 'back.out(1.8)' }, T.drop);
  cue(T.drop, 'pop', 1.2);
  tl.set($('#msg-typing'), { autoAlpha: 1 }, T.typing).set($('#msg-typing'), { autoAlpha: 0 }, T.reply);
  tl.fromTo($('#msg-a'), { autoAlpha: 0, scale: 0.5 }, { autoAlpha: 1, scale: 1, duration: 0.35, ease: 'back.out(1.8)' }, T.reply);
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
    [at(10.6), [430, 330]], [at(11.2), [SEL.x, SEL.y]], [T.dragA, [SEL.x, SEL.y]],
    [T.dragB, [SEL.x + SEL.w, SEL.y + SEL.h]], [at(13.3), [SEL.x + SEL.w, SEL.y + SEL.h]],
    [at(14.3), P.start], [T.start + 0.15, P.start], [T.start + 0.5, [P.start[0] + 60, 600]], [T.clipA - 0.3, clipStart], [T.clipA, clipStart],
    [T.clipA + T.clipLen, clipEnd], [T.stop - 0.15, P.stop], [T.stop + 0.3, P.stop],
    [at(25.2), [P.stop[0] + 250, P.stop[1] - 20]], [at(25.5), [P.stop[0] + 250, P.stop[1] - 20]],
    [T.mp4 - 0.1, P.mp4], [at(27.6), P.mp4], [T.gif - 0.1, P.gif], [at(28.9), P.gif], [T.copy - 0.1, P.copy],
    [at(32.9), P.copy], [T.grab - 0.15, P.preview], [T.dragOutA, P.preview], [T.dragOutB, DROP], [T.drop + 0.3, DROP],
    [at(36.3), [880, 600]],
  ];
  const cursor = $('#cursor'), arrow = $('#cursor .arrow'), cross = $('#cursor .cross');
  tl.to(cursor, { autoAlpha: 1, duration: 0.2 }, at(10.6));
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
  MO.rings(v, $('#clicks'), CLICKS);

  // camera: [time, [scale, focusX, focusY]]
  MO.camera(v, $('#cam'), [
    [at(8), [1, 768, 432]], [at(13.1), [1, 768, 432]], [at(14.2), [1.4, 768, 700]], [T.start + 0.1, [1.4, 768, 700]],
    [at(16.3), [1.06, 768, 424]], [T.stop, [1.1, 768, 424]], [T.card, [1.1, 768, 424]], [at(24.9), [1.75, 1322, 681]],
    [T.share - 0.1, [1.8, 1322, 681]], [at(32.8), [1.13, 921, 475]], [at(39.6), [1.15, 921, 475]],
  ]);

  leave();
  return T;
};
