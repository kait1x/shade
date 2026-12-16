import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shade/features/chats/presentation/widgets/shade_chat_search.dart';

void main() {
  test('matches are latest first and normalize case and ё', () {
    const messages = [
      ShadeSearchMessage(ref: 'old', text: 'Тёплый чай'),
      ShadeSearchMessage(ref: 'other', text: 'Сегодня'),
      ShadeSearchMessage(ref: 'new', text: 'ЕЩЁ тЕпЛыЙ чай'),
    ];
    expect(findShadeChatMatches(messages, '  теплый  '), ['new', 'old']);
    expect(findShadeChatMatches(messages, '   '), isEmpty);
    expect(findShadeChatMatches(messages, 'кофе'), isEmpty);
  });

  testWidgets('search navigates matches and resets without sending text',
      (tester) async {
    const items = [
      ShadeSearchMessage(ref: 'old', text: 'Открыл отопление'),
      ShadeSearchMessage(ref: 'new', text: 'Отопление включено'),
    ];
    final selections = <String?>[];
    String? selected;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(
          builder: (_, setState) => ShadeChatSearchBar(
            revision: items,
            messages: () => items,
            selectedRef: selected,
            onSelect: (ref) {
              selections.add(ref);
              setState(() => selected = ref);
            },
            onClose: () {},
          ),
        ),
      ),
    ));
    final field = find.byKey(const Key('conversation-search-field'));
    await tester.enterText(field, 'отОпл');
    await tester.pumpAndSettle();
    expect(find.text('1 из 2'), findsOneWidget);
    await tester.tap(find.byTooltip('Старее'));
    await tester.pumpAndSettle();
    expect(find.text('2 из 2'), findsOneWidget);
    await tester.tap(find.byTooltip('Новее'));
    await tester.pumpAndSettle();
    await tester.enterText(field, 'лёд');
    await tester.pumpAndSettle();
    expect(find.text('Ничего не найдено'), findsOneWidget);
    expect(selections, ['new', 'old', 'new', null]);
  });

  testWidgets('an anchored history jumps to a distant variable-height row',
      (tester) async {
    final built = <int>{};
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ShadeAnchoredChatHistory(
          reverseCount: 4000,
          targetIndex: 3000,
          reverseBuilder: (_, i) {
            built.add(i);
            return SizedBox(height: i.isEven ? 48 : 168, child: Text('row-$i'));
          },
        ),
      ),
    ));
    await tester.pumpAndSettle();
    final target = find.text('row-3000');
    expect(target.hitTestable(), findsOneWidget);
    expect(tester.getTopLeft(target).dy, greaterThan(0));
    expect(find.text('row-2999').hitTestable(), findsOneWidget);
    expect(find.text('row-3001').hitTestable(), findsOneWidget);
    expect(built.length, lessThan(25));
  });

  testWidgets('sync keeps a selected hit until that message is removed',
      (tester) async {
    var items = const [
      ShadeSearchMessage(ref: 'old', text: 'Чай'),
      ShadeSearchMessage(ref: 'new', text: 'Чай с вареньем'),
    ];
    String? selected;
    late StateSetter refresh;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(
          builder: (_, setState) {
            refresh = setState;
            return ShadeChatSearchBar(
              revision: items,
              messages: () => items,
              selectedRef: selected,
              onSelect: (ref) => setState(() => selected = ref),
              onClose: () {},
            );
          },
        ),
      ),
    ));
    await tester.enterText(
        find.byKey(const Key('conversation-search-field')), 'чай');
    await tester.pumpAndSettle();
    expect(selected, 'new');
    refresh(() {
      items = [
        ...items,
        const ShadeSearchMessage(ref: 'latest', text: 'Чай готов'),
      ];
    });
    await tester.pumpAndSettle();
    expect(selected, 'new');
    expect(find.text('2 из 3'), findsOneWidget);
    refresh(() => items = items.where((m) => m.ref != 'new').toList());
    await tester.pumpAndSettle();
    expect(selected, 'latest');
    await tester.tap(find.byTooltip('Очистить запрос'));
    await tester.pumpAndSettle();
    expect(selected, isNull);
  });
}
