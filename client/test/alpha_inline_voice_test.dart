import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shade/features/chats/presentation/widgets/message_input.dart';
import 'package:shade/features/chats/presentation/widgets/voice_waveform.dart';
import 'package:shade/features/web/presentation/alpha_controller.dart';
import 'package:shade/features/web/presentation/alpha_voice_composer.dart';

void main() {
  final mic = find.byKey(const Key('send-message'));
  final panel = find.byKey(const ValueKey('pwa-voice-inline-panel'));

  Widget host(AlphaController controller, VoidCallback fallback) => MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: AlphaVoiceComposer(
              controller: controller,
              peer: 'bob',
              active: true,
              builder: (voiceButton, recording) => MessageInput(
                onSend: (_) {},
                onImageSelected: (_) {},
                onVoiceRecord: fallback,
                voiceButtonBuilder: voiceButton,
                voiceRecordingPanel: recording,
              ),
            ),
          ),
        ),
      );

  Future<TestGesture> hold(WidgetTester tester) async {
    final gesture = await tester.startGesture(tester.getCenter(mic));
    await tester.pump(const Duration(milliseconds: 260));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    return gesture;
  }

  testWidgets('PWA tap keeps manual fallback, hold and release sends once', (
    tester,
  ) async {
    final calls = <String>[];
    var taps = 0;
    final controller = AlphaController((action, _) async {
      calls.add(action);
      return true;
    });
    try {
      await tester.pumpWidget(host(controller, () => taps++));
      await tester.tap(mic);
      expect(taps, 1);
      expect(calls, isEmpty);
      final gesture = await hold(tester);
      // The manual button has a tooltip; it must not win the touch long-press.
      expect(calls, ['voice.inline.start']);
      expect(panel, findsOneWidget);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(calls.take(3), [
        'voice.inline.start',
        'voice.inline.finish',
        'voice.inline.send',
      ]);
      expect(calls.where((call) => call == 'voice.inline.send'), hasLength(1));
      expect(panel, findsNothing);
      expect(taps, 1, reason: 'release must not also open the manual fallback');
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
    }
  });

  testWidgets('PWA near-tap under 220ms of audio does not send', (
    tester,
  ) async {
    final calls = <String>[];
    final controller = AlphaController((action, _) async {
      calls.add(action);
      return true;
    });
    try {
      await tester.pumpWidget(host(controller, () {}));
      final gesture = await tester.startGesture(tester.getCenter(mic));
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump();
      await gesture.up();
      await tester.pump();
      expect(calls, ['voice.inline.start', 'voice.inline.cancel']);
      expect(panel, findsNothing);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
    }
  });

  testWidgets('PWA swipe up locks; stop shows preview without sending', (
    tester,
  ) async {
    final calls = <String>[];
    final controller = AlphaController((action, _) async {
      calls.add(action);
      return true;
    });
    try {
      await tester.pumpWidget(host(controller, () {}));
      final gesture = await hold(tester);
      await gesture.moveBy(const Offset(0, -90));
      await tester.pump();
      await gesture.up();
      await tester.pump();
      expect(find.textContaining('Запись закреп'), findsNothing);
      expect(calls, ['voice.inline.start']);
      await tester.tap(find.byTooltip('Остановить и прослушать'));
      await tester.pumpAndSettle();
      expect(calls, [
        'voice.inline.start',
        'voice.inline.finish',
        'voice.inline.waveform',
      ]);
      await tester.tap(find.byTooltip('Прослушать или приостановить'));
      expect(calls.last, 'voice.inline.listen');
      await tester.pump();
      await tester.tap(find.byTooltip('Отправить голосовое'));
      await tester.pumpAndSettle();
      expect(calls, contains('voice.inline.send'));
      expect(panel, findsNothing);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
    }
  });

  testWidgets('PWA swipe left or release before permission never sends', (
    tester,
  ) async {
    final calls = <String>[];
    final permission = Completer<bool>();
    var defer = true;
    final controller = AlphaController((action, _) async {
      calls.add(action);
      return action == 'voice.inline.start' && defer ? permission.future : true;
    });
    try {
      await tester.pumpWidget(host(controller, () {}));
      final early = await hold(tester);
      await early.up();
      await tester.pump();
      permission.complete(true);
      await tester.pumpAndSettle();
      expect(calls, ['voice.inline.start', 'voice.inline.cancel']);
      expect(panel, findsNothing);

      defer = false;
      final cancelled = await hold(tester);
      await cancelled.moveBy(const Offset(-100, 0));
      await tester.pump();
      await cancelled.up();
      await tester.pumpAndSettle();
      expect(calls, [
        'voice.inline.start',
        'voice.inline.cancel',
        'voice.inline.start',
        'voice.inline.cancel',
      ]);
      expect(panel, findsNothing);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
    }
  });

  testWidgets(
    'PWA leaving before release finalizes cancels instead of sending',
    (tester) async {
      final calls = <String>[];
      final stop = Completer<bool>();
      final controller = AlphaController((action, _) async {
        calls.add(action);
        return action == 'voice.inline.finish' ? stop.future : true;
      });
      try {
        await tester.pumpWidget(host(controller, () {}));
        final gesture = await hold(tester);
        await gesture.up();
        await tester.pump();
        await tester.pumpWidget(const SizedBox.shrink());
        stop.complete(true);
        await tester.pump();
        expect(calls, [
          'voice.inline.start',
          'voice.inline.finish',
          'voice.inline.cancel',
        ]);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        controller.dispose();
      }
    },
  );

  for (final width in [320.0, 390.0]) {
    testWidgets('PWA $width: real composer, keyboard, lock, playback, retry', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 640);
      tester.view.viewInsets = const FakeViewPadding(bottom: 260);
      tester.platformDispatcher.textScaleFactorTestValue =
          width == 320 ? 1.6 : 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetViewInsets();
        tester.view.resetDevicePixelRatio();
        tester.platformDispatcher.clearTextScaleFactorTestValue();
      });
      var sends = 0;
      final calls = <String>[];
      final controller = AlphaController((action, data) async {
        calls.add(action);
        if (action == 'voice.inline.waveform') {
          return {
            'duration': 3.2,
            'samples': [0.2, 1, 0.6],
          };
        }
        if (action == 'voice.inline.listen') {
          return {'playing': true, 'duration': 3.2, 'position': 0.1};
        }
        if (action == 'voice.inline.status') {
          return {'playing': false, 'duration': 3.2, 'position': 0};
        }
        if (action == 'voice.inline.send' && ++sends == 1) {
          throw StateError('offline');
        }
        return true;
      });
      try {
        await tester.pumpWidget(host(controller, () {}));
        await tester.tap(find.byKey(const Key('message-field')));
        await tester.pump();
        final gesture = await hold(tester);
        expect(tester.takeException(), isNull);
        expect(find.byTooltip('Прикрепить фото'), findsNothing);
        expect(find.byKey(const Key('message-field')), findsNothing);
        expect(tester.getBottomLeft(panel).dy, lessThanOrEqualTo(380));
        await gesture.moveBy(const Offset(0, -90));
        await gesture.up();
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.tap(find.byTooltip('Остановить и прослушать'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final waveform = find.byType(VoiceWaveform);
        expect(tester.widget<VoiceWaveform>(waveform).samples, [0.2, 1.0, 0.6]);
        await tester.tap(find.byTooltip('Прослушать или приостановить'));
        await tester.pump();
        expect(find.byIcon(Icons.pause_rounded), findsOneWidget);
        await tester.pump(const Duration(milliseconds: 350));
        expect(calls, contains('voice.inline.status'));
        expect(tester.takeException(), isNull);
        await tester.tap(find.byTooltip('Отправить голосовое'));
        await tester.pumpAndSettle();
        expect(sends, 1);
        expect(waveform, findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.tap(find.byTooltip('Отправить голосовое'));
        await tester.pumpAndSettle();
        expect(sends, 2);
        expect(panel, findsNothing);
        expect(mic, findsOneWidget);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        controller.dispose();
      }
    });
  }

  testWidgets('PWA explicit Cancel while locked does not send', (tester) async {
    final calls = <String>[];
    final controller = AlphaController((action, _) async {
      calls.add(action);
      return true;
    });
    try {
      await tester.pumpWidget(host(controller, () {}));
      final gesture = await hold(tester);
      await gesture.moveBy(const Offset(0, -90));
      await gesture.up();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Отмена'));
      await tester.pumpAndSettle();
      expect(calls, ['voice.inline.start', 'voice.inline.cancel']);
      expect(mic, findsOneWidget);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
    }
  });
}
