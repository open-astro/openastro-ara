// The first view of the sky: the ground takes the bottom 30 % of the screen.
'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { loadPageFunctions } = require('./load_page.js');

const { startPitch } = loadPageFunctions(['startPitch'], { Math });

// Where the horizon lands, 0 = top and 1 = bottom. The engine's projection is
// stereographic, and its field of view spans the short side of the screen.
function horizon(fov, w, h) {
  const halfHeight = 2 * Math.tan(fov / 4) * Math.max(1, h / w);
  return 0.5 + (2 * Math.tan(startPitch(fov, w, h) / 2)) / halfHeight / 2;
}

test('the ground takes 30 % of the screen, wide or upright', () => {
  for (const [w, h] of [[1280, 800], [2212, 1470], [800, 800], [390, 844]]) {
    assert.ok(Math.abs(horizon(Math.PI / 2, w, h) - 0.7) < 1e-9, `${w}x${h}`);
  }
});

test('a page loaded before it has a size still looks up from the horizon', () => {
  assert.equal(startPitch(Math.PI / 2, 0, 0), startPitch(Math.PI / 2, 800, 800));
});

// The page can load before its view has a size (a launch behind other screens).
function started() {
  const o = { yaw: 0, pitch: 0 };
  const p = loadPageFunctions(['startPitch', 'aimStart', 'onResize'], {
    Math, D2R: Math.PI / 180, startView: null, stel: { core: { observer: o } },
    window: { innerWidth: 0, innerHeight: 0 }, araIdleThrottle: { wake() {} }, placeFrame() {},
  });
  const size = (w, h) => { Object.assign(p.window, { innerWidth: w, innerHeight: h }); p.onResize(); };
  p.aimStart();
  return { o, size };
}

test('the first view is aimed again once the page has its size', () => {
  const { o, size } = started();
  size(390, 844);
  assert.equal(o.pitch, startPitch(Math.PI / 2, 390, 844));
});

test('a view somebody moved keeps its place at a new size', () => {
  const { o, size } = started();
  o.yaw = 1;
  size(390, 844);
  o.yaw = 0;
  size(400, 900);
  assert.equal(o.pitch, startPitch(Math.PI / 2, 0, 0));
});
