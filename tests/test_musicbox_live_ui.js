const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');

const html = fs.readFileSync(process.argv[2], 'utf8');
const script = html.match(/<script>([\s\S]*?)<\/script>/)[1];
const doc = {activeElement: null};
function element(tag = 'div') {
  return {
    tagName: tag.toUpperCase(), value: '', textContent: '', open: false, listeners: {}, dataset: {},
    hidden: false, disabled: false, children: [], attributes: {}, className: '', style: {}, title: '', src: '',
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
    setAttribute(name, value) { this.attributes[name] = String(value); },
    getAttribute(name) { return name in this.attributes ? this.attributes[name] : null; },
    removeAttribute(name) { delete this.attributes[name]; },
    addEventListener(event, callback) { this.listeners[event] = callback; },
    showModal() { this.open = true; },
    close() { this.open = false; },
    append(...children) { this.children.push(...children); },
    appendChild(child) { this.children.push(child); return child; },
    replaceChildren(...children) { this.children = children; },
    scrollIntoView() { this.scrolls = (this.scrolls || 0) + 1; },
    fire(event, extra = {}) { this.listeners[event]({preventDefault() {}, ...extra}); },
  };
}
const elements = {};
for (const id of ['form', 'url', 'choice', 'pending-url', 'pending-title', 'choice-note', 'play-now', 'queue', 'cancel',
  'pause', 'pause-label', 'pause-icon', 'play-icon', 'state-dot', 'previous', 'next', 'stop', 'restart',
  'volume', 'volume-value', 'volume-db', 'mute', 'mute-label', 'message', 'login', 'title', 'status',
  'led-title', 'led-state', 'seek', 'elapsed', 'duration', 'strips', 'strips-rail', 'queue-meta', 'queue-empty',
  'queue-clear', 'autoplay', 'autoplay-label', 'search-form', 'search-source', 'search-query', 'search-submit',
  'search-results', 'search-status', 'account-label', 'sign-in', 'control-hint',
  'video-pane', 'video-frame', 'video-fallback', 'video-hint', 'autoplay-hint', 'strips-title',
  'eq-title', 'eq-curve-svg', 'search-title', 'search-clear', 'search-limit', 'recent-searches',
  'add-title', 'master-title', 'choice-title',
  'tab-mix', 'tab-eq', 'tab-search', 'view-mix', 'view-eq', 'view-search',
  'eq-bass', 'eq-mids', 'eq-presence', 'eq-bass-value', 'eq-mids-value', 'eq-presence-value',
  'eq-curve', 'eq-dot-bass', 'eq-dot-mids', 'eq-dot-presence', 'eq-reset',
  'meter-l', 'meter-r', 'meter-readout', 'video-pane', 'video-frame', 'video-fallback', 'video-hint',
  'search-clear', 'search-limit', 'recent-searches']) {
  elements[id] = element();
}
elements.login.hidden = true;
elements['search-limit'].value = '10';
elements['video-pane'].hidden = true;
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
  position: 35, duration: 120, seekable: true, can_previous: true, autoplay: false,
  eq: {bass: 3, mids: -1.5, presence: 1.5},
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
let interval;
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
  setInterval: callback => { interval = callback; },
  setTimeout: (fn) => { const id = ++timerSeq; timerQueue.push({id, fn}); return id; },
  clearTimeout: id => { timerQueue = timerQueue.filter(t => t.id !== id); },
  confirm: () => confirmed, console,
};
sandbox.window = sandbox;
vm.runInNewContext(script, sandbox);
const tick = async () => { await new Promise(setImmediate); await new Promise(setImmediate); };
const stripAt = i => elements.strips.children[i];

async function main() {
  await tick();
  assert.equal(elements['state-dot'].dataset.state, 'playing');
  assert.equal(elements['video-pane'].hidden, true, 'without a video source the pane stays hidden');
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
  assert.equal(firstQueued.children[4].children[0].textContent, '▶ SELECT');
  assert.equal(firstQueued.children[4].children[1].children[0].disabled, true, 'first queued cannot move past current');
  assert.equal(stripAt(2).children[4].children[1].children[1].disabled, true, 'last strip cannot move down');
  assert.equal(stripAt(0).children[4].children[0].className, 'onair');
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
  assert.equal(elements['meter-readout'].textContent, 'Peak −12,0 dB');
  assert.equal(elements['meter-l'].children.length, 12);
  // EQ initial state from defaults (status) + curve drawn
  assert.equal(Number(elements['eq-bass'].value), 3);
  assert.equal(elements['eq-bass-value'].textContent, '+3,0 dB');
  assert.equal(elements['eq-mids-value'].textContent, '−1,5 dB');
  assert.equal(elements['eq-presence-value'].textContent, '+1,5 dB');
  assert.ok(elements['eq-curve'].attributes.d.startsWith('M'), 'curve path drawn');
  assert.equal(elements['eq-bass'].disabled, false);

  // tabs switch views
  elements['tab-eq'].fire('click');
  assert.equal(elements['view-eq'].hidden, false);
  assert.equal(elements['view-mix'].hidden, true);
  assert.equal(elements['tab-eq'].attributes['aria-pressed'], 'true');
  elements['tab-mix'].fire('click');
  assert.equal(elements['view-mix'].hidden, false);
  assert.equal(elements['view-eq'].hidden, true);

  // master fader: input previews, change commits
  elements.volume.value = '42';
  elements.volume.fire('input');
  assert.equal(elements['volume-value'].textContent, '42 %');
  assert.equal(calls.length, 0);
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

  // EQ: rapid inputs debounce into exactly one POST with the full gains object
  const beforeEq = calls.length;
  elements['eq-bass'].value = '4'; elements['eq-bass'].fire('input');
  elements['eq-bass'].value = '5'; elements['eq-bass'].fire('input');
  elements['eq-bass'].value = '6'; elements['eq-bass'].fire('input');
  assert.equal(elements['eq-bass-value'].textContent, '+6,0 dB');
  assert.equal(calls.length, beforeEq, 'no POST before the debounce fires');
  flushTimers();
  await tick();
  assert.equal(calls.length, beforeEq + 1);
  assert.deepEqual(calls.at(-1), {action: 'eq', value: {bass: 6, mids: -1.5, presence: 1.5}});
  state.eq = {bass: 6, mids: -1.5, presence: 1.5};
  interval();
  await tick();
  assert.equal(Number(elements['eq-bass'].value), 6);
  // external change syncs when idle
  state.eq.bass = 0;
  interval();
  await tick();
  assert.equal(Number(elements['eq-bass'].value), 0);
  assert.equal(elements['eq-bass-value'].textContent, '0,0 dB');
  // failed EQ POST reverts to the last confirmed gains and shows the error
  elements['eq-bass'].value = '9';
  elements['eq-bass'].fire('input');
  nextResponse = mockResponse({status: 400, body: '{"error":"Ungültige EQ-Werte"}'});
  flushTimers();
  await tick();
  assert.equal(elements.message.textContent, 'Ungültige EQ-Werte');
  assert.equal(Number(elements['eq-bass'].value), 0, 'failed eq reverts to confirmed gains');
  // reset restores the Nix defaults, not flat
  elements['eq-reset'].fire('click');
  await tick();
  assert.deepEqual(calls.at(-1), {action: 'eq', value: {bass: 3, mids: -1.5, presence: 1.5}});
  state.eq = {bass: 3, mids: -1.5, presence: 1.5};

  // seek + strip SELECT
  elements.seek.value = '50';
  elements.seek.fire('input');
  assert.equal(elements.elapsed.textContent, '0:50');
  elements.seek.fire('change');
  await tick();
  assert.deepEqual(calls.at(-1), {action: 'seek', value: 50});
  firstQueued.children[4].children[0].fire('click');
  await tick();
  assert.deepEqual(calls.at(-1), {action: 'play-item', id: 5});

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
  assert.equal(Number(elements['eq-bass'].value), 3);
  state.eq = {bass: 3, mids: -1.5, presence: 1.5};
  state.meter = {peak_l: -12, peak_r: -26, rms_l: -15, rms_r: -29};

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
  for (const id of ['pause', 'stop', 'previous', 'next', 'restart', 'volume', 'seek', 'queue-clear', 'mute', 'eq-reset']) {
    assert.equal(elements[id].disabled, true, id + ' unavailable to guests');
  }
  for (const key of ['bass', 'mids', 'presence']) assert.equal(elements['eq-' + key].disabled, true);
  assert.match(stripAt(1).children[4].children[0].textContent, /Gast/);
  const guestCalls = calls.length;
  elements.volume.fire('change');
  elements.mute.fire('click');
  elements['eq-bass'].value = '8';
  elements['eq-bass'].fire('input');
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

  state.video = {source: 'youtube', video_id: 'abc123', url: 'https://www.youtube.com/watch?v=abc123', thumbnail: 'https://i.ytimg.com/vi/abc123/hqdefault.jpg'};
  state.server_time = Date.now() / 1000;
  interval();
  await tick();
  assert.equal(elements['video-pane'].hidden, false, 'a current YouTube track shows the video pane');
  state.video = null;
  interval();
  await tick();
  assert.equal(elements['video-pane'].hidden, true, 'no video source hides the pane again');
  state.video = {source: 'bandcamp', video_id: 'track=331836143', url: 'https://boisha.bandcamp.com/track/double-glazed', thumbnail: 'https://f4.bcbits.com/img/a3870145329_5.jpg'};
  interval();
  await tick();
  assert.equal(elements['video-pane'].hidden, false, 'a Bandcamp track shows the video pane');
  // Live #video-fallback sits inside #video-frame in the HTML, but the harness
  // stubs are flat (frame children hold only script-appended nodes), so the
  // invariant is: no IFRAME child, and any child present is the fallback image.
  assert.equal(elements['video-frame'].children.some(child => child.tagName === 'IFRAME'), false, 'Bandcamp must not build an iframe (artwork fallback instead)');
  assert.ok(elements['video-frame'].children.every(child => child === elements['video-fallback']), 'only the fallback image may be in the frame');
  assert.equal(elements['video-fallback'].src, 'https://f4.bcbits.com/img/a3870145329_5.jpg', 'Bandcamp pane shows the thumbnail artwork');
  state.video = null;
  interval();
  await tick();
  assert.equal(elements['video-pane'].hidden, true, 'no video source hides the Bandcamp pane again');

  for (const request of requests) {
    assert.equal(request.options.headers.Accept, 'application/json');
    if (request.options.method === 'POST') {
      assert.equal(request.options.headers['Content-Type'], 'application/json');
      assert.equal(request.options.headers['X-Musicbox'], '1');
    }
  }
}
main().catch(error => { console.error(error); process.exitCode = 1; });
