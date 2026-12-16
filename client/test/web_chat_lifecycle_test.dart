import 'dart:async';

import 'package:flutter/material.dart' show IconButton;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shade/features/web/presentation/alpha_app.dart';
import 'package:shade/features/web/presentation/alpha_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('PWA keeps per-chat drafts in this account only', (tester) async {
    final controller = AlphaController((_, __) async => null);
    addTearDown(controller.dispose);
    void open(String account, String peer) => controller.apply({
          'account': account,
          'selected': peer,
          'connected': true,
          'peers': [
            {'account': 'bob', 'pinned': true},
            {'account': 'clara', 'pinned': true},
          ],
          'messages': [],
        });
    final field = find.byKey(const Key('message-field'));
    String draft() => tester
        .widget<EditableText>(
            find.descendant(of: field, matching: find.byType(EditableText)))
        .controller
        .text;
    open('alice', 'bob');
    await tester.pumpWidget(ShadeAlphaApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.enterText(field, 'Для Боба');
    open('alice', 'clara');
    await tester.pumpAndSettle();
    expect(draft(), isEmpty);
    await tester.enterText(field, 'Для Клары');
    open('alice', 'bob');
    await tester.pumpAndSettle();
    expect(draft(), 'Для Боба');
    open('vera', 'bob');
    await tester.pumpAndSettle();
    expect(draft(), isEmpty);
    open('alice', 'clara');
    await tester.pumpAndSettle();
    expect(draft(), isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final edited in [false, true]) {
    testWidgets(
        'PWA clears only the draft confirmed by an in-flight send, edited=$edited',
        (tester) async {
      final accepted = Completer<void>();
      final sent = <Object?>[];
      final controller = AlphaController((action, payload) async {
        if (action == 'send') {
          sent.add(payload['text']);
          await accepted.future;
        }
        return null;
      });
      addTearDown(controller.dispose);
      void open(String peer) => controller.apply({
            'account': 'alice',
            'selected': peer,
            'connected': true,
            'peers': [
              {'account': 'bob', 'pinned': true},
              {'account': 'clara', 'pinned': true},
            ],
            'messages': [],
          });
      final field = find.byKey(const Key('message-field'));
      String draft() => tester
          .widget<EditableText>(
              find.descendant(of: field, matching: find.byType(EditableText)))
          .controller
          .text;
      open('bob');
      await tester.pumpWidget(ShadeAlphaApp(controller: controller));
      await tester.pumpAndSettle();
      await tester.enterText(field, 'Отправляемый текст');
      await tester.pump();
      await tester.tap(find.byKey(const Key('send-message')));
      await tester.pump();
      expect(sent, ['Отправляемый текст']);
      open('clara');
      await tester.pumpAndSettle();
      open('bob');
      // The pending send intentionally shows an indeterminate spinner.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 260));
      expect(draft(), 'Отправляемый текст');
      expect(
          tester
              .widget<IconButton>(find.byKey(const Key('send-message')))
              .onPressed,
          isNull);
      if (edited) await tester.enterText(field, 'Следующий текст');
      accepted.complete();
      await tester.pumpAndSettle();
      expect(draft(), edited ? 'Следующий текст' : '');
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('PWA keeps a new quote while an earlier reply is sending',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final firstAccepted = Completer<void>();
    final requests = <Map<String, dynamic>>[];
    var fail = false;
    final controller = AlphaController((action, payload) async {
      if (action == 'send') {
        requests.add(payload);
        if (requests.length == 1) await firstAccepted.future;
        if (fail) throw StateError('нет сети');
      }
      return null;
    })..apply({
      'account': 'alice',
      'selected': 'bob',
      'connected': true,
      'peers': [{'account': 'bob', 'pinned': true}],
      'messages': [
        for (final (ref, text, at) in [
          ('a', 'Первое сообщение', 1700000000000),
          ('b', 'Второе сообщение', 1700000000001),
        ])
          {'ref': ref, 'from': 'bob', 'to': 'alice', 'text': text,
            'createdAt': at, 'status': 'received'},
      ],
    });
    try {
      await tester.pumpWidget(ShadeAlphaApp(controller: controller));
      await tester.pumpAndSettle();
      final field = find.byKey(const Key('message-field'));
      final cancel = find.byTooltip('Отменить ответ');
      final send = find.byKey(const Key('send-message'));
      Future<void> choose(String ref, String text) async {
        await tester.longPress(find.descendant(
            of: find.byKey(ValueKey(ref)), matching: find.text(text)));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await tester.tap(find.text('Ответить'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
      }

      await choose('a', 'Первое сообщение');
      await tester.enterText(field, 'Первый ответ');
      await tester.tap(cancel);
      await tester.pumpAndSettle();
      expect(cancel, findsNothing);
      expect(find.text('Первый ответ'), findsOneWidget);
      await choose('a', 'Первое сообщение');
      await tester.tap(send);
      await tester.pump();
      expect(requests.single['reply'], {
        'ref': 'a', 'from': 'bob', 'text': 'Первое сообщение',
      });

      await choose('b', 'Второе сообщение');
      await tester.enterText(field, 'Второй ответ');
      firstAccepted.complete();
      await tester.pumpAndSettle();
      expect(cancel, findsOneWidget);
      expect(find.text('Второй ответ'), findsOneWidget);

      fail = true;
      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(cancel, findsOneWidget);
      expect(find.text('Второй ответ'), findsOneWidget);
      final notice = find.text(
          'Не удалось отправить. Текст сохранён — попробуйте ещё раз.');
      expect(notice, findsOneWidget);
      // Retry through the real button after the failure Snackbar clears it.
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(notice, findsNothing);
      expect(send.hitTestable(), findsOneWidget);
      fail = false;
      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(requests.map((request) => (request['reply'] as Map?)?['ref']),
          ['a', 'b', 'b']);
      expect(cancel, findsNothing);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
    }
  });

  void history(AlphaController controller, int count) => controller.apply({
        'account': 'alice',
        'selected': 'bob',
        'connected': true,
        'peers': [
          {'account': 'bob', 'pinned': true},
        ],
        'positions': {
          'bob': {'bottom': false, 'offset': 320.0},
        },
        'messages': [
          for (var i = 0; i < count; i++)
            {
              'ref': 'm$i',
              'from': 'bob',
              'to': 'alice',
              'createdAt': 1700000000000 + i,
              'text': 'Сообщение $i',
              'status': 'received',
            },
        ],
      });

  testWidgets(
    'PWA jumps to the latest message without animating in reduced motion',
    (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      final controller = AlphaController((_, __) async => null);
      addTearDown(controller.dispose);

      history(controller, 40);
      await tester.pumpWidget(ShadeAlphaApp(controller: controller));
      await tester.pumpAndSettle();
      final list = tester.widget<ListView>(find.byType(ListView)).controller!;
      expect(list.offset, closeTo(320, .1));
      await tester.tap(find.byKey(const Key('jump-to-latest')));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(list.offset, 0);
      // Incoming messages also follow the newest item within the near-bottom zone.
      list.jumpTo(40);
      history(controller, 41);
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(list.offset, 0);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('PWA respects a new drag interrupting a jump to latest',
      (tester) async {
    final controller = AlphaController((_, __) async => null);
    addTearDown(controller.dispose);
    history(controller, 40);
    await tester.pumpWidget(ShadeAlphaApp(controller: controller));
    await tester.pumpAndSettle();
    final list = tester.widget<ListView>(find.byType(ListView)).controller!;
    await tester.tap(find.byKey(const Key('jump-to-latest')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 32));
    expect(list.offset, inExclusiveRange(0, 320));
    final drag =
        await tester.startGesture(tester.getCenter(find.byType(ListView)));
    await drag.moveBy(const Offset(0, 100));
    await tester.pump(const Duration(milliseconds: 80));
    await drag.moveBy(const Offset(0, 100));
    await tester.pump(const Duration(milliseconds: 300));
    await drag.up();
    await tester.pumpAndSettle();
    expect(list.offset, greaterThan(180));
    expect(find.byKey(const Key('jump-to-latest')), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'PWA defers chat thumbnails offstage and loads only the latest photo',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final photos = <String>[];
      final controller = AlphaController((action, payload) async {
        if (action == 'message.photo') photos.add(payload['ref'] as String);
        return null;
      });
      addTearDown(controller.dispose);

      void snapshot(String? selected, String ref) => controller.apply({
            'account': 'alice',
            'selected': selected,
            'connected': true,
            'peers': [
              {'account': 'bob', 'pinned': true},
              {'account': 'clara', 'pinned': true},
            ],
            'messages': [
              {
                'ref': ref,
                'from': 'clara',
                'to': 'alice',
                'createdAt': 1700000000000,
                'media': {'mime': 'image/jpeg'},
                'status': 'received',
              },
            ],
          });

      snapshot('bob', 'first');
      await tester.pumpWidget(ShadeAlphaApp(controller: controller));
      await tester.pumpAndSettle();
      expect(find.text('Фото'), findsNothing);
      snapshot('bob', 'latest');
      await tester.pumpAndSettle();
      expect(photos, isEmpty);

      snapshot(null, 'latest');
      await tester.pumpAndSettle();
      expect(find.text('Фото'), findsOneWidget);
      expect(photos, ['latest']);

      snapshot('bob', 'latest');
      await tester.pumpAndSettle();
      snapshot(null, 'latest');
      await tester.pumpAndSettle();
      expect(photos, ['latest']);

      // The list remains visible beside the conversation on wide screens.
      await tester.binding.setSurfaceSize(const Size(1200, 900));
      snapshot('bob', 'wide');
      await tester.pumpAndSettle();
      expect(find.text('Фото'), findsOneWidget);
      expect(photos, ['latest', 'wide']);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('PWA empty chat stays scrollable with the keyboard open', (
    tester,
  ) async {
    final view = tester.view;
    view.physicalSize = const Size(320, 620);
    view.devicePixelRatio = 1;
    view.viewInsets = const FakeViewPadding(bottom: 320);
    addTearDown(view.resetPhysicalSize);
    addTearDown(view.resetDevicePixelRatio);
    addTearDown(view.resetViewInsets);
    final controller = AlphaController((_, __) async => null)
      ..apply({
        'account': 'alice',
        'selected': 'bob',
        'connected': true,
        'peers': [
          {'account': 'bob', 'pinned': true},
        ],
      });
    addTearDown(controller.dispose);

    await tester.pumpWidget(ShadeAlphaApp(controller: controller));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final field = find.byKey(const Key('message-field'));
    expect(field.hitTestable(), findsOneWidget);
    expect(tester.getBottomLeft(field).dy, lessThanOrEqualTo(300));
    final hint = find.textContaining('Начните с простого');
    await tester.ensureVisible(hint);
    await tester.pumpAndSettle();
    expect(hint.hitTestable(), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
