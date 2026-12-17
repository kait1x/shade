import { test } from 'node:test';
import assert from 'node:assert/strict';
import { InlineVoiceCapture, createVoiceRecorder } from '../../client/web/voice-capture.mjs';

function fixture({ getStream, send, decodeWaveform } = {}) {
  const calls = { made: 0, stopped: 0, sent: [], played: 0 };
  const makeStream = () => ({ getTracks: () => [{ stop: () => calls.stopped++ }] });
  let account = 'bob';
  const recorder = {
    state: 'inactive', mimeType: 'audio/webm;codecs=opus',
    start() { this.state = 'recording'; },
    stop() {
      this.state = 'inactive';
      queueMicrotask(() => {
        this.ondataavailable({ data: new Blob([new Uint8Array(256)], { type: this.mimeType }) });
        this.onstop();
      });
    },
  };
  const voice = new InlineVoiceCapture({
    decodeWaveform,
    permitted: peer => peer === account,
    getStream: getStream ?? (() => Promise.resolve(makeStream())),
    makeRecorder: () => { calls.made++; return recorder; },
    makePlayer: () => ({
      paused: true, duration: 3.2, currentTime: 0,
      async play() { calls.played++; this.paused = false; },
      pause() { this.paused = true; },
    }),
    voiceMime: mime => mime === 'audio/webm',
    send: async (...args) => { calls.sent.push(args); await send?.(...args); },
  });
  return { voice, calls, makeStream, navigate: peer => { account = peer; } };
}

test('PWA inline capture uses the unchanged MediaRecorder profile and MIME fallbacks', () => {
  class Recorder {
    static isTypeSupported(type) { return type.startsWith('audio/webm'); }
    constructor(stream, options) { this.stream = stream; this.options = options; }
  }
  const stream = {};
  const recorder = createVoiceRecorder(stream, Recorder);
  assert.equal(recorder.stream, stream);
  assert.deepEqual(recorder.options, { audioBitsPerSecond: 24000, mimeType: 'audio/webm;codecs=opus' });
});

test('finish only makes a preview; explicit send keeps codec/bytes and is not duplicated', async () => {
  const { voice, calls } = fixture();
  assert.equal(await voice.start(1, 'bob'), true);
  assert.equal(await voice.finish(1), true);
  assert.equal(calls.stopped, 1);
  assert.deepEqual(calls.sent, []);
  await voice.listen(1);
  assert.equal(calls.played, 1);
  const first = voice.submit(1), duplicate = voice.submit(1);
  assert.equal(await first, true);
  assert.equal(await duplicate, false);
  assert.equal(calls.sent.length, 1);
  const [account, bytes, mime] = calls.sent[0];
  assert.equal(account, 'bob');
  assert.equal(mime, 'audio/webm');
  assert.deepEqual(new Uint8Array(bytes), new Uint8Array(256));
});

test('cancel during a permission prompt stops the late stream without recording or sending', async () => {
  const permission = Promise.withResolvers();
  const { voice, calls, makeStream } = fixture({ getStream: () => permission.promise });
  const start = voice.start(2, 'bob');
  voice.cancel(2);
  permission.resolve(makeStream());
  assert.equal(await start, false);
  assert.equal(calls.made, 0);
  assert.equal(calls.stopped, 1);
  assert.deepEqual(calls.sent, []);
});

test('cancel during stop, or leave while reading the clip, never sends it', async () => {
  const { voice, calls, navigate } = fixture();
  await voice.start(3, 'bob');
  const finishing = voice.finish(3);
  voice.cancel(3);
  assert.equal(await finishing, false);
  await voice.start(4, 'bob');
  assert.equal(await voice.finish(4), true);
  const sending = voice.submit(4);
  navigate('alice');
  assert.equal(await sending, false);
  assert.deepEqual(calls.sent, []);
  voice.cancel();
});

test('if encrypted transport rejects, the draft can be replayed and sent once on retry', async () => {
  let fail = true;
  const { voice, calls } = fixture({ send: () => { if (fail) throw Error('offline'); } });
  await voice.start(5, 'bob');
  await voice.finish(5);
  await assert.rejects(voice.submit(5), /offline/);
  await voice.listen(5);
  fail = false;
  assert.equal(await voice.submit(5), true);
  assert.equal(calls.played, 1);
  assert.equal(calls.sent.length, 2);
});

test('draft waveform decodes the captured bytes and is private to the active chat', async () => {
  const decoder = Promise.withResolvers();
  let decoded = 0;
  const { voice, calls, navigate } = fixture({ decodeWaveform: (bytes, mime) => {
    assert.equal(mime, 'audio/webm');
    assert.ok(bytes instanceof Uint8Array);
    assert.equal(bytes.length, 256);
    decoded++;
    return decoder.promise;
  } });
  await voice.start(6, 'bob');
  await voice.finish(6);
  const waveform = voice.waveform(6);
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(decoded, 1);
  navigate('alice');
  decoder.resolve({ samples: [0.2, 1, 0.3], duration: 3 });
  assert.equal(await waveform, null);
  assert.equal(calls.sent.length, 0);
  voice.cancel();
});

test('preview reports play, seek, pause and rejects stale tokens without sending', async () => {
  const peaks = { samples: [1, 0.2], duration: 3.2 };
  const { voice, calls } = fixture({ decodeWaveform: async () => peaks });
  await voice.start(7, 'bob');
  await voice.finish(7);
  assert.deepEqual(await voice.waveform(7), peaks);
  assert.deepEqual(await voice.listen(7), { playing: true, position: 0, duration: 3.2 });
  assert.deepEqual(voice.seek(7, 1.2), { playing: true, position: 1.2, duration: 3.2 });
  assert.deepEqual(await voice.listen(7), { playing: false, position: 1.2, duration: 3.2 });
  assert.equal(voice.seek(7, Infinity).position, 1.2);
  assert.equal(voice.seek(7, -20).position, 0);
  assert.equal(voice.seek(7, 400).position, 3.2);
  voice.cancel(7);
  assert.throws(() => voice.status(7), /отменена/);
  assert.equal(calls.sent.length, 0);
});

test('an unavailable decoder leaves playback and send available', async () => {
  const { voice, calls } = fixture({ decodeWaveform: async () => { throw Error('codec'); } });
  await voice.start(8, 'bob');
  await voice.finish(8);
  assert.equal(await voice.waveform(8), null);
  assert.equal((await voice.listen(8)).playing, true);
  assert.equal(await voice.submit(8), true);
  assert.equal(calls.sent.length, 1);
});
