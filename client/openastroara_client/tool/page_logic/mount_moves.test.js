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
async function open({ run, slew = 202, stop = {}, problem = {}, waits = ['sequences', 'unpark', 'home'], app } = {}) {
  const sent = [], held = [];
  const p = await openPage({ api: A, optics: JSON.stringify(OPTICS), noAnswer: '{what}: no answer' }, {
    app,
    answer(method, url, body) {
      const what = url.split('/').pop().split('?')[0];
      if (method === 'POST') sent.push(`${url.slice(0, A.length)} ${what}` + (body ? ` ${body.right_ascension_hours.toFixed(3)} ${body.force}` : ''));
      const a = what === 'sequences' ? { items: run ? [{ current_run_state: run }] : [] }
        : what === 'telescope' ? { runtime: { state: 'tracking' } }
        : what === 'slew' ? { status: slew, ...problem } : what === 'abort' ? (typeof stop === 'function' ? stop() : stop) : what === 'optics' || what === 'site' ? undefined : {};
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
const message = (p) => (p.el('searchmsg').style.display === 'block' ? p.el('searchmsg').textContent : null);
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

test("the daemon refuses for another reason: the page says it, and offers no Slew anyway, which would not help", async () => {
  const why = 'The mount has not said which coordinates it uses (J2000 or JNow), so the GoTo was not sent.';
  const p = await open({ slew: 409, problem: { title: "The mount's coordinate system is not known", detail: why }, waits: [] });
  await p.click('i-goto');
  assert.equal(p.el('i-goto').textContent, 'Not sent');
  assert.equal(message(p), '⚠ ' + why);
  await p.pass(2200);
  assert.equal(p.el('i-goto').textContent, 'GoTo');
  await p.click('i-goto');
  assert.deepEqual(slews(p).map((s) => s.split(' ').at(-1)), ['false', 'false']);
});

test('a page that lost its graphics moves nothing any more; the app, which knows of the move, tells', async () => {
  const p = await open();
  await p.click('i-goto');
  p.el('stel-canvas').fire('webglcontextlost');
  await p.let_('sequences');
  assert.deepEqual(p.sent, []);
  assert.deepEqual(p.posts.slice(-2).map((m) => m.type), ['move', 'lost']);
});

// What the app hears of a move: which one waits, and when none does any more. It
// tells the person when the page ends with one that waits.
const heard = (p) => p.posts.filter((m) => /^move/.test(m.type)).map((m) => `${m.type} ${m.id}`);

test('the app hears of a GoTo at the press, with its object, look and rig, and is asked before the slew', async () => {
  const p = await open();
  await p.cmd(look(true, 1)); await p.cmd(look(false, 2));
  await p.pick('M 31');
  await p.click('i-goto');
  assert.deepEqual({ ...p.said('move')[0], header: 0 },
    { type: 'move', id: 1, what: 'GoTo', name: 'M 31', turn: 2, sites: 0, api: A, header: 0 });
  await p.let_('sequences');
  assert.deepEqual(heard(p), ['move 1']);
  await p.let_('unpark');
  assert.deepEqual(heard(p), ['move 1', 'moveNow 1']);
  assert.equal(slews(p).length, 1);
});

for (const button of ['i-goto', 'i-home']) {
  for (const [how, no, why] of [
    ['for another look, which the page has not read of yet', { status: 409, why: 'look' }, 'look'],
    ['after an Emergency Stop it has not read of yet', { status: 409, why: '' }, null],
    ['because another page has its place', { status: 410 }, null],
  ]) {
    test(`${button}: the app says no ${how}: the mount does not move`, async () => {
      const p = await open({ waits: [], app: (e) => (e.type === 'moveNow' ? no : undefined) });
      await p.click(button);
      assert.deepEqual(p.sent, [`${A} unpark`]);
      assert.deepEqual(told(p).map((t) => t[2]), why ? [why] : []);
      assert.equal(p.el(button).disabled, false);
      assert.equal(message(p), null, 'the app tells, or the person did it');
    });

    test(`${button}: the app says no ${how}, before the unpark: the rig hears nothing`, async () => {
      const p = await open({ waits: [], app: (e) => (e.type === 'unparkNow' ? no : undefined) });
      await p.click(button);
      assert.deepEqual(p.sent, []);
      assert.deepEqual(told(p).map((t) => t[2]), why ? [why] : []);
      assert.equal(p.el(button).disabled, false);
      assert.equal(message(p), null, 'the app tells, or the person did it');
    });
  }
}

const never = () => new Promise(() => {}), gone = () => { throw new Error('gone'); };
for (const [how, type, answer] of [
  ['is asked for the unpark and never answers', 'unparkNow', never],
  ['is asked for the unpark and fails', 'unparkNow', () => ({ status: 500 })],
  ['is asked and never answers', 'moveNow', never],
  ['is asked and cannot be reached', 'moveNow', gone],
  ['is asked and fails', 'moveNow', () => ({ status: 500 })],
  ['never took the press', 'move', never],
  ['could not be reached at the press', 'move', gone],
  ['failed at the press', 'move', () => ({ status: 500 })],
]) {
  test(`the app ${how}: the mount does not move, the button is free again, and the page says so`, async () => {
    for (const [button, what] of [['i-goto', 'GoTo M 31'], ['i-home', 'Home']]) {
      const p = await open({ waits: [], app: (e) => (e.type === type ? answer() : undefined) });
      await p.click(button);
      await p.pass(5000);
      assert.deepEqual(slews(p), []);
      assert.deepEqual([p.el(button).textContent, p.el(button).disabled], [what.split(' ')[0], false]);
      assert.equal(message(p), `⚠ ${what}: no answer`);
    }
  });
}

test('an app that takes 3 s to answer: the move waits, goes once, and nothing is said', async () => {
  let yes;
  const p = await open({ waits: [], app: (e) => (e.type === 'moveNow' ? new Promise((r) => { yes = r; }) : undefined) });
  await p.click('i-goto');
  await p.pass(3000);
  assert.deepEqual(slews(p), []);
  yes();
  await p.settle();
  assert.equal(slews(p).length, 1);
  await p.pass(1900);
  assert.equal(p.el('i-goto').textContent, 'Slewing…');
  await p.pass(1000);
  assert.equal(slews(p).length, 1);
  assert.equal(message(p), null);
});

for (const [button, what] of [['i-goto', 'GoTo M 31'], ['i-home', 'Home']]) {
  test(`a page that hangs right after it asked the app does not send ${what} on the old yes`, async () => {
    let yes;
    const p = await open({ waits: [], app: (e) => (e.type === 'moveNow' ? new Promise((r) => { yes = r; }) : undefined) });
    await p.click(button);
    p.freeze(6000);
    yes();                                        // read before the timer that gives up
    await p.settle();
    assert.deepEqual(slews(p), []);
    assert.equal(message(p), `⚠ ${what}: no answer`);
    assert.equal(p.el(button).disabled, false);
  });
}

test('Emergency Stop while the app is asked and never answers: no move, and no word about an answer', async () => {
  const p = await open({ waits: [], app: (e) => (e.type === 'moveNow' ? never() : undefined) });
  await p.click('i-goto');
  await p.cmd({ type: 'stopped' });
  await p.pass(6000);
  assert.deepEqual(slews(p), []);
  assert.equal(message(p), null);
});

test('a yes that comes after the page gave up moves nothing', async () => {
  let yes;
  const p = await open({ waits: [], app: (e) => (e.type === 'moveNow' ? new Promise((r) => { yes = r; }) : undefined) });
  await p.click('i-goto');
  await p.pass(5000);
  yes();
  await p.settle();
  assert.deepEqual(slews(p), []);
});

test('a press says which site of the app its horizon check was for, and the page finds no site by itself to count', async () => {
  const p = await openPage({ api: A, sites: '3' });
  await p.pick('M 31');
  const home = async () => { await p.click('i-home'); await p.pass(2200); };   // until its button is free
  await home();
  p.w.setSite(45, 10, 0);                          // what the rig says, found by the page's own poll
  await home();
  await p.cmd({ type: 'site', lat: 45, lon: 10, elev: 0, sites: 4 });   // the app has it now too
  await home();
  await p.cmd({ type: 'site', lat: -35, lon: 20, elev: 0, sites: 5 });
  await home();
  assert.deepEqual(p.said('move').map((m) => m.sites), [3, 3, 4, 5]);
});

test('the app is not asked before it has heard of the press', async () => {
  let took;
  const p = await open({ waits: [], app: (e) => (e.type === 'move' ? new Promise((r) => { took = r; }) : undefined) });
  await p.click('i-goto');
  assert.deepEqual(heard(p), ['move 1']);
  took();
  await p.settle();
  assert.deepEqual(heard(p), ['move 1', 'moveNow 1']);
  assert.equal(slews(p).length, 1);
});

// The app counts the time since the press, and says when it was too long.
for (const [button, waits, word, what] of [
  ['i-goto', ['sequences', 'unpark'], 'Slewing…', ['GoTo', 'M 31', 'late']],
  ['i-home', ['unpark'], 'Homing…', ['Home', '', 'late']],
]) {
  test(`${button} shows that it waits from the press, and one the app finds too old is dropped and told`, async () => {
    const p = await open();
    await p.click(button);
    assert.deepEqual([p.el(button).textContent, p.el(button).disabled], [word, true]);
    await p.cmd({ type: 'late', id: 7 });
    assert.deepEqual(told(p), [], 'of another press');
    await p.cmd({ type: 'late', id: 1 });
    assert.deepEqual([p.el(button).textContent, p.el(button).disabled], [word === 'Homing…' ? 'Home' : 'GoTo', false]);
    assert.deepEqual(told(p), [what]);
    await p.let_(waits[0]);
    assert.deepEqual(slews(p), []);
  });
}

test('a run found after the press: the button asks, and no longer shows that it waits', async () => {
  const p = await open({ run: 'running' });
  await p.click('i-goto');
  assert.equal(p.el('i-goto').textContent, 'Slewing…');
  await p.let_('sequences');
  assert.deepEqual([p.el('i-goto').textContent, p.el('i-goto').disabled], ['Slew anyway', false]);
});

test('a look that changes while the app is asked: not sent, and told once', async () => {
  let yes;
  const p = await open({ waits: [], app: (e) => (e.type === 'moveNow' ? new Promise((r) => { yes = r; }) : undefined) });
  await p.click('i-goto');
  await p.cmd(look(true, 1));
  yes();
  await p.settle();
  assert.deepEqual(slews(p), []);
  assert.deepEqual(told(p), [['GoTo', 'M 31', 'look']]);
});

test('a move that waits no more is said so: by Stop, a newer press, or a question nobody answered', async () => {
  const p = await open({ run: 'running' });
  await p.click('i-goto');
  await p.click('i-stop');
  await p.let_('sequences');
  assert.deepEqual(heard(p), ['move 1', 'moveOver 1']);
  await p.click('i-home');
  await p.click('i-goto');
  await p.let_('unpark');
  await p.let_('sequences');
  assert.equal(p.el('i-goto').textContent, 'Slew anyway');
  assert.deepEqual(heard(p).slice(2), ['move 2', 'moveOver 2', 'move 3', 'move 3']);
  await p.pass(10000);
  assert.equal(heard(p).at(-1), 'moveOver 3');
  assert.deepEqual(told(p), []);
});

test("the daemon's 409: the GoTo waits again, and Slew anyway asks the app anew", async () => {
  const p = await open({ slew: 409, waits: [] });
  await p.click('i-goto');
  assert.deepEqual(heard(p), ['move 1', 'moveNow 1', 'move 1']);
  await p.click('i-goto');
  assert.equal(heard(p)[3], 'moveNow 1');
  assert.deepEqual(slews(p).map((s) => s.split(' ').at(-1)), ['false', 'true']);
});

// The daemon's 409 can come seconds after the slew was sent.
for (const [what, act, says] of [
  ['Emergency Stop', (p) => p.cmd({ type: 'stopped' }), []],
  ['Stop', (p) => p.click('i-stop'), []],
  ['another rig', (p) => p.cmd({ type: 'api', url: B }), [['GoTo', 'M 31', 'rig']]],
  ['Stop, and then another rig', async (p) => { await p.click('i-stop'); await p.cmd({ type: 'api', url: B }); }, []],
  ['a press of Home', (p) => p.click('i-home'), []],
]) {
  test(`a refusal that comes after ${what}: Slew anyway is not offered`, async () => {
    const p = await open({ slew: 409, waits: ['slew', 'home'] });
    await p.click('i-goto');
    await act(p);
    await p.let_('slew');
    assert.equal(p.el('i-goto').textContent, 'GoTo');
    assert.equal(p.el('i-home').textContent, what.includes('Home') ? 'Homing…' : 'Home');
    assert.notEqual(p.el('searchmsg').style.display, 'block');
    assert.deepEqual(told(p), says);
  });
}

test('another site (a profile, an edit) while a GoTo waits: its horizon check was for the other one', async () => {
  const p = await open();
  await p.click('i-goto');
  await p.cmd({ type: 'site', lat: 41, lon: -74, elev: 0 });
  assert.deepEqual(told(p), [], 'the same site said again');
  await p.cmd({ type: 'site', lat: -35, lon: 149, elev: 0 });
  await p.let_('sequences');
  assert.deepEqual(p.sent, []);
  assert.deepEqual(told(p), [['GoTo', 'M 31', 'site']]);
});

test("Stop is free at once for another rig, and the last rig's answer says nothing there", async () => {
  const p = await open({ waits: ['abort'] });
  const stop = p.el('i-stop');
  await p.click('i-stop');
  assert.deepEqual([stop.textContent, stop.disabled], ['Stopping…', false]);
  await p.cmd({ type: 'api', url: B });
  assert.deepEqual([stop.textContent, stop.disabled], ['Stop', false]);
  await p.click('i-stop');
  await p.let_('abort');
  assert.equal(stop.textContent, 'Stopping…', "the first rig's");
  await p.pass(2500);
  assert.equal(stop.textContent, 'Stopping…');
  await p.let_('abort');
  assert.equal(stop.textContent, 'Stopped ✓');
  await p.pass(2500);
  assert.deepEqual([stop.textContent, stop.disabled], ['Stop', false]);
  assert.deepEqual(p.sent, [`${A} abort`, `${B} abort`]);
});

// #2500: the button has room for a word, for 2 s. The app keeps a failure on
// screen, so it has to hear of each one.
test('a Stop goes out also while one is on its way, and the app hears how each went', async () => {
  const p = await open({ waits: ['abort'] });
  await p.click('i-stop');
  await p.click('i-stop');
  assert.deepEqual(p.sent, [`${A} abort`, `${A} abort`]);
  await p.let_('abort');
  await p.let_('abort');
  assert.deepEqual(p.said('mountStop').map((m) => [m.ok, m.api]), [[true, A], [true, A]]);
});

for (const [how, stop, status, why] of [
  ['the rig refuses', { status: 409, detail: 'The mount said no.' }, 409, 'The mount said no.'],
  ['gets lost', () => Promise.reject(new Error('lost')), undefined, undefined],
]) {
  test(`a Stop that ${how} reads "Stop failed", and the app hears why`, async () => {
    const p = await open({ stop });
    await p.click('i-stop');
    assert.equal(p.el('i-stop').textContent, 'Stop failed');
    const [m, ...more] = p.said('mountStop');
    assert.deepEqual([m.ok, m.api, m.status, m.answer && m.answer.detail], [false, A, status, why]);
    assert.deepEqual(more, []);
  });
}

test('a Stop with no answer for 8 s has failed, and one that worked after all says so late', async () => {
  const p = await open({ waits: ['abort'] });
  await p.click('i-stop');
  await p.pass(7900);
  assert.deepEqual(p.said('mountStop'), []);
  await p.pass(200);
  assert.deepEqual(p.said('mountStop').map((m) => m.ok), [false]);
  await p.let_('abort');
  assert.deepEqual(p.said('mountStop').map((m) => m.ok), [false, true]);
});

test('a late answer to a Stop is no word about a newer one', async () => {
  const p = await open({ waits: ['abort'] });
  await p.click('i-stop');
  await p.pass(8100);
  await p.click('i-stop');
  await p.pass(8100);
  await p.let_('abort');
  assert.deepEqual(p.said('mountStop').map((m) => m.ok), [false, false]);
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
