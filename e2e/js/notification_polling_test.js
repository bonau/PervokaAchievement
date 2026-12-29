const { test } = require('node:test');
const assert = require('node:assert/strict');
const vm = require('node:vm');
const fs = require('node:fs');
const path = require('node:path');

const source = fs.readFileSync(path.join(__dirname, '../../assets/javascripts/achievement_notifications.js'), 'utf8');

function harness(interval, responses = []) {
  let sequence = 0;
  let now = 0;
  let requests = 0;
  const timers = new Map();
  const handlers = {};
  const container = {
    dataset: { userId: '2', leaseSeconds: '30', pollInterval: String(interval), claimUrl: '/claim', ackUrl: '/ack' },
    querySelector: () => null,
    querySelectorAll: () => []
  };
  const context = {
    URL, AbortController, performance: { now: () => now },
    document: {
      hidden: false,
      getElementById: () => container,
      querySelector: () => ({ content: 'synthetic' }),
      addEventListener: (name, handler) => { handlers[name] = handler; }
    },
    window: {
      location: { href: 'https://redmine.example.test/achievements', origin: 'https://redmine.example.test' },
      addEventListener: (name, handler) => { handlers[name] = handler; },
      fetch: async () => {
        requests += 1;
        const packet = responses.shift() || { poll_interval: interval, token: null, notifications: [] };
        return {
          status: packet.status || 200, ok: !packet.status,
          json: async () => packet
        };
      }
    },
    setTimeout: (fn, delay) => { timers.set(++sequence, { fn, delay }); return sequence; },
    clearTimeout: id => timers.delete(id)
  };
  context.fetch = context.window.fetch;
  vm.runInNewContext(source, context);
  return {
    delay: () => timers.size ? [...timers.values()][0].delay : null,
    requests: () => requests,
    async step() {
      assert.equal(timers.size, 1);
      const [id, timer] = [...timers.entries()][0];
      timers.delete(id);
      now += timer.delay;
      await timer.fn();
    },
    visibility(hidden) { context.document.hidden = hidden; handlers.visibilitychange(); }
  };
}

test('foreground empty responses back off to 30 seconds and visibility resets the cadence', async () => {
  const h = harness(3);
  for (const delay of [0, 3000, 6000, 12000, 24000, 30000, 30000]) {
    assert.equal(h.delay(), delay);
    await h.step();
  }
  assert.equal(h.requests(), 7);
  h.visibility(true);
  assert.equal(h.delay(), null);
  h.visibility(false);
  assert.equal(h.delay(), 0);
  await h.step();
  assert.equal(h.delay(), 3000);
});

test('administrator interval is honored and updated on successful claims', async () => {
  const h = harness(5, [{ poll_interval: 15, token: null, notifications: [] }]);
  await h.step();
  assert.equal(h.delay(), 15000);
});

test('page-load-only mode never sends a background claim when there is no initial lease', () => {
  const h = harness(0);
  assert.equal(h.delay(), null);
  h.visibility(false);
  assert.equal(h.delay(), null);
  assert.equal(h.requests(), 0);
});

test('expired session or disabled live policy stops all future polling', async () => {
  for (const status of [401, 403]) {
    const h = harness(3, [{ status }]);
    await h.step();
    assert.equal(h.delay(), null);
    h.visibility(false);
    assert.equal(h.delay(), null);
    assert.equal(h.requests(), 1);
  }
});
