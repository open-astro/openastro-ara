// The time bar is the full UI's: the hour chosen there ends with that look, or
// Simple Mode would show, with no word, a sky that is not up. And whatever hour
// the sky shows, a GoTo asks whether the object is up now.
'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { openPage } = require('./whole_page.js');

const look = (bare, turn) => ({ type: 'look', bare, turn });
const hours = (p) => Math.round(((p.stel.core.observer.utc - 40587) * 86400000 - p.now()) / 3600000);

test('Switch look ends the hour chosen on the time bar', async () => {
  const p = await openPage({ api: 'http://rig.test' }, {
    // Each hour on, the sky is 10 degrees higher.
    tilt: (utc) => 20 - ((utc - 40587) * 24 - Date.UTC(2026, 11, 16, 22) / 3600000) * 10,
  });
  for (let i = 0; i < 4; i++) await p.click('t+1h');
  assert.equal(hours(p), 4);
  await p.cmd(look(true, 1));
  assert.equal(hours(p), 0);
  assert.equal(p.w.pinnedMs, null);
  assert.ok(p.el('t-now').classList.contains('on'));
  await p.pick('M 42');
  assert.ok(p.said('selection').at(-1).object.altDeg < 0, 'below the horizon now, and said so');
  // Back in the full UI too it is now.
  await p.cmd(look(false, 2));
  assert.equal(hours(p), 0);
});

test('an hour chosen while the framing box was open ends too, and the sky moves on', async () => {
  const p = await openPage();
  await p.click('frame-btn');
  await p.click('t-tonight');
  assert.equal(p.stel.core.time_speed, 0);
  await p.cmd(look(true, 1));
  assert.equal(hours(p), 0);
  assert.equal(p.stel.core.time_speed, 1);
});

// The sky's own turn, computed here as in an almanac: no engine in this test.
test('how high a place is now: at the pole the latitude, and over a day up and down', async () => {
  const p = await openPage({ lat: '41', lon: '-74' });
  const at = (ra, dec, ms) => p.w.altitudeAt(ra, dec, ms);
  const t0 = Date.UTC(2000, 0, 1, 12);              // Greenwich sidereal time 18.697 h
  assert.ok(Math.abs(at(3, 90, t0) - 41) < 0.01);
  const meridian = 18.6974 - 74 / 15;               // what is on the meridian there then
  assert.ok(Math.abs(at(meridian, 10, t0) - 59) < 0.01);
  assert.ok(Math.abs(at(meridian + 12, 10, t0) + 39) < 0.01);
  const day = 86164.09 * 1000;                      // it is back after a sidereal day
  assert.ok(Math.abs(at(meridian, 10, t0 + day) - 59) < 0.01);
});

test('GoTo is refused for an object that is not up now, also while the sky shows an hour when it is', async () => {
  const p = await openPage({ api: 'http://rig.test' });
  const posted = () => p.asked.filter((a) => /slew|sequences/.test(a));
  await p.pick('M 42');
  await p.click('t-tonight');
  for (const [alt, goes] of [[-29, false], [35, true]]) {
    p.asked.length = 0;
    p.w.altitudeAt = () => alt;
    p.w.selAltDeg = 40;
    await p.click('i-goto');
    assert.equal(posted().length > 0, goes, `${alt}`);
  }
});

// The engine gives the rise of this turn of the sky, which may be behind us.
test("Simple Mode's pick is told with a rise that is still to come, never one that has passed", async () => {
  const p = await openPage({ bare: '1' });
  for (const [name, hours] of [['M 42', 3], ['M 13', -9]]) {
    const rise = p.now() + hours * 3600000;
    p.stel.core.selection = { ...p.stel.obj(name), computeVisibility: () => [{ rise: rise / 86400e3 + 40587, set: rise / 86400e3 + 40587.4 }] };
    p.w.syncSelection();
    await p.settle();
    const told = p.said('selection').at(-1).object;
    assert.equal(told.name, name);
    if (hours > 0) assert.ok(Math.abs(told.riseMs - rise) < 1000);
    else assert.equal(told.riseMs, null);
    assert.equal(p.w.selRiseStr !== null, hours > 0, 'a blocked GoTo names no rise that has passed');
  }
});
