// The screenshot demo: press ⌃⌘S, let the selection snap to a window, annotate, copy into a
// chat, then pin a second capture to the screen. It lasts 32 seconds from t0. `root` is the
// scene that holds the demo's markup (see shot.html); the pictures come from scene.js.
MO.shot = (v, root, t0 = 8, opts = {}) => {
  const { tl, ticks, cue } = v;
  const { clamp, seg, kf, EASE } = MO;
  const { $, $$, all } = MO.scope(root);
  const at = t => t + t0 - 8;                    // the times below were written for a demo starting at 8 s

  // ---------- build the scene ----------
  const A = SCN.A, B = SCN.B;
  const report = SCN.dash(), notes = SCN.note(), anno = SCN.anno();
  $('#slot-a').append(report.el);
  $('#slot-b').append(notes.el);
  $('#anno-slot').append(anno.el);
  $('#bubble-slot').append(SCN.mini(400));
  $('#thumb-slot').append(SCN.mini(96));
  $('#pin-img').append(SCN.note().el);
  for (const [x, y] of [[0, 0], [50, 0], [100, 0], [0, 50], [100, 50], [0, 100], [50, 100], [100, 100]]) {
    const hd = document.createElement('i');
    hd.className = 'hd';
    hd.style.left = x + '%';
    hd.style.top = y + '%';
    $('#sel').append(hd);
  }
  // The magnifier looks at a copy of the desk. Its ids repeat the originals', which is harmless:
  // single lookups below return the original, which comes first in the document.
  const copy = $('#world').cloneNode(true);
  $$('.blob', copy).forEach(n => n.remove());
  $('#mag-world').append(copy);
  const onlineEls = [report.online, $('.online', copy)], dotEls = [report.dot, $('.live-dot', copy)];

  // ---------- timing (seconds; 120 BPM, so a beat is 0.5 s and a bar is 2 s) ----------
  const T = Object.fromEntries(Object.entries({
    demo: 8, keyA: 9.0, keyB: 9.25, keyC: 9.5, toA: 10.9, click: 13.4, toolbar: 13.6,
    toolShape: 16.2, rectA: 16.75, rectB: 17.7, toolMosaic: 18.35, mosA: 18.95, mosB: 20.55,
    toolArrow: 21.1, arrA: 21.6, arrB: 22.2, toolText: 22.6, textClick: 23.0, typeA: 23.15, typeB: 23.9,
    copy: 24.5, chat: 25.3, input: 26.2, pasteA: 26.55, pasteB: 26.8, send: 27.6, typing: 28.7, reply: 29.6, chatOut: 31.2,
    k2A: 32.15, k2B: 32.3, k2C: 32.45, click2: 33.2, toolbar2: 33.3, pin: 34.2, editor: 34.9,
    dragA: 35.7, dragB: 36.6, zoomA: 36.9, zoomB: 37.7, edClick: 38.2, edA: 38.4, edB: 39.3, end: 40,
  }).map(([name, t]) => [name, at(t)]));
  const BOXA = [A.x, A.y, A.w, A.h], BOXB = [B.x, B.y, B.w, B.h];
  const inA = (x, y) => [x + A.x, y + A.y];

  // ---------- measure click targets (before any tween changes a transform) ----------
  const desk = $('#desk');
  const deskRect = desk.getBoundingClientRect();
  const center = el => {
    const r = el.getBoundingClientRect();
    return [r.left + r.width / 2 - deskRect.left, r.top + r.height / 2 - deskRect.top];
  };
  const bar = $('#shotbar'), barWidth = $('.tbar.main', bar).offsetWidth;
  const placeBar = r => { bar.style.left = (r[0] + r[2] - barWidth) + 'px'; bar.style.top = (r[1] + r[3] + 8) + 'px'; };
  placeBar(BOXA);
  const tool = name => center($(`.tb[data-tool="${name}"]`));
  const pinAtA = center($('#tb-pin'));
  const P = {
    shape: tool('shape'), mosaic: tool('mosaic'), arrow: tool('arrow'), text: tool('text'), copy: center($('#tb-copy')),
    pin: [pinAtA[0] + (B.x + B.w) - (A.x + A.w), pinAtA[1] + (B.y + B.h) - (A.y + A.h)],
    hoverB: [1238, 352], pickA: inA(505, 118), textAt: inA(SCN.TEXT.x + 2, SCN.TEXT.y + 14),
    input: [640, 702], editorLine: [716, 243],
  };
  // What the magnifier reports as the colour under the pointer.
  const regions = $$('[data-c]', $('#world')).map(el => {
    const r = el.getBoundingClientRect();
    return [r.left - deskRect.left, r.top - deskRect.top, r.width, r.height, el.dataset.c];
  });
  const colorAt = (x, y) => regions.reduce((c, [rx, ry, rw, rh, col]) => (x >= rx && x < rx + rw && y >= ry && y < ry + rh ? col : c), '#CFE2F0');

  gsap.set(all('#chat', '#editor', '#cursor', '.key', '#toast', '#msg-shot', '#msg-typing', '#msg-a', '#pin-dot'), { autoAlpha: 0 });

  const leave = MO.frameInOut(v, root, T.demo, T.end);

  const header = MO.headers(v, root);
  const TEXT = opts.headers || [
    ['按下 ⌃⌘S', '画面先冻结，不用抢时机'],
    ['选择框自动贴合窗口', '鼠标移到哪里就选哪里 · 单击确认 · 也可以自己拖'],
    ['直接在图上标注', '矩形、马赛克、箭头、文字、序号 · 画完还能选中再改'],
    ['复制，粘贴就能发', '回车或双击也是复制 · ⌘S 保存成文件'],
    ['⌘P，把截图贴在屏幕上', '贴图浮在所有窗口上面 · 拖动 · 滚轮缩放 · 双击关闭'],
  ];
  const SPANS = [[T.demo + 0.25, at(10.5)], [at(10.5), T.toolShape - 0.3], [T.toolShape - 0.3, T.copy - 0.3],
    [T.copy - 0.3, T.k2A - 0.25], [T.k2A - 0.25, T.end - 0.35]];
  TEXT.forEach(([title, sub], i) => header(i + 1, title, sub, SPANS[i][0], SPANS[i][1]));

  // key caps
  MO.keys(v, $$('#keys .key'), T.demo + 0.35, [T.keyA, T.keyB, T.keyC], T.keyC + 0.5);
  MO.keys(v, $$('#hint-paste .key'), T.pasteA - 0.5, [T.pasteA, T.pasteB], T.pasteB + 0.5);
  MO.keys(v, $$('#hint-shot .key'), T.k2A - 0.5, [T.k2A, T.k2B, T.k2C], T.k2C + 0.45);

  // cursor path: [time, [x, y]]
  const R = SCN.RECT, AR = SCN.ARROW;
  const mosStart = inA(...SCN.mosAt(0)), mosEnd = inA(...SCN.mosAt(1));
  const GRAB = [200, 40];                                    // where the pointer holds the pin
  const pinGrab = [B.x + GRAB[0], B.y + GRAB[1]], pinDrop = [1316, 170];
  const CUR = [
    [at(8), [1250, 430]], [T.toA, P.hoverB], [T.toA + 0.9, inA(590, 300)], [at(12.6), inA(424, 252)], [at(12.95), inA(424, 252)],
    [T.click - 0.1, P.pickA], [at(15.0), P.pickA], [T.toolShape - 0.08, P.shape], [T.toolShape + 0.12, P.shape],
    [T.rectA - 0.08, inA(R.x0, R.y0)], [T.rectA, inA(R.x0, R.y0)], [T.rectB, inA(R.x1, R.y1)], [T.rectB + 0.12, inA(R.x1, R.y1)],
    [T.toolMosaic - 0.06, P.mosaic], [T.toolMosaic + 0.12, P.mosaic], [T.mosA - 0.06, mosStart], [T.mosA, mosStart],
    [T.mosB, mosEnd], [T.mosB + 0.1, mosEnd],
    [T.toolArrow - 0.06, P.arrow], [T.toolArrow + 0.12, P.arrow], [T.arrA - 0.06, inA(AR.x0, AR.y0)], [T.arrA, inA(AR.x0, AR.y0)],
    [T.arrB, inA(AR.x1, AR.y1)], [T.arrB + 0.1, inA(AR.x1, AR.y1)],
    [T.toolText - 0.06, P.text], [T.toolText + 0.1, P.text], [T.textClick - 0.05, P.textAt], [T.textClick + 0.1, P.textAt],
    [T.typeA + 0.3, inA(150, 250)], [T.typeB + 0.1, inA(150, 250)], [T.copy - 0.08, P.copy], [T.copy + 0.3, P.copy],
    [T.input - 0.1, P.input], [T.send + 0.2, P.input], [at(28.4), [820, 640]], [T.chatOut - 0.2, [820, 640]],
    [T.k2A, P.hoverB], [T.click2 + 0.15, P.hoverB], [T.pin - 0.08, P.pin], [T.pin + 0.35, P.pin],
    [T.dragA - 0.1, pinGrab], [T.dragA, pinGrab], [T.dragB, pinDrop], [T.zoomB + 0.08, pinDrop],
    [T.edClick - 0.06, P.editorLine], [T.edClick + 0.12, P.editorLine], [T.edA + 0.35, [800, 330]],
  ];
  CUR.forEach((f, i) => { if (i && f[0] < CUR[i - 1][0]) console.error('cursor path goes back in time at', f[0]); });
  const cursorAt = t => (t >= T.mosA && t <= T.mosB ? inA(...SCN.mosAt(seg(t, T.mosA, T.mosB))) : kf(t, CUR));
  // The moment the pointer crosses from the notes window into the report window.
  for (let t = T.toA; t < T.toA + 0.9; t += 0.005) {
    if (cursorAt(t)[0] < A.x + A.w) { T.enterA = t; break; }
  }

  // live number in the report: it stops while the screen is frozen
  const FROZEN = [[T.keyC, T.copy], [T.k2C, T.pin]];
  ticks.push(t => {
    const live = t - at(0) - FROZEN.reduce((sum, [a, b]) => sum + clamp(t - a, 0, b - a), 0);
    const value = 1284 + Math.round(6 * Math.sin(Math.floor(live * 3) * 2.1));
    const opacity = 0.3 + 0.7 * (Math.cos(live * Math.PI * 2) + 1) / 2;
    onlineEls.forEach(el => { el.textContent = value.toLocaleString('en-US'); });
    dotEls.forEach(el => { el.style.opacity = opacity; });
  });

  // selection box
  const sel = $('#sel'), selName = $('#sel-name'), selSize = $('#sel-size'), handles = $$('#sel .hd');
  function box(t) {
    if (t >= T.keyC && t < T.copy + 0.1) {
      return { rect: kf(t, [[T.enterA, BOXB], [T.enterA + 0.16, BOXA, 'out']]), name: t < T.enterA + 0.08 ? '备忘录' : '数据周报',
        alpha: seg(t, T.keyC, T.keyC + 0.12) * (1 - seg(t, T.copy + 0.02, T.copy + 0.1)), picked: t >= T.click };
    }
    if (t >= T.k2C && t < T.pin + 0.1) {
      return { rect: BOXB, name: '备忘录', alpha: seg(t, T.k2C, T.k2C + 0.12) * (1 - seg(t, T.pin + 0.02, T.pin + 0.1)), picked: t >= T.click2 };
    }
    return null;
  }
  ticks.push(t => {
    const b = box(t);
    sel.style.display = b ? 'block' : 'none';
    if (!b) return;
    const [x, y, w, h] = b.rect;
    sel.style.transform = `translate(${x}px,${y}px)`;
    sel.style.width = w + 'px';
    sel.style.height = h + 'px';
    sel.style.opacity = b.alpha;
    sel.style.setProperty('--o', 1);
    selName.textContent = b.name;
    selName.style.display = b.picked ? 'none' : 'block';
    selSize.textContent = `${Math.round(w)} × ${Math.round(h)}`;
    handles.forEach(hd => { hd.style.opacity = b.picked ? 1 : 0; });
  });
  cue(T.keyC, 'go', 0.7);
  cue(T.enterA, 'tick', 0.7);
  cue(T.k2C, 'tick', 0.7);

  // magnifier
  const mag = $('#mag'), magWorld = $('#mag-world'), magXY = $('#mag-xy'), magHex = $('#mag-hex'), magChip = $('#mag-chip');
  const ZOOM = 14;
  ticks.push(t => {
    const on = (t >= T.keyC + 0.05 && t < T.click) || (t >= T.k2C + 0.05 && t < T.click2);
    mag.style.display = on ? 'block' : 'none';
    if (!on) return;
    const [x, y] = cursorAt(t);
    mag.style.transform = `translate(${x + 24}px,${y + 28}px)`;
    magWorld.style.transform = `translate(${63 - x * ZOOM}px,${63 - y * ZOOM}px) scale(${ZOOM})`;
    magXY.textContent = `X ${String(Math.round(x)).padStart(4)}  Y ${String(Math.round(y)).padStart(3)}`;
    const color = colorAt(x, y);
    magHex.textContent = color;
    magChip.style.background = color;
  });

  // toolbar under the selection
  const toolButtons = $$('.tb[data-tool]'), undo = $('#tb-undo'), optionsBar = $('#opts');
  const groups = { colors: $('#og-colors'), sep: $('#og-sep'), width: $('#og-width'), mosaic: $('#og-mosaic'), text: $('#og-text') };
  const OPTIONS = { shape: ['colors', 'sep', 'width'], arrow: ['colors', 'sep', 'width'], mosaic: ['mosaic'], text: ['colors', 'sep', 'text'] };
  const toolAt = t => (t >= T.k2C ? null : t >= T.toolText ? 'text' : t >= T.toolArrow ? 'arrow' : t >= T.toolMosaic ? 'mosaic' : t >= T.toolShape ? 'shape' : null);
  ticks.push(t => {
    const first = t >= T.toolbar && t < T.copy + 0.08, second = t >= T.toolbar2 && t < T.pin + 0.08;
    bar.style.display = first || second ? 'flex' : 'none';
    if (!first && !second) return;
    placeBar(first ? BOXA : BOXB);
    const k = seg(t, first ? T.toolbar : T.toolbar2, (first ? T.toolbar : T.toolbar2) + 0.32);
    bar.style.opacity = Math.min(1, k * 3);
    bar.style.transform = `translateY(${(1 - EASE.out(k)) * 14}px) scale(${0.9 + 0.1 * EASE.back(k)})`;
    const current = toolAt(t);
    toolButtons.forEach(b => b.classList.toggle('on', b.dataset.tool === current));
    undo.classList.toggle('dim', second || t < T.rectB);
    optionsBar.style.display = current ? 'flex' : 'none';
    Object.entries(groups).forEach(([name, el]) => { el.style.display = current && OPTIONS[current].includes(name) ? 'flex' : 'none'; });
  });
  cue(T.toolbar, 'pop');
  cue(T.toolbar2, 'pop', 0.8);

  // annotations
  ticks.push(t => {
    const on = t >= T.rectA && t < T.copy + 0.08;
    anno.el.style.display = on ? 'block' : 'none';
    if (!on) return;
    anno.update({
      rect: Math.max(0.02, EASE.io(seg(t, T.rectA, T.rectB))),
      mosaic: t < T.mosA ? 0 : Math.max(0.001, seg(t, T.mosA, T.mosB)),
      arrow: t < T.arrA ? 0 : EASE.io(seg(t, T.arrA, T.arrB)),
      chars: Math.round(seg(t, T.typeA, T.typeB) * SCN.TEXT.value.length),
      caret: t >= T.textClick && Math.floor((t - T.textClick) * 2.5) % 2 === 0,
    });
  });
  cue(T.rectA, 'scratch', 0.7);
  cue(T.arrA, 'scratch', 0.7);
  for (let t = T.mosA; t < T.mosB - 0.1; t += 0.4) cue(t, 'scratch', 0.6);
  for (let i = 0; i < SCN.TEXT.value.length; i++) cue(T.typeA + (T.typeB - T.typeA) * (i + 0.5) / SCN.TEXT.value.length, 'type', 0.8);

  // copy, then paste into the chat
  const toast = $('#toast'), chat = $('#chat');
  tl.to($('#tb-copy'), { scale: 0.9, duration: 0.07, yoyo: true, repeat: 1 }, T.copy - 0.03);
  tl.fromTo(toast, { autoAlpha: 0, y: -18 }, { autoAlpha: 1, y: 0, duration: 0.28, ease: 'back.out(2)' }, T.copy + 0.12);
  tl.to(toast, { autoAlpha: 0, y: -10, duration: 0.25, ease: 'power2.in' }, T.copy + 1.7);
  cue(T.copy + 0.1, 'ding', 0.9);
  tl.fromTo(chat, { autoAlpha: 0, x: -700 }, { autoAlpha: 1, x: 0, duration: 0.6, ease: 'power3.out' }, T.chat);
  cue(T.chat, 'whoosh', 0.8);
  const thumb = $('#thumb-slot'), placeholder = $('#chat-placeholder'), chatInput = $('#chat-input');
  ticks.push(t => {
    const pasted = t >= T.pasteB && t < T.send;
    thumb.style.display = pasted ? 'block' : 'none';
    thumb.style.transform = `scale(${0.6 + 0.4 * EASE.back(seg(t, T.pasteB, T.pasteB + 0.25))})`;
    placeholder.style.visibility = pasted ? 'hidden' : 'visible';
    chatInput.style.boxShadow = t >= T.input && t < T.send + 0.4 ? 'inset 0 2px 0 #0A7AFF' : '';
  });
  cue(T.pasteB, 'pop', 0.8);
  tl.fromTo($('#msg-shot'), { autoAlpha: 0, scale: 0.5 }, { autoAlpha: 1, scale: 1, duration: 0.4, ease: 'back.out(1.8)' }, T.send);
  cue(T.send, 'pop', 1.2);
  tl.set($('#msg-typing'), { autoAlpha: 1 }, T.typing).set($('#msg-typing'), { autoAlpha: 0 }, T.reply);
  tl.fromTo($('#msg-a'), { autoAlpha: 0, scale: 0.5 }, { autoAlpha: 1, scale: 1, duration: 0.35, ease: 'back.out(1.8)' }, T.reply);
  cue(T.reply, 'pop');
  const dots = $$('.dots i');
  ticks.push(t => dots.forEach((d, i) => { d.style.transform = `translateY(${-4 * Math.max(0, Math.sin((t - T.typing) * 9 - i * 0.9))}px)`; }));
  tl.to(chat, { autoAlpha: 0, x: -700, duration: 0.45, ease: 'power2.in' }, T.chatOut);
  cue(T.chatOut, 'whoosh', 0.6);

  // pin
  const pin = $('#pin'), pinZoom = $('#pin-zoom');
  ticks.push(t => {
    const on = t >= T.pin;
    pin.style.display = on ? 'block' : 'none';
    if (!on) return;
    const scale = 1 - 0.4 * EASE.io(seg(t, T.zoomA, T.zoomB));
    const hold = cursorAt(clamp(t, T.dragA, T.zoomB));
    const x = hold[0] - GRAB[0] * scale, y = hold[1] - GRAB[1] * scale;
    pin.style.transform = `translate(${x}px,${y}px) scale(${scale})`;
    const fresh = 1 - seg(t, T.pin + 0.6, T.pin + 1.2);
    const hovered = seg(t, T.dragA - 0.25, T.dragA - 0.1) * (1 - seg(t, T.zoomB + 0.3, T.zoomB + 0.5));
    pin.style.setProperty('--glow', Math.max(fresh, hovered * 0.85));
    pin.style.setProperty('--badge', seg(t, T.zoomA, T.zoomA + 0.1) * (1 - seg(t, T.zoomB + 0.5, T.zoomB + 0.8)));
    pin.style.setProperty('--inv', 1 / scale);
    pinZoom.textContent = Math.round(scale * 100) + '%';
  });
  tl.to($('#tb-pin'), { scale: 0.86, duration: 0.07, yoyo: true, repeat: 1 }, T.pin - 0.03);
  tl.set(all('#pin-dot'), { autoAlpha: 1 }, T.pin);
  cue(T.pin + 0.05, 'pop', 1.3);
  cue(T.pin + 0.1, 'ding', 0.7);
  tl.fromTo($('#editor'), { autoAlpha: 0, scale: 0.94, y: 34 }, { autoAlpha: 1, scale: 1, y: 0, duration: 0.42, ease: 'power3.out' }, T.editor);
  cue(T.editor, 'whoosh', 0.8);
  cue(T.dragA, 'click', 0.8);
  cue(T.dragB, 'click', 0.6);
  for (let i = 0; i < 5; i++) cue(T.zoomA + (T.zoomB - T.zoomA) * i / 5, 'tick', 0.35);
  const LINE = '--coral: #E7756A;';
  const edTyped = $('#ed-typed'), edCaret = $('#ed-caret');
  ticks.push(t => {
    edTyped.textContent = LINE.slice(0, Math.round(seg(t, T.edA, T.edB) * LINE.length));
    edCaret.style.opacity = t >= T.edClick && (t < T.edB ? true : Math.floor((t - T.edB) * 2.5) % 2 === 0) ? 1 : 0;
  });
  for (let i = 0; i < LINE.length; i += 2) cue(T.edA + (T.edB - T.edA) * i / LINE.length, 'type', 0.6);

  // cursor
  const CLICKS = [
    [T.click, P.pickA], [T.toolShape, P.shape], [T.toolMosaic, P.mosaic], [T.toolArrow, P.arrow], [T.toolText, P.text],
    [T.textClick, P.textAt], [T.copy, P.copy], [T.input, P.input], [T.click2, P.hoverB], [T.pin, P.pin], [T.edClick, P.editorLine],
  ];
  const CROSS = [[T.keyC, T.toolbar], [T.rectA - 0.3, T.rectB + 0.12], [T.mosA - 0.3, T.mosB + 0.1], [T.arrA - 0.25, T.arrB + 0.1], [T.k2C, T.toolbar2]];
  const cursor = $('#cursor'), arrow = $('#cursor .arrow'), cross = $('#cursor .cross');
  tl.to(cursor, { autoAlpha: 1, duration: 0.2 }, at(8.9));
  ticks.push(t => {
    const [x, y] = cursorAt(t);
    let press = 0;
    CLICKS.forEach(([ct]) => { press = Math.max(press, 1 - Math.abs(t - ct) / 0.12); });
    cursor.style.transform = `translate(${x}px,${y}px) scale(${1 - 0.16 * Math.max(0, press)})`;
    const crosshair = CROSS.some(([a, b]) => t >= a && t < b);
    cross.style.display = crosshair ? 'block' : 'none';
    arrow.style.display = crosshair ? 'none' : 'block';
  });
  MO.rings(v, $('#clicks'), CLICKS);

  // camera: [time, [scale, focusX, focusY]]
  MO.camera(v, $('#cam'), [
    [at(8), [1, 768, 432]], [T.toA + 0.7, [1, 768, 432]], [at(12.5), [1.5, 560, 330]], [at(13.2), [1.5, 560, 330]],
    [at(14.5), [1.28, 560, 400]], [T.copy + 0.05, [1.28, 560, 400]], [T.copy + 0.5, [1, 768, 432]], [T.chat + 0.25, [1, 768, 432]],
    [T.input + 0.2, [1.18, 600, 440]], [T.chatOut - 0.1, [1.18, 600, 440]], [T.k2A, [1, 768, 432]],
    [T.pin + 0.2, [1, 768, 432]], [T.editor + 0.6, [1.2, 1010, 400]], [at(39.6), [1.22, 1010, 400]],
  ]);

  leave();
  return T;
};
