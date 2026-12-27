const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');

const html = fs.readFileSync(process.argv[2], 'utf8');
const script = html.match(/<script>([\s\S]*?)<\/script>/)[1];
const doc = {activeElement: null};
function element(tag = 'div') {
  // Browsers expose children as an HTMLCollection (no forEach); a plain
  // array here hid a production crash in setMeter (el.children.forEach).
  const children = [];
  Object.defineProperty(children, 'forEach', {value: undefined});
  return {
    tagName: tag.toUpperCase(), value: '', textContent: '', open: false, listeners: {}, dataset: {},
    hidden: false, disabled: false, children, attributes: {}, className: '', style: {setProperty(name, value) { this[name] = value; }}, title: '', src: '',
    classList: {
      _classes: new Set(),
      toggle(name, force) {
        if (force === undefined) { this._classes.has(name) ? this._classes.delete(name) : this._classes.add(name); }
        else if (force) this._classes.add(name); else this._classes.delete(name);
        return this._classes.has(name);
      },
      add(...names) { names.forEach(name => this._classes.add(name)); },
      remove(...names) { names.forEach(name => this._classes.delete(name)); },
      contains(name) { return this._classes.has(name); },
    },
    focus() { this.focused = true; },
    remove() { this.removed = true; },
    contains() { return false; },
    querySelectorAll() { return []; },
    setPointerCapture() {},
    releasePointerCapture() {},
    getBoundingClientRect() { return {left: 0, top: 0, width: 320, height: 190}; },
    getContext() { return {clearRect() {}, beginPath() {}, moveTo() {}, lineTo() {}, stroke() {}, fillRect() {}}; },
    setAttribute(name, value) { this.attributes[name] = String(value); },
    getAttribute(name) { return name in this.attributes ? this.attributes[name] : null; },
    removeAttribute(name) { delete this.attributes[name]; },
    addEventListener(event, callback) { this.listeners[event] = callback; },
    removeEventListener(event) { delete this.listeners[event]; },
    showModal() { this.open = true; },
    close() { this.open = false; },
    append(...children) { this.children.push(...children); },
    appendChild(child) { this.children.push(child); return child; },
    replaceChildren(...children) {
      Object.defineProperty(children, 'forEach', {value: undefined});
      this.children = children;
    },
    scrollIntoView() { this.scrolls = (this.scrolls || 0) + 1; },
    fire(event, extra = {}) { this.listeners[event]({preventDefault() {}, ...extra}); },
  };
}
const elements = {};
for (const id of ['form', 'url', 'choice', 'pending-url', 'pending-title', 'choice-note', 'play-now', 'queue', 'cancel',
  'pause', 'pause-label', 'pause-icon', 'play-icon', 'state-dot', 'previous', 'next', 'stop', 'restart',
  'volume', 'volume-value', 'volume-db', 'mute', 'mute-label', 'message', 'login', 'title', 'status',
  'led-title', 'led-state', 'seek', 'elapsed', 'duration', 'strips', 'strips-rail', 'queue-meta', 'queue-empty',
  'queue-clear', 'autoplay', 'autoplay-label', 'shuffle', 'shuffle-label', 'search-form', 'search-source', 'search-query', 'search-submit',
  'search-results', 'search-status', 'account-label', 'sign-in', 'control-hint',
  'video-pane', 'video-frame', 'video-fallback', 'video-hint', 'autoplay-hint', 'strips-title',
  'eq-title', 'eq-curve-svg', 'search-title', 'search-clear', 'search-limit', 'recent-searches',
  'add-title', 'master-title', 'choice-title',
  'tab-mix', 'tab-eq', 'tab-search', 'view-mix', 'view-eq', 'view-search',
  'eq-curve', 'eq-curve-area', 'eq-reset', 'eq-in', 'eq-hpf-on', 'eq-hpf-freq', 'eq-hpf-freq-value',
  'eq-dot-band0', 'eq-dot-band1', 'eq-dot-band2', 'eq-dot-band3', 'eq-hpf-handle',
  'eq-band0-gain', 'eq-band0-gain-value', 'eq-band0-freq', 'eq-band0-freq-value', 'eq-band0-q', 'eq-band0-q-value', 'eq-band0-type-shelf', 'eq-band0-type-peak',
  'eq-band1-gain', 'eq-band1-gain-value', 'eq-band1-freq', 'eq-band1-freq-value', 'eq-band1-q', 'eq-band1-q-value',
  'eq-band2-gain', 'eq-band2-gain-value', 'eq-band2-freq', 'eq-band2-freq-value', 'eq-band2-q', 'eq-band2-q-value',
  'eq-band3-gain', 'eq-band3-gain-value', 'eq-band3-freq', 'eq-band3-freq-value', 'eq-band3-q', 'eq-band3-q-value', 'eq-band3-type-shelf', 'eq-band3-type-peak',
  'meter-l', 'meter-r', 'meter-readout', 'meter-peak', 'meter-hold', 'meter-rms', 'meter-crest', 'clip-led', 'clip-count', 'clip-live', 'meter-history', 'meter-reset', 'mode-tabs', 'eq-polk', 'eq-night', 'autogain', 'autogain-value', 'eq-rta', 'eq-rta-group', 'eq-rta-wave', 'eq-rta-area', 'eq-rta-hold', 'eq-preset-name', 'eq-selection-note', 'eq-band-card0', 'eq-band-card1', 'eq-band-card2', 'eq-band-card3', 'video-pane', 'video-frame', 'video-fallback', 'video-hint',
  'search-clear', 'search-limit', 'recent-searches']) {
  elements[id] = element();
}
elements.login.hidden = true;
elements['search-limit'].value = '10';
elements['video-pane'].hidden = true;
elements['meter-history'].width = 248;
elements['meter-history'].height = 64;
const storage = new Map();
const localStorage = {
  getItem: key => storage.has(key) ? storage.get(key) : null,
  setItem: (key, value) => storage.set(key, String(value)),
  removeItem: key => storage.delete(key),
};
elements['view-eq'].hidden = true;
elements['view-search'].hidden = true;

const calls = [];
const requests = [];
const state = {
  user: 'lucy', permissions: {queue: true, control: true},
  title: 'Aktueller Titel', idle: false, paused: false, volume: 70,
  position: 35, duration: 120, seekable: true, can_previous: true, autoplay: false, shuffle: false,
  eq: {enabled: true, hpf: {enabled: false, freq: 20}, bands: [
    {freq: 70, gain: 3, q: 1.2},
    {freq: 250, gain: -1.5, q: 1.2},
    {freq: 3000, gain: 1.5, q: 1.2},
    {freq: 10000, gain: 0, q: 1.2},
  ]},
  meter: {peak_l: -12, peak_r: -26, rms_l: -15, rms_r: -29},
  items: [
    {id: 4, title: 'Aktueller Titel', current: true, played: false},
    {id: 5, title: '<img src=x onerror=alert(1)>', current: false, played: false},
    {id: 6, title: 'Dritter Titel', current: false, played: false},
  ],
};
function mockResponse({
  status = 200, body = JSON.stringify(state), contentType = 'application/json; charset=utf-8',
  redirected = false, url = 'https://music.home.arpa/live',
} = {}) {
  return {
    ok: status >= 200 && status < 300, status, redirected, url, jsonCalls: 0,
    headers: {get: name => name.toLowerCase() === 'content-type' ? contentType : null},
    async json() { this.jsonCalls++; return JSON.parse(body); },
  };
}
let nextResponse;
const fetch = async (url, options) => {
  requests.push({url, options});
  if (options?.method === 'POST') calls.push(JSON.parse(options.body));
  const response = nextResponse || mockResponse();
  nextResponse = null;
  return response;
};
let interval, meterInterval, rafCallback = null;
let confirmed = true;
let timerQueue = [];
let timerSeq = 0;
function flushTimers() {
  while (timerQueue.length) timerQueue.shift().fn();
}
doc.getElementById = id => elements[id];
doc.createElement = tag => element(tag);
doc.addEventListener = () => {};
doc.head = element();
doc.head.append = () => {};
doc.head.appendChild = () => {};
const sandbox = {
  document: doc, fetch, URL, localStorage,
  setInterval: callback => { if (!interval) interval = callback; else meterInterval = callback; return 0; },
  requestAnimationFrame: callback => { rafCallback = callback; return 0; },
  setTimeout: (fn) => { const id = ++timerSeq; timerQueue.push({id, fn}); return id; },
  clearTimeout: id => { timerQueue = timerQueue.filter(t => t.id !== id); },
  confirm: () => confirmed, console,
};
sandbox.window = sandbox;
vm.runInNewContext(script, sandbox);
const tick = async () => { await new Promise(setImmediate); await new Promise(setImmediate); };
const frame = (t = 1000) => { if (rafCallback) rafCallback(t); };
const stripAt = i => elements.strips.children[i];

async function main() {
  await tick();
  assert.equal(elements['state-dot'].dataset.state, 'playing');
  assert.equal(elements.title.textContent, 'Aktueller Titel');
  assert.equal(elements['led-title'].textContent, 'Aktueller Titel');
  assert.equal(elements.elapsed.textContent, '0:35');
  assert.equal(elements.duration.textContent, '2:00');
  assert.equal(elements.seek.disabled, false);
  assert.equal(elements['account-label'].textContent, 'Angemeldet als lucy');
  // strips: current + 2 upcoming, buttons only on upcoming
  assert.equal(elements.strips.children.length, 3);
  assert.equal(elements['strips-rail'].children.length, 3);
  assert.match(elements['strips-rail'].children[0].className, /is-current/);
  const firstQueued = stripAt(1);
  assert.equal(firstQueued.children[1].textContent, '<img src=x onerror=alert(1)>', 'titles render as text');
  assert.equal(firstQueued.children[3].children[0].textContent, '▶ SELECT');
  assert.equal(firstQueued.children[3].children[1].children[0].disabled, true, 'first queued cannot move past current');
  assert.equal(stripAt(2).children[3].children[1].children[1].disabled, true, 'last strip cannot move down');
  assert.equal(stripAt(0).children[4].children[0].className, 'onair');
  assert.equal(stripAt(0).children[3].className, 'strip-progress');
  firstQueued.children[1].fire('click');
  assert.match(firstQueued.className, /is-selected/);
  assert.equal(elements['eq-title'].textContent, 'EDIT · <img src=x onerror=alert(1)>');
  interval();
  await tick();
  assert.equal(elements.strips.children[1], firstQueued, 'polling must not rebuild unchanged strips');
  // master fader + readout + real meter
  assert.equal(Number(elements.volume.value), 70);
  assert.equal(elements['volume-value'].textContent, '70 %');
  assert.equal(elements['volume-db'].textContent, '−3,1 dB');
  assert.match(elements.volume.attributes['aria-valuetext'], /Prozent, −3,1 dB/);
  assert.equal(elements['meter-l'].dataset.level, '9');
  assert.equal(elements['meter-r'].dataset.level, '6');
  assert.equal(elements['meter-readout'].textContent, 'Peak −12,0 dBFS');
  assert.equal(elements['meter-l'].children.length, 12);
  assert.equal(elements['meter-hold'].textContent, '−12,0 dBFS');
  assert.equal(elements['meter-crest'].textContent, '+3,0 dB');
  assert.equal(elements['clip-led'].attributes['aria-pressed'], 'false');
  assert.equal(elements.volume.style['--level'], '0.7', 'fader fill follows the fader value');
  frame(1000);
  assert.equal(elements.volume.style['--peak'], String(48 / 66), 'rAF animator attacks instantly to the sampled peak');
  // EQ initial state from defaults (status) + curve drawn
  assert.equal(Number(elements['eq-band0-gain'].value), 3);
  assert.equal(elements['eq-band0-gain-value'].textContent, '+3,0 dB');
  assert.equal(elements['eq-band1-gain-value'].textContent, '−1,5 dB');
  assert.equal(elements['eq-band2-gain-value'].textContent, '+1,5 dB');
  assert.equal(elements['eq-band0-freq-value'].textContent, '70 Hz');
  assert.equal(elements['eq-band2-freq-value'].textContent, '3 kHz');
  assert.ok(elements['eq-curve'].attributes.d.startsWith('M'), 'curve path drawn');
  assert.equal(elements['eq-band0-gain'].disabled, false);
  assert.equal(elements['eq-band0-q'].disabled, false, 'all bands are peak with Q');

  // tabs switch views
  elements['tab-eq'].fire('click');
  assert.equal(elements['view-eq'].hidden, false);
  assert.equal(elements['view-mix'].hidden, true);
  assert.equal(elements['tab-eq'].attributes['aria-selected'], 'true');
  elements['tab-mix'].fire('click');
  assert.equal(elements['view-mix'].hidden, false);
  assert.equal(elements['view-eq'].hidden, true);

  // master fader: input previews and sends leading-edge (throttled)
  elements.volume.value = '42';
  elements.volume.fire('input');
  assert.equal(elements['volume-value'].textContent, '42 %');
  assert.deepEqual(calls.at(-1), {action: 'volume', value: 42}, 'leading-edge throttle sends on input');
  state.volume = 42; // server applies before the follow-up poll
  elements.volume.fire('change');
  await tick();
  assert.deepEqual(calls.at(-1), {action: 'volume', value: 42});

  // mute: thumb/pre-mute value stays, server sees 0, unmute restores stored value
  state.volume = 0;
  elements.mute.fire('click');
  await tick();
  assert.deepEqual(calls.at(-1), {action: 'volume', value: 0});
  assert.equal(elements.mute.attributes['aria-pressed'], 'true');
  assert.equal(elements['mute-label'].textContent, 'Stumm aufheben');
  assert.equal(elements['volume-value'].textContent, '42 % · stumm');
  assert.equal(Number(elements.volume.value), 42, 'fader thumb must not jump to 0 while muted');
  interval();
  await tick();
  assert.equal(elements.mute.attributes['aria-pressed'], 'true', 'poll at volume 0 keeps the mute');
  state.volume = 42;
  elements.mute.fire('click');
  await tick();
  assert.deepEqual(calls.at(-1), {action: 'volume', value: 42}, 'unmute restores the pre-mute value');
  assert.equal(elements.mute.attributes['aria-pressed'], 'false');
  // wheel over the fader adjusts in 2% steps, debounced send
  elements.volume.fire('wheel', {deltaY: -100});
  assert.equal(Number(elements.volume.value), 44);
  assert.equal(elements['volume-value'].textContent, '44 %');
  flushTimers();
  await tick();
  assert.deepEqual(calls.at(-1), {action: 'volume', value: 44});
  state.volume = 44;
  // Auto-Gain toggle sends the enabled flag (server boosts quiet tracks)
  elements.autogain.fire('click');
  await tick();
  assert.deepEqual(calls.at(-1), {action: 'autogain', value: false});
  assert.equal(elements.autogain.attributes['aria-pressed'], 'false');
  elements.autogain.fire('click');
  await tick();
  assert.deepEqual(calls.at(-1), {action: 'autogain', value: true});

  // EQ: first input sends leading-edge, rapid follow-ups throttle into one trailing POST
  const eqDefaults = {enabled: true, hpf: {enabled: false, freq: 20}, bands: [
    {freq: 70, gain: 3, q: 1.2},
    {freq: 250, gain: -1.5, q: 1.2},
    {freq: 3000, gain: 1.5, q: 1.2},
    {freq: 10000, gain: 0, q: 1.2},
  ]};
  const eqWith = (band, patch) => {
    const copy = JSON.parse(JSON.stringify(eqDefaults));
    Object.assign(copy.bands[band], patch);
    return copy;
  };
  const beforeEq = calls.length;
  elements['eq-band0-gain'].value = '4'; elements['eq-band0-gain'].fire('input');
  await tick();
  assert.equal(calls.length, beforeEq + 1, 'leading-edge send fires immediately');
  assert.deepEqual(calls.at(-1), {action: 'eq', value: eqWith(0, {gain: 4})});
  elements['eq-band0-gain'].value = '5'; elements['eq-band0-gain'].fire('input');
  elements['eq-band0-gain'].value = '6'; elements['eq-band0-gain'].fire('input');
  assert.equal(elements['eq-band0-gain-value'].textContent, '+6,0 dB');
  assert.equal(calls.length, beforeEq + 1, 'throttled while a send window is open');
  flushTimers();
  await tick();
  assert.deepEqual(calls.at(-1), {action: 'eq', value: eqWith(0, {gain: 6})});
  state.eq = eqWith(0, {gain: 6});
  interval();
  await tick();
  assert.equal(Number(elements['eq-band0-gain'].value), 6);
  // external change syncs when idle
  state.eq = eqWith(0, {gain: 0});
  interval();
  await tick();
  assert.equal(Number(elements['eq-band0-gain'].value), 0);
  assert.equal(elements['eq-band0-gain-value'].textContent, '0,0 dB');
  // failed EQ POST reverts to the last confirmed state and shows the error
  elements['eq-band0-gain'].value = '9';
  elements['eq-band0-gain'].fire('input');
  nextResponse = mockResponse({status: 400, body: '{"error":"Ungültige EQ-Werte"}'});
  flushTimers();
  await tick();
  assert.equal(elements.message.textContent, 'Ungültige EQ-Werte');
  assert.equal(Number(elements['eq-band0-gain'].value), 0, 'failed eq reverts to confirmed gains');
  // reset flattens all bands (Soundcraft-style), HPF off
  const eqFlat = {enabled: true, hpf: {enabled: false, freq: 20}, bands: [
    {freq: 200, gain: 0, q: 1},
    {freq: 1000, gain: 0, q: 1},
    {freq: 4000, gain: 0, q: 1},
    {freq: 10000, gain: 0, q: 1},
  ]};
  elements['eq-reset'].fire('click');
  await tick();
  assert.deepEqual(calls.at(-1), {action: 'eq', value: eqFlat});
  state.eq = eqFlat;
  // draggable curve node: vertical movement sets the band gain
  state.eq = JSON.parse(JSON.stringify(eqDefaults));
  interval();
  await tick();
  elements['eq-dot-band1'].fire('pointerdown', {clientX: 180, clientY: 89, pointerId: 1});
  elements['eq-curve-svg'].fire('pointermove', {clientX: 181, clientY: 54, pointerId: 1});
  elements['eq-curve-svg'].fire('pointerup', {pointerId: 1});
  await tick();
  assert.equal(calls.at(-1).value.bands[1].gain, 8, 'node drag sets gain from y (+-20dB plot)');
  assert.equal(Number(elements['eq-band1-gain'].value), 8);
  state.eq = JSON.parse(JSON.stringify(calls.at(-1).value));
  // EQ bypass toggles the whole graph in/out
  elements['eq-in'].fire('click');
  await tick();
  assert.equal(calls.at(-1).value.enabled, false, 'EQ OUT bypasses');
  elements['eq-in'].fire('click');
  await tick();
  assert.equal(calls.at(-1).value.enabled, true);
  state.eq = JSON.parse(JSON.stringify(calls.at(-1).value));
  // Polk preset restores the correction defaults
  elements['eq-polk'].fire('click');
  await tick();
  assert.deepEqual(calls.at(-1), {action: 'eq', value: eqDefaults});
  state.eq = JSON.parse(JSON.stringify(eqDefaults));
  // double-click a node resets that band (gain 0 + default freq, Q kept)
  elements['eq-dot-band1'].fire('dblclick');
  await tick();
  assert.equal(calls.at(-1).value.bands[1].gain, 0);
  assert.equal(calls.at(-1).value.bands[1].freq, 250);
  assert.equal(calls.at(-1).value.bands[1].q, 1.2);
  state.eq = JSON.parse(JSON.stringify(calls.at(-1).value));
  interval();
  await tick();
  // Nachtruhe preset: night EQ state plus volume drop to 35 %
  const eqNight = {enabled: true, hpf: {enabled: true, freq: 90}, bands: [
    {freq: 90, gain: -5, q: 1},
    {freq: 250, gain: -1.5, q: 1.2},
    {freq: 3000, gain: -3, q: 1.2},
    {freq: 10000, gain: -2, q: 1},
  ]};
  elements['eq-night'].fire('click');
  state.volume = 35; // server applies before the send-internal poll runs
  await tick();
  assert.deepEqual(calls.at(-2), {action: 'eq', value: eqNight});
  assert.deepEqual(calls.at(-1), {action: 'volume', value: 35});
  assert.equal(elements['eq-preset-name'].textContent, 'Nachtruhe');
  assert.equal(Number(elements.volume.value), 35);
  state.eq = eqNight;
  state.volume = 35;
  interval();
  await tick();

  // seek + strip SELECT
  elements.seek.value = '50';
  elements.seek.fire('input');
  assert.equal(elements.elapsed.textContent, '0:50');
  elements.seek.fire('change');
  await tick();
  assert.deepEqual(calls.at(-1), {action: 'seek', value: 50});
  firstQueued.children[3].children[0].fire('click');
  await tick();
  assert.deepEqual(calls.at(-1), {action: 'play-item', id: 5});

  // shuffle toggle in the transport bar, rendered from poll state
  assert.equal(elements.shuffle.disabled, false);
  assert.equal(elements.shuffle.attributes['aria-pressed'], 'false');
  state.shuffle = true;
  elements.shuffle.fire('click');
  await tick();
  assert.deepEqual(calls.at(-1), {action: 'shuffle', value: true});
  assert.equal(elements.shuffle.attributes['aria-pressed'], 'true');
  assert.equal(elements['shuffle-label'].textContent, 'Shuffle: An');
  state.shuffle = false;
  interval();
  await tick();
  assert.equal(elements.shuffle.attributes['aria-pressed'], 'false');
  assert.equal(elements['shuffle-label'].textContent, 'Shuffle: Aus');

  // search flow on the SUCHE view
  elements['tab-search'].fire('click');
  elements['search-source'].value = 'youtube';
  elements['search-query'].value = ' artist & title ';
  nextResponse = mockResponse({body: JSON.stringify({items: [
    {url: 'https://youtu.be/found', title: 'Found <b>Song</b>', author: 'Artist', duration: 123, thumbnail: 'https://i.ytimg.com/vi/found/default.jpg'},
    {url: 'https://youtu.be/no-picture', title: 'No picture', author: '', duration: null, thumbnail: 'https://127.0.0.1/private'},
  ]})});
  elements['search-form'].fire('submit');
  await tick();
  assert.equal(requests.at(-1).url, '/api/search?source=youtube&q=artist%20%26%20title&limit=10');
  assert.match(storage.get('musicbox:recent-searches:v1') || '', /artist & title/, 'successful searches are remembered locally');
  assert.equal(elements['recent-searches'].hidden, false, 'recent searches are shown after a successful search');
  assert.equal(elements['search-status'].textContent, '2 Treffer');
  const firstResult = elements['search-results'].children[0];
  assert.equal(firstResult.children[1].children[0].textContent, 'Found <b>Song</b>');
  assert.equal(elements['search-results'].children[1].children[0].children.length, 0, 'reject non-provider images');
  firstResult.children[2].fire('click');
  assert.equal(elements.choice.open, true);
  elements.queue.fire('click');
  await tick();
  assert.deepEqual(calls.at(-1), {action: 'queue', url: 'https://youtu.be/found'});
  elements['search-clear'].fire('click');
  assert.equal(elements['search-query'].value, '', 'clear button empties the search field');
  elements['tab-mix'].fire('click');

  // meter degradation: missing meter/eq must not crash or move controls
  state.meter = null;
  interval();
  await tick();
  assert.equal(elements['meter-l'].dataset.level, '0');
  assert.equal(elements['meter-readout'].textContent, 'Peak — dB');
  delete state.eq;
  interval();
  await tick();
  assert.equal(Number(elements['eq-band0-gain'].value), -5, 'missing eq leaves the Nachtruhe controls untouched');
  state.eq = JSON.parse(JSON.stringify(eqDefaults));
  state.meter = {peak_l: -12, peak_r: -26, rms_l: -15, rms_r: -29};

  // clip latch: a near-full-scale peak latches CLIP until reset
  state.meter = {peak_l: -0.2, peak_r: -20, rms_l: -9, rms_r: -23};
  meterInterval();
  await tick();
  assert.equal(elements['clip-led'].attributes['aria-pressed'], 'true');
  assert.equal(elements['clip-count'].textContent, '1');
  assert.equal(elements['meter-hold'].textContent, '−0,2 dBFS');
  frame(1000);
  assert.equal(elements['meter-l'].dataset.level, '11', 'rAF animator attacks instantly to the sampled peak');
  elements['meter-reset'].fire('click');
  assert.equal(elements['clip-led'].attributes['aria-pressed'], 'false');
  assert.equal(elements['clip-count'].textContent, '0');
  assert.equal(elements['meter-hold'].textContent, '—');
  state.meter = {peak_l: -12, peak_r: -26, rms_l: -15, rms_r: -29};
  // RTA wave: smoothed SVG path behind the EQ curve, peak-meter ballistics
  state.rta = new Array(31).fill(-24);
  state.rta[15] = -6;
  meterInterval();
  await tick();
  elements['eq-rta'].setAttribute('aria-pressed', 'true');
  frame(1000);
  assert.match(elements['eq-rta-wave'].attributes.d, /^M[\d.]+ [\d.]+C/, 'smoothed RTA wave path drawn');
  assert.ok(elements['eq-rta-wave'].attributes.d.length > 200, 'wave path has band detail');
  assert.match(elements['eq-rta-hold'].attributes.d, /^M/, 'hold ticks drawn');
  state.rta = null;

  // guests: read-only desk, queue still allowed
  state.user = null;
  state.permissions.control = false;
  state.items = [
    {id: 4, title: 'Current', current: true, played: false},
    {id: 5, title: 'Next', current: false, played: false},
  ];
  interval();
  await tick();
  assert.equal(elements['account-label'].textContent, 'Gastmodus');
  assert.equal(elements['sign-in'].hidden, false);
  assert.equal(elements['control-hint'].hidden, false);
  for (const id of ['pause', 'stop', 'previous', 'next', 'restart', 'volume', 'seek', 'queue-clear', 'mute', 'eq-reset', 'shuffle', 'eq-night', 'eq-polk', 'eq-rta']) {
    assert.equal(elements[id].disabled, true, id + ' unavailable to guests');
  }
  for (let i = 0; i < 4; i++) {
    assert.equal(elements['eq-band' + i + '-gain'].disabled, true, 'guest eq gain ' + i);
    assert.equal(elements['eq-band' + i + '-freq'].disabled, true, 'guest eq freq ' + i);
  }
  assert.equal(elements['eq-in'].disabled, true);
  assert.equal(elements['eq-hpf-on'].disabled, true);
  assert.match(stripAt(1).children[3].children[0].textContent, /Gast/);
  const guestCalls = calls.length;
  elements.volume.fire('change');
  elements.shuffle.fire('click');
  elements.mute.fire('click');
  elements['eq-band0-gain'].value = '8';
  elements['eq-band0-gain'].fire('input');
  flushTimers();
  await tick();
  assert.equal(calls.length, guestCalls, 'guest control attempts must not POST');
  elements.url.value = 'https://youtu.be/guest-track';
  elements.form.fire('submit');
  assert.equal(elements.choice.open, true);
  assert.match(elements['choice-note'].textContent, /hinten angehängt/);
  elements.queue.fire('click');
  await tick();
  assert.deepEqual(calls.at(-1), {action: 'queue', url: 'https://youtu.be/guest-track'});

  // session expiry on poll, then recovery
  const unauthorized = mockResponse({status: 401, contentType: 'text/html', body: '<html>Unauthorized</html>'});
  nextResponse = unauthorized;
  interval();
  await tick();
  assert.equal(unauthorized.jsonCalls, 0);
  assert.equal(elements.login.hidden, false);
  assert.match(elements.status.textContent, /neu anmelden/i);
  assert.equal(elements['state-dot'].dataset.state, 'disconnected');
  interval();
  await tick();
  assert.equal(elements.login.hidden, true, 'successful poll clears the login prompt');


  for (const request of requests) {
    assert.equal(request.options.headers.Accept, 'application/json');
    if (request.options.method === 'POST') {
      assert.equal(request.options.headers['Content-Type'], 'application/json');
      assert.equal(request.options.headers['X-Musicbox'], '1');
    }
  }
}
main().catch(error => { console.error(error); process.exitCode = 1; });
