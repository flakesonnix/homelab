const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');

const html = fs.readFileSync(process.argv[2], 'utf8');
const script = html.match(/<script>([\s\S]*?)<\/script>/)[1];
function element() {
  return {
    value: '', textContent: '', open: false, listeners: {}, dataset: {}, hidden: false,
    disabled: false, children: [], attributes: {},
    addEventListener(event, callback) { this.listeners[event] = callback; },
    setAttribute(name, value) { this.attributes[name] = value; },
    showModal() { this.open = true; },
    close() { this.open = false; },
    append(...children) { this.children.push(...children); },
    replaceChildren(...children) { this.children = children; },
    fire(event) { this.listeners[event]({preventDefault() {}}); },
  };
}
const elements = {};
for (const id of ['form', 'url', 'choice', 'pending-url', 'play-now', 'queue', 'cancel', 'pause', 'pause-label', 'pause-icon', 'play-icon', 'state-dot', 'previous', 'next', 'stop', 'volume', 'volume-value', 'message', 'title', 'status', 'seek', 'elapsed', 'duration', 'queue-list', 'queue-meta', 'queue-empty', 'queue-clear']) {
  elements[id] = element();
}
const calls = [];
const state = {
  title: 'Aktueller Titel', idle: false, paused: false, volume: 70,
  position: 35, duration: 120, seekable: true, can_previous: true,
  items: [
    {id: 4, title: 'Aktueller Titel', current: true, played: false},
    {id: 5, title: '<img src=x onerror=alert(1)>', current: false, played: false},
    {id: 6, title: 'Dritter Titel', current: false, played: false},
  ],
};
const fetch = async (_url, options) => {
  if (options) calls.push(JSON.parse(options.body));
  return {ok: true, json: async () => state};
};
let interval;
let confirmed = false;
vm.runInNewContext(script, {
  document: {getElementById: id => elements[id], createElement: element, activeElement: null},
  fetch, setInterval: callback => { interval = callback; }, confirm: () => confirmed,
});

async function main() {
  await new Promise(setImmediate);
  assert.equal(elements['state-dot'].dataset.state, 'playing');
  assert.equal(elements.elapsed.textContent, '0:35');
  assert.equal(elements.duration.textContent, '2:00');
  assert.equal(elements.seek.disabled, false);
  assert.equal(elements.previous.disabled, false);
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
}
main().catch(error => { console.error(error); process.exitCode = 1; });
