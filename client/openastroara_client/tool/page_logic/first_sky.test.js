// The first sky: the page says `ready` once it has really drawn, so the app
// never shows the tiles and the stars filling in, and it stays dark until then.
'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { loadPageFunctions } = require('./load_page.js');

const { araFirstSky } = loadPageFunctions(['araFirstSky'], { Math });
const sky = () => ({ loading: 0, loadedAt: 0, lastFrame: 0, drewMs: 0 });

// Frames every [step] ms; `loaded` is when the last file came. The time of the
// frame that says yes.
function drawnAt(step, loaded = 0) {
  const s = sky();
  for (let t = 1000; t < 60000; t += step) {
    s.loading = t - 1000 < loaded ? 1 : 0;
    if (araFirstSky(s, t)) return t - 1000;
  }
  return null;
}

test('it has drawn when the opening fades are over', () => {
  const at = drawnAt(16);
  assert.ok(at >= 600 && at < 630, `${at}`);
});

test('a file still on its way holds it back, until a moment after it came', () => {
  const at = drawnAt(16, 1000);
  assert.ok(at >= 1150 && at < 1190, `${at}`);
});

test('a slow page, three frames a second, needs as many frames and so more time', () => {
  assert.ok(drawnAt(333) >= 1900);
});

test('a file that never comes does not hold it back for good', () => {
  assert.ok(drawnAt(16, 1e9) < 4100);
});

// The page's own loop around it, with frames and timers run by hand.
function page() {
  const posts = [], frames = [], timers = [];
  let now = 1000;
  const classes = new Set(), status = { style: {} };
  const p = loadPageFunctions(['araFirstSky', 'watchFirstSky'], {
    Math, araSky: { ready: false, ...sky() },
    performance: { now: () => now },
    window: { requestAnimationFrame: (cb) => frames.push(cb) },
    document: { documentElement: { classList: classes }, getElementById: () => status },
    araIdleThrottle: { wake() {} },
    setTimeout: (cb, ms) => timers.push([cb, ms]),
    say: (o) => posts.push(o.type),
  });
  const frame = () => { now += 16; frames.splice(0).forEach((cb) => cb()); };
  return { p, posts, classes, status, timers, frame };
}

test('ready is said once, and the dark is lifted with it', () => {
  const { p, posts, classes, status, timers, frame } = page();
  p.watchFirstSky();
  for (let i = 0; i < 20; i++) frame();
  assert.deepEqual([posts.length, classes.size], [0, 0]);
  for (let i = 0; i < 30; i++) frame();
  timers[0][0]();
  assert.deepEqual(posts, ['ready']);
  assert.ok(classes.has('drawn'));
  assert.equal(status.style.display, 'none');
});

test('a page that gets no frame says ready after a moment and stays dark until it has drawn', () => {
  const { p, posts, classes, timers, frame } = page();
  p.watchFirstSky();
  assert.equal(timers[0][1], 1500);
  timers[0][0]();
  assert.deepEqual(posts, ['ready']);
  assert.equal(classes.has('drawn'), false);
  for (let i = 0; i < 50; i++) frame();
  assert.equal(classes.has('drawn'), true);
  assert.deepEqual(posts, ['ready']);
});
