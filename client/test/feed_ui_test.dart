import 'dart:async';
import 'package:shade/features/feed/shade_feed.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shade/features/web/presentation/alpha_app.dart';
import 'package:shade/features/web/presentation/alpha_controller.dart';

void main() {
  testWidgets('buffered feed keeps geometry and reuses photos across scrolling',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final gate = Completer<void>();
    final hits = <String, int>{};
    var pages = 0;
    await tester.pumpWidget(MaterialApp(
        home: ShadeFeed(
            viewer: 'viewer',
            request: (op, body) async {
              if (op == 'feed.list') {
                pages++;
                final start = body['before'] == null ? 0 : 20;
                return {
                  'posts': [
                    for (var i = start; i < start + 20; i++)
                      {
                        ...post('author', 'row $i', false),
                        'id': '$i',
                        'hasPhoto': true
                      }
                  ],
                  if (start == 0) 'next': {'id': '19', 'createdAt': 10000000}
                };
              }
              expect(op, 'feed.photo');
              hits.update(body['id'] as String, (n) => n + 1,
                  ifAbsent: () => 1);
              await gate.future;
              return {
                'photo':
                    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII='
              };
            })));
    await tester.pump();
    await tester.pump();
    expect(hits.length, 3);
    final top = tester.getTopLeft(find.text('row 1')).dy;
    gate.complete();
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('row 1')).dy, top);
    expect(hits.length, greaterThan(3));
    final scroll = tester.widget<ListView>(find.byType(ListView)).controller!;
    for (var i = 0; i < 30 && pages == 1; i++) {
      scroll.jumpTo(scroll.offset + 400);
      await tester.pumpAndSettle();
    }
    expect(pages, 2);
    expect(find.text('row 0'), findsNothing);
    scroll.jumpTo(0);
    await tester.pumpAndSettle();
    expect(find.text('row 0'), findsOneWidget);
    expect(hits.length, greaterThanOrEqualTo(19));
    expect(hits.values, everyElement(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('open a profile from the web feed, follow, like and publish',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var following = false;
    var profileLoads = 0;
    var feedLoads = 0;
    var liked = false;
    String? ownPost;
    final controller = AlphaController((action, body) async {
      switch (action) {
        case 'feed.people':
          return {
            'accounts': ['bob']
          };
        case 'feed.profile':
          profileLoads++;
          if (profileLoads > 1) throw StateError('unavailable profile refresh');
          return {'following': following, 'followers': 7};
        case 'feed.follow':
          following = body['following'] as bool;
          return {'following': following};
        case 'feed.like':
          liked = body['liked'] as bool;
          return post('bob', 'Пост Бориса', liked);
        case 'feed.create':
          expect(body['id'], matches(RegExp(r'^[a-f0-9]{32}$')));
          ownPost = body['text'] as String;
          return post('alice', ownPost!, false);
        case 'feed.list':
          if (body['author'] == null) feedLoads++;
          return {
            'following': following,
            'posts': [
              if (ownPost != null && body['author'] == null)
                post('alice', ownPost!, false),
              if (body['author'] == 'bob' || following)
                post('bob', 'Пост Бориса', liked),
            ],
          };
        default:
          return null;
      }
    });
    addTearDown(controller.dispose);
    controller.apply({'account': 'alice', 'peers': [], 'messages': []});
    await tester.pumpWidget(ShadeAlphaApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Лента'));
    await tester.pumpAndSettle();
    expect(find.text('Лента пока пуста'), findsOneWidget);
    expect(feedLoads, 1);
    await tester.tap(find.byTooltip('Найти людей'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('@bob'));
    await tester.pumpAndSettle();
    expect(find.text('Пост Бориса'), findsOneWidget);
    await tester.tap(find.text('Подписаться'));
    await tester.pumpAndSettle();
    expect(following, isTrue);
    expect(find.text('Вы подписаны'), findsOneWidget);
    expect(profileLoads, 1);
    expect(feedLoads, 1, reason: 'do not refresh the hidden feed');
    await tester.tap(find.byTooltip('Нравится'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Убрать лайк'), findsOneWidget);
    await tester.tap(find.byTooltip('Назад к переписке'));
    await tester.pumpAndSettle();
    expect(find.text('Пост Бориса'), findsOneWidget);
    expect(feedLoads, 2, reason: 'refresh once when returning to the feed');
    await tester.tap(find.byTooltip('Создать публикацию'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Пост Алисы');
    await tester.tap(find.text('Опубликовать'));
    await tester.pumpAndSettle();
    expect(find.text('Пост Алисы'), findsOneWidget);
  });
}

Map<String, dynamic> post(String author, String text, bool liked) => {
      'id': author,
      'author': author,
      'text': text,
      'createdAt': 10000000,
      'hasPhoto': false,
      'likes': liked ? 1 : 0,
      'liked': liked,
    };
