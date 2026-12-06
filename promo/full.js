// The complete introduction (full.html): the screenshot demo, then the recording demo, between
// the usual opening and ending. It is longer than the other videos, so it tells music.py where
// its sections are.
(async () => {
  const T = { logo: 4, demo: 8, shot: 8, rec: 40, feat: 72, cta: 78, cmdA: 80.0, cmdB: 81.4 };
  await MO.ready();
  const v = MO.video(84);
  MO.opening(v, T);

  const shotRoot = MO.$('#demo-shot'), recRoot = MO.$('#demo-rec');
  const shot = MO.shot(v, shotRoot, T.shot);
  const rec = MO.rec(v, recRoot, T.rec, {
    headers: [
      ['换成 ⌃⌘R，就是录屏', '同样的框选，这次录下来的是会动的画面'],
      ['框选要录的区域', '拖拽框选 · 单击选窗口 · 空格选全屏'],
      ['开始录制', '再按一次 ⌃⌘R，或者点「停止」，录制就结束'],
      ['GIF 还是 MP4，录完再定', '每次录制保留一份母带，两种格式随时切换，不用重录'],
      ['拖进聊天，直接发出去', '把预览图拖进聊天窗口；也可以点「复制」再粘贴'],
    ],
  });
  [[shotRoot, T.shot, T.rec], [recRoot, T.rec, T.feat]].forEach(([root, t0, t1]) => {
    const label = MO.$('.chapter', root);
    v.tl.fromTo(label, { autoAlpha: 0, x: 60 }, { autoAlpha: 1, x: 0, duration: 0.45, ease: 'back.out(1.6)' }, t0 + 0.3);
    v.tl.to(label, { autoAlpha: 0, x: 40, duration: 0.25, ease: 'power2.in' }, t1 - 0.45);
    v.cue(t0 + 0.3, 'pop', 0.9);
  });

  MO.closing(v, T);
  MO.publish(v, { ...T, shotSteps: shot, recSteps: rec }, { demo: T.demo, feat: T.feat, cta: T.cta, drops: [T.shot, T.rec] });
})();
