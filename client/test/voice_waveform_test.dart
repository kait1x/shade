import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shade/features/chats/presentation/widgets/native_chat_media.dart';
import 'package:shade/features/chats/presentation/widgets/voice_waveform.dart';

void main() {
  testWidgets(
      'native player clears stale playback and retries canceled waveforms',
      (tester) async {
    const channel = MethodChannel('com.shade.app/chat_media');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final interrupted = Completer<Object?>();
    var waveforms = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'voice.waveform':
          waveforms++;
          return waveforms == 1
              ? interrupted.future
              : {
                  'samples': [0.2, 1.0],
                  'duration': 12000
                };
        case 'voice.play':
          return {'playing': false, 'position': 4000, 'duration': 12000};
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: NativeVoicePlayer(
            id: 'test-voice', bytes: Uint8List(200), mine: false),
      ),
    ));
    await tester.tap(find.byTooltip('Воспроизвести'));
    await tester.pump();
    expect(find.text('0:04 / 0:12'), findsOneWidget);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    interrupted.complete(null);
    await tester.pump();
    expect(find.text('0:04 / 0:12'), findsNothing);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(waveforms, 2);
    expect(find.text('0:12'), findsOneWidget);
  });

  test('decoded waveform preserves the clip duration and audio envelope', () {
    final waveform = VoiceWaveformData.fromMap({
      'samples': [0, 0.25, 0.9, 0.1],
      'duration': 12.5,
    });

    expect(waveform.samples, [0, 0.25, 0.9, 0.1]);
    expect(waveform.duration, 12.5);
    expect(VoiceWaveformData.fromMap(null).samples, isEmpty);
  });

  testWidgets('waveform tracks drag without seeking until release',
      (tester) async {
    final seek = <double>[];
    await tester.pumpWidget(MaterialApp(
      home: Material(
          child: Center(
        child: SizedBox(
          width: 200,
          child: VoiceWaveform(
            samples: const [0, 0.2, 0.9, 0.1],
            position: 2,
            duration: 10,
            color: Colors.blue,
            onSeek: seek.add,
          ),
        ),
      )),
    ));
    final slider = find.byType(Slider);
    expect(tester.widget<Slider>(slider).value, 2);
    final track = tester.getRect(slider);
    final drag =
        await tester.startGesture(track.centerLeft + const Offset(45, 0));
    await drag.moveTo(track.centerRight - const Offset(30, 0));
    await tester.pump();
    expect(tester.widget<Slider>(slider).value, greaterThan(6));
    expect(seek, isEmpty);

    await drag.up();
    expect(seek, hasLength(1));
    expect(seek.single, greaterThan(6));
  });
}
