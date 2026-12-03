import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shade/features/chats/presentation/widgets/typing_message.dart';

void main() {
  testWidgets('typing bubble expires and refreshes without a parent rebuild',
      (tester) async {
    final semantics = tester.ensureSemantics();

    final typing = find.bySemanticsLabel('Собеседник печатает');

    Widget chat(int expiresAt) => MaterialApp(
          home: Scaffold(body: TypingMessage(expiresAt: expiresAt)),
        );

    final now = DateTime.now().millisecondsSinceEpoch;
    await tester.pumpWidget(chat(now + 1000));
    expect(typing, findsOneWidget);
    await tester.pump(const Duration(milliseconds: 500));

    await tester.pumpWidget(chat(now + 2000));
    await tester.pump(const Duration(milliseconds: 600));
    expect(typing, findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(typing, findsNothing);
    expect(tester.binding.transientCallbackCount, 0);
    semantics.dispose();
  });
}
