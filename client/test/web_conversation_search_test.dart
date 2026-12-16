import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shade/features/web/presentation/alpha_app.dart';
import 'package:shade/features/web/presentation/alpha_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  final field = find.byKey(const Key('conversation-search-field'));
  final hit = find.byKey(const Key('conversation-search-hit'));
  final composer = find.byKey(const Key('message-field'));
  final latest = find.byKey(const Key('jump-to-latest'));

  Map<String, dynamic> snapshot({
    String peer = 'bob',
    bool atBottom = false,
    bool updated = false,
  }) =>
      {
        'account': 'alice',
        'selected': peer,
        'connected': true,
        'peers': [
          {'account': 'bob', 'pinned': true},
          {'account': 'clara', 'pinned': true},
        ],
        'positions': {
          'bob': {'bottom': atBottom, 'offset': atBottom ? 0.0 : 320.0},
        },
        'messages': [
          for (var i = 0; i < (updated ? 221 : 220); i++)
            {
              'ref': 'm$i',
              'from': i == 150 ? 'clara' : (i.isOdd ? 'bob' : 'alice'),
              'to': i.isOdd || i == 150 ? 'alice' : 'bob',
              'createdAt': 1700000000000 + i * 60000,
              'text': switch (i) {
                5 => 'Ключ от квартиры',
                95 => 'Где КЛЮЧ?',
                110 || 135 || 150 => 'Другой ключ',
                115 => '📍 Геопозиция\n51.65874, 39.21842',
                _ => 'Сообщение $i ' * (1 + i % 8),
              },
              if (i == 135) 'media': {'mime': 'image/jpeg'},
              'status':
                  (i == 110 || (updated && i == 95)) ? 'retracted' : 'received',
            },
        ],
      };

  Future<void> startSearch(WidgetTester tester) async {
    final search = find.byTooltip('Поиск в переписке');
    expect(search.hitTestable(), findsOneWidget);
    await tester.tap(search);
    await tester.pumpAndSettle();
    await tester.enterText(field, 'ключ');
    await tester.pumpAndSettle();
  }

  void expectHit(String ref) {
    final row = find.descendant(of: hit, matching: find.byKey(ValueKey(ref)));
    expect(row, findsOneWidget);
    final text = ref == 'm95' ? 'Где КЛЮЧ?' : 'Ключ от квартиры';
    expect(find.descendant(of: row, matching: find.text(text)).hitTestable(),
        findsOneWidget);
  }

  testWidgets('PWA navigates only local text, restores scroll and draft',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final calls = <String>[];
    final controller = AlphaController((action, payload) async {
      calls.add('$action $payload');
      return null;
    })
      ..apply(snapshot());
    addTearDown(controller.dispose);

    await tester.pumpWidget(ShadeAlphaApp(controller: controller));
    await tester.pumpAndSettle();
    final list = tester.widget<ListView>(find.byType(ListView)).controller!;
    expect(list.offset, closeTo(320, .1));
    expect(find.byKey(const ValueKey('m95')), findsNothing);
    await tester.enterText(composer, 'Черновик Бобу');
    await tester.pumpAndSettle();
    calls.clear();
    await startSearch(tester);
    expect(find.text('1 из 2'), findsOneWidget);
    expectHit('m95');
    expect(latest, findsNothing);
    expect(composer, findsNothing);
    await tester.tap(find.byTooltip('Старее'));
    await tester.pumpAndSettle();
    expect(find.text('2 из 2'), findsOneWidget);
    expectHit('m5');
    await tester.tap(find.byTooltip('Новее'));
    await tester.pumpAndSettle();
    expectHit('m95');
    await tester.enterText(field, '51.65874');
    await tester.pumpAndSettle();
    expect(find.text('Ничего не найдено'), findsOneWidget);
    expect(hit, findsNothing);
    await tester.tap(find.byTooltip('Закрыть поиск'));
    await tester.pumpAndSettle();
    expect(field, findsNothing);
    expect(list.offset, closeTo(320, .1));
    expect(latest, findsOneWidget);
    expect(find.text('Черновик Бобу'), findsOneWidget);
    expect(
        calls.where((c) =>
            c.contains('ключ') ||
            c.contains('51.65874') ||
            c.startsWith('typing ') ||
            c.startsWith('send ') ||
            c.startsWith('read ')),
        isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('PWA search ignores hidden latest/read and clears on peer change',
      (tester) async {
    final actions = <String>[];
    final controller = AlphaController((action, _) async {
      actions.add(action);
      return null;
    })
      ..apply(snapshot(atBottom: true));
    addTearDown(controller.dispose);
    await tester.pumpWidget(ShadeAlphaApp(controller: controller));
    await tester.pumpAndSettle();
    final list = tester.widget<ListView>(find.byType(ListView)).controller!;
    list.jumpTo(45); // A near-bottom read timer must not fire behind search.
    actions.clear();
    await startSearch(tester);
    expectHit('m95');
    controller.apply(snapshot(atBottom: true, updated: true));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('1 из 1'), findsOneWidget);
    expectHit('m5');
    expect(actions, isNot(contains('read')));
    expect(list.offset, closeTo(45, .1));
    controller.apply(snapshot(peer: 'clara'));
    await tester.pumpAndSettle();
    expect(field, findsNothing);
    expect(hit, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('PWA reply to a match reveals the previous draft and quoted text',
      (tester) async {
    final controller = AlphaController((_, __) async => null)
      ..apply(snapshot());
    addTearDown(controller.dispose);
    await tester.pumpWidget(ShadeAlphaApp(controller: controller));
    await tester.pumpAndSettle();
    final list = tester.widget<ListView>(find.byType(ListView)).controller!;
    final position = list.position;
    await tester.enterText(composer, 'Не отправлен');
    await startSearch(tester);
    await tester.longPress(find.text('Где КЛЮЧ?'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ответить'));
    await tester.pumpAndSettle();
    expect(field, findsNothing);
    expect(composer.hitTestable(), findsOneWidget);
    expect(find.text('Не отправлен'), findsOneWidget);
    expect(find.text('Где КЛЮЧ?'), findsOneWidget);
    expect(find.byTooltip('Отменить ответ'), findsOneWidget);
    expect(list.position, same(position));
    expect(list.offset, closeTo(320, .1));
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
