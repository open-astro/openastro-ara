// Switch look, with the page kept: the same sky under the other look's controls.
// What each piece of state in the page does then: page_state.test.js.
'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { openPage, D2R } = require('./whole_page.js');

const OPTICS = JSON.stringify({ focal_length_mm: 400, sensor_width_px: 6000, sensor_height_px: 4000, pixel_size_um: 3.76 });
const SIMPLE = { type: 'look', bare: true }, FULL = { type: 'look', bare: false };
const near = (a, b) => assert.ok(Math.abs(a - b) < 0.01, `${a} is not ${b}`);

// The page in Simple Mode or the full UI, and [go]: Switch look, as the app says it.
async function open(simple) {
  const p = await openPage({ optics: OPTICS, ...(simple ? { bare: '1' } : {}) });
  let turn = 0;
  // The app counts every switch; the page may have read none between two of them.
  p.go = (look, missed = 0) => p.cmd({ ...look, turn: (turn += 1 + missed) });
  p.framing = async () => { await p.pass(300); return p.said('framing').at(-1); };
  return p;
}
const marked = (p) => (p.stel.core.selection ? p.stel.core.selection.designations()[0] : null);
const shownOnSky = (p) => [p.stel.core.observer.yaw / D2R, p.stel.core.observer.pitch / D2R];

test('the look changes in the page as it stands: same place and zoom, other controls', async () => {
  const p = await open(false);
  Object.assign(p.stel.core.observer, { yaw: 1, pitch: 0.5 });
  p.stel.core.fov = 0.1;
  for (const look of [SIMPLE, FULL]) {
    await p.go(look);
    assert.equal(p.w.CHART, look.bare);
    assert.equal(p.root.classList.contains('bare'), look.bare);
    assert.deepEqual([p.stel.core.observer.yaw, p.stel.core.observer.pitch, p.stel.core.fov], [1, 0.5, 0.1]);
  }
});

test('the same switch said again changes nothing', async () => {
  const p = await open(true);
  await p.pick('M 31');
  await p.click('f-bare');
  await p.cmd({ ...SIMPLE, turn: 0 });
  assert.equal(p.w.frameOn, true);
});

for (const simple of [true, false]) {
  test(`a framing box open in the ${simple ? 'Simple' : 'full'} look is put away, its angle and mosaic too`, async () => {
    const p = await open(simple);
    await p.pick('M 31');
    await p.click(simple ? 'f-bare' : 'frame-btn');
    p.el('f-rot+').fire('pointerdown');
    await p.click('f-col+');
    assert.deepEqual([p.w.frameOn, p.w.frameRotDeg, p.w.frameCols], [true, 1, 2]);
    await p.go(simple ? FULL : SIMPLE);
    const at = p.w.frameRotDeg;
    await p.pass(2000);                     // the finger never came off the button
    assert.deepEqual([p.w.frameOn, at, p.w.frameRotDeg, p.w.frameCols, p.w.frameRows], [false, 0, 0, 1, 1]);
    assert.equal((await p.framing()).on, false);
  });
}

test("Simple Mode's pick stays marked through the full UI and back, and is not said again", async () => {
  const p = await open(true);
  await p.pick('M 31');
  await p.go(FULL);
  assert.equal(p.el('i-name').textContent, 'M 31', 'its card is the full UI\'s');
  await p.go(SIMPLE);
  assert.equal(marked(p), 'M 31');
  assert.equal(p.said('selection').length, 1);
});

test("a pick made in the full UI is put down, and Simple Mode's own is marked and framed again", async () => {
  const p = await open(true);
  await p.pick('M 31');
  await p.go(FULL);
  p.stel.core.selection = p.stel.obj('M 13');   // clicked a moment ago: not polled yet
  p.stel.lookAt(p.stel.obj('M 13').getInfo('radec'));
  const view = shownOnSky(p);
  await p.go(SIMPLE);
  await p.pass(1000);
  assert.equal(marked(p), 'M 31');
  assert.deepEqual(shownOnSky(p), view, 'the sky stays where it was');
  assert.equal(p.said('selection').length, 1, 'the app has this pick: it is not said again');
  await p.click('f-bare');
  const f = await p.framing();
  assert.deepEqual([f.on, f.name], [true, 'M 31']);
  near(f.targetRaDeg, 10.685); near(f.targetDecDeg, 41.269);
  near(f.raDeg, 10.685); near(f.decDeg, 41.269);
  near(shownOnSky(p)[0], 10.685);
  assert.match(p.el('f-snap').textContent, /125/, "by M 31's own angle, 35");
  // In the full UI its card is there again.
  await p.go(FULL);
  assert.deepEqual([p.el('i-name').textContent, p.el('info').style.display], ['M 31', 'block']);
});

test('Framing opens where the box was composed while the picked object is in it', async () => {
  const p = await open(true);
  await p.pick('M 31');
  Object.assign(p.stel.core.observer, { yaw: 11.2 * D2R, pitch: 41.5 * D2R });
  await p.click('f-bare');
  near((await p.framing()).raDeg, 11.2);
});

test('a box moved over the sky is told where it came to rest: a plan shoots there', async () => {
  const p = await open(true);
  await p.pick('M 31');
  await p.click('f-bare');
  near((await p.framing()).raDeg, 10.685);
  p.stel.core.observer.yaw = 11.5 * D2R;
  p.w.followFrame();
  await p.pass(500);
  const f = await p.framing();
  near(f.raDeg, 11.5);
  near(f.targetRaDeg, 10.685);
});

test('Framing in the full UI opens where the sky is, as before', async () => {
  const p = await open(false);
  await p.pick('M 31');
  p.stel.lookAt(p.stel.obj('M 13').getInfo('radec'));
  await p.click('frame-btn');
  near((await p.framing()).raDeg, 250.423);
});

test('a page loaded in the full UI has nothing for Simple Mode to frame until it picks', async () => {
  const p = await open(false);
  await p.pick('M 42');
  await p.go(SIMPLE);
  assert.deepEqual([marked(p), p.w.frameRaDeg, p.w.frameTargetRaDeg], [null, null, null]);
  assert.equal(p.el('f-bare').style.display, 'none');
  assert.deepEqual(p.said('selection'), []);
});

test('a place picked in Simple Mode, with no object, is still its pick after the full UI', async () => {
  const p = await open(true);
  await p.cmd({ type: 'goto', ra: 30, dec: 20, name: 'Comet', place: true, select: true });
  await p.go(FULL);
  assert.equal(p.w.placePick, null);
  await p.go(SIMPLE);
  assert.equal(p.w.placePick.name, 'Comet');
});

test('a pick the sky finds no more is still the one to frame', async () => {
  const p = await open(true);
  await p.pick('M 31');
  await p.go(FULL);
  await p.pick('M 13');
  p.stel.getObj = () => null;
  await p.go(SIMPLE);
  assert.equal(marked(p), null);
  near(p.w.frameTargetRaDeg, 10.685);
  assert.equal(p.said('selection').length, 1);
});

// The app replaces a switch the page has not read yet by the next one, so a page
// that could not read for a while sees the look it already has.
for (const simple of [true, false]) {
  test(`away and back in one go, unread (${simple ? 'Simple' : 'full UI'}): what was going on has ended too`, async () => {
    const p = await open(simple);
    await p.pick('M 31');
    await p.click(simple ? 'f-bare' : 'frame-btn');
    assert.equal((await p.framing()).on, true);
    const said = p.said('framing').length;
    await p.go(simple ? SIMPLE : FULL, 1);
    assert.equal(p.w.CHART, simple);
    assert.equal(p.w.frameOn, false);
    await p.framing();
    const [f] = p.said('framing').slice(said);
    assert.deepEqual([f.on, f.turn], [false, 2]);
    assert.equal(marked(p), simple ? 'M 31' : null);
    assert.equal(p.said('selection').length, simple ? 1 : 0);
  });
}

test('a box opened again just after it was put away is told again, though it is the same', async () => {
  const p = await open(true);
  await p.pick('M 31');
  await p.click('f-bare');
  assert.equal((await p.framing()).on, true);
  await p.cmd({ type: 'frameOff' });
  await p.click('f-bare');
  const said = p.said('framing').length;
  await p.framing();
  assert.equal(p.said('framing').length, said + 1);
  assert.equal(p.said('framing').at(-1).on, true);
});
