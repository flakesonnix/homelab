const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');

const html = fs.readFileSync(process.argv[2], 'utf8');
const script = html.match(/<script>([\s\S]*?)<\/script>/)[1];
const elements = {};
for (const id of ['form', 'url', 'choice', 'pending-url', 'play-now', 'queue', 'cancel', 'pause', 'pause-label', 'pause-icon', 'play-icon', 'state-dot', 'next', 'stop', 'volume', 'volume-value', 'message', 'title', 'status']) {
  elements[id] = {
    value: '', textContent: '', open: false, listeners: {}, dataset: {}, hidden: false,
    addEventListener(event, callback) { this.listeners[event] = callback; },
    showModal() { this.open = true; },
    close() { this.open = false; },
    fire(event) { this.listeners[event]({preventDefault() {}}); },
  };
}
const calls = [];
const fetch = async (url, options) => {
  if (options) calls.push(JSON.parse(options.body));
  return {ok: true, json: async () => ({idle: true, paused: false, volume: 70, queue: 0})};
};
vm.runInNewContext(script, {
  document: {getElementById: id => elements[id], activeElement: null},
  fetch, setInterval() {},
});

elements.url.value = ' https://youtu.be/example ';
elements.form.fire('submit');
assert.equal(elements.choice.open, true);
assert.equal(elements['pending-url'].textContent, 'https://youtu.be/example');
assert.equal(calls.length, 0, 'must not start playback before confirmation');
elements.url.value = 'https://soundcloud.com/changed/track';
elements['play-now'].fire('click');
assert.equal(elements.choice.open, false);
assert.equal(JSON.stringify(calls[0]), JSON.stringify({action: 'play', url: 'https://youtu.be/example'}));

elements.form.fire('submit');
elements.cancel.fire('click');
assert.equal(elements.choice.open, false);
assert.equal(calls.length, 1, 'cancel must not control the player');

elements.form.fire('submit');
elements.queue.fire('click');
assert.equal(elements.choice.open, false);
assert.equal(JSON.stringify(calls[1]), JSON.stringify({action: 'queue', url: 'https://soundcloud.com/changed/track'}));

elements.volume.value = '42';
elements.volume.fire('input');
assert.equal(elements['volume-value'].textContent, '42 %');

setImmediate(() => {
  assert.equal(elements['state-dot'].dataset.state, 'idle');
  assert.equal(elements['pause-label'].textContent, 'Pause');
  assert.equal(elements['play-icon'].hidden, true);
  assert.match(elements.status.textContent, /Wartet auf Musik/);
});
