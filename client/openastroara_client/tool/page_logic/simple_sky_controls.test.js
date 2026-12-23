// Simple Mode's own controls on the sky page (ADR 0027, gaps 6, 7 and 9): the
// Layers card, the time bar with its amber line, and the mosaic in its Framing
// card. Each is the full UI's control in Simple Mode's size, over the same sky.
'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { openPage } = require('./whole_page.js');
const { pageSource } = require('./load_page.js');

const OPTICS = JSON.stringify({ focal_length_mm: 400, sensor_width_px: 6000, sensor_height_px: 4000, pixel_size_um: 3.76 });
const CATALOGS = [{ id: 'messier', name: 'Messier', group: 'Catalogues' }];
const MESSIER = [{ ra_deg: 10.68, dec_deg: 41.27, magnitude: 3.4 }];

async function simple(more) {
  return openPage({ bare: '1', optics: OPTICS }, {
    answer: (method, url) => (url === '/aracat' ? CATALOGS : url.startsWith('/aracat/messier') ? MESSIER : undefined),
    ...more,
  });
}
// The newest row of [list] for [value]: the harness keeps the rows a render
// cleared.
const row = (p, list, key, value) => p.el(list).children.findLast((c) => c.dataset[key] === value);
const lastPref = (p) => p.said('displayPref').at(-1).layers;

// ---- gap 6: sky layers and catalogues ----------------------------------------

test('Simple Mode: the Layers card switches a layer, and the choice is saved for both looks', async () => {
  const p = await simple();
  await p.click('l-bare');
  assert.equal(p.el('l-card').style.display, 'block');
  const art = row(p, 'l-sky', 'disp', 'constellationArt');
  assert.equal(art.className, 'l-row');
  art.click();
  await p.settle();
  assert.equal(p.stel.core.constellations.images_visible, true);
  assert.equal(lastPref(p).constellationArt, true);
  assert.equal(row(p, 'l-sky', 'disp', 'constellationArt').className, 'l-row on');
});

test('Simple Mode: the Catalogues tab rings a catalogue on the sky, for both looks', async () => {
  const p = await simple();
  await p.click('l-bare');
  await p.click('l-tab-cat');
  assert.deepEqual([p.el('l-sky').hidden, p.el('l-cat').hidden], [true, false]);
  row(p, 'l-cat-list', 'cat', 'messier').click();
  await p.settle();
  assert.equal(p.w.catOn.messier, true);
  assert.equal(lastPref(p)['cat:messier'], true);
});

test('Simple Mode: Layers and Framing are one card at a time', async () => {
  const p = await simple();
  await p.pick('M 31');
  await p.click('f-bare');
  await p.click('l-bare');
  assert.deepEqual([p.w.frameOn, p.el('l-card').style.display], [false, 'block']);
  await p.click('f-bare');
  assert.deepEqual([p.w.frameOn, p.el('l-card').style.display], [true, 'none']);
  assert.ok(p.root.classList.contains('carded'));
});

test('the Layers card goes with Simple Mode', async () => {
  const p = await simple();
  await p.click('l-bare');
  await p.cmd({ type: 'look', bare: false, turn: 1 });
  assert.equal(p.el('l-card').style.display, 'none');
  assert.equal(p.root.classList.contains('carded'), false);
});

// ---- gap 7: the map in time --------------------------------------------------

test('Simple Mode: the time bar moves the sky, an amber line says so, and Now puts it back', async () => {
  const p = await simple();
  await p.click('t+1h');
  assert.ok(p.root.classList.contains('pinned'));
  assert.match(p.el('t-note').textContent, /^The sky at .+, not now$/);
  await p.click('t-now');
  assert.equal(p.root.classList.contains('pinned'), false);
  assert.equal(p.el('t-note').textContent, '');
});

test('Simple Mode: whatever hour the sky shows, the app hears how high the pick is now', async () => {
  const p = await simple();
  p.w.altitudeAt = () => -12;
  await p.pick('M 42');
  const live = p.said('selection').at(-1).object.altDeg;
  assert.notEqual(live, -12, 'the hour of now: the engine says it');
  await p.click('t-tonight');
  await p.pick(null);
  await p.pick('M 42');
  assert.equal(p.said('selection').at(-1).object.altDeg, -12);
});

test("Simple Mode's page shows the time bar and its line; on a phone an open card takes the bar's place", () => {
  const css = pageSource().match(/<style>([\s\S]*?)<\/style>/)[1];
  const shown = css.match(/\.bare \.ui((?::not\(#[\w-]+\))+) \{ display: none !important; \}/)[1];
  for (const id of ['timebar', 't-note', 'bare-tools', 'l-card', 'frame']) assert.ok(shown.includes(`:not(#${id})`), id);
  assert.match(css, /\.bare\.carded #timebar \{ display: none !important; \}/);
});

// ---- gap 9: mosaics ------------------------------------------------------------

async function framed() {
  const p = await simple();
  await p.pick('M 31');
  await p.click('f-bare');
  return p;
}

test("Simple Mode's Framing card: Across and Down draw a mosaic and say what it covers", async () => {
  const p = await framed();
  assert.equal(p.el('f-panels').style.display, 'none', 'one frame: Plan takes it');
  await p.click('f-col+');
  await p.click('f-row+');
  assert.deepEqual([p.w.frameCols, p.w.frameRows], [2, 2]);
  assert.match(p.el('f-mosaic').textContent, /^4 panels · covers \d+\.\d° × \d+\.\d°$/);
  assert.equal(p.el('f-panels').textContent, 'Add 4 panels to the plan');
  assert.deepEqual([p.el('f-panels').style.display, p.el('f-panels').disabled], ['', false]);
});

test("Simple Mode's mosaic has the full UI's limits", async () => {
  const p = await framed();
  for (let i = 0; i < 10; i++) { await p.click('f-col+'); await p.click('f-row+'); }
  for (let i = 0; i < 60; i++) p.el('f-ov+').fire('pointerdown'), p.el('f-ov+').fire('pointerup');
  assert.deepEqual([p.w.frameCols, p.w.frameRows, p.w.frameOverlap], [8, 8, 50]);
});

test('Add 4 panels to the plan sends the panels drawn on the sky to the app', async () => {
  const p = await framed();
  await p.click('f-col+');
  await p.click('f-row+');
  await p.click('f-panels');
  const sent = p.said('addMosaic').at(-1);
  assert.equal(sent.name, 'M 31');
  assert.deepEqual([sent.cols, sent.rows, sent.overlapPercent, sent.panels.length], [2, 2, 10, 4]);
  assert.deepEqual(sent.panels, JSON.parse(JSON.stringify(p.w.mosaicPanels())));
  assert.equal(sent.turn, 0);
});

test('a new Target in Simple Mode starts with one frame again', async () => {
  const p = await framed();
  await p.click('f-col+');
  await p.pick('M 42');
  assert.deepEqual([p.w.frameCols, p.w.frameRows], [1, 1]);
});

// ---- an upright phone's sheets -------------------------------------------------

async function upright() {
  const p = await simple();
  Object.assign(p.w, { innerWidth: 390, innerHeight: 844 });
  p.root.style.getPropertyValue = () => '';
  return p;
}
const open = (p) => p.said('card').at(-1)?.open;

test("the app hears which of the page's cards is open, one at a time", async () => {
  const p = await upright();
  await p.pick('M 31');
  assert.equal(open(p), undefined);
  for (const [button, card] of [['t-bare', 'time'], ['l-bare', 'layers'], ['t-bare', 'time'], ['f-bare', 'frame'], ['t-bare', 'time'], ['t-close', '']]) {
    await p.click(button);
    assert.equal(open(p), card, button);
    assert.equal(p.root.classList.contains('timed'), card === 'time', button);
    assert.equal(p.el('l-card').style.display === 'block', card === 'layers', button);
    assert.equal(p.w.frameOn, card === 'frame', button);
  }
});

test('a tap on an object puts Layers and Time away on an upright phone only', async () => {
  for (const [w, h, left] of [[390, 844, ''], [1280, 800, 'layers']]) {
    const p = await simple();
    Object.assign(p.w, { innerWidth: w, innerHeight: h });
    await p.click('l-bare');
    await p.pick('M 31');
    assert.equal(open(p), left, `${w}x${h}`);
  }
});

test('the Time card says how far from now the sky is', async () => {
  const p = await upright();
  await p.click('t-bare');
  p.w.renderClock();
  assert.equal(p.el('t-from').textContent, 'now');
  await p.click('t+1h');
  await p.click('t+1h');
  p.w.renderClock();
  assert.equal(p.el('t-from').textContent, '2 h from now');
  await p.click('t-now');
  await p.click('t-1h');
  p.w.renderClock();
  assert.equal(p.el('t-from').textContent, '1 h ago');
});

test('Image this on the Framing card of one panel goes to the app, a mosaic as panels', async () => {
  const p = await upright();
  await p.cmd({ type: 'optics', focal_length_mm: 400, sensor_width_px: 6000, sensor_height_px: 4000, pixel_size_um: 3.76 });
  await p.pick('M 31');
  await p.click('f-bare');
  assert.equal(p.el('f-panels').textContent, 'Image this');
  await p.click('f-panels');
  assert.deepEqual([p.said('imageThis').length, p.said('addMosaic').length], [1, 0]);
  await p.click('f-col+');
  assert.equal(p.el('f-panels').textContent, 'Add 2 panels to the plan');
  await p.click('f-panels');
  assert.deepEqual([p.said('imageThis').length, p.said('addMosaic').length], [1, 1]);
});

test("the Framing card's slider turns the box", async () => {
  const p = await upright();
  await p.pick('M 31');
  await p.click('f-bare');
  p.el('f-slide').fire('input', { target: { value: '125' } });
  assert.deepEqual([p.w.frameRotDeg, p.el('f-rot').textContent], [125, '125°']);
  p.el('f-slide+').fire('pointerdown'); p.el('f-slide+').fire('pointerup');
  assert.equal(p.el('f-slide').value, 126);
});
