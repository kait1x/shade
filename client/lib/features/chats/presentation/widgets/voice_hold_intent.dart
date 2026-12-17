enum VoiceHoldIntent { record, cancel, lock }

const voiceCancelDistance = 84.0;
const voiceLockDistance = 64.0;

/// Distances are measured in logical pixels from the initial microphone press.
VoiceHoldIntent voiceHoldIntent({required double dx, required double dy}) {
  final cancel = -dx / voiceCancelDistance;
  final lock = -dy / voiceLockDistance;
  if (cancel >= 1 && cancel >= lock) return VoiceHoldIntent.cancel;
  if (lock >= 1) return VoiceHoldIntent.lock;
  return VoiceHoldIntent.record;
}
