import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shade/core/theme/shade_theme.dart';
import 'package:shade/features/feed/shade_feed.dart';

const _phones =
    TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS});
const _image =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';

Map<String, dynamic> _post({bool liked = false}) => {
      'id': 'a',
      'author': 'photographer',
      'handle': 'just_a_very_long_handle_for_mobile',
      'text': 'Первые заморозки',
      'hasPhoto': true,
      'createdAt': DateTime(2026, 12, 16, 8, 9).millisecondsSinceEpoch,
      'likes': liked ? 10 : 9,
      'liked': liked,
    };

Widget _app(FeedRequest request, {bool reduced = false}) => MaterialApp(
      theme: buildShadeTheme(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
        child: child!,
      ),
      home: ShadeFeed(viewer: 'reader', request: request),
    );

void main() {
  testWidgets(
      'publishing animates only the submit area while keeping text on failure',
      (tester) async {
    final pending = Completer<Object?>();
    var creates = 0;
    await tester.binding.setSurfaceSize(const Size(360, 740));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(_app((op, body) async {
      if (op == 'feed.list') return {'posts': []};
      expect(op, 'feed.create');
      expect(body['text'], 'Снег идёт');
      creates++;
      return pending.future;
    }));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Создать публикацию'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Снег идёт');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Опубликовать'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Опубликовать'), findsOneWidget);
    expect(find.text('Публикуем…'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Опубликовать'), findsNothing);
    await tester.tap(find.text('Публикуем…'));
    pending.completeError(StateError('offline'));
    await tester.pumpAndSettle();
    expect(creates, 1);
    expect(find.text('Снег идёт'), findsOneWidget);
    expect(find.text('Опубликовать'), findsOneWidget);
    expect(find.text('Не удалось опубликовать. Попробуйте ещё раз.'),
        findsOneWidget);
  });

  testWidgets('posts expose the same timestamp and photo viewer on both phones',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 740));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final requests = <String>[];
    await tester.pumpWidget(_app((op, _) async {
      requests.add(op);
      return op == 'feed.list'
          ? {
              'posts': [_post()]
            }
          : {'photo': _image};
    }));
    await tester.pumpAndSettle();
    expect(find.text('16.12.2026 · 08:09'), findsOneWidget);
    final slot = tester.getSize(find.byType(Image));
    expect(slot.height, slot.width);
    expect(slot.height, greaterThan(0));
    final element = tester.element(find.byType(Image));
    await tester.runAsync(
        () => precacheImage((element.widget as Image).image, element));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(Image)), slot);
    expect(tester.widget<RawImage>(find.byType(RawImage)).image, isNotNull);
    await tester.tap(find.byType(Image));
    await tester.pumpAndSettle();
    expect(find.byType(InteractiveViewer), findsOneWidget);
    await tester.tap(find.byType(CloseButton));
    await tester.pumpAndSettle();
    expect(find.byType(InteractiveViewer), findsNothing);
    expect(requests, ['feed.list', 'feed.photo']);
  }, variant: _phones);

  for (final reduced in [false, true]) {
    testWidgets(
        'reaction waits for server and respects reduced motion: $reduced',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final result = Completer<Object?>();
      final requests = <String>[];
      await tester.pumpWidget(_app((op, body) async {
        requests.add(op);
        if (op == 'feed.list') {
          return {
            'posts': [_post()]
          };
        }
        if (op == 'feed.photo') return {'photo': _image};
        expect(body, {'id': 'a', 'liked': true});
        return result.future;
      }, reduced: reduced));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Нравится'));
      await tester.pump();
      await tester.tap(find.byTooltip('Нравится'));
      await tester.pump();
      expect(find.text('9'), findsOneWidget);
      expect(find.text('10'), findsNothing);
      result.complete(_post(liked: true));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byTooltip('Убрать лайк'), findsOneWidget);
      expect(find.text('10'), findsOneWidget);
      expect(find.text('9'), reduced ? findsNothing : findsOneWidget);
      await tester.pumpAndSettle();
      expect(find.text('9'), findsNothing);
      expect(requests, ['feed.list', 'feed.photo', 'feed.like']);
    });
  }

  testWidgets('people search stays usable with narrow keyboard and large text',
      (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final queries = <String>[];
    await tester.pumpWidget(_app((op, body) async {
      if (op == 'feed.list') return {'posts': []};
      queries.add(body['query'] as String);
      return {
        'accounts': [queries.last.isEmpty ? 'kate' : 'mira']
      };
    }));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Найти людей'));
    await tester.pumpAndSettle();
    tester.view.viewInsets = const FakeViewPadding(bottom: 360);
    await tester.pumpAndSettle();
    expect(find.text('@kate').hitTestable(), findsOneWidget);
    await tester.enterText(find.byType(TextField), '@MiRa');
    await tester.tap(find.byTooltip('Найти'));
    await tester.pumpAndSettle();
    expect(queries, ['', 'mira']);
    expect(find.text('@mira').hitTestable(), findsOneWidget);
    expect(find.text('@kate'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
