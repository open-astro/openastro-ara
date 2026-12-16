// The page outlives a look and a rig, so a move pressed in it can too. It keeps
// the object and the rig it was pressed for, goes nowhere else, and one that was
// not sent yet when the look or the rig changed is dropped, and the app told.
'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { openPage, settle } = require('./whole_page.js');

const OPTICS = { focal_length_mm: 400, sensor_width_px: 6000, sensor_height_px: 4000, pixel_size_um: 3.76 };
const A = 'http://rig-a.test', B = 'http://rig-b.test';
const M31 = 10.685 / 15, M42 = 83.822 / 15;

// The full UI with M 31 picked, on a rig whose answers wait for [let_] to let
// them through: `let_('sequences')`. [run]: the state of the run in progress.
async function open({ run, slew = 202, waits = ['sequences', 'unpark', 'home'] } = {}) {
  const sent = [], held = [];
  const p = await openPage({ api: A, optics: JSON.stringify(OPTICS) }, {
    answer(method, url, body) {
      const what = url.split('/').pop().split('?')[0];
      if (method === 'POST') sent.push(`${url.slice(0, A.length)} ${what}` + (body ? ` ${body.right_ascension_hours.toFixed(3)} ${body.force}` : ''));
      const a = what === 'sequences' ? { items: run ? [{ current_run_state: run }] : [] }
        : what === 'telescope' ? { runtime: { state: 'tracking' } }
        : what === 'slew' ? { status: slew } : what === 'optics' || what === 'site' ? undefined : {};
      if (!waits.includes(what)) return a;
      return new Promise((r) => held.push({ what, go: () => r(a) }));
    },
  });
  await p.pick('M 31');
  return {
    ...p, sent,
    async let_(what) {
      const i = held.findIndex((h) => h.what === what);
      assert.ok(i >= 0, `nothing waits for ${what}`);
      held.splice(i, 1)[0].go();
      await settle();
    },
  };
}
const slews = (p) => p.sent.filter((s) => /slew|home/.test(s));
const look = (bare, turn) => ({ type: 'look', bare, turn });
const told = (p) => p.said('moveDropped').map((m) => [m.what, m.name, m.why]);

test('a GoTo goes to the object it was pressed for, whatever is picked while the rig is asked', async () => {
  const p = await open();
  await p.click('i-goto');
  await p.pick('M 13');
  await p.let_('sequences');
  await p.let_('unpark');
  assert.deepEqual(p.sent, [`${A} unpark`, `${A} slew ${M31.toFixed(3)} false`]);
});

for (const waits of ['sequences', 'unpark']) {
  test(`Switch look while a GoTo waits for ${waits}: it is not sent, and the app is told`, async () => {
    const p = await open();
    await p.click('i-goto');
    if (waits === 'unpark') await p.let_('sequences');
    await p.cmd(look(true, 1));
    await p.pick('M 42');
    await p.let_(waits);
    assert.deepEqual(slews(p), []);
    assert.deepEqual(told(p), [['GoTo', 'M 31', 'look']]);
    await p.cmd(look(false, 2));
    assert.equal(p.el('i-goto').textContent, 'GoTo');
  });

  test(`another rig while a GoTo waits for ${waits}: neither rig's mount moves, and the app is told`, async () => {
    const p = await open();
    await p.click('i-goto');
    if (waits === 'unpark') await p.let_('sequences');
    await p.cmd({ type: 'api', url: B });
    await p.let_(waits);
    assert.deepEqual(slews(p), []);
    assert.equal(p.sent.some((s) => s.startsWith(B)), false);
    assert.deepEqual(told(p), [['GoTo', 'M 31', 'rig']]);
    assert.equal(p.el('i-goto').disabled, false, 'the button is the new rig\'s');
  });
}

for (const [why, cmd] of [['look', look(true, 1)], ['rig', { type: 'api', url: B }]]) {
  test(`Home waiting for the unpark is dropped when the ${why} changes`, async () => {
    const p = await open();
    await p.click('i-home');
    await p.cmd(cmd);
    await p.let_('unpark');
    assert.deepEqual(p.sent, [`${A} unpark`]);
    assert.deepEqual(told(p), [['Home', '', why]]);
  });
}

test('a move that was sent is followed on its own rig, and the buttons go to the new one', async () => {
  const p = await open();
  await p.click('i-goto');
  await p.let_('sequences');
  await p.let_('unpark');
  assert.equal(p.el('i-goto').textContent, 'Slewing…');
  await p.cmd({ type: 'api', url: B });
  assert.deepEqual([p.el('i-goto').textContent, p.el('i-goto').disabled], ['GoTo', false]);
  p.asked.length = 0;
  await p.pass(10000);
  assert.deepEqual([...new Set(p.asked)].filter((a) => a.includes('rig-')), [`GET ${A}/api/v1/equipment/telescope`]);
  assert.equal(p.el('i-goto').textContent, 'GoTo');
  assert.deepEqual(told(p), []);
});

test('Home: the buttons are free again for another rig, with their own words', async () => {
  const p = await open();
  await p.click('i-home');
  assert.equal(p.el('i-home').textContent, 'Homing…');
  await p.cmd({ type: 'api', url: B });
  assert.deepEqual([p.el('i-home').textContent, p.el('i-home').disabled], ['Home', false]);
  await p.click('i-home');
  await p.let_('unpark');                  // the first one's: dropped
  await p.let_('unpark');
  await p.let_('home');
  assert.deepEqual(slews(p), [`${B} home`]);
  assert.equal(p.el('i-home').textContent, 'Homing ✓');
  await p.pass(2500);
  assert.equal(p.el('i-home').textContent, 'Home');
});

test('a newer press takes the place of one that waits; Stop leaves none', async () => {
  const p = await open();
  await p.click('i-goto');
  await p.pick('M 13');
  await p.click('i-goto');
  await p.let_('sequences');
  await p.let_('sequences');
  await p.let_('unpark');
  assert.equal(slews(p).length, 1);
  assert.match(slews(p)[0], /slew 16\.695/);
  for (const stop of [() => p.click('i-stop'), () => p.cmd({ type: 'stopped' })]) {
    p.sent.length = 0;
    await p.pass(10000);
    await p.click('i-goto');
    await stop();
    await p.let_('sequences');
    assert.deepEqual(slews(p), []);
    assert.equal(p.sent.includes(`${A} unpark`), false);
  }
  assert.deepEqual(told(p), [], 'the person did it');
});

// "Slew anyway": the second press, after a run in progress was found.
test('Slew anyway goes to the object and the rig of the GoTo it answers', async () => {
  const p = await open({ run: 'running' });
  await p.click('i-goto');
  await p.let_('sequences');
  assert.deepEqual([p.el('i-goto').textContent, p.sent.length], ['Slew anyway', 0]);
  await p.click('i-goto');
  await p.let_('unpark');
  assert.deepEqual(slews(p), [`${A} slew ${M31.toFixed(3)} true`]);
});

test('another object picked: the button asks again, and a press there is an ordinary GoTo', async () => {
  const p = await open({ run: 'running' });
  await p.click('i-goto');
  await p.let_('sequences');
  await p.pick('M 13');
  assert.equal(p.el('i-goto').textContent, 'GoTo');
  await p.click('i-goto');
  assert.deepEqual(p.sent, [], 'asked whether a run is in progress first');
});

test('a run is found after another object was picked: said, and not offered for that one', async () => {
  const p = await open({ run: 'running' });
  await p.click('i-goto');
  await p.pick('M 13');
  await p.let_('sequences');
  assert.equal(p.el('i-goto').textContent, 'GoTo');
  assert.match(p.el('searchmsg').textContent, /M 31/);
});

for (const [why, cmd] of [['look', look(true, 1)], ['rig', { type: 'api', url: B }]]) {
  test(`Slew anyway is gone when the ${why} changes, with its question, and the app told`, async () => {
    const p = await open({ run: 'running' });
    await p.click('i-goto');
    await p.let_('sequences');
    await p.cmd(cmd);
    assert.equal(p.el('searchmsg').style.display, 'none');
    assert.deepEqual(told(p), [['GoTo', 'M 31', why]]);
    if (why === 'look') { await p.cmd(look(false, 2)); await p.pick('M 31'); }
    assert.equal(p.el('i-goto').textContent, 'GoTo');
    await p.click('i-goto');
    assert.deepEqual(p.sent, []);
  });
}

test('the daemon refuses with 409: Slew anyway sends the same object', async () => {
  const p = await open({ slew: 409 });
  await p.click('i-goto');
  await p.let_('sequences');
  await p.let_('unpark');
  assert.equal(p.el('i-goto').textContent, 'Slew anyway');
  await p.pass(10000);
  assert.equal(p.el('i-goto').textContent, 'GoTo', 'for ten seconds');
});

test('a page that lost its graphics drops the move before it says so', async () => {
  const p = await open();
  await p.click('i-goto');
  p.el('stel-canvas').fire('webglcontextlost');
  await p.let_('sequences');
  assert.deepEqual(p.sent, []);
  assert.deepEqual(p.posts.slice(-2).map((m) => m.type), ['moveDropped', 'lost']);
});

test('everything the page says carries its number', async () => {
  const p = await open();
  await p.cmd(look(true, 1));
  await p.pick('M 42');
  await p.click('f-bare');
  await p.pass(300);
  await p.cmd(look(false, 2));
  await p.click('i-goto');
  await p.cmd(look(true, 3));
  await p.cmd(look(false, 4));
  p.w.postDisplayPrefs();
  p.w.openRotateCamera();
  p.w.addFrameToSequence();
  for (const type of ['up', 'selection', 'framing', 'displayPref']) assert.ok(p.said(type).length, type);
  assert.deepEqual([...new Set(p.posts.map((m) => m.header))], ['1']);
});

test('Create Run says which look and which rig it was pressed for', async () => {
  const p = await open();
  await p.cmd(look(true, 1));
  await p.cmd(look(false, 2));
  await p.pick('M 31');
  await p.click('frame-btn');
  await p.click('f-add');
  const [run] = p.said('addToSequence');
  assert.deepEqual([run.turn, run.api], [2, A]);
});

test('a refusal that comes after Switch look is told by the app, not asked where nobody sees it', async () => {
  const p = await open({ slew: 409, waits: ['slew'] });
  await p.click('i-goto');
  await p.cmd(look(true, 1));
  assert.deepEqual(told(p), [], 'it is on its way');
  await p.let_('slew');
  assert.deepEqual(told(p), [['GoTo', 'M 31', 'look']]);
});
