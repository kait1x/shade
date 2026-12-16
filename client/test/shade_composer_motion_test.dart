import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shade/features/chats/presentation/widgets/message_input.dart';

void main() {
  testWidgets('voice and send swap visually without two active controls',
      (tester) async {
    var recordings = 0;
    final sent = <String>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: MessageInput(
          onSend: sent.add,
          onVoiceRecord: () => recordings++,
        ),
      ),
    ));
    final field = find.byKey(const Key('message-field'));
    final switcher = find.byKey(const Key('composer-action-motion'));
    final voice = find.byTooltip('Голосовое сообщение');
    final send = find.byTooltip('Отправить');

    expect(voice, findsOneWidget);
    final oldSize = tester.getSize(voice);
    await tester.tap(voice);
    expect(recordings, 1);
    await tester.enterText(field, 'Привет');
    await tester.pump();
    expect(switcher, findsOneWidget);
    expect(voice, findsNothing);
    expect(send, findsOneWidget);
    expect(tester.getSize(send), oldSize);
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.byIcon(Icons.mic_none_rounded), findsOneWidget);
    await tester.tap(send);
    await tester.pumpAndSettle();
    expect(recordings, 1);
    expect(sent, ['Привет']);
    expect(voice, findsOneWidget);
  });

  testWidgets('reduced motion presents the new action on the same frame',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: Scaffold(
          body: MessageInput(onSend: (_) {}, onVoiceRecord: () {}),
        ),
      ),
    ));
    await tester.enterText(find.byKey(const Key('message-field')), 'Привет');
    await tester.pump();
    expect(find.byIcon(Icons.mic_none_rounded), findsNothing);
    expect(find.byIcon(Icons.arrow_upward_rounded), findsOneWidget);
    expect(find.byTooltip('Отправить'), findsOneWidget);
  });
}
