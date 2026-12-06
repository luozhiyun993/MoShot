// The 0.2 video: screenshot, annotate, pin (shot.html). Same scene lengths as timeline.js.
(async () => {
  const T = { logo: 4, demo: 8, feat: 40, cta: 46, cmdA: 48.0, cmdB: 49.4 };
  await MO.ready();
  const v = MO.video(52);
  MO.opening(v, T);
  Object.assign(T, MO.shot(v, MO.$('#demo'), T.demo), T);
  MO.closing(v, T);
  MO.publish(v, T);
})();
