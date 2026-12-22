// Simple Mode (?bare=1) framing card on an upright phone (#1899): the shell
// shows its #1775 deck there instead of the rails, so the card placed for the
// right rail covered the box at the view centre. It docks under the status
// card instead, clear of the view centre, the deck and the bottom row. Beside
// the right rail it keeps its place and stops above the bottom row.
'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { pageSource } = require('./load_page.js');

// Simple Mode's numbers (lib/screens/simple/simple_shell.dart): the 16 px
// inset, the 56 px strip, the 48 px status line under it; on an upright
// 390 px phone the 192 px deck and the 56 px bottom row, each 8 px apart;
// beside the rails the 56 px bottom row on the inset.
const INSET = 16;
const STATUS_BOTTOM = INSET * 2 + 56 + 48;
const DECK_AND_ROW = INSET + 192 + 8 + 56 + 8;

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
    .replace(/var\((--[a-z]+),\s*([^()]+)\)/g, (_, name, fallback) => (name in vars ? `${vars[name]}px` : fallback))
    .replace(/(\d+(?:\.\d+)?)px/g, '$1')
    .replace(/(\d+(?:\.\d+)?)%/g, (_, n) => `${(h * +n) / 100}`)
    .replace(/\bcalc\(/g, '(')
    .replace(/\b(min|max)\(/g, 'Math.$1(');
  if (!/^(?:Math\.(?:min|max)|[\d.+\-*/(), ])+$/.test(js)) throw new Error(`not a px length: ${value}`);
  return Function(`return ${js}`)();
}

test('Simple Mode on an upright phone: the framing card docks under the status card, clear of the box', () => {
  const [w, h] = [390, 844];
  const r = frameRule(w, h);
  assert.equal(r['box-sizing'], 'border-box', 'max-height must count the padding and border, or they carry the card past it');
  const bottom = px(r.top, h) + px(r['max-height'], h);
  assert.ok(bottom <= h / 2 - INSET, `the card can reach y ${bottom}, over the view centre at y ${h / 2}`);
  assert.ok(bottom <= h - DECK_AND_ROW, `the card can reach y ${bottom}, under the deck and the bottom row`);
  assert.ok(px(r.top, h) >= STATUS_BOTTOM, `the card starts at y ${r.top}, over the status card`);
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

test('Simple Mode on a phone: the framing card moves down under what covers it, and stays above the bottom rows', () => {
  for (const [w, h, foot] of [[390, 844, DECK_AND_ROW], [844, 390, INSET]]) {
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

test('Simple Mode on an upright phone: the framing card leaves the box a place over the bottom rows', () => {
  // The rows with the picked object's on them (56 px, 8 px apart).
  for (const [w, h, foot] of [[375, 667, 280], [412, 864, 292], [440, 860, 216]]) {
    const r = frameRule(w, h), vars = { '--cover': 0, '--foot': foot };
    const bottom = px(r.top, h, vars) + px(r['max-height'], h, vars);
    assert.ok(h - foot - bottom >= 120, `${w}x${h}: ${h - foot - bottom} px`);
  }
});

test('the framing card and the line of another hour end over the bottom rows, on every phone', () => {
  // The rows alone, with the picked object's, with the guiding row, and both.
  const rows = (w, h) => (w < h ? [152, 216, 280, 344] : [16, 80, 88, 152]);
  for (const [a, b] of [[640, 360], [667, 375], [844, 390], [915, 412], [932, 430], [884, 560]]) {
    for (const [w, h] of [[a, b], [b, a]]) {
      for (const pinned of [false, true]) {
        const more = pinned ? ['.bare.pinned.carded'] : [];
        const r = frameRule(w, h, ['.bare #frame', ...more.map((m) => `${m} #frame`)]);
        const note = frameRule(w, h, more.map((m) => `${m} #t-note`));
        for (const foot of rows(w, h)) {
          for (const cover of [0, 60, 136]) {
            const vars = { '--cover': cover, '--foot': foot }, at = `${w}x${h} pinned ${pinned} foot ${foot} cover ${cover}`;
            const top = px(r.top, h, vars), bottom = top + px(r['max-height'], h, vars);
            assert.ok(bottom <= h - foot - 8 + 1e-9, `${at}: the card ends at ${bottom}`);
            assert.ok(top >= 72, `${at}: the card starts at ${top}`);
            if (!pinned || w > h) continue;
            const line = px(note.top, h, vars);
            assert.ok(line >= bottom && line + 36 <= h - foot, `${at}: card to ${bottom}, line at ${line}`);
          }
        }
      }
    }
  }
});
