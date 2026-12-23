// On a phone the Framing card covers the middle of the sky, where the box is
// drawn. The sky then takes the middle of the place the card leaves free, and a
// box too large for that place is zoomed out.
'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { openPage } = require('./whole_page.js');

const D2R = Math.PI / 180;
// 3.23 x 2.15 degrees; corner to corner 3.88.
const OPTICS = { type: 'optics', focal_length_mm: 400, sensor_width_px: 6000, sensor_height_px: 4000, pixel_size_um: 3.76 };
const rect = (left, top, right, bottom) => () => ({ left, top, right, bottom, width: right - left, height: bottom - top });

async function phone(bare, w, h, card, foot = 0) {
  const p = await openPage(bare ? { bare: '1' } : {});
  const props = {};
  p.root.style.setProperty = (k, v) => { props[k] = v; };
  p.root.style.getPropertyValue = (k) => props[k] || '';
  Object.assign(p.w, { innerWidth: w, innerHeight: h });
  p.el('frame').getBoundingClientRect = rect(...card);
  p.el('t-note').getBoundingClientRect = rect(0, 0, 0, 0);
  await p.cmd(OPTICS);
  await p.cmd({ type: 'cover', px: 0, foot });
  await p.pick('M 31');
  p.stel.core.fov = 2 * D2R;
  await p.click(bare ? 'f-bare' : 'frame-btn');
  // Where the canvas and the mark have their centre.
  const at = (v, full, none) => {
    if (!v) return none;
    const [, share, px] = /^(?:calc\((\d+)% \+ )?(-?\d+)px\)?$/.exec(v);
    return (full * (share || 0)) / 100 + +px;
  };
  const middle = () => {
    const s = p.el('stel-canvas').style, c = p.el('f-crosshair').style, W = p.w.innerWidth, H = p.w.innerHeight;
    const x = at(s.left, W, 0), y = at(s.top, H, 0), right = x + at(s.width, W, W), low = y + at(s.height, H, H);
    assert.deepEqual([at(c.left, W, W / 2), at(c.top, H, H / 2)], [(x + right) / 2, (y + low) / 2], 'the mark is on the box');
    assert.ok(x <= 0 && y <= 0 && right >= W && low >= H, 'the sky fills the screen');
    return [(x + right) / 2, (y + low) / 2];
  };
  return { p, middle };
}
// The box, corner to corner, in px: the field of view spans the canvas's short side.
const px = (v, full) => {
  const [, share, more] = v ? /^(?:calc\((\d+)% \+ )?(-?\d+)px\)?$/.exec(v) : [0, 100, 0];
  return (full * (share || 0)) / 100 + +more;
};
const across = (p, deg) => {
  const s = p.el('stel-canvas').style;
  return (deg * D2R * Math.min(px(s.width, p.w.innerWidth), px(s.height, p.w.innerHeight))) / p.stel.core.fov;
};

test('Simple upright: the box stands over the card, all of it', async () => {
  const { p, middle } = await phone(true, 412, 864, [16, 380, 396, 712], 152);
  assert.deepEqual(middle(), [206, 226]);
  assert.ok(across(p, 3.88) <= 380 - 72, `${across(p, 3.88)} px`);
});

test('Simple sideways: the box stands beside the card', async () => {
  const { p, middle } = await phone(true, 844, 390, [466, 110, 740, 230], 152);
  assert.deepEqual(middle(), [285, 155]);
  assert.ok(across(p, 3.88) <= 238 - 72, `${across(p, 3.88)} px`);
});

test('Standard in a low window keeps the box in the middle: its card stands beside it', async () => {
  const { p, middle } = await phone(false, 1200, 560, [14, 64, 264, 540]);
  assert.deepEqual(middle(), [600, 280]);
  assert.equal(p.stel.core.fov, 2 * D2R);
});

test('a mosaic that grows is zoomed out to fit, a zoom by hand stays', async () => {
  const { p } = await phone(true, 412, 864, [16, 380, 396, 712], 152);
  p.stel.core.fov = 1 * D2R;
  await p.click('f-snap');
  assert.equal(p.stel.core.fov, 1 * D2R, 'nothing grew');
  await p.click('f-col+');
  assert.ok(across(p, Math.hypot(3.23 * 1.9, 2.15)) <= 308);
  p.stel.core.fov = 40 * D2R;
  await p.click('f-row+');
  assert.equal(p.stel.core.fov, 40 * D2R, 'never zoomed in');
});

test('the card knows a single frame from a mosaic', async () => {
  const { p } = await phone(true, 412, 864, [16, 88, 396, 254], 164);
  const one = () => p.el('frame').classList.contains('one');
  assert.ok(one());
  await p.click('f-row+');
  assert.ok(!one());
  await p.click('f-row-');
  assert.ok(one());
});

test('the box follows the card when it moves, the phone turns, or framing ends', async () => {
  const { p, middle } = await phone(true, 412, 864, [16, 380, 396, 712], 152);
  p.el('frame').getBoundingClientRect = rect(16, 316, 396, 648);
  await p.cmd({ type: 'cover', px: 60, foot: 216 });
  assert.deepEqual(middle(), [206, 224], 'between what the app has at the top and the card');
  p.el('t-note').getBoundingClientRect = rect(16, 148, 300, 180);
  p.w.updateFrame();
  assert.deepEqual(middle(), [206, 248], 'under the line of another hour too');
  Object.assign(p.w, { innerWidth: 864, innerHeight: 412 });
  p.el('frame').getBoundingClientRect = rect(486, 136, 760, 324);
  p.el('t-note').getBoundingClientRect = rect(0, 0, 0, 0);
  p.w.onResize();
  assert.equal(middle()[0], 295);
  await p.click('f-close');
  assert.deepEqual(middle(), [432, 206]);
});

test('a wide window keeps the box in the middle of it', async () => {
  const { p, middle } = await phone(true, 1280, 800, [902, 136, 1176, 600]);
  assert.deepEqual(middle(), [640, 400]);
  assert.equal(p.stel.core.fov, 6 * D2R, 'the zoom framing opens with');
});

test('sideways the box stands under the Preflight steps', async () => {
  const { p, middle } = await phone(true, 844, 390, [466, 166, 740, 286], 80);
  await p.cmd({ type: 'cover', px: 56, foot: 80 });
  assert.deepEqual(middle(), [285, 219]);
  // Too low for all of it: a place all the same.
  Object.assign(p.w, { innerHeight: 320 });
  await p.cmd({ type: 'cover', px: 200, foot: 80 });
  assert.equal(middle()[1], 210);
});

test('a place that is small for a moment gives the zoom back, but not over a zoom by hand', async () => {
  const { p, middle } = await phone(true, 412, 864, [16, 380, 396, 712], 152);
  const before = p.stel.core.fov;
  // The card stands on the bottom rows, so a keyboard moves it up.
  const high = (h) => {
    p.w.innerHeight = h;
    p.el('frame').getBoundingClientRect = rect(16, h - 484, 396, h - 152);
    p.w.onResize();
  };
  for (const h of [820, 760, 700]) high(h);
  assert.ok(p.stel.core.fov > before * 1.5, 'precondition: zoomed out for the keyboard');
  for (const h of [760, 820, 864]) high(h);
  assert.ok(Math.abs(p.stel.core.fov / before - 1) < 1e-9);
  assert.deepEqual(middle(), [206, 226]);
  p.stel.core.fov = 30 * D2R;
  high(700); high(864);
  assert.equal(p.stel.core.fov, 30 * D2R);
});

test('a low place still gets the box, as small as it must be', async () => {
  const { p, middle } = await phone(true, 375, 667, [16, 203, 359, 323], 344);
  assert.equal(middle()[1], 137.5);
  assert.ok(across(p, 3.88) <= 203 - 72);
});
