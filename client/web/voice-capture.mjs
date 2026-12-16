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
    permitted, send, voiceMime, getStream = () => navigator.mediaDevices.getUserMedia({ audio: true, video: false }),
    makeRecorder = createVoiceRecorder, makePlayer = url => new Audio(url),
  }) {
    Object.assign(this, { permitted, send, voiceMime, getStream, makeRecorder, makePlayer });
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

  async listen(token) {
    const session = this.#get(token);
    if (!session.clip) return;
    session.url ||= URL.createObjectURL(session.clip);
    session.player ||= this.makePlayer(session.url);
    if (!session.player.paused) { session.player.pause(); return; }
    await session.player.play();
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
