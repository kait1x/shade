const BINS = 36;
const SAMPLE_RATE = 16000;
const MAX_DURATION = 120;
const METADATA_TIMEOUT_MS = 2500;

export function audioEnvelope(buffer, bins = BINS) {
  const samples = Array(bins).fill(0);
  for (let channel = 0; channel < buffer.numberOfChannels; channel++) {
    const pcm = buffer.getChannelData(channel);
    for (let bin = 0; bin < bins; bin++) {
      const start = Math.floor(bin * buffer.length / bins);
      const end = Math.floor((bin + 1) * buffer.length / bins);
      for (let index = start; index < end; index++) {
        samples[bin] = Math.max(samples[bin], Math.abs(pcm[index]));
      }
    }
  }
  const peak = Math.max(...samples);
  return {
    samples: peak > 0 ? samples.map(sample => sample / peak) : samples,
    duration: buffer.duration,
  };
}

function voiceDuration(bytes, mime) {
  return new Promise(resolve => {
    const audio = new Audio();
    const url = URL.createObjectURL(new Blob([bytes], { type: mime }));
    audio.preload = 'metadata';
    const timeout = setTimeout(() => finish(null), METADATA_TIMEOUT_MS);
    const finish = value => {
      clearTimeout(timeout);
      audio.removeEventListener('durationchange', readDuration);
      audio.removeEventListener('loadedmetadata', readMetadata);
      audio.removeEventListener('error', unavailable);
      audio.removeAttribute('src');
      audio.load();
      URL.revokeObjectURL(url);
      resolve(value);
    };
    const readDuration = () => {
      if (!Number.isFinite(audio.duration) || audio.duration <= 0) return false;
      finish(audio.duration);
      return true;
    };
    const readMetadata = () => {
      // MediaRecorder WebM may omit Duration. Jump past what can be a
      // supported clip so the demuxer can find the end of the local Blob.
      if (!readDuration()) {
        try { audio.currentTime = MAX_DURATION + 1; }
        catch { finish(null); }
      }
    };
    const unavailable = () => finish(null);
    audio.addEventListener('durationchange', readDuration);
    audio.addEventListener('loadedmetadata', readMetadata);
    audio.addEventListener('error', unavailable);
    audio.src = url;
  });
}

export async function decodeVoiceWaveform(bytes, mime) {
  const OfflineContext = globalThis.OfflineAudioContext || globalThis.webkitOfflineAudioContext;
  if (!OfflineContext || bytes.byteLength < 128 || bytes.byteLength > 2097152) return null;
  try {
    const duration = await voiceDuration(bytes, mime);
    if (duration == null || duration > MAX_DURATION) return null;
    const context = new OfflineContext(1, 1, SAMPLE_RATE);
    // decodeAudioData may detach its input. Playback still uses the original bytes.
    const decoded = await context.decodeAudioData(bytes.slice().buffer);
    if (decoded.duration <= 0 || decoded.duration > MAX_DURATION) return null;
    return audioEnvelope(decoded);
  } catch {
    return null;
  }
}
