import { test } from 'node:test';
import assert from 'node:assert/strict';
import { InlineVoiceCapture, createVoiceRecorder } from '../../client/web/voice-capture.mjs';

function fixture({ getStream, send } = {}) {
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
    permitted: peer => peer === account,
    getStream: getStream ?? (() => Promise.resolve(makeStream())),
    makeRecorder: () => { calls.made++; return recorder; },
    makePlayer: () => ({
      paused: true,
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
