// The little kanban board that gets "recorded" in the video. Every instance is a pure function
// of a progress value 0…1, so the on-screen window, the card preview and the chat bubble can
// all show the same clip at different phases.
const KB = (() => {
  const COLX = [24, 376, 728];
  const slot = i => 124 + i * 106;
  const cardX = c => COLX[c] + 16;
  const FROM = { x: cardX(1), y: slot(0) };
  const TO = { x: cardX(2), y: slot(1) };
  const GRAB = { x: 200, y: 52 };
  const REST = { x: 560, y: 430 };
  const AWAY = { x: 880, y: 430 };
  const ORIGIN = { x: 16, y: 14 };            // window position inside the recorded region

  const clamp = (v, a = 0, b = 1) => Math.min(b, Math.max(a, v));
  const lerp = (a, b, k) => a + (b - a) * k;
  const easeIO = t => (t < 0.5 ? 2 * t * t : 1 - Math.pow(-2 * t + 2, 2) / 2);
  const easeOut = t => 1 - Math.pow(1 - t, 3);
  const backOut = t => 1 + 2.70158 * Math.pow(t - 1, 3) + 1.70158 * Math.pow(t - 1, 2);

  function state(p) {
    const s = (a, b) => clamp((p - a) / (b - a));
    const lift = easeOut(s(0.18, 0.24)) - easeOut(s(0.6, 0.67));
    const d = easeIO(s(0.24, 0.6));
    const card = { x: lerp(FROM.x, TO.x, d), y: lerp(FROM.y, TO.y, d) - Math.sin(Math.PI * d) * 26 };
    let cur;
    if (p < 0.18) {
      const a = easeIO(s(0, 0.18));
      cur = { x: lerp(REST.x, FROM.x + GRAB.x, a), y: lerp(REST.y, FROM.y + GRAB.y, a) };
    } else if (p < 0.68) {
      cur = { x: card.x + GRAB.x, y: card.y + GRAB.y };
    } else {
      const a = easeIO(s(0.68, 0.9));
      cur = { x: lerp(TO.x + GRAB.x, AWAY.x, a), y: lerp(TO.y + GRAB.y, AWAY.y, a) };
    }
    return {
      card, lift, cur,
      siblingY: lerp(slot(1), slot(0), easeOut(s(0.34, 0.48))),
      dropped: p >= 0.63,
      check: p >= 0.64 ? backOut(s(0.64, 0.74)) : 0,
      hot: d > 0.2 && p < 0.63,
    };
  }

  const TAG = { 调研: '#CFD3E6', 文档: '#BFDDE8', 设计: '#F6D58E', Bug: '#F3B5AE', 开发: '#C9E6C3', 发布: '#F6D58E' };
  const cardHTML = (cls, tag, name, extra = '') =>
    `<div class="kcard ${cls}"><span class="tag" style="background:${TAG[tag]}">${tag}</span><div class="name">${name}</div>${extra}</div>`;
  const CHECK = '<svg class="done" viewBox="0 0 24 24"><circle cx="12" cy="12" r="11" fill="#34C759"/><path d="M7 12.4l3.4 3.4L17.2 8.8" fill="none" stroke="#fff" stroke-width="2.6" stroke-linecap="round" stroke-linejoin="round"/></svg>';

  function make({ framed = true, cursor = true } = {}) {
    const el = document.createElement('div');
    el.className = 'rec' + (framed ? ' framed' : '');
    el.innerHTML = `
      <div class="win kb">
        <div class="titlebar"><i></i><i></i><i></i><em>项目看板</em></div>
        <div class="col" style="left:${COLX[0]}px"><div class="col-h">待办 <span>3</span></div></div>
        <div class="col" style="left:${COLX[1]}px"><div class="col-h">进行中 <span class="n-doing">2</span></div></div>
        <div class="col c-done" style="left:${COLX[2]}px"><div class="col-h">已完成 <span class="n-done">1</span></div></div>
        ${cardHTML('s0', '调研', '整理用户反馈')}
        ${cardHTML('s1', '文档', '更新帮助文档')}
        ${cardHTML('s2', '设计', '首页改版方案')}
        ${cardHTML('s3', '发布', '发布 2.3 版本', CHECK)}
        ${cardHTML('sib', '开发', '导出性能优化')}
        ${cardHTML('drag', 'Bug', '修复登录页按钮', CHECK)}
        ${cursor ? '<svg class="kcur" viewBox="0 0 28 36"><path d="M3 2v25.5l6.6-6.2 4.4 10.2 4.6-2-4.4-10H23z" fill="#111" stroke="#fff" stroke-width="2" stroke-linejoin="round"/></svg>' : ''}
      </div>`;
    const q = s => el.querySelector(s);
    const place = (n, x, y) => { n.style.transform = `translate(${x}px,${y}px)`; };
    place(q('.s0'), cardX(0), slot(0));
    place(q('.s1'), cardX(0), slot(1));
    place(q('.s2'), cardX(0), slot(2));
    place(q('.s3'), cardX(2), slot(0));
    const drag = q('.drag'), sib = q('.sib'), done = q('.c-done'), check = drag.querySelector('.done');
    const nDoing = q('.n-doing'), nDone = q('.n-done'), cur = q('.kcur');
    drag.style.zIndex = 5;

    function update(p) {
      const st = state(p);
      drag.style.transform = `translate(${st.card.x}px,${st.card.y}px) rotate(${st.lift * 3}deg) scale(${1 + st.lift * 0.05})`;
      drag.style.boxShadow = st.lift > 0.01
        ? `0 ${6 + st.lift * 16}px ${10 + st.lift * 26}px rgba(20,30,60,${0.14 + st.lift * 0.16}), 0 0 0 1px rgba(20,30,60,.05)`
        : '';
      place(sib, cardX(1), st.siblingY);
      check.style.transform = `scale(${st.check})`;
      done.style.borderColor = st.hot ? '#0A7AFF' : 'transparent';
      done.style.background = st.hot ? '#E6F0FF' : '';
      nDoing.textContent = st.dropped ? '1' : '2';
      nDone.textContent = st.dropped ? '2' : '1';
      if (cur) place(cur, st.cur.x - 3, st.cur.y - 2);
    }
    update(0);
    return { el, update };
  }

  // Cursor position in recorded-region coordinates, for driving the real cursor on the desk.
  const cursorAt = p => { const c = state(p).cur; return [c.x + ORIGIN.x, c.y + ORIGIN.y]; };

  return { make, cursorAt, W: 1112, H: 660 };
})();
