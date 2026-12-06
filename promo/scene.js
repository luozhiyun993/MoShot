// The windows that get captured in the screenshot video, and the annotations drawn on them.
// Everything is built by functions so the desk, the magnifier, the chat bubble and the pinned
// image can each hold their own copy of the same picture.
const SCN = (() => {
  const A = { x: 120, y: 70, w: 860, h: 540 };          // the report window, in desk coordinates
  const B = { x: 1030, y: 110, w: 400, h: 470 };        // the notes window
  const RED = '#FF3B30';

  // ---------- the report window ----------
  const BARS = [120, 140, 110, 150, 236, 170, 130];
  const DAYS = ['一', '二', '三', '四', '五', '六', '日'];
  const ROWS = [['王**', '应用商店', '138 0013 8000'], ['李**', '朋友推荐', '139 2206 4417'],
    ['陈**', '搜索', '186 5530 9021'], ['赵**', '应用商店', '137 8842 1605']];
  const rowTop = i => 224 + i * 70;

  function dash() {
    const el = document.createElement('div');
    el.className = 'win dash';
    el.dataset.c = '#FFFFFF';
    const bars = BARS.map((h, i) => `<i class="bar${i === 4 ? ' hot' : ''}" data-c="${i === 4 ? '#E7756A' : '#8FC3D8'}" style="left:${197 + i * 52}px;top:${484 - h}px;height:${h}px"></i><em style="left:${197 + i * 52}px">${DAYS[i]}</em>`).join('');
    const rows = ROWS.map((r, i) => `<div class="row" style="top:${rowTop(i)}px"><b>${r[0]}</b><span>${r[1]}</span><p>${r[2]}</p></div>`).join('');
    el.innerHTML = `
      <div class="titlebar" data-c="#F4F4F6"><i></i><i></i><i></i><em>数据周报</em></div>
      <div class="side" data-c="#F4F4F6"><span class="on">概览</span><span>渠道</span><span>用户</span><span>留存</span><span>设置</span></div>
      <div class="kpi" data-c="#F6F7FB" style="left:170px"><small>访问量</small><b>48,210</b><u class="up">↑ 12%</u></div>
      <div class="kpi" data-c="#F6F7FB" style="left:395px"><small>新用户</small><b>3,186</b><u class="up">↑ 32%</u></div>
      <div class="kpi" data-c="#F6F7FB" style="left:620px"><small>实时在线</small><b class="online">1,284</b><u class="live"><i class="live-dot"></i>实时</u></div>
      <div class="card" data-c="#FFFFFF" style="left:170px;width:400px"><h4>每日新用户</h4></div>
      ${bars}
      <div class="card" data-c="#FFFFFF" style="left:586px;width:244px"><h4>最新注册</h4></div>
      ${rows}`;
    return { el, online: el.querySelector('.online'), dot: el.querySelector('.live-dot') };
  }

  // ---------- the notes window ----------
  const SWATCHES = [['主色', '#2D3250'], ['强调色', '#E7756A'], ['提示色', '#F2B84B'], ['背景色', '#F9F0DF']];
  function note() {
    const el = document.createElement('div');
    el.className = 'win note';
    el.dataset.c = '#FFFDF5';
    el.innerHTML = `
      <div class="titlebar" data-c="#F4F4F6"><i></i><i></i><i></i><em>备忘录</em></div>
      <h3>配色规范</h3>
      ${SWATCHES.map(([name, hex]) => `<div class="sw"><i data-c="${hex}" style="background:${hex}"></i><b>${name}</b><span>${hex}</span></div>`).join('')}
      <p class="foot">圆角 12 · 间距 8 / 16 / 24</p>`;
    return { el };
  }

  // ---------- annotations (coordinates inside the report window) ----------
  const RECT = { x0: 386, y0: 55, x1: 614, y1: 165 };
  const ARROW = { x0: 328, y0: 232, x1: 400, y1: 254 };
  const TEXT = { x: 192, y: 216, value: '周五上线新版' };
  const BLOCK = 12;
  const MOS = { x: 594, y: rowTop(0) + 24, cols: 12, rows: 20 };
  const mosLine = i => rowTop(i) + 36;
  const MOS_PATH = [];
  for (let i = 0; i < 4; i++) {
    const xs = i % 2 ? [730, 602] : [602, 730];
    MOS_PATH.push([xs[0], mosLine(i)], [xs[1], mosLine(i)]);
  }
  const lengths = MOS_PATH.slice(1).map((p, i) => Math.hypot(p[0] - MOS_PATH[i][0], p[1] - MOS_PATH[i][1]));
  const total = lengths.reduce((a, b) => a + b, 0);
  function mosAt(p) {
    let d = Math.min(1, Math.max(0, p)) * total;
    for (let i = 0; i < lengths.length; i++) {
      if (d <= lengths[i]) {
        const k = d / lengths[i];
        return [MOS_PATH[i][0] + (MOS_PATH[i + 1][0] - MOS_PATH[i][0]) * k, MOS_PATH[i][1] + (MOS_PATH[i + 1][1] - MOS_PATH[i][1]) * k];
      }
      d -= lengths[i];
    }
    return MOS_PATH[MOS_PATH.length - 1];
  }
  // When the brush first reaches each block. A block the brush never reaches stays clear.
  // Each line of numbers is its own stroke: the pointer is up while it moves to the next line.
  const reveal = [];
  for (let r = 0; r < MOS.rows; r++) for (let c = 0; c < MOS.cols; c++) reveal.push(Infinity);
  for (let s = 0; s <= 600; s++) {
    const [x, y] = mosAt(s / 600);
    if (![0, 1, 2, 3].some(i => Math.abs(y - mosLine(i)) < 0.01)) continue;
    for (let r = 0; r < MOS.rows; r++) {
      for (let c = 0; c < MOS.cols; c++) {
        const cx = MOS.x + c * BLOCK + BLOCK / 2, cy = MOS.y + r * BLOCK + BLOCK / 2;
        if (Math.hypot(cx - x, cy - y) <= 15 && reveal[r * MOS.cols + c] === Infinity) reveal[r * MOS.cols + c] = s / 600;
      }
    }
  }
  let seed = 11;
  const rand = () => { seed = (seed * 16807) % 2147483647; return seed / 2147483647; };
  const INK = ['#8389A6', '#B9BDD0', '#DADDE8', '#9EA4BD', '#F1F2F6', '#C9CCDA', '#6F7696'];
  const PAPER = ['#FFFFFF', '#F6F7FA', '#FBFBFD'];
  const blockColor = [];
  for (let r = 0; r < MOS.rows; r++) {
    const y = MOS.y + r * BLOCK + BLOCK / 2;
    const onText = [0, 1, 2, 3].some(i => Math.abs(y - mosLine(i)) <= 11);
    for (let c = 0; c < MOS.cols; c++) {
      const pool = onText && c < 11 ? INK : PAPER;
      blockColor.push(pool[Math.floor(rand() * pool.length)]);
    }
  }

  function anno() {
    const el = document.createElement('div');
    el.className = 'anno';
    const blocks = reveal.map((at, i) => (at === Infinity ? '' :
      `<i data-i="${i}" style="left:${MOS.x + (i % MOS.cols) * BLOCK}px;top:${MOS.y + Math.floor(i / MOS.cols) * BLOCK}px;background:${blockColor[i]}"></i>`)).join('');
    el.innerHTML = `
      <div class="mos">${blocks}</div>
      <div class="a-rect"></div>
      <svg class="a-arrow" width="${A.w}" height="${A.h}"><line stroke="${RED}" stroke-width="4" stroke-linecap="round"/><polygon fill="${RED}"/></svg>
      <div class="a-text"><span></span><em></em></div>`;
    const rect = el.querySelector('.a-rect'), line = el.querySelector('line'), head = el.querySelector('polygon');
    const svg = el.querySelector('.a-arrow'), text = el.querySelector('.a-text span'), caret = el.querySelector('.a-text em');
    const textBox = el.querySelector('.a-text');
    const cells = [...el.querySelectorAll('.mos i')].map(n => [n, reveal[Number(n.dataset.i)]]);
    textBox.style.left = TEXT.x + 'px';
    textBox.style.top = TEXT.y + 'px';

    function update({ rect: r = 0, mosaic = 0, arrow = 0, chars = 0, caret: showCaret = false }) {
      rect.style.display = r > 0 ? 'block' : 'none';
      rect.style.left = RECT.x0 + 'px';
      rect.style.top = RECT.y0 + 'px';
      rect.style.width = Math.max(4, (RECT.x1 - RECT.x0) * r) + 'px';
      rect.style.height = Math.max(4, (RECT.y1 - RECT.y0) * r) + 'px';

      cells.forEach(([n, at]) => { n.style.display = mosaic > 0 && at <= mosaic ? 'block' : 'none'; });

      svg.style.display = arrow > 0.04 ? 'block' : 'none';
      const x = ARROW.x0 + (ARROW.x1 - ARROW.x0) * arrow, y = ARROW.y0 + (ARROW.y1 - ARROW.y0) * arrow;
      const angle = Math.atan2(ARROW.y1 - ARROW.y0, ARROW.x1 - ARROW.x0);
      const size = 17, spread = 0.46;
      const bx = x - Math.cos(angle) * size * 0.8, by = y - Math.sin(angle) * size * 0.8;
      line.setAttribute('x1', ARROW.x0); line.setAttribute('y1', ARROW.y0);
      line.setAttribute('x2', bx); line.setAttribute('y2', by);
      head.setAttribute('points', [[x, y],
        [x - Math.cos(angle - spread) * size, y - Math.sin(angle - spread) * size],
        [x - Math.cos(angle + spread) * size, y - Math.sin(angle + spread) * size]].map(p => p.join(',')).join(' '));

      textBox.style.display = chars > 0 || showCaret ? 'flex' : 'none';
      text.textContent = TEXT.value.slice(0, chars);
      caret.style.display = showCaret ? 'block' : 'none';
    }
    update({});
    return { el, update };
  }

  const DONE = { rect: 1, mosaic: 1, arrow: 1, chars: TEXT.value.length };

  // The annotated report at a given width, for the chat bubble and the pasted thumbnail.
  function mini(width) {
    const wrap = document.createElement('div');
    wrap.className = 'mini';
    wrap.style.width = width + 'px';
    wrap.style.height = Math.round(width * A.h / A.w) + 'px';
    const inner = document.createElement('div');
    inner.className = 'mini-inner';
    inner.style.transform = `scale(${width / A.w})`;
    const d = dash(), a = anno();
    a.update(DONE);
    inner.append(d.el, a.el);
    wrap.append(inner);
    return wrap;
  }

  return { A, B, RECT, ARROW, TEXT, mosAt, dash, note, anno, mini };
})();
