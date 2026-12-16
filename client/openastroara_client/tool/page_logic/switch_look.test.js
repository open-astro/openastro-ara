// Switch look, with the page kept: the same sky under the other look's controls.
'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { loadPageFunctions } = require('./load_page.js');

const obj = (...names) => ({ designations: () => names });

// The page with [sel] picked, in Simple Mode (chart) or the full UI.
function page(chart, sel) {
  const calls = [];
  const classes = new Set(chart ? ['bare'] : []);
  const core = { selection: sel || 0, fov: 0.1, observer: { yaw: 1, pitch: 2 } };
  const p = loadPageFunctions(['setLook', 'selKey', 'syncSelection'], {
    CHART: chart, stel: { core }, curKey: ' ', placePick: null,
    simplePick: { key: null, place: null, raDeg: null, decDeg: null, name: '' },
    frameOn: false, frameRotDeg: 0, frameCols: 1, frameRows: 1,
    frameRaDeg: 10, frameDecDeg: 41, frameTargetName: 'M 31',
    toggleFrame(on) { calls.push(['toggleFrame', on]); p.frameOn = on; },
    renderFramePanel() { calls.push(['renderFramePanel', p.CHART]); },
    renderInfo(s) { calls.push(['renderInfo', s && s.designations()[0], p.CHART]); },
    dropMove() {}, goNow() {}, LOOK_TURN: 0,
    araIdleThrottle: { wake() {} },
    document: { documentElement: { classList: { toggle: (c, on) => (on ? classes.add(c) : classes.delete(c)) } } },
  });
  p.syncSelection();
  calls.length = 0;
  return { p, core, calls, classes };
}

test('the look changes in the page as it stands: same place and zoom, other controls', () => {
  const { p, core, classes, calls } = page(false);
  const before = JSON.stringify([core.fov, core.observer]);
  p.setLook(true);
  assert.equal(p.CHART, true);
  assert.ok(classes.has('bare'));
  assert.deepEqual(calls.at(-1), ['renderFramePanel', true], 'the framing controls are redrawn for the new look');
  p.setLook(false);
  assert.equal(p.CHART, false);
  assert.equal(classes.has('bare'), false);
  assert.equal(JSON.stringify([core.fov, core.observer]), before);
});

test('the look it already has changes nothing', () => {
  const { p, calls } = page(true);
  p.frameOn = true;
  p.setLook(true);
  assert.deepEqual(calls, []);
  assert.equal(p.frameOn, true);
});

for (const chart of [true, false]) {
  test(`a framing box open in the ${chart ? 'Simple' : 'full'} look is put away, its angle and mosaic too`, () => {
    const { p } = page(chart);
    Object.assign(p, { frameOn: true, frameRotDeg: 30, frameCols: 3, frameRows: 2 });
    p.setLook(!chart);
    assert.deepEqual([p.frameOn, p.frameRotDeg, p.frameCols, p.frameRows], [false, 0, 1, 1]);
  });
}

test("Simple Mode's pick stays marked through the full UI and back, and is not said again", () => {
  const { p, core, calls } = page(true, obj('M 31'));
  p.setLook(false);
  p.setLook(true);
  assert.equal(core.selection.designations()[0], 'M 31');
  assert.equal(p.frameRaDeg, 10);
  assert.equal(calls.some((c) => c[0] === 'renderInfo'), false);
});

test("a pick made in the full UI is put down, not handed to Simple Mode's plan", () => {
  const { p, core, calls } = page(true, obj('M 31'));
  p.setLook(false);
  core.selection = obj('M 42');          // clicked a moment ago: not polled yet
  Object.assign(p, { frameRaDeg: 83, frameDecDeg: -5, frameTargetName: 'M 42' });
  p.setLook(true);
  assert.equal(core.selection, 0);
  assert.deepEqual([p.frameRaDeg, p.frameDecDeg, p.frameTargetName], [10, 41, 'M 31'], "Framing is on Simple Mode's own pick");
  // While the page is still the full UI: postSelection then posts nothing.
  assert.deepEqual(calls.filter((c) => c[0] === 'renderInfo').at(-1), ['renderInfo', null, false]);
  calls.length = 0;
  p.syncSelection();
  assert.deepEqual(calls, [], 'nor a moment later');
});

test('a page loaded in the full UI has nothing for Simple Mode to frame until it picks', () => {
  const { p } = page(false, obj('M 42'));
  p.setLook(true);
  assert.equal(p.frameRaDeg, null);
});

test('a place picked in Simple Mode, with no object, is still its pick after the full UI', () => {
  const { p } = page(true);
  const place = { name: 'Comet', raDeg: 10, decDeg: 41 };
  p.placePick = place;
  p.setLook(false);
  assert.equal(p.placePick, null);
  p.setLook(true);
  assert.equal(p.placePick, place);
});
