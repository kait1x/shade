import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shade/core/theme/shade_theme.dart';
import 'package:shade/core/widgets/shade_chat_list.dart';

void main() {
  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    testWidgets(
        '$platform: cancelling a filtered list clears it and exits search',
        (tester) async {
      final search = TextEditingController();
      final focus = FocusNode();
      addTearDown(search.dispose);
      addTearDown(focus.dispose);
      final changes = <String>[];
      await tester.pumpWidget(MaterialApp(
        theme: buildShadeTheme().copyWith(platform: platform),
        home: Scaffold(
          body: SizedBox(
            width: 320,
            child: ShadeChatsHeader(
              controller: search,
              focusNode: focus,
              onQueryChanged: changes.add,
            ),
          ),
        ),
      ));

      final field = find.byKey(const Key('v2-chat-search'));
      final exit = find.byTooltip('Выйти из поиска');
      expect(exit, findsNothing);
      final size = tester.getSize(field);
      await tester.enterText(field, 'анна');
      await tester.pumpAndSettle();
      expect(exit.hitTestable(), findsOneWidget);
      await tester.tap(find.byTooltip('Очистить поиск'));
      await tester.pumpAndSettle();
      expect(changes, ['анна', '']);
      expect(focus.hasFocus, isTrue);

      await tester.enterText(field, 'алексей');
      await tester.pumpAndSettle();
      expect(tester.getSize(field), size);
      await tester.tap(exit);
      await tester.pumpAndSettle();
      expect(changes, ['анна', '', 'алексей', '']);
      expect(search.text, isEmpty);
      expect(focus.hasFocus, isFalse);
      expect(exit, findsNothing);
      expect(tester.getSize(field), size);
    });
  }

  Widget row(int unread, String status, {bool reduced = false}) {
    return MaterialApp(
      theme: buildShadeTheme(),
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: reduced),
        child: Scaffold(
          body: SizedBox(
            width: 320,
            child: ShadeChatRow(
              title: 'Даша',
              preview: 'Встретимся завтра',
              avatar: const SizedBox.square(dimension: 50),
              onOpen: () {},
              confirmed: true,
              unreadCount: unread,
              status: status,
              time: 12345,
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('only new chat signals animate, without stale counts or labels',
      (tester) async {
    double scale(Finder content) {
      final signal = find.descendant(
        of: find.byType(ShadeChatRow),
        matching:
            find.ancestor(of: content, matching: find.byType(ScaleTransition)),
      );
      return tester.widget<ScaleTransition>(signal).scale.value;
    }

    await tester.pumpWidget(row(2, 'sent'));
    expect(scale(find.text('2')), 1);
    expect(scale(find.byTooltip('Отправлено')), 1);
    final rect = tester.getRect(find.byType(ShadeChatRow));
    await tester.pumpWidget(row(120, 'delivered'));
    await tester.pump(const Duration(milliseconds: 45));
    expect(find.text('2'), findsNothing);
    expect(find.byTooltip('Отправлено'), findsNothing);
    expect(tester.widget<Text>(find.text('99+')).semanticsLabel,
        '120 непрочитанных');
    expect(scale(find.text('99+')), inExclusiveRange(0, 1));
    expect(scale(find.byTooltip('Доставлено')), inExclusiveRange(0, 1));
    expect(tester.getRect(find.byType(ShadeChatRow)), rect);
    await tester.pumpAndSettle();
    await tester.pumpWidget(row(125, 'delivered'));
    expect(scale(find.text('99+')), 1);
    expect(tester.widget<Text>(find.text('99+')).semanticsLabel,
        '125 непрочитанных');
    expect(scale(find.byTooltip('Доставлено')), 1);
    await tester.pumpWidget(row(0, 'read'));
    expect(find.text('99+'), findsNothing);
    expect(find.byTooltip('Прочитано'), findsOneWidget);
  });

  testWidgets('reduced motion switches counts and status without transitions',
      (tester) async {
    await tester.pumpWidget(row(0, 'queued', reduced: true));
    await tester.pumpWidget(row(4, 'sent', reduced: true));
    expect(find.text('4'), findsOneWidget);
    expect(find.byTooltip('Отправлено'), findsOneWidget);
    expect(find.byTooltip('В очереди'), findsNothing);
    expect(
        find.descendant(
            of: find.byType(ShadeChatRow),
            matching: find.byType(ScaleTransition)),
        findsNothing);
  });
}
