// The app's word reaches the page at once (the poll is held open), and the rig,
// the look and being put away change in the page as it stands, with no reload.
'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { loadPageFunctions } = require('./load_page.js');

const tick = () => new Promise((r) => setImmediate(r));

function poller(answers) {
  const asked = [], ran = [], timers = [], dropped = [];
  let now = 0;
  const p = loadPageFunctions(['pollCmd', 'wireCmds'], {
    encodeURIComponent, Date: { now: () => now },
    ARA_PAGE: '7', araHeaders: () => ({}),
    fetch: (url) => {
      asked.push(url);
      const a = answers.shift();
      if (!a) return new Promise(() => {});       // held open
      now += a.after || 0;
      return a.fail ? Promise.reject(new Error('down')) : Promise.resolve({ status: a.status || 200, json: () => Promise.resolve(a.cmd || {}) });
    },
    runCmd: (c) => ran.push(c.type), dropMove: (why) => dropped.push(why),
    setTimeout: (cb, ms) => timers.push([cb, ms]),
  });
  return { p, asked, ran, timers, dropped };
}

test('commands that wait are run one after the other, with no pause between', async () => {
  const { p, asked, ran, timers } = poller([{ cmd: { type: 'look' } }, { cmd: { type: 'goto' } }]);
  p.wireCmds();
  await tick(); await tick();
  assert.deepEqual(ran, ['look', 'goto']);
  assert.equal(asked[0], '/aracmd?wait=1&page=7');
  assert.equal(asked.length, 3, 'and it asks again');
  assert.equal(timers.length, 0);
});

test('a poll that was held and ended empty is asked again at once', async () => {
  const { p, asked, timers } = poller([{ after: 5000 }]);
  p.wireCmds();
  await tick();
  assert.equal(asked.length, 2);
  assert.equal(timers.length, 0);
});

test('a server that fails or does not hold the poll is asked three times a second, not without end', async () => {
  for (const answer of [{ fail: true }, {}]) {
    const { p, asked, timers } = poller([answer]);
    p.wireCmds();
    await tick();
    assert.equal(asked.length, 1);
    assert.equal(timers[0][1], 350);
    timers[0][0]();
    assert.equal(asked.length, 2);
  }
});

test('told that another page has its place, it asks no more and moves nothing', async () => {
  const { p, asked, ran, timers, dropped } = poller([{ status: 410, cmd: { type: 'goto' } }]);
  p.wireCmds();
  await tick(); await tick();
  assert.deepEqual([asked.length, timers.length, ran.length], [1, 0, 0]);
  assert.equal(dropped.length, 1);
});

test('put away, a word about the look, the rig or being shown draws nothing; a goto does', () => {
  const calls = [];
  const note = (n) => (...a) => calls.push([n, ...a]);
  const p = loadPageFunctions(['runCmd'], {
    isFinite, Math, dropMove: note('drop'), araSky: { hidden: true }, stel: { core: { selection: 1 } },
    debugEvent() {}, setHidden: note('hidden'), setLook: note('look'), setApi: note('api'),
    araSkyWake: note('wake'), selectForGoto: () => false, pickPlace() {}, pointRaDec: note('point'),
  });
  p.runCmd({ type: 'visibility', hidden: false });
  p.runCmd({ type: 'look', bare: true, turn: 1 });
  p.runCmd({ type: 'api', url: 'http://rig.test:5555' });
  assert.deepEqual(calls, [['hidden', false], ['look', true, 1], ['api', 'http://rig.test:5555']]);
  p.runCmd({ type: 'goto', ra: 1, dec: 2, name: 'M 31' });
  assert.deepEqual(calls.slice(3).map((c) => c[0]), ['wake', 'point']);
});

function rig(api, hidden = false) {
  const asked = [];
  const answers = [];
  const buttons = {};
  const p = loadPageFunctions(['apiBase', 'setApi', 'loadSite', 'setSite', 'renderMountButtons', 'setHidden', 'araSkySetHidden', 'araSkyRun'], {
    URL, D2R: 1, dropMove() {}, endMove() { p.renderMountButtons(); }, samePick() {}, aimAt() {}, frameRaDeg: null, move: null, stopping: null, API: api, LAT: 1, LON: 2, ELEV: 3, selRaHours: 5, frameOn: false, pinnedMs: null,
    araSky: { hidden, held: [], raf() {} }, araIdleThrottle: { wake() { asked.push('wake'); } },
    stel: { core: { observer: {}, selection: null } },
    document: { getElementById: (id) => (buttons[id] ||= {}) },
    renderFramePanel() {}, loadOptics() {}, setObserverTime() { asked.push('time'); },
    fetch: (url) => { asked.push(url); return new Promise((r) => answers.push(r)); },
  });
  const answer = (i, lat) => answers[i]({ ok: true, json: () => Promise.resolve({ latitude_deg: lat, longitude_deg: 0, elevation_m: 0 }) });
  return { p, asked, buttons, answer };
}

test('another rig is the one the page asks and moves from then on', async () => {
  const { p, asked, buttons, answer } = rig('http://old.test:5555');
  p.loadSite();
  p.setApi('http://new.test:5555');
  assert.equal(p.API, 'http://new.test:5555');
  assert.deepEqual(asked, ['http://old.test:5555/api/v1/profile/site', 'http://new.test:5555/api/v1/profile/site']);
  assert.equal(buttons['i-goto'].disabled, false);
  answer(1, 20); answer(0, 10);                   // the old rig answers last
  await tick();
  assert.equal(p.LAT, 20);
  p.setApi('');
  assert.equal(buttons['i-goto'].disabled && buttons['i-stop'].disabled && buttons['i-home'].disabled, true);
  p.setApi('javascript:alert(1)');
  assert.equal(p.API, '');
});

test('put away, the rig is not asked; shown again the sky is at the time it is now, with the rig asked once', () => {
  const { p, asked } = rig('http://rig.test:5555');
  p.setHidden(true);
  p.loadSite();
  assert.deepEqual(asked, []);
  p.setHidden(false);
  assert.deepEqual(asked, ['wake', 'time', 'http://rig.test:5555/api/v1/profile/site']);
  p.setHidden(false);
  assert.equal(asked.length, 3, 'shown already: nothing to do');
});
