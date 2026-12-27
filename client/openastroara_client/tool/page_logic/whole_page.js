// The whole planetarium page in node: both of its scripts, run in order in a vm
// sandbox over a document, a sky engine and a network that only remember what
// was done to them. load_page.js is for one pure function; this is for what the
// page's parts do together (a press, a command from the app, the state they
// leave), through the page's own buttons and its own `runCmd`.
'use strict';
const vm = require('node:vm');
const { pageSource } = require('./load_page.js');

const D2R = Math.PI / 180;
const tick = () => new Promise((r) => setImmediate(r));
async function settle() { for (let i = 0; i < 12; i++) await tick(); }

// The sky the engine knows: J2000 degrees, and a catalogue angle.
const OBJECTS = {
  'M 31': [10.685, 41.269, 35], 'M 13': [250.423, 36.461, 50], 'M 42': [83.822, -5.391, null],
};

function element(id) {
  const classes = new Set(), on = {};
  return {
    id, style: {}, textContent: '', dataset: {}, children: [], hidden: false, disabled: false,
    classList: {
      add: (c) => classes.add(c), remove: (c) => classes.delete(c), contains: (c) => classes.has(c),
      toggle(c, want = !classes.has(c)) { if (want) classes.add(c); else classes.delete(c); },
    },
    addEventListener(type, fn) { (on[type] = on[type] || []).push(fn); },
    fire(type, e) { (on[type] || []).forEach((fn) => fn({ preventDefault() {}, pointerId: 1, ...e })); },
    appendChild(c) { this.children.push(c); }, setAttribute() {}, setPointerCapture() {},
    querySelector() { return (this.part ||= element()); },
    getBoundingClientRect: () => ({ left: 0, top: 0, width: 100, height: 100 }),
    click() { if (!this.disabled && this.onclick) this.onclick(); },
  };
}

// A J2000 place; JNOW is the same one. [tilt] degrees is what the sky has turned
// since: the height of a place is its declination less that. As in the engine, a
// new time or site counts only from the next frame, getInfo or _observer_update.
function engine(sky) {
  let turned = 0;
  const update = () => { turned = sky.tilt(core.observer.utc, core.observer) * D2R; };
  const at = (ra, dec) => ({ ra, dec });
  const obj = (name) => ({
    designations: () => [name],
    getInfo: (k) => (update(), k === 'radec' ? at(OBJECTS[name][0] * D2R, OBJECTS[name][1] * D2R) : k === 'type' ? 'G' : null),
    computeVisibility: () => [],
    jsonData: { model_data: { angle: OBJECTS[name][2] } },
  });
  const layer = () => ({ visible: false, hints_visible: false, addDataSource() {} });
  const core = {
    fov: 1, lock: 0, time_speed: 1, selection: 0,
    // As the engine: another time or place is told at once, each number by itself.
    observer: new Proxy({ yaw: 0, pitch: 0 }, {
      set(o, k, v) {
        const other = o[k] !== v;
        o[k] = v;
        if (other && k !== 'yaw' && k !== 'pitch' && sky.changed) sky.changed();
        return true;
      },
    }),
    stars: layer(), skycultures: layer(), dsos: layer(), landscapes: layer(), milkyway: layer(), dss: layer(),
    minor_planets: layer(), planets: layer(), comets: layer(), satellites: layer(), atmosphere: layer(),
    constellations: {}, lines: { azimuthal: {}, equatorial: {} },
  };
  const look = (v) => { core.observer.yaw = v.ra; core.observer.pitch = v.dec; };
  return {
    core, obj, _observer_update: update,
    setFont() {}, change(cb) { sky.changed = cb; }, _core_on_mouse() {},
    s2c: at, c2s: (v) => [v.ra, v.dec], anp: (x) => x, anpm: (x) => x,
    convertFrame: (o, from, to, v) => at(v.ra, v.dec + (to === 'OBSERVED' ? -1 : from === 'OBSERVED' ? 1 : 0) * turned),
    a2tf: () => ({ hours: 0, minutes: 0, seconds: 0 }), a2af: () => ({ sign: '+', degrees: 0, arcminutes: 0, arcseconds: 0 }),
    getObj: (q) => (OBJECTS[q] ? obj(q) : null),
    createLayer: () => ({ add() {} }), createObj: () => ({}),
    zoomTo: (fov) => { core.fov = fov; }, lookAt: look,
    pointAndLock: (o) => { core.lock = o; look(o.getInfo('radec')); },
  };
}

/// The page, loaded on [query] in the look it names, with its engine up.
/// [answer] gives the network's answer to (method, url): a value for its JSON,
/// `{ status }`, or a promise of either; [app] so for what the page tells the app
/// (200 without one). [tilt] turns the sky with the time
/// and the observer.
async function openPage(query = {}, { answer = () => undefined, app = () => undefined, tilt = () => 0 } = {}) {
  const els = {}, timers = [], posts = [], asked = [], stubs = [];
  const sky = { tilt };
  let now = Date.UTC(2026, 11, 16, 22), stel, ready, nextTimer = 1;
  const byId = (id) => (els[id] = els[id] || element(id));
  const root = element('html'), told = {};
  Object.assign(root.style, { setProperty: (k, v) => { told[k] = v; }, getPropertyValue: (k) => told[k] || '' });
  const rows = ['dsos', 'dss'].map((d) => { const e = element(); e.dataset.disp = d; return e; });
  class Xhr {}
  Xhr.prototype.open = Xhr.prototype.send = Xhr.prototype.abort = function () {};
  class Clock extends Date {
    constructor(...a) { if (a.length) super(...a); else super(now); }
    static now() { return now; }
  }
  const w = vm.createContext({
    console, URL, URLSearchParams, JSON, Date: Clock, Object, Array, String, Number, Math, Promise,
    isFinite, isNaN, parseFloat, encodeURIComponent,
    location: { search: '?' + new URLSearchParams({ lat: '41', lon: '-74', elev: '0', token: 't', page: '1', ...query }) },
    navigator: { userAgent: 'test' }, performance: { now: () => now }, XMLHttpRequest: Xhr,
    innerWidth: 1280, innerHeight: 800, devicePixelRatio: 1, addEventListener() {},
    requestAnimationFrame: () => 0, cancelAnimationFrame() {},
    setTimeout(f, ms) { const id = nextTimer++; timers.push({ id, f, at: now + (ms || 0) }); return id; },
    clearTimeout(id) { const i = timers.findIndex((t) => t.id === id); if (i >= 0) timers.splice(i, 1); },
    setInterval() { return 0; },
    document: {
      documentElement: root, getElementById: byId, createElement: () => element(),
      querySelector: () => (stubs.hand ||= element()), querySelectorAll: () => rows,
    },
    async fetch(url, init = {}) {
      const method = init.method || 'GET';
      asked.push(`${method} ${url}`);
      if (url === '/araevent') {
        posts.push({ ...JSON.parse(init.body), header: init.headers['X-Ara-Page'] });
        const a = await app(posts.at(-1));
        const status = (a && a.status) || 200;
        return { ok: status < 300, status, json: async () => a };
      }
      if (url.startsWith('/aracmd')) return new Promise(() => {});
      const a = await answer(method, url, init.body && JSON.parse(init.body));
      const status = (a && a.status) || (a === undefined && method === 'GET' ? 404 : 200);
      return { ok: status < 300, status, json: async () => a };
    },
    StelWebEngine(o) { ready = o.onReady; },
  });
  w.window = w;
  for (const [, src] of pageSource().matchAll(/<script>\n([\s\S]*?)<\/script>/g)) vm.runInContext(src, w);
  stel = engine(sky);
  ready(stel);
  await settle();
  const page = {
    w, stel, els, root, posts, asked, timers, settle, el: byId,
    /// What the app was told, of one type.
    said: (type) => posts.filter((p) => p.type === type),
    /// The app's command, as its poll brings it.
    async cmd(c) { stel._observer_update(); w.runCmd(c); await settle(); },
    async click(id) { byId(id).click(); await settle(); },
    /// A tap on an object (null: none), found by the page's own poll.
    async pick(name) { stel.core.selection = name ? stel.obj(name) : 0; w.syncSelection(); await settle(); },
    /// [ms] of time, with every timer that is due in it.
    async pass(ms) {
      const until = now + ms;
      for (;;) {
        const due = timers.filter((t) => t.at <= until).sort((a, b) => a.at - b.at)[0];
        if (!due) break;
        timers.splice(timers.indexOf(due), 1);
        now = Math.max(now, due.at);
        due.f();
        await settle();
      }
      now = until;
    },
    // The page hangs: the clock goes on, and no timer runs until it is awake.
    freeze(ms) { now += ms; },
    now: () => now,
  };
  return page;
}

module.exports = { openPage, settle, D2R };
