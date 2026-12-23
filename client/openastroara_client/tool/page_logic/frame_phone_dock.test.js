// Simple Mode (?bare=1) framing card on an upright phone (#1899): the shell
// shows its #1775 deck there instead of the rails, so the card placed for the
// right rail covered the box at the view centre. It is a sheet there that stands
// on the deck and the bottom row, and the sky over it holds the box. Beside the
// right rail it keeps its place and stops above the bottom row.
'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { pageSource } = require('./load_page.js');

// Simple Mode's numbers (lib/screens/simple/simple_shell.dart): the 16 px
// inset, the 56 px strip, the 48 px status line under it; on an upright
// 390 px phone the 76 px deck and the 56 px bottom row, each 8 px apart;
// beside the rails the 56 px bottom row on the inset.
const INSET = 16;
const DECK_AND_ROW = INSET + 76 + 8 + 56 + 8;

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

// The declarations of `.bare #frame` that apply in a w × h view, in source
// order (a later one wins), from the page's style block and its media blocks.
function frameRule(w, h, on = ['.bare #frame']) {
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
    .replace(/var\((--[a-z]+),\s*([^()]+)\)/g, (_, name, fallback) => (name in vars ? `${vars[name]}px` : fallback))
    .replace(/(\d+(?:\.\d+)?)px/g, '$1')
    .replace(/(\d+(?:\.\d+)?)%/g, (_, n) => `${(h * +n) / 100}`)
    .replace(/\bcalc\(/g, '(')
    .replace(/\b(min|max)\(/g, 'Math.$1(');
  if (!/^(?:Math\.(?:min|max)|[\d.+\-*/(), ])+$/.test(js)) throw new Error(`not a px length: ${value}`);
  return Function(`return ${js}`)();
}

// Where an upright phone's sheet starts and ends when it is as high as it may be.
function sheet(w, h, vars, on) {
  const r = frameRule(w, h, on);
  const bottom = h - px(r.bottom, h, vars);
  return { r, bottom, top: bottom - px(r['max-height'], h, vars) };
}

test('Simple Mode on an upright phone: the framing card stands on the bottom rows and leaves the box its sky', () => {
  const [w, h] = [390, 844], vars = { '--cover': 56, '--foot': DECK_AND_ROW };
  const { r, top, bottom } = sheet(w, h, vars);
  assert.equal(r['box-sizing'], 'border-box', 'max-height must count the padding and border, or they carry the card past it');
  assert.equal(r.top, 'auto !important');
  assert.equal(bottom, h - DECK_AND_ROW);
  assert.ok(top - (88 + 56) >= 120, `${top - 144} px of sky over it`);
  assert.deepEqual([r.left, r.right, r.width], [`${INSET}px`, `${INSET}px`, 'auto']);
});

test('Simple Mode on a phone on its side: the framing card stops above the bottom row', () => {
  const [w, h] = [844, 390];
  const r = frameRule(w, h);
  assert.equal(r['box-sizing'], 'border-box', 'max-height must count the padding and border, or they carry the card past it');
  const bottom = px(r.top, h) + px(r['max-height'], h);
  const rowTop = h - INSET - 56;
  assert.ok(bottom <= rowTop - INSET, `the card can reach y ${bottom}, over the bottom row at y ${rowTop}`);
});

test('Simple Mode beside the right rail: the framing card keeps its place', () => {
  // 274 px with its padding and border: the box its 242 px content width gave
  // with the 15 px side padding (a view under 560 px high pads 13 px).
  for (const [w, h] of [[1280, 800], [844, 390]]) {
    const r = frameRule(w, h);
    assert.deepEqual([r.left, r.right, px(r.top, h), r.width, r['box-sizing']],
      ['auto', '104px', 136, '274px', 'border-box'], `${w}x${h}`);
  }
});

test('Simple Mode on a phone on its side: the framing card moves down under what covers it, and stays above the bottom rows', () => {
  for (const [w, h, foot] of [[844, 390, INSET]]) {
    const r = frameRule(w, h);
    const free = px(r.top, h);
    assert.equal(px(r.top, h, { '--cover': 60, '--foot': foot }), free + 60, `${w}x${h}`);
    for (const cover of [0, 60, 2000]) {
      const vars = { '--cover': cover, '--foot': foot };
      assert.ok(px(r['max-height'], h, vars) >= 120, `${w}x${h}: room to use the card`);
      assert.ok(px(r.top, h, vars) + 120 <= h - foot, `${w}x${h}: 120 px of it above the bottom rows`);
    }
  }
});

test('on every upright phone each sheet leaves 120 px of sky, or is itself 120 px high', () => {
  // The rows alone, with the guiding row, and with a Go to on its way too.
  for (const [w, h] of [[360, 640], [375, 667], [390, 844], [412, 915], [440, 956]]) {
    for (const foot of [152, 216, 340]) {
      for (const cover of [0, 60, 136]) {
        for (const id of ['#frame', '#l-card', '#timebar']) {
          const { top, bottom } = sheet(w, h, { '--cover': cover, '--foot': foot }, [`.bare ${id}`]);
          const at = `${id} ${w}x${h} foot ${foot} cover ${cover}`;
          assert.equal(bottom, h - foot, at);
          assert.ok(top - 88 - cover >= 120 - 1e-9 || bottom - top === 120, `${at}: from ${top}`);
        }
      }
    }
  }
});

test('the framing card ends over the bottom rows, on every phone on its side', () => {
  // The rows alone, with the picked object's, with the guiding row, and both.
  const rows = [16, 80, 88, 152];
  for (const [a, b] of [[640, 360], [667, 375], [844, 390], [915, 412], [932, 430], [884, 560]]) {
    for (const [w, h] of [[a, b]]) {
      for (const pinned of [false, true]) {
        const more = pinned ? ['.bare.pinned.carded'] : [];
        const r = frameRule(w, h, ['.bare #frame', ...more.map((m) => `${m} #frame`)]);
        for (const foot of rows) {
          for (const cover of [0, 60, 136]) {
            const vars = { '--cover': cover, '--foot': foot }, at = `${w}x${h} pinned ${pinned} foot ${foot} cover ${cover}`;
            const top = px(r.top, h, vars), bottom = top + px(r['max-height'], h, vars);
            assert.ok(bottom <= h - foot - 8 + 1e-9, `${at}: the card ends at ${bottom}`);
            assert.ok(top >= 72, `${at}: the card starts at ${top}`);
          }
        }
      }
    }
  }
});

test("an upright phone's tools are a stack with Time in it; elsewhere Time is the bar", () => {
  assert.equal(frameRule(390, 844, ['.bare #bare-tools'])['flex-direction'], 'column');
  assert.match(frameRule(390, 844, ['.bare #timebar']).display, /^none/);
  assert.match(frameRule(390, 844, ['.bare.timed #timebar']).display, /^flex/);
  for (const [w, h] of [[844, 390], [1280, 800]]) {
    assert.equal(frameRule(w, h, ['.bare #bare-tools'])['flex-direction'], undefined, `${w}x${h}`);
    assert.equal(frameRule(w, h, ['.up-only', '.bare .up-only']).display, 'none', `${w}x${h}`);
  }
});

test('an upright phone keeps the overlap row for a single frame, without its buttons', () => {
  const on = ['.bare #frame.one .mos-over'], buttons = ['.bare #frame.one .mos-over .stp'];
  assert.equal(frameRule(390, 844, on).display, undefined, 'the sheet keeps its height');
  assert.equal(frameRule(390, 844, buttons).display, 'none');
  assert.equal(frameRule(1280, 800, buttons).display, undefined, 'a wide window always shows them');
});

test('on an upright phone the line of another hour stands beside the tools', () => {
  const r = frameRule(390, 844, ['.bare.pinned #t-note']), tools = frameRule(390, 844, ['.bare #bare-tools']);
  assert.equal(px(r.top, 844), 88);
  assert.ok(parseFloat(r.right) >= parseFloat(tools.right) + 58 + 8 + 8, r.right);
});
