(function () {
  'use strict';

  const container = document.getElementById('achievement-toast-container');
  if (!container || container.dataset.initialized === '1') return;
  container.dataset.initialized = '1';

  // Keep requests same-origin, browser-session only and CSRF protected.
  // No background polling in hidden tabs or after an authentication change.
  const csrf = document.querySelector('meta[name="csrf-token"]');
  const expectedUser = container.dataset.userId;
  const leaseMs = Number(container.dataset.leaseSeconds) * 1000;
  const allowedIntervals = [0, 3, 5, 10, 15, 30, 60];
  const configuredInterval = Number(container.dataset.pollInterval);
  let intervalMs = (allowedIntervals.includes(configuredInterval) ? configuredInterval : 3) * 1000;
  let emptyChecks = 0;
  let stopped = false;
  let running = false;
  let timer;
  let failures = 0;
  let pending = null;
  const shown = new Set();

  const initial = Array.from(container.querySelectorAll('.achievement_toast'));
  if (container.dataset.initialToken && initial.length > 0) {
    // A server-rendered claim is older than the script. Navigation elapsed
    // time gives a conservative bound, including a slow or restored page.
    pending = { token: container.dataset.initialToken, elements: initial,
      deadline: leaseMs, displayed: false };
  }

  function schedule(delay) {
    clearTimeout(timer);
    if (!stopped && !document.hidden && (intervalMs > 0 || pending)) timer = setTimeout(tick, delay);
  }

  function nextDelay() {
    // Empty foreground checks slow down; ACK retries remain prompt and
    // configuration is refreshed in each successful claim response.
    const base = intervalMs || 3000;
    if (pending) return Math.min(3000 * Math.pow(2, failures), 10000);
    if (failures > 0) return Math.min(base * Math.pow(2, failures), 60000);
    if (emptyChecks === 0) return base;
    return Math.min(base * Math.pow(2, Math.max(0, emptyChecks - 1)), Math.max(base, 30000));
  }

  function resume() {
    emptyChecks = 0;
    schedule(0);
  }

  function stop() {
    stopped = true;
    clearTimeout(timer);
    container.querySelectorAll('.achievement_toast').forEach(element => element.remove());
  }

  async function request(url, values, timeoutMs = 5000) {
    if (!csrf || typeof window.fetch !== 'function') throw new Error('Notification delivery unavailable');
    const target = new URL(url, window.location.href);
    if (target.origin !== window.location.origin) throw new Error('Invalid notification endpoint');
    const controller = new AbortController();
    const timeout = setTimeout(() => controller.abort(), timeoutMs);
    try {
      const response = await fetch(target.href, {
        method: 'POST',
        credentials: 'same-origin',
        cache: 'no-store',
        redirect: 'error',
        signal: controller.signal,
        headers: { 'X-CSRF-Token': csrf.content, 'Content-Type': 'application/json', 'Accept': 'application/json' },
        body: JSON.stringify(Object.assign({ expected_user_id: expectedUser }, values))
      });
      if ([401, 403, 422].includes(response.status)) {
        stop();
        throw new Error('Notification access ended');
      }
      if (!response.ok) throw new Error('Notification request failed');
      return response;
    } finally {
      clearTimeout(timeout);
    }
  }

  function buildToast(entry) {
    const toast = document.createElement('div');
    toast.className = 'achievement_toast';
    toast.dataset.awardId = String(entry.id);
    const icon = document.createElement('span');
    icon.className = 'achievement_toast_icon';
    icon.setAttribute('aria-hidden', 'true');
    icon.textContent = '\u2605';
    const message = document.createElement('span');
    message.className = 'achievement_toast_text';
    // A translated/custom/archived title is text, never HTML.
    message.textContent = entry.message;
    const close = document.createElement('button');
    close.type = 'button';
    close.className = 'achievement_toast_close';
    close.setAttribute('aria-label', container.dataset.closeLabel);
    close.textContent = '\u00d7';
    toast.append(icon, message, close);
    return toast;
  }

  function showBatch(batch) {
    batch.elements.forEach(toast => {
      const id = toast.dataset.awardId;
      if (shown.has(id)) {
        toast.remove();
        return;
      }
      shown.add(id);
      if (shown.size > 512) shown.delete(shown.values().next().value);
      if (!toast.isConnected) container.appendChild(toast);
      const close = toast.querySelector('.achievement_toast_close');
      close.addEventListener('click', () => toast.remove(), { once: true });
      toast.classList.add('show');
      setTimeout(() => toast.classList.add('fade_out'), 6000);
      setTimeout(() => toast.remove(), 6500);
    });
    batch.displayed = true;
  }

  function discard(batch) {
    if (!batch.displayed) batch.elements.forEach(element => element.remove());
    pending = null;
  }

  async function tick() {
    if (running || stopped || document.hidden) return;
    running = true;
    try {
      if (pending && performance.now() >= pending.deadline) discard(pending);
      if (!pending) {
        if (intervalMs === 0) return;
        // No more than one outstanding request per page. Leave a batch
        // visible long enough to avoid crowding the next batch.
        if (container.querySelector('.achievement_toast.show')) {
          return;
        }
        const start = performance.now();
        const response = await request(container.dataset.claimUrl, {});
        const packet = await response.json();
        if (allowedIntervals.includes(packet.poll_interval)) intervalMs = packet.poll_interval * 1000;
        if (packet.token && Array.isArray(packet.notifications) &&
            packet.notifications.length > 0 && packet.notifications.every(entry =>
              Number.isSafeInteger(entry.id) && typeof entry.message === 'string')) {
          pending = { token: packet.token, elements: packet.notifications.map(buildToast),
            deadline: start + leaseMs, displayed: false };
          emptyChecks = 0;
        } else {
          emptyChecks = Math.min(emptyChecks + 1, 6);
        }
      }

      if (pending && !document.hidden && performance.now() < pending.deadline) {
        if (!pending.displayed) showBatch(pending);
        // Acknowledge only after inserting the complete batch into the DOM.
        // If the response is lost, retry the same token without redisplaying.
        await request(container.dataset.ackUrl, { token: pending.token });
        pending = null;
      }
      failures = 0;
    } catch (error) {
      // The lease expires if the response couldn't be delivered or ACKed.
      // Keep a successfully displayed batch in memory for retry on this page.
      failures = Math.min(failures + 1, 4);
    } finally {
      running = false;
      schedule(nextDelay());
    }
  }

  document.addEventListener('visibilitychange', () => {
    if (document.hidden) clearTimeout(timer);
    else resume();
  });
  window.addEventListener('pageshow', resume);
  schedule(0);
})();
