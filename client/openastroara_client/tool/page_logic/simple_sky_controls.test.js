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
