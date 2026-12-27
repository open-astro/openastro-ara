// One sky in both looks: Simple Mode (CHART) draws what the full UI draws, by
// default and with the saved layer choices. Until 2026-12-16 it drew a dark
// chart of its own (#1647).
'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const vm = require('node:vm');
const { loadPageFunctions, pageSource } = require('./load_page.js');

const D2R = Math.PI / 180;

// The engine as it starts: the Milky Way on, every layer the page sets unset.
const core = () => ({
  fov: 60 * D2R,
  atmosphere: {}, landscapes: {}, milkyway: { visible: true }, dss: {},
  constellations: { images_visible: false, labels_visible: false },
  lines: { equatorial: { visible: false }, azimuthal: {} },
  dsos: {}, stars: {},
});

function page(chart, names = []) {
  const calls = { cats: [], renders: 0, posts: [] };
  const p = loadPageFunctions(['applyDisplayPrefs', 'setLayer', ...names], {
    CHART: chart, D2R, lastStarScale: -1,
    stel: { core: core() },
    catToggle: (id, on, skipPost) => calls.cats.push([id, on, skipPost]),
    renderDisplayPanel: () => { calls.renders++; },
    fetch: (url, init) => { calls.posts.push([url, init.body]); return Promise.resolve(); },
    araHeaders: (h) => h,
  });
  return { p, calls };
}

// The page's own start: its defaults, then the saved choices.
function boot(chart, saved) {
  const { p, calls } = page(chart);
  const src = pageSource();
  const from = src.indexOf('    // Planning defaults:');
  const to = src.indexOf('    s.zoomTo(90 * D2R, 0);');
  assert.ok(from > 0 && to > from, 'the start-up layers are where this test looks');
  p.qp = () => JSON.stringify(saved);
  vm.runInContext(`(function (core) {\n${src.slice(from, to)}\n})(stel.core)`, p);
  return { core: JSON.parse(JSON.stringify(p.stel.core)), cats: calls.cats };
}

test('a first start draws the same sky in both looks: level grid, Milky Way, photos, ground', () => {
  const simple = boot(true, {});
  assert.deepEqual(simple, boot(false, {}));
  assert.equal(simple.core.lines.azimuthal.visible, true);
  assert.equal(simple.core.lines.equatorial.visible, false);
  assert.equal(simple.core.milkyway.visible, true);
  assert.equal(simple.core.dss.visible, true);
  assert.equal(simple.core.landscapes.visible, true);
  assert.equal(simple.core.atmosphere.visible, false);
});

test('Simple Mode starts on every saved layer choice, the catalog rings too', () => {
  const saved = {
    dsos: false, constellationLines: false, constellationArt: true, equatorialGrid: true,
    azimuthalGrid: false, dss: false, atmosphere: true, landscape: false,
    'cat:messier': true, 'cat:ngc': false,
  };
  const simple = boot(true, saved);
  assert.deepEqual(simple, boot(false, saved));
  assert.equal(simple.core.dsos.visible, false);
  assert.equal(simple.core.dsos.hints_visible, false);
  assert.equal(simple.core.constellations.lines_visible, false);
  assert.equal(simple.core.constellations.images_visible, true);
  assert.equal(simple.core.lines.equatorial.visible, true);
  assert.equal(simple.core.lines.azimuthal.visible, false);
  assert.equal(simple.core.dss.visible, false);
  assert.equal(simple.core.atmosphere.visible, true);
  assert.equal(simple.core.landscapes.visible, false);
  assert.deepEqual(simple.cats, [['messier', true, true]]);
});

// A toggle another device changed reaches the open page live (#1644).
for (const chart of [true, false]) {
  const look = chart ? 'Simple Mode' : 'full UI';
  test(`a toggle pushed from another device reaches the ${look} sky`, () => {
    const { p, calls } = page(chart);
    p.applyDisplayPrefs({ atmosphere: true, landscape: false, dss: true, constellationArt: true,
      azimuthalGrid: true, dsos: false, 'cat:messier': false, 'cat:ngc': true }, false);
    const c = p.stel.core;
    assert.equal(c.atmosphere.visible, true);
    assert.equal(c.landscapes.visible, false);
    assert.equal(c.dss.visible, true);
    assert.equal(c.constellations.images_visible, true);
    assert.equal(c.lines.azimuthal.visible, true);
    assert.equal(c.dsos.visible, false);
    assert.equal(c.dsos.hints_visible, false);
    // Rings go off as well as on: Simple Mode has no panel for them.
    assert.deepEqual(calls.cats, [['messier', false, true], ['ngc', true, true]]);
    assert.equal(calls.renders, 1);
  });

  test(`bright stars are large at a wide field and points over a photo in the ${look}`, () => {
    const { p } = page(chart, ['updateStarScale']);
    p.updateStarScale();
    assert.equal(p.stel.core.star_linear_scale, 0.8);
    assert.equal(p.stel.core.star_relative_scale, 1.1);
    p.stel.core.fov = 2 * D2R;
    p.updateStarScale();
    assert.equal(p.stel.core.star_linear_scale, 0.35);
    assert.equal(p.stel.core.star_relative_scale, 0.6);
  });
}

test('both looks write layer choices back: Simple Mode has its Layers card', () => {
  for (const chart of [true, false]) {
    const { p, calls } = page(chart, ['dispState', 'postDisplayPrefs']);
    Object.assign(p, { DISPLAY_LAYERS: ['dss'], catOn: {}, catBootReverted: {} });
    p.postDisplayPrefs();
    assert.equal(calls.posts.length, 1);
  }
});
