// The framing card says why sky photos are missing at a dark site, in both
// looks: Simple Mode (?bare=1) draws the same photos, so it owes the same line.
'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { loadPageFunctions, pageSource } = require('./load_page.js');

// Opens the framing card; returns the line as shown and the requests it made.
async function open(chart, { photos, manifest, offline }) {
  const requests = [];
  const el = { hidden: true, textContent: '' };
  const p = loadPageFunctions(['probeDssPhotos'], {
    CHART: chart, DSS_BASE: './dss-t', stel: {}, frameOn: true,
    dispState: (k) => { assert.equal(k, 'dss'); return photos; },
    document: { getElementById: () => el },
    setTimeout() {},
    fetch: (url) => {
      requests.push(url);
      return Promise.resolve({ ok: manifest, json: () => Promise.resolve({ offline }) });
    },
  });
  p.probeDssPhotos();
  await new Promise(setImmediate);
  const cls = (pageSource().match(/<div id="f-dss"([^>]*)>/)[1].match(/class="([^"]*)"/) || [])[1] || '';
  const hiddenInSimple = chart && cls.split(/\s+/).includes('full-only');
  return { shown: !el.hidden && !hiddenInSimple ? el.textContent : null, requests };
}

for (const chart of [true, false]) {
  const look = chart ? 'Simple Mode' : 'full UI';
  test(`the framing card explains missing sky photos in the ${look}`, async () => {
    for (const site of [{ manifest: false, offline: true }, { manifest: true, offline: true }]) {
      const r = await open(chart, { photos: true, ...site });
      assert.match(String(r.shown), /^Some sky photos for this area aren't cached yet/);
    }
    assert.equal((await open(chart, { photos: true, manifest: true, offline: false })).shown, null);
  });

  test(`photos switched off need no line and no request in the ${look}`, async () => {
    const r = await open(chart, { photos: false, manifest: false, offline: true });
    assert.equal(r.shown, null);
    assert.deepEqual(r.requests, []);
  });
}
