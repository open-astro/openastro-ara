// The page lives as long as the app, so what it remembers outlives a look, a rig
// and a profile, and a page that died is followed by another. This is the list of
// what it remembers, and what each does then. A new top-level `var` fails here
// until somebody has decided. (The app's side: test/both_looks/one_sky_test.dart.)
'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { openPage } = require('./whole_page.js');
const { pageSource } = require('./load_page.js');

// name: [at a look change, at a rig change, at a profile change, in the next page
// when this one died]
//   keep    as it was
//   clear   as on a page just loaded with nothing done in it
//   set     the change's own news
//   pick    Simple Mode's own, kept aside and given back
//   card    of the picked object: written anew with its card, for the site and hour
//   again   as it was, since the app's address for the new page, or what the app
//           says to it first, has it
// A profile change is the app saying `site` and `optics`; so does another rig,
// once its own are loaded (its site the page asks for by itself too).
const STATE = {
  // which look and which rig
  CHART: ['set', 'keep', 'keep', 'again'], LOOK_TURN: ['set', 'keep', 'keep', 'again'],
  API: ['keep', 'set', 'keep', 'again'],
  LAT: ['keep', 'keep', 'set', 'again'], LON: ['keep', 'keep', 'set', 'again'], ELEV: ['keep', 'keep', 'set', 'again'],
  SITES: ['keep', 'keep', 'set', 'again'],
  // a mount move, never for another object, rig or site than it was pressed for;
  // of one that waited the app tells the person (`what was told` below)
  move: ['clear', 'clear', 'clear', 'clear'], moveTimer: ['clear', 'clear', 'clear', 'clear'],
  moveCount: ['keep', 'keep', 'keep', 'clear'],
  // Stop's own word: the rig is the same one after Switch look
  stopping: ['keep', 'clear', 'keep', 'clear'],
  stopPresses: ['keep', 'keep', 'keep', 'clear'],
  // the hour the sky shows: only the full UI has a control for it
  pinnedMs: ['clear', 'keep', 'keep', 'clear'],
  // what is picked: the full UI's is put down, Simple Mode's comes back. The app puts
  // its pick down too when the page dies.
  curKey: ['pick', 'keep', 'keep', 'clear'], placePick: ['pick', 'keep', 'keep', 'clear'],
  simplePick: ['pick', 'keep', 'keep', 'clear'],
  // of the picked object, for the card and the horizon check; a move takes its own
  // copy at the press
  selRaHours: ['card', 'keep', 'card', 'clear'], selDecDeg: ['card', 'keep', 'card', 'clear'],
  selRaJ2000Hours: ['card', 'keep', 'card', 'clear'], selDecJ2000Deg: ['card', 'keep', 'card', 'clear'],
  selVisible: ['card', 'keep', 'card', 'clear'], selAltDeg: ['card', 'keep', 'card', 'clear'],
  selRiseStr: ['card', 'keep', 'card', 'clear'],
  // the framing box; the app puts it away too when the page dies
  frameOn: ['clear', 'keep', 'keep', 'clear'], frameRotDeg: ['clear', 'keep', 'keep', 'clear'],
  frameCols: ['clear', 'keep', 'keep', 'clear'], frameRows: ['clear', 'keep', 'keep', 'clear'],
  frameOverlap: ['clear', 'keep', 'keep', 'clear'], _savedTimeSpeed: ['clear', 'keep', 'keep', 'clear'],
  frameRaDeg: ['pick', 'keep', 'keep', 'clear'], frameDecDeg: ['pick', 'keep', 'keep', 'clear'],
  frameTargetName: ['pick', 'keep', 'keep', 'clear'], frameTargetRaDeg: ['pick', 'keep', 'keep', 'clear'],
  frameTargetDecDeg: ['pick', 'keep', 'keep', 'clear'], frameCatPaDeg: ['pick', 'keep', 'keep', 'clear'],
  // a new page reads them from its address when framing opens
  optics: ['keep', 'keep', 'set', 'clear'], pushedOptics: ['keep', 'keep', 'set', 'clear'],
  // the app takes the last rig's away when it says the next rig
  scopeBox: ['keep', 'keep', 'keep', 'again'],
  // the layers and catalogs are one choice for the app
  catOn: ['keep', 'keep', 'keep', 'again'], catBootReverted: ['keep', 'keep', 'keep', 'again'],
  catInfos: ['keep', 'keep', 'keep', 'clear'], catInfosPending: ['keep', 'keep', 'keep', 'clear'],
  catRowsCache: ['keep', 'keep', 'keep', 'clear'], catPending: ['keep', 'keep', 'keep', 'again'],
  // how far in the sky was last drawn well
  lastGoodFov: ['keep', 'keep', 'keep', 'clear'],
  // the engine, its objects and the drawing; nothing a person chose
  ...same('araSky stel lastStarScale _catLayer _catGeos _frameGeo _frameLayer _scopeGeo _scopeLayer '
    + 'startView pinchBaseFov lastClampReport araViewCaps araIdleThrottle'),
  // what was posted last, so that the same is not posted twice, and timers; the box
  // size last zoomed for
  ...same('_msgTimer _frameBuildTimer _framingPosted _cardPosted _framingTimer _frameFitted'),
  // the room a phone held sideways leaves, which the app says again to the next page,
  // and what of the picked object's card is laid out in it
  ...same('side SIDE_TOOLS _pickAside _pickSeen _aimedUntil'),
  // the zoom before the page fitted the box
  _frameZoom: ['clear', 'keep', 'keep', 'clear'],
  // never written
  ...same('D2R ARA_TOKEN ARA_PAGE NO_ANSWER DSS_BASE FRAME_FOV DISPLAY_LAYERS CAT_COLORS MIN_FOV MAX_FOV DEBUG'),
};
function same(names) {
  return Object.fromEntries(names.split(' ').map((n) => [n, ['-', '-', '-', '-']]));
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

const SCOPE = { type: 'scopeBox', ra: 10, dec: 41, paDeg: 5, fovWDeg: 1, fovHDeg: 1 };
const PREFS = { 'cat:sharpless': true };
// Something in every variable a person's doings fill.
async function used(query) {
  const p = await openPage({ api: RIG, ...query }, { answer: (method) => (method === 'POST' ? new Promise(() => {}) : undefined) });
  const fresh = read(p);
  p.w.altitudeAt = () => 40;
  await p.cmd(OPTICS);
  await p.cmd(SCOPE);
  await p.cmd({ type: 'prefs', prefs: PREFS });
  await p.pick('M 13');
  await p.click('t+1h');
  await p.click('frame-btn');
  p.el('f-rot+').fire('pointerdown'); p.el('f-rot+').fire('pointerup');
  await p.click('f-col+'); await p.click('f-row+');
  p.w.frameOverlap = 25;
  await p.click('i-stop');
  await p.click('i-goto');
  return { p, fresh, before: read(p) };
}

test('what was used is really filled before the change', async () => {
  const { fresh, before } = await used();
  for (const n of ['move', 'moveCount', 'stopping', 'stopPresses', 'pinnedMs', 'curKey', 'frameOn', 'frameRotDeg', 'frameCols', 'frameRows', 'frameOverlap',
    'frameRaDeg', 'frameTargetName', 'frameTargetRaDeg', 'frameCatPaDeg', 'optics', 'pushedOptics', 'scopeBox', 'selRaHours', '_savedTimeSpeed']) {
    assert.notEqual(before[n], fresh[n], n);
  }
});

const MORE = { ...OPTICS, focal_length_mm: 800 };
for (const [i, what, cmds, news] of [
  [0, 'look', [{ type: 'look', bare: true, turn: 1 }], { CHART: 'true', LOOK_TURN: '1' }],
  [1, 'rig', [{ type: 'api', url: OTHER }], { API: JSON.stringify(OTHER) }],
  [2, 'profile', [{ type: 'site', lat: -35, lon: 149, elev: 7, sites: 1 }, MORE],
    { LAT: '-35', LON: '149', ELEV: '7', SITES: '1', pushedOptics: JSON.stringify(MORE) }],
]) {
  test(`a ${what} change clears, keeps and gives back what the list says`, async () => {
    const { p, fresh, before } = await used();
    for (const cmd of cmds) await p.cmd(cmd);
    const after = read(p);
    for (const [n, fates] of Object.entries(STATE)) {
      const fate = fates[i];
      if (fate === 'keep') assert.equal(after[n], before[n], `${n} stays`);
      else if (fate === 'clear') assert.equal(after[n], fresh[n], `${n} is cleared`);
      else if (fate === 'set' && n === 'optics') assert.ok(Math.abs(p.w.optics.fovWDeg * 2 - JSON.parse(before[n]).fovWDeg) < 1e-9);
      else if (fate === 'set') assert.equal(after[n], news[n], n);
      // Nothing was picked in Simple Mode yet: nothing of the full UI's is left.
      else if (fate === 'pick' && n !== 'simplePick' && n !== 'curKey') assert.equal(after[n], fresh[n], `${n} is Simple Mode's`);
    }
    if (what === 'look') assert.equal(p.w.curKey, null);
    if (what === 'profile') assert.equal(p.w.selAltDeg, 36.461, 'the card is there, with its numbers');
    assert.deepEqual(p.said('moveDropped').map((m) => m.why), [what === 'profile' ? 'site' : what], 'what was told');
  });
}

// The app's part, what it puts in the address and says first: one_sky_test.dart.
test('the page after one that died has what the app knows, and nothing of what was being done', async () => {
  const { p, fresh, before } = await used({ turn: '4', lat: '50', lon: '8', elev: '100' });
  const next = await openPage({
    api: RIG, turn: '4', lat: '50', lon: '8', elev: '100', optics: JSON.stringify(OPTICS), prefs: JSON.stringify(PREFS),
  });
  await next.cmd(SCOPE);
  const after = read(next);
  for (const [n, fates] of Object.entries(STATE)) {
    if (fates[3] === 'again') assert.equal(after[n], before[n], `${n} is there again`);
    else if (fates[3] === 'clear') assert.equal(after[n], fresh[n], `${n} is gone`);
  }
  await next.click('frame-btn');
  assert.equal(JSON.stringify(next.w.optics), JSON.stringify(p.w.optics));
  assert.deepEqual(next.asked.filter((a) => a.startsWith('POST http')), [], 'no mount moves by itself');
});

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

test("a rig that answers late for its optics, with some, does not change the next rig's box", async () => {
  let answer;
  const p = await openPage({ api: RIG }, {
    answer: (m, url) => (url === RIG + '/api/v1/profile/optics' ? new Promise((r) => { answer = r; }) : undefined),
  });
  await p.click('frame-btn');
  await p.cmd({ type: 'api', url: OTHER });
  await p.cmd(OPTICS);
  const box = p.w.optics.fovWDeg;
  answer({ ...OPTICS, focal_length_mm: 100 });
  await p.settle();
  assert.equal(p.w.optics.fovWDeg, box);
});

test("a profile with no optics takes the last one's box away", async () => {
  const p = await openPage({ optics: JSON.stringify(OPTICS) });
  await p.click('frame-btn');
  assert.equal(p.w.optics.ok, true);
  await p.cmd({ type: 'optics' });
  assert.equal(p.w.optics.ok, false);
});
