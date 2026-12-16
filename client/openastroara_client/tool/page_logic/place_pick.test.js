// Simple Mode (?bare=1): a place the sky engine has no object for, typed as
// coordinates or known only to Simbad, is picked like an object: its card
// opens and Plan can take it.
'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { loadPageFunctions } = require('./load_page.js');

const D2R = Math.PI / 180;

function page(chart) {
  const posted = [];
  const p = loadPageFunctions(['placeSelection', 'pickPlace', 'renderInfo', 'selectForGoto'], {
    D2R, CHART: chart, LAT: 41, placePick: null,
    move: null, selRaHours: null, selDecDeg: null, selAltDeg: null, selRiseStr: null,
    document: { getElementById: () => ({ style: {} }) },
    postSelection: (o) => posted.push(o),
    resolveQuery: (q) => ({ q }),
    selectObject: () => { throw new Error('typed coordinates must not select an object'); },
    // A sky that has not moved since J2000, seen 10 degrees up.
    stel: {
      core: { observer: {} },
      s2c: (ra, dec) => ({ ra, dec }),
      c2s: (v) => [v.ra, v.dec],
      convertFrame: (o, from, to, v) => (to === 'OBSERVED' ? { ra: 0, dec: 10 * D2R } : v),
      anp: (x) => x, anpm: (x) => x,
    },
  });
  return { p, posted };
}

const close = (a, b) => assert.ok(Math.abs(a - b) < 1e-9, `${a} is not ${b}`);

test('typed coordinates are picked where they were typed, whatever their name', () => {
  const { p, posted } = page(true);
  const c = { place: true, select: true, ra: 30, dec: 20, name: 'M 31' };
  assert.equal(p.selectForGoto(c), false);
  p.pickPlace(c);
  const [o] = posted;
  assert.equal(o.name, 'M 31');
  assert.deepEqual([...o.designations], ['M 31']);
  close(o.raJ2000Hours, 2);
  close(o.decJ2000Deg, 20);
  close(o.altDeg, 10);
  close(o.maxAltDeg, 90 - 21);
});

test('the sky saying that no object is selected keeps the picked place', () => {
  const { p, posted } = page(true);
  p.pickPlace({ select: true, ra: 30, dec: 20, name: 'Wolf 359' });
  p.renderInfo(null);
  assert.equal(posted.at(-1).name, 'Wolf 359');
  // A plain goto after it picks nothing.
  p.pickPlace({ ra: 30, dec: 20, name: 'X' });
  p.renderInfo(null);
  assert.equal(posted.at(-1), null);
});

test('the full UI picks no place: its own dialog asked for the target', () => {
  const { p, posted } = page(false);
  p.pickPlace({ select: true, ra: 30, dec: 20, name: 'Wolf 359' });
  assert.deepEqual(posted, []);
});
