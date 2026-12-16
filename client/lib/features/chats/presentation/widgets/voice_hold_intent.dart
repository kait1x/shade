enum VoiceHoldIntent { record, cancel, lock }

/// Distances are measured in logical pixels from the initial microphone press.
VoiceHoldIntent voiceHoldIntent({required double dx, required double dy}) {
  final cancel = -dx / 84;
  final lock = -dy / 64;
  if (cancel >= 1 && cancel >= lock) return VoiceHoldIntent.cancel;
  if (lock >= 1) return VoiceHoldIntent.lock;
  return VoiceHoldIntent.record;
}
