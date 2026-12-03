import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shade/features/chats/presentation/widgets/chat_message_menu.dart';

void main() {
  testWidgets('menu opens below a bubble by the top edge', (tester) async {
    _phone(tester);
    const anchor = Rect.fromLTWH(12, 28, 96, 38);
    await _openMenu(tester, anchor);

    final reaction = tester.getRect(find.byTooltip('Поставить реакцию 👍'));
    final action = tester.getRect(find.text('Ответить'));
    expect(reaction.top, greaterThan(anchor.bottom));
    expect(action.top, greaterThan(reaction.bottom));
    expect(reaction.width, lessThanOrEqualTo(40));
    expect(tester.getRect(find.widgetWithText(TextButton, 'Ответить')).width,
        lessThanOrEqualTo(260));
    expect(tester.takeException(), isNull);
  });

  testWidgets('menu flips above a right-side bubble by the keyboard',
      (tester) async {
    _phone(tester);
    tester.view.viewInsets = const FakeViewPadding(bottom: 220);
    addTearDown(tester.view.resetViewInsets);
    const anchor = Rect.fromLTWH(214, 208, 100, 36);
    await _openMenu(tester, anchor);

    final action = tester.getRect(find.text('Ответить'));
    expect(action.top, greaterThan(24));
    expect(action.bottom, lessThan(anchor.top));
    final lastReaction = find.byTooltip('Поставить реакцию 😢');
    expect(tester.getRect(lastReaction).right, lessThan(320));
    expect(tester.takeException(), isNull);
  });

  testWidgets('composer keeps focus when the message menu opens',
      (tester) async {
    final focus = FocusNode();
    late BuildContext chat;
    addTearDown(focus.dispose);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: Builder(builder: (context) {
        chat = context;
        return TextField(focusNode: focus);
      })),
    ));
    await tester.tap(find.byType(TextField));
    await tester.pumpAndSettle();
    expect(focus.hasFocus, isTrue);
    final menu = showChatMessageMenu(chat,
        anchor: const Rect.fromLTWH(20, 200, 150, 40),
        actions: [
          ChatMessageAction(label: 'Ответить', icon: Icons.reply, onTap: () {})
        ]);
    await tester.pumpAndSettle();
    expect(focus.hasFocus, isTrue);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await menu;
    expect(find.text('Ответить'), findsNothing);
  });

  testWidgets('picking the selected reaction dismisses and clears it',
      (tester) async {
    final picks = <String?>[];
    await _openMenu(tester, const Rect.fromLTWH(20, 200, 150, 40),
        reaction: '🔥', onReaction: picks.add);

    await tester.tap(find.byTooltip('Снять реакцию 🔥'));
    await tester.pumpAndSettle();

    expect(picks, [null]);
    expect(find.text('Ответить'), findsNothing);
    expect(find.text('Открыть меню'), findsOneWidget);
  });

  testWidgets('outside tap and system back dismiss without invoking an action',
      (tester) async {
    var replies = 0;
    const anchor = Rect.fromLTWH(20, 200, 150, 40);
    await _openMenu(tester, anchor, onReply: () => replies++);
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    expect(find.text('Ответить'), findsNothing);

    await tester.tap(find.text('Открыть меню'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Ответить'), findsNothing);
    expect(replies, 0);
  });

  testWidgets('action-only menu dispatches the chosen action once',
      (tester) async {
    var replies = 0;
    await _openMenu(tester, const Rect.fromLTWH(20, 200, 150, 40),
        allowReactions: false, onReply: () => replies++);

    expect(find.byTooltip('Поставить реакцию 👍'), findsNothing);
    await tester.tap(find.text('Ответить'));
    await tester.pumpAndSettle();

    expect(replies, 1);
    expect(find.text('Ответить'), findsNothing);
    expect(find.text('Открыть меню'), findsOneWidget);
  });
}

void _phone(WidgetTester tester) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(320, 480);
  tester.view.viewPadding = const FakeViewPadding(top: 24);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetViewPadding);
}

Future<void> _openMenu(
  WidgetTester tester,
  Rect anchor, {
  String? reaction,
  ValueChanged<String?>? onReaction,
  VoidCallback? onReply,
  bool allowReactions = true,
}) async {
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: Center(
        child: Builder(
          builder: (context) => TextButton(
            onPressed: () => showChatMessageMenu(
              context,
              anchor: anchor,
              reaction: reaction,
              onReaction: allowReactions ? onReaction ?? (_) {} : null,
              actions: [
                ChatMessageAction(
                  label: 'Ответить',
                  icon: Icons.reply_rounded,
                  onTap: onReply ?? () {},
                ),
              ],
            ),
            child: const Text('Открыть меню'),
          ),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('Открыть меню'));
  await tester.pumpAndSettle();
}
