// The 0.1 intro video: recording a region to a GIF or MP4 (index.html).
// The scene lengths are the ones music.py assumes when a video gives it no structure.
(async () => {
  const T = { logo: 4, demo: 8, feat: 40, cta: 46, cmdA: 48.0, cmdB: 49.4 };
  await MO.ready();
  const v = MO.video(52);
  MO.opening(v, T);
  Object.assign(T, MO.rec(v, MO.$('#demo'), T.demo), T);
  MO.closing(v, T);
  MO.publish(v, T);
})();
