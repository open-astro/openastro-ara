// Where Simple Mode (?bare=1) puts the sky page's cards and buttons. Upright (no
// `side` class) a card is a sheet that stands on the app's deck and its bottom
// row, and the sky over it holds the box (#1899). Sideways (`side`) it stands in
// the bottom right corner beside the app's bar. The app says which, on a phone, a
// tablet and a computer alike: no rule asks how large the page is.
'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { pageSource } = require('./load_page.js');

// Simple Mode's numbers (lib/screens/simple/simple_shell.dart): the 16 px
// inset, the 76 px deck and the 56 px bottom row, each 8 px apart.
const INSET = 16;
const DECK_AND_ROW = INSET + 76 + 8 + 56 + 8;
const UP = ':root.bare:not(.side)', SIDE = ':root.bare.side';
const UPRIGHT = [[360, 640], [375, 667], [390, 844], [412, 915], [440, 956], [744, 1133], [820, 1180], [1024, 1366], [1200, 1920]];
const SIDEWAYS = [[667, 375], [844, 390], [900, 900], [1024, 768], [1470, 890], [2560, 1440]];

function mediaMatches(cond, w, h) {
  // A list of queries matches when any of them does.
  if (cond.includes(',')) return cond.split(',').some((one) => mediaMatches(one.trim(), w, h));
  return cond.split(/\s+and\s+/).every((part) => {
    if (part === '(prefers-reduced-motion: reduce)') return false;
    const m = part.match(/^\((max-width|min-width|max-height|orientation):\s*([a-z0-9]+?)(px)?\)$/);
    if (!m) throw new Error(`unknown media condition ${part}`);
    if (m[1] === 'orientation') return (h >= w ? 'portrait' : 'landscape') === m[2];
    const v = +m[2];
    return m[1] === 'max-width' ? w <= v : m[1] === 'min-width' ? w >= v : h <= v;
  });
}

// The declarations of [on] that apply in a w × h view, in source
// order (a later one wins), from the page's style block and its media blocks.
function frameRule(w, h, on = [`${UP} #frame`]) {
  const css = pageSource().match(/<style>([\s\S]*?)<\/style>/)[1].replace(/\/\*[\s\S]*?\*\//g, '');
  const decls = {};
  (function walk(text) {
    let i = 0;
    for (;;) {
      const open = text.indexOf('{', i);
      if (open < 0) return;
      let depth = 1, close = open;
      while (depth) { close++; depth += text[close] === '{' ? 1 : text[close] === '}' ? -1 : 0; }
      const head = text.slice(i, open).trim(), body = text.slice(open + 1, close);
      if (head.startsWith('@media')) {
        if (mediaMatches(head.slice(6).trim(), w, h)) walk(body);
      } else if (head.split(',').some((s) => on.includes(s.trim()))) {
        for (const d of body.split(';')) {
          const k = d.indexOf(':');
          if (k > 0) decls[d.slice(0, k).trim()] = d.slice(k + 1).trim();
        }
      }
      i = close + 1;
    }
  })(css);
  return decls;
}

// A length of the view height in px: `Npx`, `N%`, and calc, min and max of them.
// `vars` are what the app told the page (the `cover` command); without one, the
// page's own fallback counts.
function px(value, h, vars = {}) {
  const js = value
    .replace(/\s*!important/g, '')
    .replace(/var\((--[a-z]+)(?:,\s*([^()]+))?\)/g, (_, name, fallback) => (name in vars ? `${vars[name]}px` : fallback))
    .replace(/(\d+(?:\.\d+)?)px/g, '$1')
    .replace(/(\d+(?:\.\d+)?)%/g, (_, n) => `${(h * +n) / 100}`)
    .replace(/\bcalc\(/g, '(')
    .replace(/\b(min|max)\(/g, 'Math.$1(');
  if (!/^(?:Math\.(?:min|max)|[\d.+\-*/(), ])+$/.test(js)) throw new Error(`not a px length: ${value}`);
  return Function(`return ${js}`)();
}

// Where a card starts and ends when it is as high as it may be.
function sheet(w, h, vars, on) {
  const r = frameRule(w, h, on);
  const bottom = h - px(r.bottom, h, vars);
  return { r, bottom, top: bottom - px(r['max-height'], h, vars) };
}

test('upright the framing card stands on the bottom rows, as wide as the app\'s column, and leaves the box its sky', () => {
  const vars = { '--cover': 56, '--foot': DECK_AND_ROW };
  for (const [w, h] of UPRIGHT) {
    const { r, top, bottom } = sheet(w, h, vars), at = `${w}x${h}`;
    assert.equal(r['box-sizing'], 'border-box', 'max-height must count the padding and border, or they carry the card past it');
    assert.equal(r.top, 'auto !important', at);
    assert.equal(bottom, h - DECK_AND_ROW, at);
    assert.ok(top - (88 + 56) >= 120, `${at}: ${top - 144} px of sky over it`);
    assert.deepEqual([px(r.left, w), px(r.right, w), r.width], [INSET, INSET, 'auto'], at);
    assert.deepEqual([px(r.left, w, { '--left': 192 }), px(r.right, w, { '--right': 190 })], [192, 190], at);
  }
});

test('upright each sheet leaves 120 px of sky, or is itself 120 px high', () => {
  // The rows alone, with the guiding row, and with a Go to on its way too.
  for (const [w, h] of UPRIGHT) {
    for (const foot of [152, 216, 340]) {
      for (const cover of [0, 60, 136]) {
        for (const id of ['#frame', '#l-card', '#timebar']) {
          const { top, bottom } = sheet(w, h, { '--cover': cover, '--foot': foot }, [`${UP} ${id}`]);
          const at = `${id} ${w}x${h} foot ${foot} cover ${cover}`;
          assert.equal(bottom, h - foot, at);
          assert.ok(top - 88 - cover >= 120 - 1e-9 || bottom - top === 120, `${at}: from ${top}`);
        }
      }
    }
  }
});

test('sideways each card stands between the banner and the foot, beside the bar', () => {
  const vars = { '--left': 8, '--top': 64, '--right': 92, '--foot': 21 };
  for (const [w, h] of SIDEWAYS) {
    for (const id of ['#frame', '#l-card', '#timebar']) {
      const { r, top, bottom } = sheet(w, h, vars, [`${SIDE} ${id}`]), at = `${id} ${w}x${h}`;
      assert.deepEqual([top, bottom, px(r.right, w, vars), r.width, r['box-sizing']], [64, h - 21, 92, '300px', 'border-box'], at);
    }
  }
});

test("both ways Simple Mode's tools are a stack with Time in it, in the app's column upright", () => {
  for (const [way, sizes] of [[UP, UPRIGHT], [SIDE, SIDEWAYS]]) {
    for (const [w, h] of sizes) {
      const at = `${way} ${w}x${h}`;
      assert.equal(frameRule(w, h, [`${way} #bare-tools`])['flex-direction'], 'column', at);
      assert.match(frameRule(w, h, [`${way} #timebar`]).display, /^none/, at);
      assert.match(frameRule(w, h, [`${way}.timed #timebar`]).display, /^flex/, at);
    }
  }
  const tools = frameRule(1024, 1366, [`${UP} #bare-tools`]);
  assert.equal(px(tools.right, 1024, { '--right': 192 }), 192);
  assert.equal(frameRule(1280, 800, ['.up-only']).display, 'none', 'the full UI has the bar');
});

test('upright the hour fills a row with its two buttons, so Tonight and Now stand under them at every width', () => {
  for (const [w, h] of UPRIGHT) {
    const inside = Math.min(640, w - 2 * INSET) - 24;   // the card's padding
    const [, share, less] = /^1 1 calc\((\d+)% - (\d+)px\)$/.exec(frameRule(w, h, [`${UP} #timebar #t-big`]).flex);
    const row = 72 + 8 + (inside * share) / 100 - less + 8 + 72;
    assert.ok(row <= inside && row + 8 + 0.4 * inside > inside, `${w}x${h}: ${row} of ${inside}`);
  }
});

test('upright the overlap row stays for a single frame, without its buttons', () => {
  for (const [w, h] of UPRIGHT) {
    assert.equal(frameRule(w, h, [`${UP} #frame.one .mos-over`]).display, undefined, 'the sheet keeps its height');
    assert.equal(frameRule(w, h, [`${UP} #frame.one .mos-over .stp`]).display, 'none');
  }
});

test('upright the line of another hour stands beside the tools', () => {
  for (const [w, h] of UPRIGHT) {
    const vars = { '--left': 40, '--right': 50 };
    const r = frameRule(w, h, [`${UP}.pinned #t-note`]), tools = frameRule(w, h, [`${UP} #bare-tools`]);
    assert.deepEqual([px(r.top, h), px(tools.top, h), px(r.left, w, vars)], [88, 88, 40]);
    assert.ok(px(r.right, w, vars) >= px(tools.right, w, vars) + 58 + 8 + 8, r.right);
  }
});

test("no rule of Simple Mode asks for the page's size or shape: the app alone picks the layout", () => {
  const css = pageSource().match(/<style>([\s\S]*?)<\/style>/)[1].replace(/\/\*[\s\S]*?\*\//g, '');
  assert.doesNotMatch(css, /orientation/);
  for (const [, body] of css.matchAll(/@media[^{]*\{((?:[^{}]*\{[^{}]*\})*)\s*\}/g)) assert.doesNotMatch(body, /\.bare/);
});
