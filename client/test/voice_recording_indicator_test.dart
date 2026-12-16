import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shade/features/chats/presentation/widgets/voice_recording_indicator.dart';

void main() {
  Widget stage(Duration elapsed, {bool reduced = false, bool active = true}) =>
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: reduced),
          child: Material(
            child: Align(
              alignment: Alignment.topCenter,
              child: VoiceRecordingIndicator(elapsed: elapsed, active: active),
            ),
          ),
        ),
      );

  testWidgets('recording progress animates and its timer keeps the true time', (
    tester,
  ) async {
    await tester.pumpWidget(stage(Duration.zero, active: false));
    final meter = find.byType(LinearProgressIndicator);
    expect(tester.widget<LinearProgressIndicator>(meter).value, 0);
    await tester.pumpWidget(stage(const Duration(seconds: 15)));
    expect(find.text('0:15 / 1:00'), findsOneWidget);
    expect(tester.widget<LinearProgressIndicator>(meter).value, 0);
    await tester.pump(const Duration(milliseconds: 75));
    expect(
      tester.widget<LinearProgressIndicator>(meter).value,
      allOf(greaterThan(0), lessThan(.25)),
    );
    await tester.pump(const Duration(milliseconds: 180));
    expect(tester.widget<LinearProgressIndicator>(meter).value, .25);
    await tester.pumpWidget(stage(const Duration(seconds: 15), active: false));
    expect(tester.widget<LinearProgressIndicator>(meter).value, .25);
  });

  testWidgets(
    'reduced motion presents progress immediately and clamps the limit',
    (tester) async {
      final meter = find.byType(LinearProgressIndicator);
      await tester.pumpWidget(stage(Duration.zero, reduced: true));
      await tester.pumpWidget(
        stage(const Duration(seconds: 120), reduced: true),
      );
      expect(tester.widget<LinearProgressIndicator>(meter).value, 1);
      expect(find.text('1:00 / 1:00'), findsOneWidget);
      expect(tester.binding.transientCallbackCount, 0);
    },
  );
}
