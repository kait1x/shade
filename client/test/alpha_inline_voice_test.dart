import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shade/features/web/presentation/alpha_controller.dart';
import 'package:shade/features/web/presentation/alpha_voice_composer.dart';

void main() {
  final mic = find.byKey(const Key('test-mic'));
  final panel = find.byKey(const ValueKey('pwa-voice-inline-panel'));

  Widget host(AlphaController controller, VoidCallback fallback) => MaterialApp(
    home: Scaffold(
      body: Align(
        alignment: Alignment.bottomCenter,
        child: AlphaVoiceComposer(
          controller: controller,
          peer: 'bob',
          active: true,
          builder: (voiceButton, recording) => SizedBox(
            width: 360,
            height: 56,
            child: Row(
              children: [
                Expanded(child: recording ?? const SizedBox()),
                Builder(
                  builder: (context) => voiceButton(
                    context,
                    IconButton(
                      key: const Key('test-mic'),
                      onPressed: fallback,
                      tooltip: 'Голосовое сообщение',
                      icon: const Icon(Icons.mic_none),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  Future<TestGesture> hold(WidgetTester tester) async {
    final gesture = await tester.startGesture(tester.getCenter(mic));
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 20));
    await tester.pump();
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
      expect(find.textContaining('Запись закреплена'), findsOneWidget);
      expect(calls, ['voice.inline.start']);
      await tester.tap(find.byTooltip('Остановить и прослушать'));
      await tester.pumpAndSettle();
      expect(calls, ['voice.inline.start', 'voice.inline.finish']);
      await tester.tap(find.byTooltip('Прослушать или приостановить'));
      expect(calls.last, 'voice.inline.listen');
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
}
