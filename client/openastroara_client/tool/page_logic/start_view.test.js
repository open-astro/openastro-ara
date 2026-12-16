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
