import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { runInNewContext } from 'node:vm';

const js = readFileSync(new URL('../../client/web/alpha-ui.mjs', import.meta.url), 'utf8');
const css = readFileSync(new URL('../../client/web/alpha.css', import.meta.url), 'utf8');

function fakeVoice() {
  let now = 0, onTick, current, panel, children;
  let trackStops = 0, sends = 0, next = 0;
  const nodes = [];
  function node(tag, value = '', className = '') {
    const classes = new Set(className.split(/\s+/));
    const props = {};
    const el = { tag, className, textContent: value, hidden: false, disabled: false,
      children: [], dataset: {}, props,
      style: { setProperty(name, data) { props[name] = data; } },
      setAttribute(name, data) { this[name] = String(data); },
      classList: { add(value) { classes.add(value); } },
      append(...items) { this.children.push(...items); } };
    nodes.push(el);
    return el;
  }
  class MediaRecorder {
    static isTypeSupported() { return true; }
    mimeType = 'audio/mp4';
    state = 'inactive';
    constructor() { current = this; }
    start() { this.state = 'recording'; }
    stop() {
      this.state = 'inactive';
      this.ondataavailable({ data: new Blob([new Uint8Array(160)], {type: this.mimeType}) });
      this.onstop();
    }
  }
  const sources = js.slice(js.indexOf('function recordVoice(account)'), js.indexOf('function shareLocation(account)'));
  const close = node('button', 'Закрыть', 'btn shade-panel-close');
  runInNewContext(sources + '\nrecordVoice("peer");', {
    check(ok, msg) { if (!ok) throw Error(msg); },
    node, Blob, MediaRecorder, URL: { createObjectURL: () => 'blob:voice', revokeObjectURL() {} },
    navigator: { mediaDevices: { getUserMedia: async () => ({ getTracks: () => [{ stop() { trackStops++; } }] }) } },
    performance: { now: () => now },
    setTimeout() { return ++next; }, clearTimeout() {},
    setInterval(callback) { onTick = callback; return ++next; }, clearInterval() { onTick = null; },
    openVoicePanel(_title, items, cleanup) {
      children = items;
      return panel = { open: true, classList: { add() {} },
        close() { this.open = false; cleanup(); },
        querySelector(selector) { return selector === '.shade-panel-close' ? close : null; } };
    },
    client: { sendMedia: async () => { sends++; } },
    errors: {}, b64: () => 'fake', voiceMime: () => true,
  });
  return { children, nodes, close, panel, recorder: () => current, sent: () => sends,
    trackStops: () => trackStops, tick(value) { now = value; onTick?.(); } };
}

test('voice chrome animates truthful elapsed time and freezes on stop', async () => {
  const ui = fakeVoice();
  const meter = ui.nodes.find(x => x.className === 'voice-meter');
  const currentTime = ui.nodes.find(x => x.role === 'timer');
  const fill = ui.nodes.find(x => x.className === 'voice-progress-fill');
  const start = ui.children.find(x => x.textContent === 'Записать');
  const stop = ui.children.find(x => x.textContent === 'Остановить запись');
  assert.equal(meter.dataset.recording, 'false');
  await start.onclick();
  assert.equal(ui.recorder().state, 'recording');
  assert.equal(meter.dataset.recording, 'true');
  assert.equal(ui.close.textContent, 'Отменить');
  ui.tick(12500);
  assert.equal(currentTime.textContent, '0:12');
  assert.ok(Number(fill.props['--voice-progress']) > 0.20);
  stop.onclick();
  assert.equal(meter.dataset.recording, 'false');
  ui.tick(15000);
  assert.equal(currentTime.textContent, '0:12');
  assert.equal(ui.children.find(x => x.tag === 'audio').hidden, false);
  assert.equal(ui.trackStops(), 1);
  assert.equal(ui.sent(), 0);
});

test('closing during recording cancels without sending and releases the mic', async () => {
  const ui = fakeVoice();
  await ui.children.find(x => x.textContent === 'Записать').onclick();
  ui.panel.close();
  assert.equal(ui.recorder().state, 'inactive');
  assert.ok(ui.trackStops() >= 1);
  assert.equal(ui.sent(), 0);
});

test('the recorder opts out of transitions and pulses for reduced motion', () => {
  assert.match(css, /prefers-reduced-motion:\s*reduce[^]*?\.shade-record-dialog[^]*?animation:\s*none[^]*?transition:\s*none/);
});
