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
async function open(simple, more) {
  const p = await openPage({ optics: OPTICS, ...(simple ? { bare: '1' } : {}) }, more);
  let turn = 0;
  // The app counts every switch; the page may have read none between two of them.
  p.go = (look, missed = 0) => p.cmd({ ...look, turn: (turn += 1 + missed) });
  p.framing = async () => { await p.pass(300); return p.said('framing').at(-1); };
  return p;
}
const START = Date.UTC(2026, 11, 16, 22) / 86400e3 + 40587;   // the page's first hour, as its engine counts
// What the app was told is picked, and whether that was only said again.
const picks = (p) => p.said('selection').map((s) => [s.object && s.object.name, s.again]);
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

test("Simple Mode's pick stays marked through the full UI and back, and is said again, as no new pick", async () => {
  const p = await open(true);
  await p.pick('M 31');
  await p.go(FULL);
  assert.equal(p.el('i-name').textContent, 'M 31', 'its card is the full UI\'s');
  assert.equal(p.said('selection').length, 1);
  await p.go(SIMPLE);
  assert.equal(marked(p), 'M 31');
  assert.deepEqual(picks(p), [['M 31', undefined], ['M 31', true]]);
});

// An altitude is of a place and an hour. The app starts what is up, so it has to
// hear where its pick stands when either changed, whatever look that was in.
const SITE = { type: 'site', lat: -35, lon: 149, elev: 0 };
const PLACE = { type: 'goto', ra: 30, dec: 20, name: 'Comet', place: true, select: true };
for (const [what, pick, name] of [
  ['object', (p) => p.pick('M 31'), 'M 31'], ['place', (p) => p.cmd(PLACE), 'Comet'],
]) {
  test(`a picked ${what}, at another site or a later hour: the app gets its altitude of now`, async () => {
    // The sky turns 10 degrees an hour; what is picked stands at its dec less that.
    const p = await open(true, { tilt: (mjd, at) => (mjd - START) * 240 + (at.latitude < 0 ? 5 : 0) });
    await pick(p);
    const first = p.said('selection').at(-1).object;
    await p.go(FULL);
    await p.pass(6 * 3600e3);
    await p.go(SIMPLE);
    let { object, again } = p.said('selection').at(-1);
    assert.deepEqual([object.name, again], [name, true]);
    near(object.altDeg, first.altDeg - 60);
    // Another site: in Simple Mode, and in the full UI.
    const said = p.said('selection').length;
    await p.cmd(SITE);
    assert.equal(p.said('selection').length, said + 1);
    ({ object, again } = p.said('selection').at(-1));
    assert.deepEqual([object.name, again], [name, true]);
    near(object.maxAltDeg, 90 - Math.abs(-35 - object.decDeg));
    near(object.altDeg, first.altDeg - 65);
    await p.go(FULL);
    await p.cmd({ ...SITE, lat: 60 });
    assert.equal(p.said('selection').length, said + 1, 'the full UI has its own card');
    await p.go(SIMPLE);
    near(p.said('selection').at(-1).object.maxAltDeg, 90 - Math.abs(60 - object.decDeg));
  });
}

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
  assert.deepEqual(picks(p), [['M 31', undefined], ['M 31', true]], 'never the one of the full UI');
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

test('a box that is on stays on its place in the sky when the site changes', async () => {
  // The view keeps its place over the ground, so there it has another sky.
  const p = await open(true, { tilt: (t, at) => (at.latitude < 0 ? 30 : 0) });
  await p.pick('M 31');
  await p.click('f-bare');
  p.stel.core.observer.yaw = 11 * D2R;
  p.w.followFrame();
  near((await p.framing()).raDeg, 11);
  await p.cmd(SITE);
  p.w.followFrame();
  await p.pass(1000);
  const f = await p.framing();
  assert.deepEqual([f.on, f.name], [true, 'M 31']);
  near(f.raDeg, 11); near(f.decDeg, 41.269);
  near(f.targetRaDeg, 10.685);
});

test('another site is the whole of it for the engine: latitude, longitude and elevation', async () => {
  const p = await open(false);
  await p.cmd({ ...SITE, elev: 2400 });
  const { latitude, longitude, elevation } = p.stel.core.observer;
  near(latitude / D2R, -35); near(longitude / D2R, 149);
  assert.equal(elevation, 2400);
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
    assert.deepEqual(picks(p), simple ? [['M 31', undefined], ['M 31', true]] : []);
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

test('a sky that was moved clear of a card in Simple Mode stands in the middle again in the full UI', async () => {
  const p = await open(true);
  const SIDE = { type: 'cover', px: 0, foot: 8, behind: false, left: 8, top: 64, right: 92, pick: 300, pickHigh: 200, held: false, filled: 0 };
  Object.assign(p.w, { innerWidth: 1470, innerHeight: 890 });
  await p.pick('M 31');
  p.w._aimedUntil = p.now() + 1;            // a search put it in the middle
  await p.cmd(SIDE);
  const sky = p.el('stel-canvas').style;
  assert.match(sky.left, /^-\d+px$/, 'precondition: moved');
  await p.go(FULL);
  assert.deepEqual([sky.left, sky.width, sky.top, sky.height], ['', '', '', '']);
  await p.go(SIMPLE);
  // The app does not say its cover again: the page still knows it.
  assert.match(sky.left, /^-\d+px$/);
  assert.ok(p.root.classList.contains('side'));
});
