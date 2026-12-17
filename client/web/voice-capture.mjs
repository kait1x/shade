// An inline PWA recorder passes the same encoded bytes to the existing
// encrypted voice transport. It never requests the microphone until invoked.
export const inlineVoiceLimitMs = 60000;

export function createVoiceRecorder(stream, Recorder = globalThis.MediaRecorder) {
  const preferred = ['audio/mp4', 'audio/webm;codecs=opus', 'audio/ogg;codecs=opus']
    .find(type => Recorder.isTypeSupported(type));
  return new Recorder(stream, {
    audioBitsPerSecond: 24000,
    ...(preferred ? { mimeType: preferred } : {}),
  });
}

export class InlineVoiceCapture {
  #session = null;
  constructor({
    permitted, send, voiceMime, decodeWaveform, getStream = () => navigator.mediaDevices.getUserMedia({ audio: true, video: false }),
    makeRecorder = createVoiceRecorder, makePlayer = url => new Audio(url),
  }) {
    Object.assign(this, { permitted, send, voiceMime, decodeWaveform, getStream, makeRecorder, makePlayer });
  }

  #active(session) {
    return this.#session === session && this.permitted(session.account);
  }

  #get(token) {
    const current = this.#session;
    if (!current || current.token !== token || !this.#active(current)) {
      throw Error('Запись отменена.');
    }
    return current;
  }

  #stopTracks(session) {
    session.stream?.getTracks().forEach(track => track.stop());
    session.stream = null;
  }

  // Cancel both permission-in-flight and a ready draft. If permission resolves
  // afterward, start() stops its tracks without ever constructing a recorder.
  cancel(token) {
    const session = this.#session;
    if (!session || (token !== undefined && session.token !== token)) return;
    this.#session = null;
    clearTimeout(session.timer);
    if (session.recorder?.state !== 'inactive' && session.recorder) {
      try { session.recorder.stop(); } catch { /* release tracks anyway */ }
    }
    this.#stopTracks(session);
    session.player?.pause();
    if (session.url) URL.revokeObjectURL(session.url);
    session.resolveStop?.(null);
  }

  async start(token, account) {
    if (!this.permitted(account)) return false;
    this.cancel();
    const session = { token, account, parts: [] };
    this.#session = session;
    try {
      const stream = await this.getStream();
      if (!this.#active(session)) {
        stream.getTracks().forEach(track => track.stop());
        this.cancel(token);
        return false;
      }
      session.stream = stream;
      const recorder = session.recorder = this.makeRecorder(stream);
      session.stopped = new Promise(resolve => { session.resolveStop = resolve; });
      recorder.ondataavailable = ({ data }) => {
        if (this.#active(session) && data.size) session.parts.push(data);
      };
      recorder.onstop = () => {
        clearTimeout(session.timer);
        this.#stopTracks(session);
        if (!this.#active(session)) {
          session.resolveStop(null);
          return;
        }
        const mime = (session.parts[0]?.type || recorder.mimeType).split(';')[0].toLowerCase();
        const clip = new Blob(session.parts, { type: mime });
        session.parts = [];
        session.clip = this.voiceMime(mime) && clip.size >= 128 && clip.size <= 2097152
          ? clip : null;
        session.resolveStop(session.clip);
      };
      recorder.onerror = () => this.cancel(token);
      recorder.start();
      session.timer = setTimeout(() => {
        if (!this.#active(session)) {
          this.cancel(token);
          return;
        }
        if (recorder.state === 'recording') {
          try { recorder.stop(); } catch { this.cancel(token); }
        }
      }, inlineVoiceLimitMs);
      return true;
    } catch (error) {
      if (!this.#active(session)) return false;
      this.cancel(token);
      if (error?.name === 'NotAllowedError') throw Error('Разрешите доступ к микрофону в настройках браузера.');
      throw Error('Не удалось включить микрофон.');
    }
  }

  async finish(token) {
    const session = this.#get(token);
    if (!session.recorder) throw Error('Микрофон ещё не включился.');
    if (session.recorder.state === 'recording') session.recorder.stop();
    const clip = await session.stopped;
    if (!this.#active(session)) return false;
    if (!clip) {
      this.cancel(token);
      throw Error('Запись не сохранилась. Попробуйте ещё раз.');
    }
    return true;
  }

  // Keep the draft in this session. Flutter receives only the small envelope,
  // never the raw microphone bytes. Preview never blocks the send path.
  async waveform(token) {
    const session = this.#get(token);
    if (!session.clip || !this.decodeWaveform || session.sending) return null;
    try {
      const bytes = new Uint8Array(await session.clip.arrayBuffer());
      if (!this.#active(session) || session.sending) return null;
      const data = await this.decodeWaveform(bytes, session.clip.type);
      return this.#active(session) && !session.sending ? data : null;
    } catch { return null; }
  }

  status(token) {
    const { player } = this.#get(token);
    return {
      playing: Boolean(player && !player.paused && !player.ended),
      position: !player?.ended && Number.isFinite(player?.currentTime) ? player.currentTime : 0,
      duration: Number.isFinite(player?.duration) ? player.duration : 0,
    };
  }

  seek(token, position) {
    const { player, sending } = this.#get(token);
    if (player && !sending && Number.isFinite(position)) {
      // MediaRecorder WebM may report Infinity until the first complete play.
      const duration = Number.isFinite(player.duration) ? player.duration : inlineVoiceLimitMs / 1000;
      player.currentTime = Math.max(0, Math.min(position, duration));
    }
    return this.status(token);
  }

  async listen(token) {
    const session = this.#get(token);
    if (!session.clip || session.sending) return null;
    session.url ||= URL.createObjectURL(session.clip);
    session.player ||= this.makePlayer(session.url);
    if (!session.player.paused) session.player.pause();
    else await session.player.play();
    return this.#active(session) ? this.status(token) : null;
  }

  async submit(token) {
    const session = this.#get(token);
    if (!session.clip || session.sending) return false;
    session.sending = true;
    try {
      session.player?.pause();
      const bytes = await session.clip.arrayBuffer();
      // Re-check after async stop/read; a departure is never a Send gesture.
      if (!this.#active(session)) return false;
      await this.send(session.account, bytes, session.clip.type);
      if (this.#session === session) this.cancel(token);
      return true;
    } finally {
      session.sending = false;
    }
  }
}
