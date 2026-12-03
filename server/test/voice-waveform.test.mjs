import assert from 'node:assert/strict';
import test from 'node:test';
import { audioEnvelope } from '../../client/web/voice-waveform.mjs';

test('voice waveform follows peak samples across channels and time', () => {
  const pcm = [
    new Float32Array([0, 0, 0, 0, 0, 0, 0, -0.5]),
    new Float32Array([0, 0, -0.25, 0, 0, 0, 0, 0]),
  ];
  const waveform = audioEnvelope({
    duration: 1,
    length: 8,
    numberOfChannels: 2,
    getChannelData: (channel) => pcm[channel],
  }, 4);
  assert.deepEqual(waveform, { samples: [0, 0.5, 0, 1], duration: 1 });
});

test('a silent clip has a duration and zero waveform bins', () => {
  const waveform = audioEnvelope({
    duration: 1,
    length: 4,
    numberOfChannels: 1,
    getChannelData: () => new Float32Array(4),
  }, 4);
  assert.deepEqual(waveform, { samples: [0, 0, 0, 0], duration: 1 });
});
