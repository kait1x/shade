import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shade/features/feed/shade_feed.dart';

const _photo = {
  'photo':
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
};

Widget _feed(Future<Object?> Function(String) photo,
    {String viewer = 'reader', bool media = false, int count = 30}) {
  return MaterialApp(
    home: ShadeFeed(
      viewer: viewer,
      media: media,
      request: (op, body) async {
        if (op == 'feed.list') {
          return {
            'posts': [
              for (var i = 0; i < count; i++)
                {
                  'id': '$i',
                  'author': 'author',
                  'text': 'post $i',
                  'createdAt': 10000000 + i,
                  'hasPhoto': true,
                  'likes': 0,
                  'liked': false,
                }
            ],
          };
        }
        expect(op, 'feed.photo');
        return photo(body['id'] as String);
      },
    ),
  );
}

void main() {
  for (final media in [false, true]) {
    testWidgets('scrolling back reuses photos (media: $media)', (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 480));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final hits = <String, int>{};
      await tester.pumpWidget(_feed((id) async {
        hits.update(id, (n) => n + 1, ifAbsent: () => 1);
        return _photo;
      }, media: media));
      await tester.pumpAndSettle();
      final position =
          tester.state<ScrollableState>(find.byType(Scrollable).first).position;
      final first = media
          ? find.byKey(const ValueKey<dynamic>('0'))
          : find.text('post 0');
      for (var i = 0; i < 3; i++) {
        expect(first, findsWidgets);
        for (var step = 0; step < 80 && position.extentAfter > 0; step++) {
          position.jumpTo(position.pixels + min(350.0, position.extentAfter));
          await tester.pumpAndSettle();
        }
        expect(position.extentAfter, 0);
        expect(first, findsNothing);
        position.jumpTo(0);
        await tester.pumpAndSettle();
      }
      expect(hits.length, 30);
      expect(hits.values.fold<int>(0, (a, b) => a + b), hits.length);
    });

    testWidgets('a failed photo is retryable (media: $media)', (tester) async {
      var calls = 0;
      await tester.pumpWidget(_feed((_) async {
        if (++calls == 1) throw StateError('offline');
        return _photo;
      }, media: media, count: 1));
      await tester.pumpAndSettle();
      final retry = media
          ? find.byTooltip('Загрузить фото снова')
          : find.text('Повторить загрузку фото');
      await tester.tap(retry);
      await tester.pumpAndSettle();
      expect(calls, 2);
      expect(retry, findsNothing);
      expect(find.byType(Image), findsOneWidget);
    });
  }

  testWidgets('a returning tile shares its in-flight request', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 480));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final pending = Completer<Object?>();
    var calls = 0;
    await tester.pumpWidget(_feed((id) async {
      if (id != '0') return _photo;
      calls++;
      return pending.future;
    }, media: true));
    await tester.pumpAndSettle();
    final position =
        tester.state<ScrollableState>(find.byType(Scrollable).first).position;
    final firstRow = find.byKey(const ValueKey<dynamic>('0'));
    expect(firstRow, findsWidgets);
    position.jumpTo(position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(firstRow, findsNothing);
    position.jumpTo(0);
    await tester.pumpAndSettle();
    pending.complete(_photo);
    await tester.pumpAndSettle();
    expect(calls, 1);
    expect(find.descendant(of: firstRow, matching: find.byType(Image)),
        findsNWidgets(3));
  });

  testWidgets('a new viewer cannot reuse the previous pending photo',
      (tester) async {
    final pending = Completer<Object?>();
    var calls = 0;
    await tester.pumpWidget(_feed((_) => pending.future, count: 1));
    await tester.pump();
    await tester.pumpWidget(_feed((_) async {
      calls++;
      return _photo;
    }, viewer: 'second', count: 1));
    await tester.pump();
    pending.completeError(StateError('late error'));
    await tester.pumpAndSettle();
    expect(calls, 1);
    expect(find.text('Повторить загрузку фото'), findsNothing);
    expect(find.byType(Image), findsOneWidget);
  });
}
