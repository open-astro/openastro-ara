// The page lives as long as the app, so what it remembers outlives a look and a
// rig. This is the list of it, and what each does then. A new top-level `var`
// fails here until somebody has decided.
//
// A profile change is the app saying `site` and `optics` again: they replace LAT,
// LON, ELEV, optics and pushedOptics, and nothing else here belongs to a profile.
// A page that died is a new page: all of it starts from the URL and from what the
// app says again (sky_page_state.dart `_now`; test/both_looks/one_sky_test.dart).
'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { openPage } = require('./whole_page.js');
const { pageSource } = require('./load_page.js');

// name: [at a look change, at a rig change]. 'clear': as on a page just loaded.
// 'set': the change's own news. 'pick': Simple Mode's, kept aside and given back.
const STATE = {
  // which look and which rig
  CHART: ['set', 'keep'], LOOK_TURN: ['set', 'keep'], API: ['keep', 'set'],
  // the site; the new rig's replaces it as soon as it answers
  LAT: ['keep', 'keep'], LON: ['keep', 'keep'], ELEV: ['keep', 'keep'],
  // a mount move, never for another object or rig than it was pressed for
  move: ['clear', 'clear'], moveTimer: ['clear', 'clear'],
  // the hour the sky shows
  pinnedMs: ['clear', 'keep'],
  // what is picked: the full UI's is put down, Simple Mode's comes back
  curKey: ['pick', 'keep'], placePick: ['pick', 'keep'], simplePick: ['pick', 'keep'],
  // of the picked object, for the card; written anew with each card, and a move
  // takes its own copy at the press
  selRaHours: ['card', 'keep'], selDecDeg: ['card', 'keep'], selRaJ2000Hours: ['card', 'keep'],
  selDecJ2000Deg: ['card', 'keep'], selVisible: ['card', 'keep'], selAltDeg: ['card', 'keep'],
  selRiseStr: ['card', 'keep'],
  // the framing box
  frameOn: ['clear', 'keep'], frameRotDeg: ['clear', 'keep'], frameCols: ['clear', 'keep'],
  frameRows: ['clear', 'keep'], frameOverlap: ['clear', 'keep'], _savedTimeSpeed: ['clear', 'keep'],
  frameRaDeg: ['pick', 'keep'], frameDecDeg: ['pick', 'keep'], frameTargetName: ['pick', 'keep'],
  frameTargetRaDeg: ['pick', 'keep'], frameTargetDecDeg: ['pick', 'keep'], frameCatPaDeg: ['pick', 'keep'],
  // the app says these for the profile and the rig it is on
  optics: ['keep', 'keep'], pushedOptics: ['keep', 'keep'], scopeBox: ['keep', 'keep'],
  // the layers and catalogs are one choice for the app
  catOn: ['keep', 'keep'], catBootReverted: ['keep', 'keep'], catInfos: ['keep', 'keep'],
  catInfosPending: ['keep', 'keep'], catRowsCache: ['keep', 'keep'], catPending: ['keep', 'keep'],
  // how far in the sky was last drawn well
  lastGoodFov: ['keep', 'keep'],
  // the engine, its objects and the drawing; nothing a person chose
  ...same('araSky stel lastStarScale _catLayer _catGeos _frameGeo _frameLayer _scopeGeo _scopeLayer '
    + 'startView pinchBaseFov lastClampReport araViewCaps araIdleThrottle'),
  // what was posted last, so that the same is not posted twice, and timers
  ...same('_msgTimer _frameBuildTimer _framingPosted _framingTimer'),
  // never written
  ...same('D2R ARA_TOKEN ARA_PAGE DSS_BASE FRAME_FOV DISPLAY_LAYERS CAT_COLORS MIN_FOV MAX_FOV DEBUG'),
};
function same(names) {
  return Object.fromEntries(names.split(' ').map((n) => [n, ['-', '-']]));
}

// Every `var` at the start of a line of the page's scripts, `a = 1, b = 2` too.
function topLevelVars() {
  const names = [];
  for (const [, src] of pageSource().matchAll(/<script>\n([\s\S]*?)<\/script>/g)) {
    for (const m of src.matchAll(/^var (.*)$/gm)) {
      let depth = 0, word = '', at = true;
      for (const c of m[1].replace(/\/\/.*/, '').replace(/'[^']*'/g, "''")) {
        if (at && /[\w$]/.test(c)) { word += c; continue; }
        if (at && word) { names.push(word); word = ''; at = false; }
        if ('([{'.includes(c)) depth++;
        else if (')]}'.includes(c)) depth--;
        else if (c === ',' && depth === 0) at = true;
      }
      if (at && word) names.push(word);
    }
  }
  return names;
}

test('every variable the page keeps is on the list', () => {
  assert.deepEqual([...new Set(topLevelVars())].sort(), Object.keys(STATE).sort());
});

const RIG = 'http://rig.test', OTHER = 'http://other.test';
const OPTICS = { type: 'optics', focal_length_mm: 400, sensor_width_px: 6000, sensor_height_px: 4000, pixel_size_um: 3.76 };
const read = (p) => Object.fromEntries(Object.keys(STATE).filter((n) => STATE[n][0] !== '-')
  .map((n) => [n, JSON.stringify(p.w[n])]));

// Something in every variable a person's doings fill.
async function used(query) {
  const p = await openPage({ api: RIG, ...query }, { answer: (method) => (method === 'POST' ? new Promise(() => {}) : undefined) });
  const fresh = read(p);
  p.w.altitudeAt = () => 40;
  await p.cmd(OPTICS);
  await p.cmd({ type: 'scopeBox', ra: 10, dec: 41, paDeg: 5, fovWDeg: 1, fovHDeg: 1 });
  await p.cmd({ type: 'prefs', prefs: { 'cat:sharpless': true } });
  await p.pick('M 13');
  await p.click('t+1h');
  await p.click('frame-btn');
  p.el('f-rot+').fire('pointerdown'); p.el('f-rot+').fire('pointerup');
  await p.click('f-col+'); await p.click('f-row+');
  p.w.frameOverlap = 25;
  await p.click('i-goto');
  return { p, fresh, before: read(p) };
}

test('what was used is really filled before the change', async () => {
  const { fresh, before } = await used();
  for (const n of ['move', 'pinnedMs', 'curKey', 'frameOn', 'frameRotDeg', 'frameCols', 'frameRows', 'frameOverlap',
    'frameRaDeg', 'frameTargetName', 'frameTargetRaDeg', 'frameCatPaDeg', 'optics', 'pushedOptics', 'scopeBox', 'selRaHours', '_savedTimeSpeed']) {
    assert.notEqual(before[n], fresh[n], n);
  }
});

for (const [i, what, cmd, news] of [
  [0, 'look', { type: 'look', bare: true, turn: 1 }, { CHART: 'true', LOOK_TURN: '1' }],
  [1, 'rig', { type: 'api', url: OTHER }, { API: JSON.stringify(OTHER) }],
]) {
  test(`a ${what} change clears, keeps and gives back what the list says`, async () => {
    const { p, fresh, before } = await used();
    await p.cmd(cmd);
    const after = read(p);
    for (const [n, fates] of Object.entries(STATE)) {
      const fate = fates[i];
      if (fate === 'keep') assert.equal(after[n], before[n], `${n} stays`);
      else if (fate === 'clear') assert.equal(after[n], fresh[n], `${n} is cleared`);
      else if (fate === 'set') assert.equal(after[n], news[n], n);
      // Nothing was picked in Simple Mode yet: nothing of the full UI's is left.
      else if (fate === 'pick' && n !== 'simplePick' && n !== 'curKey') assert.equal(after[n], fresh[n], `${n} is Simple Mode's`);
    }
    if (what === 'look') assert.equal(p.w.curKey, null);
  });
}

test('the drawers and the message of the full UI end with it', async () => {
  for (const [button, drawer] of [['display-btn', 'display'], ['cat-btn', 'catalogs']]) {
    const { p } = await used();
    await p.click(button);
    p.w.showSearchMsg('Nothing found');
    assert.deepEqual([p.el(drawer).style.display, p.el('searchmsg').style.display], ['block', 'block']);
    await p.cmd({ type: 'look', bare: true, turn: 1 });
    assert.deepEqual([p.el(drawer).style.display, p.el('searchmsg').style.display], ['none', 'none']);
    assert.equal(p.el(button).classList.contains('on'), false);
  }
});

test("a rig that answers late for its optics does not change the next rig's box", async () => {
  let fail;
  const p = await openPage({ api: RIG }, {
    answer: (m, url) => (url === RIG + '/api/v1/profile/optics' ? new Promise((_, no) => { fail = no; }) : undefined),
  });
  await p.click('frame-btn');
  await p.cmd({ type: 'api', url: OTHER });
  await p.cmd(OPTICS);
  assert.equal(p.w.optics.ok, true);
  const box = p.w.optics;
  p.w.pushedOptics = { type: 'optics' };
  fail(new Error('gone'));
  await p.settle();
  assert.equal(p.w.optics, box);
});

test("a profile with no optics takes the last one's box away", async () => {
  const p = await openPage({ optics: JSON.stringify(OPTICS) });
  await p.click('frame-btn');
  assert.equal(p.w.optics.ok, true);
  await p.cmd({ type: 'optics' });
  assert.equal(p.w.optics.ok, false);
});
