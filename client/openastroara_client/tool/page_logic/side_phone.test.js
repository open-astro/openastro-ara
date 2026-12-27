// Simple Mode (?bare=1) sideways: the page runs under the app's banner and bar, and
// the app says where they are (`top` in its `cover`). Without that the page is
// upright, however wide it is.
'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { openPage } = require('./whole_page.js');
const { loadPageFunctions } = require('./load_page.js');

const SIDE = { type: 'cover', px: 0, foot: 21, behind: false, left: 47, top: 64, right: 131, pick: 0, pickHigh: 0, held: false, filled: 0 };

async function page() {
  const p = await openPage({ bare: '1', simple: '1' });
  Object.assign(p.w, { innerWidth: 844, innerHeight: 390 });
  return p;
}
const edges = (p) => ['--left', '--top', '--right'].map((k) => p.root.style.getPropertyValue(k));
const has = (p, c) => p.root.classList.contains(c);

test('only a cover that says where the banner ends makes the page a sideways one', async () => {
  const p = await page();
  await p.cmd({ type: 'cover', px: 56, foot: 152, behind: false });
  assert.equal(has(p, 'side'), false);
  await p.cmd(SIDE);
  assert.equal(has(p, 'side'), true);
  assert.deepEqual(edges(p), ['47px', '64px', '131px']);
  await p.cmd({ type: 'cover', px: 56, foot: 152, behind: false });
  assert.equal(has(p, 'side'), false, 'turned upright again');
  assert.deepEqual([edges(p)[0], edges(p)[2]], ['16px', '16px'], 'no margin was told');
  await p.cmd({ type: 'cover', px: 56, foot: 152, behind: false, left: 192, right: 192 });
  assert.deepEqual([has(p, 'side'), edges(p)[0], edges(p)[2]], [false, '192px', '192px'], "the app's column");
});

test('an hour that was picked stays at every size of the page', async () => {
  for (const [w, h] of [[390, 844], [667, 375], [744, 1133], [700, 600], [1470, 890]]) {
    for (const cover of [SIDE, { type: 'cover', px: 0, foot: 152, behind: false }]) {
      const p = await page();
      Object.assign(p.w, { innerWidth: w, innerHeight: h, matchMedia: () => ({ matches: true }) });
      await p.cmd(cover);
      await p.click('t+1h');
      p.w.renderClock();
      assert.ok(has(p, 'pinned'), `${w}x${h}`);
    }
  }
});

test('one of the app\'s cards beside the page puts its line of advice away', async () => {
  const p = await page();
  await p.cmd({ ...SIDE, quiet: true });
  assert.equal(has(p, 'quiet'), true);
  await p.cmd(SIDE);
  assert.equal(has(p, 'quiet'), false);
});

test("while the app asks for or follows a Go to the page's buttons rest", async () => {
  const p = await page();
  await p.cmd({ ...SIDE, pick: 300, pickHigh: 188, held: true });
  assert.deepEqual([has(p, 'held'), p.el('bare-tools').inert], [true, true]);
  await p.cmd({ ...SIDE, pick: 300, pickHigh: 188 });
  assert.deepEqual([has(p, 'held'), p.el('bare-tools').inert], [false, false]);
  await p.cmd({ ...SIDE, held: true });
  await p.cmd({ type: 'cover', px: 56, foot: 152, behind: false });
  assert.deepEqual([has(p, 'held'), p.el('bare-tools').inert], [false, false], 'turned upright');
});

test('an object picked sideways closes the Time card, whose corner the object takes', async () => {
  const p = await page();
  await p.cmd(SIDE);
  await p.click('t-bare');
  assert.equal(has(p, 'timed'), true, 'precondition');
  await p.pick('M 42');
  assert.equal(has(p, 'timed'), false);
});

// The page's sums alone, for an object at a place on the screen.
function sums(at, more = {}) {
  const looked = [];
  const p = loadPageFunctions(['pickRoom', 'clearOfPick'], {
    CHART: true, side: { left: 47, top: 64, right: 131, foot: 21, pick: 300, pickHigh: 188, behind: false }, SIDE_TOOLS: 68,
    _pickAside: false, _pickSeen: null, _aimedUntil: 0, frameOn: false, placePick: null,
    stel: { core: { selection: {}, observer: {}, lock: 1 }, convertFrame: () => 'there', lookAt: (v) => looked.push(v) },
    selKey: () => 'M 42', pickPlaceOnScreen: () => at, placeFrame() {},
    window: { innerWidth: 844, innerHeight: 390 }, ...more,
  });
  p.clearOfPick();
  return { p, looked };
}

test("an object under the app's card comes out from under it", () => {
  const { p, looked } = sums({ x: 600, y: 300 });
  assert.deepEqual([looked, p._pickAside], [['there'], true]);
  const room = p.pickRoom();
  assert.deepEqual([room.x, room.x + room.w], [115, 844 - 131 - 300 - 8], 'between the buttons and the card');
});

test('an object in sight leaves the sky as it is, and one under the bar does not', () => {
  assert.deepEqual(sums({ x: 300, y: 200 }).looked, []);
  assert.deepEqual(sums({ x: 600, y: 90 }).looked, [], 'over the card');
  assert.deepEqual(sums({ x: 800, y: 90 }).looked, ['there']);
});

test('upright no object is moved', () => {
  const { p, looked } = sums({ x: 600, y: 300 }, { side: null });
  assert.deepEqual([looked, p.pickRoom()], [[], null]);
});
