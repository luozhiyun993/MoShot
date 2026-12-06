// The demo of the two additions after 0.2: a scrolling screenshot of a long page, then text
// recognition on a picture. It lasts 32 seconds from t0. `root` is the scene that holds the
// demo's markup (see long.html).
MO.long = (v, root, t0 = 8) => {
  const { tl, ticks, cue } = v;
  const { clamp, seg, kf, EASE } = MO;
  const { $, $$, all } = MO.scope(root);
  const at = t => t + t0 - 8;                    // the times below were written for a demo starting at 8 s

  // ---------- the long page ----------
  // Built by a function: the browser, the preview strip and the finished picture each hold a copy.
  const BARS = [70, 96, 82, 128, 150, 112, 90];
  function article() {
    const el = document.createElement('div');
    el.className = 'art';
    el.innerHTML = `
      <div class="art-nav"><b><i></i>Mo 周刊</b><span class="on">本期</span><span>专栏</span><span>往期</span><u>订阅</u></div>
      <div class="art-body">
        <h1>一页很长的文章，怎么变成一张图</h1>
        <div class="meta">第 42 期 · 阅读约 6 分钟</div>
        <p>想把一整页内容发给别人，最直接的办法是截图。可一屏只装得下开头，剩下的要么截好几张，要么回头再一张张拼起来。</p>
        <div class="fig one"><i></i><i></i><i></i></div>
        <h2><i></i>一屏装不下的内容</h2>
        <p>聊天记录、长文章、数据报表、一整页设置，这些内容都有一个共同点：它们比屏幕长得多。</p>
        <ul><li>分几张截，顺序容易乱，看的人要自己对上下文</li><li>手动拼接，接缝对不齐，还要另外打开一个软件</li><li>导出成文档，格式常常和屏幕上看到的不一样</li></ul>
        <div class="fig two"><b>每周要转发的长页面</b>${BARS.map((h, i) => `<i class="${i === 4 ? 'hot' : ''}" style="left:${92 + i * 80}px;height:${h}px"></i>`).join('')}<em></em></div>
        <h2><i></i>边滚动，边拼接</h2>
        <p>更省事的做法是让截图跟着你滚动：框住要截的区域，然后像平时一样往下滚，新露出来的内容自动接在后面。</p>
        <blockquote>滚到哪里，就截到哪里。停下来的时候，手里已经是一张完整的图。</blockquote>
        <div class="tips"><b>固定的导航栏</b><span>只在开头出现一次</span><b>滚得太快</b><span>往回滚一点，再接着来</span><b>想停就停</b><span>按回车，<s>一张长图</s></span></div>
        <h2><i></i>最后</h2>
        <p>长图只是一张普通的图片，可以粘贴进聊天窗口，也可以存成文件，或者贴在屏幕上对照着看。</p>
        <div class="cards"><div style="background:#BFDDE8"><u>1</u>框选区域</div><div style="background:#F6D58E"><u>2</u>向下滚动</div><div style="background:#F3B5AE"><u>3</u>回车完成</div></div>
        <div class="fin">— 全文完 —</div>
      </div>`;
    return el;
  }

  // ---------- the picture ----------
  const LINES = ['好的工具应该安静。', '你需要它的时候，它立刻出现；', '用完之后，它就退到一边，', '不留下任何多余的东西。'];
  const ENGLISH = 'Good tools stay out of the way.';
  // What MoShot reads from it, and the same with the lines of each paragraph joined.
  const RAW = LINES.join('\n') + '\n\n' + ENGLISH, MERGED = LINES.join('') + '\n\n' + ENGLISH;
  const COUNT = RAW.replace(/\s/g, '').length;
  $('#poster').innerHTML = `<i class="sun"></i><i class="moon"></i><i class="wave"></i>
    <div class="lines">${LINES.map(l => `<div>${l}</div>`).join('')}<p>${ENGLISH}</p></div><span class="mark">MO WEEKLY · 42</span>`;

  // ---------- geometry (desk coordinates) ----------
  const WINDOW = [110, 52, 780, 716];            // the browser window
  const VIEW = [110, 136, 780, 632];             // the page inside it: what gets captured
  const PICTURE = [110, 100, 820, 640];           // the picture's window
  const WORDS = [150, 210, 590, 340];            // the region dragged over the picture's text
  const NAV = 56, PREVIEW = 120 / VIEW[2], CARD = 0.6, CARD_H = 740;

  const live = article();
  $('#br-view').append(live);
  $('#pv-cut').append(article());
  $('#lc-hold').append(article());
  const liveBody = live.querySelector('.art-body');
  const FULL = NAV + liveBody.offsetHeight;      // the height of the finished picture
  const MAX = FULL - VIEW[3];                    // how far the page can be scrolled

  // ---------- timing (seconds; 120 BPM, so a beat is 0.5 s) ----------
  const T = Object.fromEntries(Object.entries({
    demo: 8, keyA: 9.0, keyB: 9.25, keyC: 9.5, dragA: 10.6, dragB: 11.5, toolbar: 11.7,
    scrollBtn: 12.7, hud: 12.85, s0: 13.6, s1: 19.15, enter: 20.4, card: 20.9, panA: 21.5, panB: 24.4, cardOut: 25.05, swap: 25.3,
    k2A: 26.3, k2B: 26.55, k2C: 26.8, oA: 27.9, oB: 29.0, panel: 29.4, merge: 31.2, ret: 32.9,
    memoClick: 34.3, pasteA: 35.0, pasteB: 35.25, langs: 36.8, end: 40,
  }).map(([name, t]) => [name, at(t)]));

  // The page is scrolled in five strokes, with a breath between them.
  const STROKES = [[0, 0], [0.75, 0.2], [1.2, 0.2], [1.95, 0.42], [2.4, 0.42], [3.15, 0.64], [3.6, 0.64], [4.35, 0.84], [4.8, 0.84], [5.55, 1]];
  const SCROLL = STROKES.map(([dt, f], i) => [T.s0 + dt, [f * MAX], i % 2 ? 'out' : 'lin']);
  const scrollAt = t => kf(t, SCROLL)[0];

  // ---------- measure click targets (before any tween changes a transform) ----------
  const desk = $('#desk');
  const deskRect = desk.getBoundingClientRect();
  const center = el => {
    const r = el.getBoundingClientRect();
    return [r.left + r.width / 2 - deskRect.left, r.top + r.height / 2 - deskRect.top];
  };
  const bar = $('#shotbar');
  bar.style.left = (VIEW[0] + VIEW[2] - $('.tbar.main', bar).offsetWidth) + 'px';
  bar.style.top = (VIEW[1] + VIEW[3] + 8) + 'px';
  const panel = $('#ocr-panel'), opText = $('#op-text'), opCheck = $('#op-check');
  panel.style.left = WORDS[0] + 'px';
  panel.style.top = (WORDS[1] + WORDS[3] + 10) + 'px';
  $('#op-title').textContent = `识别结果 · ${COUNT} 字`;
  opText.textContent = RAW;
  const P = {
    scroll: center($('#tb-scroll')), merge: center($('#op-check i')), memo: [1210, 300],
    page: [520, 470], viewA: [VIEW[0], VIEW[1]], viewB: [VIEW[0] + VIEW[2], VIEW[1] + VIEW[3]],
    wordsA: [WORDS[0], WORDS[1]], wordsB: [WORDS[0] + WORDS[2], WORDS[1] + WORDS[3]],
  };

  gsap.set(all('#viewer', '#cursor', '.key', '#toast', '#long-shade', '#long-card', '#ocr-panel', '#ocr-hint', '#langs > *'), { autoAlpha: 0 });

  const leave = MO.frameInOut(v, root, T.demo, T.end);

  const header = MO.headers(v, root);
  [
    ['按 ⌃⌘S，框住要截的区域', '和平时截图一样 · 拖拽框选，或者单击选窗口', T.demo + 0.25, at(11.8)],
    ['点「长截图」，然后往下滚', '也可以按 S · 画面变回实时的，滚到哪里就拼到哪里', at(11.8), at(20.0)],
    ['回车，一整页就是一张图', '复制到剪贴板 · 也可以点「保存」 · Esc 取消', at(20.0), at(25.5)],
    ['按 ⌃⌘O，框住图里的文字', '图片、视频、不能选中的网页，屏幕上看得到的都能框', at(25.5), at(29.2)],
    ['松手，文字就出来了', '不保存图片 · 结果可以直接修改 · 还能合并换行', at(29.2), at(32.5)],
    ['回车复制，粘贴就能用', '进剪贴板的只有文字 · 全程在本机识别，不联网', at(32.5), T.end - 0.35],
  ].forEach(([title, sub, from, to], i) => header(i + 1, title, sub, from, to));

  // key caps
  MO.keys(v, $$('#keys .key'), T.demo + 0.35, [T.keyA, T.keyB, T.keyC], T.keyC + 0.5);
  MO.keys(v, $$('#hint-return .key'), T.enter - 0.5, [T.enter], T.enter + 0.45);
  MO.keys(v, $$('#keys-ocr .key'), T.k2A - 0.55, [T.k2A, T.k2B, T.k2C], T.k2C + 0.5);
  MO.keys(v, $$('#hint-return2 .key'), T.ret - 0.5, [T.ret], T.ret + 0.45);
  MO.keys(v, $$('#hint-paste .key'), T.pasteA - 0.5, [T.pasteA, T.pasteB], T.pasteB + 0.5);

  // cursor path: [time, [x, y]]
  const CUR = [
    [at(8), [560, 430]], [at(9.9), [560, 430]], [T.dragA - 0.1, P.viewA], [T.dragA, P.viewA], [T.dragB, P.viewB], [T.dragB + 0.15, P.viewB],
    [T.scrollBtn - 0.1, P.scroll], [T.scrollBtn + 0.2, P.scroll], [T.s0 - 0.2, P.page], [T.swap, P.page],
    [T.k2C, [600, 420]], [T.k2C + 0.5, [600, 420]], [T.oA - 0.1, P.wordsA], [T.oA, P.wordsA], [T.oB, P.wordsB], [T.panel + 0.3, P.wordsB],
    [T.merge - 0.1, P.merge], [T.ret + 0.5, P.merge], [T.memoClick - 0.1, P.memo], [T.memoClick + 0.2, P.memo], [T.pasteB + 0.6, [1300, 520]],
  ];
  CUR.forEach((f, i) => { if (i && f[0] < CUR[i - 1][0]) console.error('cursor path goes back in time at', f[0]); });
  const cursorAt = t => kf(t, CUR);

  // ---------- the selection, in both modes ----------
  const sel = $('#sel'), selName = $('#sel-name'), selSize = $('#sel-size');
  for (const [x, y] of [[0, 0], [50, 0], [100, 0], [0, 50], [100, 50], [0, 100], [50, 100], [100, 100]]) {
    const hd = document.createElement('i');
    hd.className = 'hd';
    hd.style.left = x + '%';
    hd.style.top = y + '%';
    sel.append(hd);
  }
  const handles = $$('#sel .hd');
  const dragged = (t, a, b, from, to) => {
    const [x, y] = kf(t, [[a, from], [b, to]]);
    return [from[0], from[1], Math.max(1, x - from[0]), Math.max(1, y - from[1])];
  };
  function box(t) {
    if (t >= T.keyC && t < T.scrollBtn + 0.12) {
      const alpha = seg(t, T.keyC, T.keyC + 0.12) * (1 - seg(t, T.scrollBtn, T.scrollBtn + 0.12));
      // Before the drag, the window under the pointer is offered.
      if (t < T.dragA) return { rect: WINDOW, name: 'Mo 周刊', alpha, handles: false };
      return { rect: dragged(t, T.dragA, T.dragB, P.viewA, P.viewB), alpha, handles: t >= T.dragB };
    }
    if (t >= T.k2C && t < T.panel) {
      const alpha = seg(t, T.k2C, T.k2C + 0.12) * (1 - seg(t, T.panel - 0.1, T.panel));
      if (t < T.oA) return { rect: PICTURE, name: '海报.jpg', alpha, handles: false };
      return { rect: dragged(t, T.oA, T.oB, P.wordsA, P.wordsB), alpha, handles: false };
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
    selName.textContent = b.name || '';
    selName.style.display = b.name ? 'block' : 'none';
    selSize.textContent = `${Math.round(w)} × ${Math.round(h)}`;
    handles.forEach(hd => { hd.style.opacity = b.handles ? 1 : 0; });
  });
  cue(T.keyC, 'go', 0.7);
  cue(T.dragA, 'click', 0.7);
  cue(T.dragB, 'tick', 0.7);
  cue(T.k2C, 'go', 0.7);
  cue(T.oA, 'click', 0.7);
  cue(T.oB, 'tick', 0.7);

  // ---------- the toolbar, with its two new buttons ----------
  const scrollButton = $('#tb-scroll');
  $('#tb-undo').classList.add('dim');
  ticks.push(t => {
    const on = t >= T.toolbar && t < T.scrollBtn + 0.1;
    bar.style.display = on ? 'flex' : 'none';
    if (!on) return;
    const k = seg(t, T.toolbar, T.toolbar + 0.32);
    bar.style.opacity = Math.min(1, k * 3) * (1 - seg(t, T.scrollBtn + 0.02, T.scrollBtn + 0.1));
    bar.style.transform = `translateY(${(1 - EASE.out(k)) * 14}px) scale(${0.9 + 0.1 * EASE.back(k)})`;
    scrollButton.classList.toggle('on', t >= T.scrollBtn - 0.22);
  });
  cue(T.toolbar, 'pop');

  // ---------- the scrolling screenshot ----------
  // What has been stitched so far is as tall as the frame plus everything scrolled past.
  const stitched = t => VIEW[3] + scrollAt(t);
  const border = $('#sc-border'), scBar = $('#sc-bar'), scSize = $('#sc-size'), scMsg = $('#sc-msg');
  const preview = $('#sc-preview'), pvHold = $('#pv-hold'), pvCut = $('#pv-cut');
  const pvHeight = VIEW[3] - 8;
  border.style.left = (VIEW[0] - 2) + 'px';
  border.style.top = (VIEW[1] - 2) + 'px';
  border.style.width = (VIEW[2] + 4) + 'px';
  border.style.height = (VIEW[3] + 4) + 'px';
  scBar.style.top = (VIEW[1] + VIEW[3] + 10) + 'px';
  ticks.push(t => {
    liveBody.style.transform = `translateY(${-scrollAt(t)}px)`;
    const on = t >= T.hud && t < T.enter + 0.14;
    [border, scBar, preview].forEach(el => { el.style.display = on ? '' : 'none'; });
    if (!on) return;
    const k = seg(t, T.hud, T.hud + 0.3), out = 1 - seg(t, T.enter + 0.04, T.enter + 0.14);
    border.style.opacity = Math.min(1, k * 3) * out;
    scMsg.style.display = t < T.s0 + 0.15 ? '' : 'none';
    const height = stitched(t);
    scSize.textContent = `${VIEW[2]} × ${Math.round(height)}`;
    scBar.style.left = (VIEW[0] + VIEW[2] / 2 - scBar.offsetWidth / 2) + 'px';
    scBar.style.opacity = Math.min(1, k * 3) * out;
    scBar.style.transform = `translateY(${(1 - EASE.out(k)) * 14}px) scale(${0.9 + 0.1 * EASE.back(k)})`;
    preview.style.opacity = Math.min(1, k * 3) * out;
    preview.style.transform = `translateX(${(1 - EASE.out(k)) * -16}px) scale(${0.9 + 0.1 * EASE.back(k)})`;
    // The strip shows the lower end of the picture and grows from the bottom.
    pvCut.style.height = height + 'px';
    pvHold.style.transform = `translateY(${pvHeight - height * PREVIEW}px) scale(${PREVIEW})`;
  });
  tl.to(scrollButton, { scale: 0.86, duration: 0.07, yoyo: true, repeat: 1 }, T.scrollBtn - 0.03);
  cue(T.hud, 'pop', 1.1);
  STROKES.forEach(([dt, f], i) => {
    if (i % 2 === 0 || !i) return;
    for (let n = 0; n < 4; n++) cue(T.s0 + STROKES[i - 1][0] + n * 0.13, 'tick', 0.4);
  });

  // Return: copied, and the finished picture is shown from top to bottom.
  const toast = $('#toast'), toastText = $('#toast-text');
  ticks.push(t => {
    const second = t >= T.swap;
    toast.classList.toggle('mid', second);
    toastText.textContent = second ? `已复制 ${COUNT} 个字` : '已复制';
  });
  const showToast = t => {
    tl.fromTo(toast, { autoAlpha: 0, y: -18 }, { autoAlpha: 1, y: 0, duration: 0.28, ease: 'back.out(2)', immediateRender: false }, t + 0.12);
    tl.to(toast, { autoAlpha: 0, y: -10, duration: 0.25, ease: 'power2.in' }, t + 1.7);
    cue(t + 0.1, 'ding', 0.9);
  };
  showToast(T.enter);
  const card = $('#long-card'), shade = $('#long-shade'), lcHold = $('#lc-hold');
  $('#lc-badge').textContent = `${VIEW[2]} × ${FULL} · 一张图`;
  tl.fromTo(shade, { autoAlpha: 0 }, { autoAlpha: 1, duration: 0.3 }, T.card);
  tl.fromTo(card, { autoAlpha: 0, scale: 0.55, x: 260, y: 40 }, { autoAlpha: 1, scale: 1, x: 0, y: 0, duration: 0.5, ease: 'back.out(1.5)' }, T.card);
  cue(T.card, 'whoosh', 0.8);
  cue(T.card + 0.15, 'pop', 1.2);
  ticks.push(t => {
    const pan = EASE.io(seg(t, T.panA, T.panB)) * (FULL * CARD - CARD_H);
    lcHold.style.transform = `translateY(${-pan}px) scale(${CARD})`;
  });
  tl.to(card, { autoAlpha: 0, scale: 0.8, y: -40, duration: 0.25, ease: 'power2.in' }, T.cardOut);
  tl.to(shade, { autoAlpha: 0, duration: 0.25 }, T.cardOut);
  cue(T.cardOut, 'whoosh', 0.6);

  // ---------- from the page to the picture ----------
  tl.to($('#browser'), { autoAlpha: 0, x: -900, duration: 0.45, ease: 'power2.in' }, T.swap - 0.2);
  tl.fromTo($('#viewer'), { autoAlpha: 0, scale: 0.94, y: 40 }, { autoAlpha: 1, scale: 1, y: 0, duration: 0.45, ease: 'power3.out' }, T.swap + 0.15);
  cue(T.swap + 0.15, 'whoosh', 0.8);
  const appName = $('#mb-app');
  ticks.push(t => { appName.textContent = t >= T.memoClick ? '备忘录' : t >= T.swap + 0.15 ? '预览' : '浏览器'; });

  // ---------- text recognition ----------
  const hint = $('#ocr-hint');
  tl.fromTo(hint, { autoAlpha: 0, y: -10 }, { autoAlpha: 1, y: 0, duration: 0.2 }, T.k2C);
  tl.to(hint, { autoAlpha: 0, duration: 0.15 }, T.panel - 0.12);
  tl.fromTo(panel, { autoAlpha: 0, scale: 0.9, y: -10 }, { autoAlpha: 1, scale: 1, y: 0, duration: 0.32, ease: 'back.out(1.8)' }, T.panel);
  cue(T.panel, 'pop', 1.2);
  ticks.push(t => {
    const merged = t >= T.merge;
    opText.textContent = merged ? MERGED : RAW;
    opCheck.classList.toggle('on', merged);
  });
  tl.to($('#op-copy'), { scale: 0.9, duration: 0.07, yoyo: true, repeat: 1 }, T.ret - 0.03);
  tl.to(panel, { autoAlpha: 0, scale: 0.94, duration: 0.18, ease: 'power2.in' }, T.ret + 0.06);
  showToast(T.ret);

  // paste into the notes
  const memoText = $('#memo-text'), memoCaret = $('#memo-caret'), memoNew = $('#memo-new');
  ticks.push(t => {
    const pasted = t >= T.pasteB;
    memoText.textContent = pasted ? MERGED : '';
    memoCaret.style.opacity = t >= T.memoClick && Math.floor((t - T.memoClick) * 2.5) % 2 === 0 ? 1 : 0;
    memoNew.style.background = `rgba(242, 184, 75, ${pasted ? 0.45 * (1 - seg(t, T.pasteB + 0.35, T.pasteB + 1.3)) : 0})`;
    memoNew.style.transform = `scale(${pasted ? 0.96 + 0.04 * EASE.back(seg(t, T.pasteB, T.pasteB + 0.3)) : 1})`;
  });
  cue(T.pasteB, 'pop', 1.2);

  // the languages it reads
  tl.fromTo($$('#langs > *'), { autoAlpha: 0, y: 44, scale: 0.7 },
    { autoAlpha: 1, y: 0, scale: 1, duration: 0.36, stagger: 0.16, ease: 'back.out(2)' }, T.langs);
  for (let i = 0; i < 6; i++) cue(T.langs + i * 0.16, 'pop', 0.7 + i * 0.05);

  // ---------- cursor ----------
  const CLICKS = [[T.scrollBtn, P.scroll], [T.merge, P.merge], [T.memoClick, P.memo]];
  const PRESSES = [...CLICKS.map(c => c[0]), T.dragA, T.oA];
  const CROSS = [[T.keyC, T.toolbar], [T.k2C, T.panel]];
  const HIDDEN = [[T.card, T.swap + 0.3]];
  const cursor = $('#cursor'), arrow = $('#cursor .arrow'), cross = $('#cursor .cross');
  tl.to(cursor, { autoAlpha: 1, duration: 0.2 }, at(8.9));
  ticks.push(t => {
    const [x, y] = cursorAt(t);
    let press = 0;
    PRESSES.forEach(ct => { press = Math.max(press, 1 - Math.abs(t - ct) / 0.12); });
    // While the page is being scrolled the pointer rocks a little, the way a hand on a wheel does.
    const stroke = t >= T.s0 && t <= T.s1 ? Math.sin((t - T.s0) * 9) * 1.5 : 0;
    cursor.style.transform = `translate(${x}px,${y + stroke}px) scale(${1 - 0.16 * Math.max(0, press)})`;
    cursor.style.opacity = HIDDEN.some(([a, b]) => t >= a && t < b) ? 0 : 1;
    const crosshair = CROSS.some(([a, b]) => t >= a && t < b);
    cross.style.display = crosshair ? 'block' : 'none';
    arrow.style.display = crosshair ? 'none' : 'block';
  });
  MO.rings(v, $('#clicks'), CLICKS);

  // camera: [time, [scale, focusX, focusY]]
  MO.camera(v, $('#cam'), [
    [at(8), [1, 768, 432]], [at(9.9), [1, 768, 432]], [T.dragA + 0.3, [1.06, 560, 448]], [T.s1 + 0.3, [1.06, 560, 448]],
    [T.enter, [1, 768, 432]], [T.oA - 0.2, [1, 768, 432]], [T.oB, [1.12, 560, 480]], [T.ret + 0.3, [1.12, 560, 480]],
    [T.memoClick - 0.2, [1.2, 1100, 400]], [at(39.6), [1.22, 1100, 400]],
  ]);

  leave();
  return T;
};
