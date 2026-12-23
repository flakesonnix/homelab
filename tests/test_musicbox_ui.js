const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');

const html = fs.readFileSync(process.argv[2], 'utf8');
const script = html.match(/<script>([\s\S]*?)<\/script>/)[1];
function element() {
  return {
    value: '', textContent: '', open: false, listeners: {}, dataset: {}, hidden: false,
    disabled: false, children: [], attributes: {},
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
    addEventListener(event, callback) { this.listeners[event] = callback; },
    setAttribute(name, value) { this.attributes[name] = value; },
    getAttribute(name) { return name in this.attributes ? this.attributes[name] : null; },
    showModal() { this.open = true; },
    close() { this.open = false; },
    focus() { this.focused = true; },
    remove() { this.removed = true; },
    contains() { return false; },
    querySelectorAll() { return []; },
    append(...children) { this.children.push(...children); },
    appendChild(child) { this.children.push(child); return child; },
    replaceChildren(...children) { this.children = children; },
    fire(event) { this.listeners[event]({preventDefault() {}}); },
  };
}
const elements = {};
for (const id of ['form', 'url', 'choice', 'pending-url', 'pending-title', 'choice-note', 'play-now', 'queue', 'cancel', 'pause', 'pause-label', 'pause-icon', 'play-icon', 'state-dot', 'previous', 'next', 'stop', 'restart', 'volume', 'volume-value', 'message', 'login', 'title', 'status', 'seek', 'elapsed', 'duration', 'queue-list', 'queue-meta', 'queue-empty', 'queue-clear', 'autoplay', 'search-form', 'search-source', 'search-query', 'search-submit', 'search-results', 'search-status', 'account-label', 'sign-in', 'control-hint', 'video-pane', 'video-frame', 'video-fallback', 'video-hint', 'search-clear', 'search-limit', 'recent-searches', 'recent-chips']) {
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
const calls = [];
const requests = [];
const state = {
  user: 'lucy', permissions: {queue: true, control: true},
  title: 'Aktueller Titel', idle: false, paused: false, volume: 70,
  position: 35, duration: 120, seekable: true, can_previous: true, autoplay: false,
  items: [
    {id: 4, title: 'Aktueller Titel', current: true, played: false},
    {id: 5, title: '<img src=x onerror=alert(1)>', current: false, played: false},
    {id: 6, title: 'Dritter Titel', current: false, played: false},
  ],
};
function mockResponse({
  status = 200, body = JSON.stringify(state), contentType = 'application/json; charset=utf-8',
  redirected = false, url = 'https://music.home.arpa/api/status',
} = {}) {
  return {
    ok: status >= 200 && status < 300, status, redirected, url, jsonCalls: 0,
    headers: {get: name => name.toLowerCase() === 'content-type' ? contentType : null},
    async json() { this.jsonCalls++; return JSON.parse(body); },
  };
}
let nextResponse;
let pendingResponse;
const fetch = async (url, options) => {
  requests.push({url, options});
  if (options?.method === 'POST') calls.push(JSON.parse(options.body));
  const response = pendingResponse || nextResponse || mockResponse();
  pendingResponse = null;
  nextResponse = null;
  return response;
};
let interval;
let confirmed = false;
const docListeners = {};
const head = element();
head.appendChild = child => { queueMicrotask(() => child.onerror && child.onerror()); return child; };
const sandbox = {
  document: {
    getElementById: id => elements[id], createElement: element, activeElement: null, head,
    addEventListener: (event, callback) => { docListeners[event] = callback; },
  },
  fetch, URL, localStorage, setTimeout, clearTimeout,
  setInterval: callback => { interval = callback; }, confirm: () => confirmed,
};
sandbox.window = sandbox;
vm.runInNewContext(script, sandbox);

async function main() {
  await new Promise(setImmediate);
  assert.equal(elements['state-dot'].dataset.state, 'playing');
  assert.equal(elements['video-pane'].hidden, true, 'without a video source the pane stays hidden');
  assert.equal(elements.elapsed.textContent, '0:35');
  assert.equal(elements.duration.textContent, '2:00');
  assert.equal(elements.seek.disabled, false);
  assert.equal(elements.previous.disabled, false);
  assert.equal(elements['account-label'].textContent, 'Angemeldet als lucy');
  assert.equal(elements['sign-in'].hidden, true);
  assert.equal(elements.restart.hidden, false);
  assert.equal(elements['queue-list'].children.length, 3);
  const firstQueued = elements['queue-list'].children[1];
  assert.equal(firstQueued.children[1].children[0].textContent, '<img src=x onerror=alert(1)>');
  assert.equal(firstQueued.children[2].children[1].disabled, true, 'first queued item cannot move past current');
  assert.equal(elements['queue-list'].children[2].children[2].children[2].disabled, true);
  interval();
  await new Promise(setImmediate);
  assert.equal(elements['queue-list'].children[1], firstQueued, 'polling must not recreate unchanged controls');

  elements.url.value = ' https://youtu.be/example ';
  elements.form.fire('submit');
  assert.equal(elements.choice.open, true);
  assert.equal(elements['pending-url'].textContent, 'https://youtu.be/example');
  assert.equal(calls.length, 0, 'must not start playback before confirmation');
  elements.url.value = 'https://soundcloud.com/changed/track';
  elements['play-now'].fire('click');
  assert.equal(elements.choice.open, false);
  assert.deepEqual(calls[0], {action: 'play', url: 'https://youtu.be/example'});

  elements.form.fire('submit');
  elements.cancel.fire('click');
  assert.equal(elements.choice.open, false);
  assert.equal(calls.length, 1, 'cancel must not control the player');
  elements.form.fire('submit');
  elements.queue.fire('click');
  assert.deepEqual(calls[1], {action: 'queue', url: 'https://soundcloud.com/changed/track'});

  firstQueued.children[2].children[0].fire('click');
  assert.deepEqual(calls[2], {action: 'play-item', id: 5});
  elements['queue-clear'].fire('click');
  assert.equal(calls.length, 3, 'cancelled clear must not remove tracks');
  confirmed = true;
  elements['queue-clear'].fire('click');
  assert.deepEqual(calls[3], {action: 'clear-queue'});

  elements.seek.value = '50';
  elements.seek.fire('input');
  assert.equal(elements.elapsed.textContent, '0:50');
  elements.seek.fire('change');
  assert.deepEqual(calls[4], {action: 'seek', value: 50});
  elements.volume.value = '42';
  elements.volume.fire('input');
  assert.equal(elements['volume-value'].textContent, '42 %');

  await new Promise(setImmediate);
  state.paused = true;
  state.seekable = false;
  interval();
  await new Promise(setImmediate);
  assert.equal(elements['state-dot'].dataset.state, 'paused');
  assert.equal(elements['pause-label'].textContent, 'Fortsetzen');
  assert.equal(elements['play-icon'].hidden, false);
  assert.equal(elements.seek.disabled, true);

  state.items[1].title = 'Titel nachgeladen';
  interval();
  await new Promise(setImmediate);
  assert.equal(elements['queue-list'].children[1].children[1].children[0].textContent, 'Titel nachgeladen');
  state.items = [];
  state.idle = true;
  interval();
  await new Promise(setImmediate);
  assert.equal(elements['queue-list'].children.length, 0);
  assert.equal(elements['queue-clear'].disabled, true);
  assert.equal(elements.next.disabled, true);
  assert.equal(elements['queue-empty'].hidden, false);

  async function controlResponse(response, button = elements.pause) {
    nextResponse = response;
    const before = requests.length;
    button.fire('click');
    await new Promise(setImmediate);
    assert.equal(requests.length, before + 1, 'failed controls must not be retried or followed by a refresh');
  }
  async function recover() {
    interval();
    await new Promise(setImmediate);
    assert.equal(elements.login.hidden, true, 'successful API responses clear the login prompt');
    assert.equal(elements['state-dot'].dataset.state, state.paused ? 'paused' : state.idle ? 'idle' : 'playing');
  }

  elements.url.value = 'https://youtu.be/keep-this-link';
  const unauthorized = mockResponse({status: 401, contentType: 'text/html', body: '<html>Unauthorized</html>'});
  elements.form.fire('submit');
  await controlResponse(unauthorized, elements['play-now']);
  assert.equal(unauthorized.jsonCalls, 0, 'authentication failures must not be parsed as JSON');
  assert.equal(elements.login.hidden, false);
  assert.match(elements.message.textContent, /neu anmelden/i);
  assert.equal(elements.url.value, 'https://youtu.be/keep-this-link', 'session expiry must preserve the entered URL');
  assert.match(html, /<a href="\/ldap-login">Neu anmelden<\/a>/);
  await recover();

  const loginPage = mockResponse({
    contentType: 'text/html; charset=utf-8', body: '<!doctype html><title>Login</title>',
    redirected: true, url: 'https://music.home.arpa/ldap-login',
  });
  await controlResponse(loginPage);
  assert.equal(loginPage.jsonCalls, 0, 'followed login redirects must not be parsed as JSON');
  assert.equal(elements.login.hidden, false);
  assert.match(elements.message.textContent, /neu anmelden/i);
  await recover();

  for (const response of [
    mockResponse({status: 401, contentType: 'text/html', body: 'Unauthorized'}),
    loginPage,
  ]) {
    nextResponse = response;
    interval();
    await new Promise(setImmediate);
    assert.equal(response.jsonCalls, 0);
    assert.equal(elements.login.hidden, false, 'status polling must also expose session expiry');
    assert.match(elements.status.textContent, /neu anmelden/i);
    assert.equal(elements['state-dot'].dataset.state, 'disconnected');
    await recover();
  }

  for (const contentType of ['text/html', 'text/plain', '']) {
    const proxyError = mockResponse({status: 502, contentType, body: '<html>Bad Gateway</html>'});
    await controlResponse(proxyError);
    assert.equal(proxyError.jsonCalls, 0);
    assert.match(elements.message.textContent, /HTTP 502/);
    assert.equal(elements.login.hidden, true, 'proxy failures are not authentication failures');
  }
  await controlResponse(mockResponse({body: '{"broken":'}));
  assert.match(elements.message.textContent, /Ungültige Serverantwort/);
  await controlResponse(mockResponse({contentType: 'text/html', body: '<html>Error</html>'}));
  assert.match(elements.message.textContent, /Ungültige Serverantwort/);
  await controlResponse(mockResponse({status: 400, body: '{"error":"Ungültige Lautstärke"}'}));
  assert.equal(elements.message.textContent, 'Ungültige Lautstärke');
  await controlResponse(mockResponse({status: 403, body: '{"error":"Anfrage abgelehnt"}'}));
  assert.equal(elements.message.textContent, 'Anfrage abgelehnt');
  assert.equal(elements.login.hidden, true, 'backend validation errors must not force a new login');
  await controlResponse(mockResponse({status: 503, body: '{"error":"Player nicht erreichbar"}'}));
  assert.equal(elements.message.textContent, 'Player nicht erreichbar');
  for (const [response, message] of [
    [mockResponse({status: 502, contentType: 'text/plain', body: 'Bad Gateway'}), /HTTP 502/],
    [mockResponse({body: 'not JSON'}), /Ungültige Serverantwort/],
    [mockResponse({status: 503, body: '{"error":"Player nicht erreichbar"}'}), /Player nicht erreichbar/],
  ]) {
    nextResponse = response;
    interval();
    await new Promise(setImmediate);
    assert.match(elements.status.textContent, message);
    assert.equal(elements['state-dot'].dataset.state, 'disconnected');
    await recover();
  }

  const results = [
    {url: 'https://youtu.be/found', title: '<img src=x onerror=alert(1)>', author: 'Artist', duration: 123, thumbnail: 'https://i.ytimg.com/vi/found/default.jpg'},
    {url: 'https://soundcloud.com/artist/song', title: 'SoundCloud song', author: 'Other artist', duration: null, thumbnail: 'https://i1.sndcdn.com/artworks-test-large.jpg'},
    {url: 'https://youtu.be/no-picture', title: 'No picture', author: '', duration: null, thumbnail: 'https://127.0.0.1/private'},
  ];
  elements['search-source'].value = 'youtube';
  elements['search-query'].value = ' artist & title ';
  nextResponse = mockResponse({body: JSON.stringify({items: results})});
  const beforeSearch = calls.length;
  elements['search-form'].fire('submit');
  assert.equal(elements['search-submit'].disabled, true);
  assert.equal(elements['search-results'].attributes['aria-busy'], 'true');
  await new Promise(setImmediate);
  assert.equal(requests.at(-1).url, '/api/search?source=youtube&q=artist%20%26%20title&limit=10');
  assert.equal(elements['search-submit'].disabled, false);
  assert.equal(elements['search-results'].attributes['aria-busy'], 'false');
  assert.equal(elements['search-status'].textContent, '3 Treffer');
  assert.equal(calls.length, beforeSearch, 'search must not control playback');
  const firstResult = elements['search-results'].children[0];
  assert.equal(firstResult.children[1].children[0].textContent, results[0].title, 'untrusted titles must be rendered as text');
  assert.equal(firstResult.children[1].children[1].textContent, 'Artist · 2:03');
  const image = firstResult.children[0].children[0];
  assert.equal(image.src, results[0].thumbnail);
  assert.equal(image.referrerPolicy, 'no-referrer');
  image.fire('error');
  assert.equal(image.hidden, true, 'broken thumbnails must fall back gracefully');
  assert.equal(elements['search-results'].children[2].children[0].children.length, 0, 'reject non-provider images');
  firstResult.children[2].fire('click');
  assert.equal(elements.choice.open, true);
  assert.equal(elements['pending-title'].textContent, results[0].title);
  assert.equal(elements['pending-url'].textContent, results[0].url);
  assert.equal(calls.length, beforeSearch, 'adding a result requires confirmation');
  elements.queue.fire('click');
  assert.deepEqual(calls.at(-1), {action: 'queue', url: results[0].url});
  await new Promise(setImmediate);
  assert.equal(elements['search-query'].value, ' artist & title ', 'keep the query when adding a result');
  assert.match(storage.get('musicbox:recent-searches:v1') || '', /artist & title/, 'successful searches are remembered locally');
  assert.equal(elements['recent-searches'].hidden, false, 'recent searches are shown after a successful search');
  elements['search-clear'].fire('click');
  assert.equal(elements['search-query'].value, '', 'clear button empties the search field');
  elements['search-query'].value = ' artist & title ';
  elements.form.fire('submit');
  assert.equal(elements['pending-title'].hidden, true, 'pasting a URL must clear the previous search title');
  elements.cancel.fire('click');

  elements['search-source'].value = 'soundcloud';
  nextResponse = mockResponse({body: '{"items":[]}'});
  elements['search-form'].fire('submit');
  await new Promise(setImmediate);
  assert.match(requests.at(-1).url, /source=soundcloud/);
  assert.equal(elements['search-results'].children.length, 0);
  assert.match(elements['search-status'].textContent, /Keine Titel/);
  for (const [response, message] of [
    [mockResponse({status: 503, body: '{"error":"Suche momentan nicht verfügbar"}'}), /nicht verfügbar/],
    [mockResponse({body: '{}'}), /Ungültige Serverantwort/],
    [mockResponse({status: 401, contentType: 'text/html'}), /neu anmelden/i],
  ]) {
    nextResponse = response;
    elements['search-form'].fire('submit');
    await new Promise(setImmediate);
    assert.match(elements['search-status'].textContent, message);
    assert.equal(elements['search-submit'].disabled, false);
    assert.equal(elements['search-results'].attributes['aria-busy'], 'false');
  }
  assert.equal(elements.login.hidden, false, 'search must also expose expired sessions');
  await recover();

  let resolveFirst;
  pendingResponse = new Promise(resolve => { resolveFirst = resolve; });
  elements['search-form'].fire('submit');
  nextResponse = mockResponse({body: '{"items":[]}'});
  elements['search-form'].fire('submit');
  await new Promise(setImmediate);
  resolveFirst(mockResponse({body: JSON.stringify({items: results})}));
  await new Promise(setImmediate);
  assert.equal(elements['search-results'].children.length, 0, 'outdated searches must not replace newer results');
  const beforeEmptySearch = requests.length;
  elements['search-query'].value = '  ';
  elements['search-form'].fire('submit');
  assert.equal(requests.length, beforeEmptySearch, 'blank searches must not make requests');

  assert.equal(elements.autoplay.disabled, false);
  assert.equal(elements.autoplay.attributes['aria-pressed'], 'false');
  state.autoplay = true;
  state.autoplay_searching = true;
  elements.autoplay.fire('click');
  assert.deepEqual(calls.at(-1), {action: 'autoplay', value: true});
  await new Promise(setImmediate);
  assert.equal(elements.autoplay.attributes['aria-pressed'], 'true');
  assert.match(elements['queue-meta'].textContent, /Autoplay sucht/);
  state.autoplay = false;
  state.autoplay_searching = false;
  elements.autoplay.fire('click');
  assert.deepEqual(calls.at(-1), {action: 'autoplay', value: false});
  await new Promise(setImmediate);
  assert.equal(elements.autoplay.attributes['aria-pressed'], 'false');

  state.user = null;
  state.permissions.control = false;
  state.idle = false;
  state.seekable = true;
  state.items = [
    {id: 4, title: 'Current', current: true},
    {id: 5, title: 'Next', current: false},
  ];
  interval();
  await new Promise(setImmediate);
  assert.equal(elements['account-label'].textContent, 'Gastmodus');
  assert.equal(elements['sign-in'].hidden, false);
  assert.equal(elements['control-hint'].hidden, false);
  assert.equal(elements['play-now'].hidden, true);
  for (const id of ['pause', 'stop', 'previous', 'next', 'restart', 'volume', 'seek', 'queue-clear', 'play-now', 'autoplay']) {
    assert.equal(elements[id].disabled, true, id + ' is unavailable to guests');
  }
  assert.equal(elements['queue-list'].children[1].children.length, 2, 'guests must not see reorder/play/remove actions');
  assert.equal(elements.duration.textContent, '2:00', 'guests can still see the playback timeline');
  const guestCalls = calls.length;
  elements.pause.fire('click');
  elements.autoplay.fire('click');
  elements['play-now'].fire('click');
  assert.equal(calls.length, guestCalls, 'manually triggering disabled controls must not make requests');
  elements.url.value = 'https://youtu.be/guest-track';
  elements.form.fire('submit');
  assert.match(elements['choice-note'].textContent, /hinten angehängt/);
  elements.queue.fire('click');
  await new Promise(setImmediate);
  assert.deepEqual(calls.at(-1), {action: 'queue', url: 'https://youtu.be/guest-track'});

  state.user = '<img src=x onerror=alert(1)>';
  state.permissions.control = true;
  interval();
  await new Promise(setImmediate);
  assert.equal(elements['account-label'].textContent, 'Angemeldet als ' + state.user, 'identity must be rendered as text');
  assert.equal(elements.pause.disabled, false);
  assert.equal(elements.restart.hidden, false, 'login exposes restart control');
  const beforeRestart = calls.length;
  confirmed = false;
  elements.restart.fire('click');
  assert.equal(calls.length, beforeRestart, 'restart requires confirmation');
  confirmed = true;
  elements.restart.fire('click');
  assert.deepEqual(calls.at(-1), {action: 'restart'});
  await new Promise(setImmediate);
  assert.equal(elements.message.textContent, 'Player wurde neu gestartet.');
  assert.equal(elements.next.disabled, false);
  assert.equal(elements['play-now'].hidden, false);
  state.video = {source: 'youtube', video_id: 'abc123', url: 'https://www.youtube.com/watch?v=abc123', thumbnail: 'https://i.ytimg.com/vi/abc123/hqdefault.jpg'};
  state.server_time = Date.now() / 1000;
  interval();
  await new Promise(setImmediate);
  await new Promise(setImmediate);
  assert.equal(elements['video-pane'].hidden, false, 'a current YouTube track shows the video pane');
  state.video = null;
  interval();
  await new Promise(setImmediate);
  assert.equal(elements['video-pane'].hidden, true, 'no video source hides the pane again');
  state.video = {source: 'bandcamp', video_id: 'track=331836143', url: 'https://boisha.bandcamp.com/track/double-glazed', thumbnail: 'https://f4.bcbits.com/img/a3870145329_5.jpg'};
  interval();
  await new Promise(setImmediate);
  await new Promise(setImmediate);
  assert.equal(elements['video-pane'].hidden, false, 'a Bandcamp track shows the video pane');
  assert.equal(elements['video-frame'].children.length, 0, 'Bandcamp must not build an iframe (artwork fallback instead)');
  assert.equal(elements['video-fallback'].src, 'https://f4.bcbits.com/img/a3870145329_5.jpg', 'Bandcamp pane shows the thumbnail artwork');
  state.video = null;
  interval();
  await new Promise(setImmediate);
  assert.equal(elements['video-pane'].hidden, true, 'no video source hides the Bandcamp pane again');
  assert.equal(elements['queue-list'].children[1].children.length, 3, 'login restores authenticated queue controls');
  state.permissions = undefined;
  interval();
  await new Promise(setImmediate);
  assert.equal(elements.pause.disabled, true, 'missing permissions must fail closed');
  assert.equal(elements.restart.hidden, true, 'restart stays hidden without permissions');

  for (const request of requests) {
    assert.equal(request.options.headers.Accept, 'application/json', 'request JSON so LDAP returns 401 instead of redirecting');
    if (request.options.method === 'POST') {
      assert.equal(request.options.headers['Content-Type'], 'application/json');
      assert.equal(request.options.headers['X-Musicbox'], '1', 'preserve the CSRF protection header');
    }
  }
}
main().catch(error => { console.error(error); process.exitCode = 1; });
