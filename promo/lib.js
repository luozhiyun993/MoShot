// Shared by every MoShot video: helpers, the opening (hook and logo), the ending (feature grid
// and call to action), and the player. A page's own script builds a video from these and from
// the demo parts in part-rec.js and part-shot.js.
//
// Each video is one paused GSAP timeline plus a list of "ticks". Everything on screen is a
// function of the timeline time, so the renderer can ask for any frame with MOSHOT.seek(t).
const MO = (() => {
  const $ = (s, r = document) => r.querySelector(s);
  const $$ = (s, r = document) => [...r.querySelectorAll(s)];
  const clamp = (v, a = 0, b = 1) => Math.min(b, Math.max(a, v));
  const seg = (t, a, b) => clamp((t - a) / (b - a));
  const EASE = {
    io: gsap.parseEase('power2.inOut'), out: gsap.parseEase('power3.out'), back: gsap.parseEase('back.out(2)'), lin: t => t,
  };

  // Keyframe interpolation for values that are easier to describe as a path than as tweens.
  function kf(t, frames) {
    if (t <= frames[0][0]) return frames[0][1];
    for (let i = 1; i < frames.length; i++) {
      if (t <= frames[i][0]) {
        const [t0, v0] = frames[i - 1], [t1, v1, e] = frames[i];
        if (t1 === t0) return v1;
        const k = EASE[e || 'io']((t - t0) / (t1 - t0));
        return v0.map((a, j) => a + (v1[j] - a) * k);
      }
    }
    return frames[frames.length - 1][1];
  }

  // Lookups inside one demo. A page can hold two demos whose elements share ids.
  function scope(root) {
    const one = (s, r = root) => r.querySelector(s);
    const many = (s, r = root) => [...r.querySelectorAll(s)];
    return { $: one, $$: many, all: (...selectors) => selectors.flatMap(s => many(s)) };
  }

  async function ready() {
    await Promise.all([
      document.fonts.load('700 40px "SF Rounded"'), document.fonts.load('500 40px "SF Mono X"'),
      document.fonts.load('700 40px "Yuanti SC"'), document.fonts.load('500 40px "PingFang SC"'),
      ...$$('img').map(i => i.decode().catch(() => {})),
    ]);
    await document.fonts.ready;
  }

  function video(DUR) {
    const CUES = [];
    return {
      DUR, CUES, ticks: [], tl: gsap.timeline({ paused: true }),
      cue: (t, type, gain = 1) => CUES.push({ t: Math.round(t * 1000) / 1000, type, gain }),
    };
  }

  // Backdrop, the three struck-out lines and the logo. T: logo, demo (when the first demo starts), cta.
  function opening({ tl, ticks, cue }, T) {
    const doodles = $$('.dd');
    ticks.push(t => doodles.forEach((d, i) => {
      d.style.transform = `translate(${Math.sin(t * 0.7 + i * 1.7) * 7}px,${Math.cos(t * 0.55 + i * 2.3) * 7}px)`;
    }));
    tl.to('#doodles', { opacity: 0, duration: 0.3 }, T.demo - 0.4).to('#doodles', { opacity: 0.75, duration: 0.5 }, T.cta);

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

    tl.set('#logo', { autoAlpha: 1 }, T.logo);
    tl.from('.logo-icon', { duration: 0.7, scale: 0, rotation: -28, ease: 'back.out(1.7)' }, T.logo);
    cue(T.logo, 'pop', 1.3);
    tl.from('.wordmark span', { duration: 0.5, y: 100, opacity: 0, stagger: 0.05, ease: 'back.out(2)' }, T.logo + 0.3);
    if ($('.wordmark .ver')) {
      tl.from('.wordmark .ver', { duration: 0.45, scale: 0, rotation: -24, ease: 'back.out(2.6)' }, T.logo + 0.85);
      cue(T.logo + 0.85, 'pop', 0.9);
    }
    tl.from('.tagline', { duration: 0.45, y: 34, opacity: 0, ease: 'power3.out' }, T.logo + 1.1);
    tl.to('.underline path', { strokeDashoffset: 0, duration: 0.45, ease: 'power2.out' }, T.logo + 1.5);
    cue(T.logo + 1.5, 'scratch');
    tl.from('.logo-sub', { duration: 0.5, y: 24, opacity: 0, ease: 'power3.out' }, T.logo + 2.0);
    tl.to('.logo-icon', { rotation: 4, y: -10, duration: 2.6, ease: 'sine.inOut' }, T.logo + 0.8);
    tl.to('#logo', { duration: 0.4, scale: 0.9, opacity: 0, y: -70, ease: 'power2.in' }, T.demo - 0.45);
    cue(T.demo - 0.5, 'whoosh');
    tl.set('#logo', { autoAlpha: 0 }, T.demo);
  }

  // Feature grid and call to action. T: feat, cta, cmdA, cmdB (when the command is typed).
  function closing({ tl, ticks, cue }, T) {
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

    tl.set('#cta', { autoAlpha: 1 }, T.cta - 0.02);
    tl.from('.cta-icon', { duration: 0.7, scale: 0, rotation: -30, ease: 'back.out(1.8)' }, T.cta);
    cue(T.cta, 'pop', 1.4);
    tl.from('.cta-name', { duration: 0.5, y: 70, opacity: 0, ease: 'back.out(1.8)' }, T.cta + 0.25);
    tl.from('.cta-tag', { duration: 0.45, y: 30, opacity: 0, ease: 'power3.out' }, T.cta + 0.6);
    tl.from('.badges span', { duration: 0.4, scale: 0.5, opacity: 0, stagger: 0.12, ease: 'back.out(2.2)' }, T.cta + 1.0);
    tl.from('.term', { duration: 0.5, y: 50, opacity: 0, ease: 'power3.out' }, T.cta + 1.5);
    tl.from('.repo', { duration: 0.5, y: 24, opacity: 0, ease: 'power3.out' }, T.cmdB + 0.3);
    cue(T.cmdB + 0.3, 'ding');
    const COMMAND = 'brew install --cask luozhiyun993/tap/moshot';
    const cmd = $('#cmd'), caret = $('#caret');
    for (let i = 0; i < COMMAND.length; i += 2) cue(T.cmdA + (T.cmdB - T.cmdA) * (i / COMMAND.length), 'type', 0.6);
    ticks.push(t => {
      cmd.textContent = COMMAND.slice(0, Math.round(seg(t, T.cmdA, T.cmdB) * COMMAND.length));
      caret.style.opacity = t > T.cmdB && Math.floor((t - T.cmdB) * 2) % 2 ? 0 : 1;
    });
  }

  // ---------- pieces used inside a demo ----------

  // A demo slides its frame up at t0 and shrinks it away just before t1.
  function frameInOut({ tl, cue }, root, t0, t1) {
    const frame = root.querySelector('#frame');
    tl.set(root, { autoAlpha: 1 }, t0 - 0.05);
    tl.from(frame, { duration: 0.75, y: 1000, ease: 'power3.out' }, t0 - 0.05);
    return () => {
      tl.to(frame, { duration: 0.36, scale: 0.88, autoAlpha: 0, y: -30, ease: 'power2.in' }, t1 - 0.4);
      cue(t1 - 0.4, 'whoosh');
      tl.set(root, { autoAlpha: 0 }, t1);
    };
  }

  // The numbered step title above the frame.
  function headers({ tl }, root) {
    const holder = root.querySelector('#headers');
    return (num, title, sub, t0, t1) => {
      const el = document.createElement('div');
      el.className = 'hdr';
      el.innerHTML = `<div class="num h">${num}</div><div><div class="ttl h">${title}</div><div class="sub">${sub}</div></div>`;
      holder.append(el);
      gsap.set(el, { autoAlpha: 0 });
      tl.fromTo(el, { autoAlpha: 0, y: 34 }, { autoAlpha: 1, y: 0, duration: 0.4, ease: 'power3.out' }, t0);
      tl.to(el, { autoAlpha: 0, y: -26, duration: 0.24, ease: 'power2.in' }, t1 - 0.26);
    };
  }

  // Key caps that pop in, get pressed one after another, and leave.
  const PRESSED = '0 0 0 2px rgba(45,50,80,.16), 0 4px 0 #C9CCDA, 0 10px 16px rgba(30,40,70,.3)';
  function keys({ tl, cue }, caps, shown, presses, gone) {
    tl.fromTo(caps, { autoAlpha: 0, y: 90, scale: 0.8 },
      { autoAlpha: 1, y: 0, scale: 1, duration: 0.4, stagger: 0.07, ease: 'back.out(1.8)' }, shown);
    caps.forEach((k, i) => {
      tl.to(k, { y: 12, boxShadow: PRESSED, duration: 0.07, ease: 'power2.out' }, presses[i]);
      cue(presses[i], 'key', i === caps.length - 1 ? 1.3 : 1);
    });
    tl.to(caps, { color: '#E7756A', duration: 0.1 }, presses[presses.length - 1]);
    tl.to(caps, { autoAlpha: 0, scale: 0.7, y: -40, duration: 0.3, stagger: 0.04, ease: 'power2.in' }, gone);
  }

  // A ring that spreads from each click: clicks is [[time, [x, y]], …].
  function rings({ tl, cue }, holder, clicks) {
    clicks.forEach(([t, [x, y]]) => {
      const ring = document.createElement('div');
      ring.className = 'ring';
      ring.style.left = x + 'px';
      ring.style.top = y + 'px';
      holder.append(ring);
      gsap.set(ring, { autoAlpha: 0 });
      tl.fromTo(ring, { autoAlpha: 0.9, scale: 0.3 }, { autoAlpha: 0, scale: 1.4, duration: 0.45, ease: 'power2.out', immediateRender: false }, t);
      cue(t, 'click');
    });
  }

  // Camera over the 1536×864 desk: frames is [[time, [scale, focusX, focusY]], …].
  function camera({ ticks }, cam, frames) {
    ticks.push(t => {
      const [s, fx, fy] = kf(t, frames);
      const tx = clamp(768 - fx * s, 1536 - 1536 * s, 0), ty = clamp(432 - fy * s, 864 - 864 * s, 0);
      cam.style.transform = `translate(${tx}px,${ty}px) scale(${s})`;
    });
  }

  // Publishes the video as window.MOSHOT. `structure` tells music.py where the sections are
  // when they differ from the 52-second layout.
  function publish({ tl, ticks, DUR, CUES }, T, structure) {
    const seek = t => { tl.time(t, false); ticks.forEach(f => f(t)); };
    seek(0);
    window.MOSHOT = { DUR, CUES: CUES.sort((a, b) => a.t - b.t), T, seek, STRUCTURE: structure || null };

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
  }

  return { $, $$, clamp, seg, EASE, kf, scope, ready, video, opening, closing, frameInOut, headers, keys, rings, camera, publish };
})();
