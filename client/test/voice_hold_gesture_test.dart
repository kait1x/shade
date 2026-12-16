import 'package:flutter_test/flutter_test.dart';

import 'package:shade/features/chats/presentation/widgets/voice_hold_intent.dart';

void main() {
  test('short movement keeps recording', () {
    expect(voiceHoldIntent(dx: -55, dy: -45), VoiceHoldIntent.record);
    expect(voiceHoldIntent(dx: 120, dy: 110), VoiceHoldIntent.record);
  });

  test('left cancels and up locks', () {
    expect(voiceHoldIntent(dx: -92, dy: -2), VoiceHoldIntent.cancel);
    expect(voiceHoldIntent(dx: 0, dy: -70), VoiceHoldIntent.lock);
  });

  test('diagonal intent follows the dominant normalized travel', () {
    expect(voiceHoldIntent(dx: -110, dy: -68), VoiceHoldIntent.cancel);
    expect(voiceHoldIntent(dx: -80, dy: -110), VoiceHoldIntent.lock);
    expect(voiceHoldIntent(dx: -84, dy: -64), VoiceHoldIntent.cancel);
  });
}
