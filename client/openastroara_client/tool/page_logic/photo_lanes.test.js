// Sky photos never take the browser's last connections: at a dark site a tile
// that is not on disk can hang for seconds, and the page's own command poll
// and star tiles go to the same server.
'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { loadPageFunctions } = require('./load_page.js');

function lanes(max) {
  const sent = [];
  class Xhr {
    open(method, url) { this.url = url; }
    addEventListener(type, cb) { assert.equal(type, 'loadend'); this.end = cb; }
    send() { sent.push(this.url); }
    abort() { this.aborted = true; if (this.end) this.end(); }
  }
  const s = { loading: 0 };
  loadPageFunctions(['araPhotoLanes'], {}).araPhotoLanes(Xhr.prototype, max, s);
  const get = (url) => { const x = new Xhr(); x.open('GET', url, true); x.send(null); return x; };
  return { sent, get, s };
}

test('photos past the limit wait, and the next goes out when one ends', () => {
  const { sent, get } = lanes(2);
  const a = get('./dss-t/1');
  get('./dss-t/2');
  get('./dss-t/3');
  get('./dss-t/4');
  assert.deepEqual(sent, ['./dss-t/1', './dss-t/2']);
  a.end();
  assert.deepEqual(sent, ['./dss-t/1', './dss-t/2', './dss-t/3']);
});

test('everything else goes out at once while photos hang', () => {
  const { sent, get } = lanes(1);
  get('./dss-t/1');
  get('./dss-t/2');
  get('./skydata/stars/Norder1/Dir0/Npix3.eph');
  assert.deepEqual(sent, ['./dss-t/1', './skydata/stars/Norder1/Dir0/Npix3.eph']);
});

test('a waiting photo the engine gives up is never sent and holds no place', () => {
  const { sent, get } = lanes(1);
  const a = get('./dss-t/1');
  const b = get('./dss-t/2');
  get('./dss-t/3');
  b.abort();
  assert.equal(b.aborted, true);
  a.end();
  assert.deepEqual(sent, ['./dss-t/1', './dss-t/3']);
});

test('a photo given up while it loads frees its place', () => {
  const { sent, get } = lanes(1);
  const a = get('./dss-t/1');
  get('./dss-t/2');
  a.abort();
  assert.deepEqual(sent, ['./dss-t/1', './dss-t/2']);
});

test('what the sky still waits for is counted, photos aside: they may never come', () => {
  const { get, s } = lanes(1);
  get('./dss-t/1');
  const star = get('./skydata/stars/Norder1/Dir0/Npix3.eph');
  assert.equal(s.loading, 1);
  star.end();
  assert.equal(s.loading, 0);
});
