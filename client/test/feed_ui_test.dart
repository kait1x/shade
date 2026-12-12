import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shade/features/web/presentation/alpha_app.dart';
import 'package:shade/features/web/presentation/alpha_controller.dart';

void main() {
  testWidgets('open a profile from the web feed, follow, like and publish',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var following = false;
    var liked = false;
    String? ownPost;
    final controller = AlphaController((action, body) async {
      switch (action) {
        case 'feed.people':
          return {
            'accounts': ['bob']
          };
        case 'feed.profile':
          return {'following': following};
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
    await tester.tap(find.byTooltip('Найти людей'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('@bob'));
    await tester.pumpAndSettle();
    expect(find.text('Пост Бориса'), findsOneWidget);
    await tester.tap(find.text('Подписаться'));
    await tester.pumpAndSettle();
    expect(find.text('Вы подписаны'), findsOneWidget);
    await tester.tap(find.byTooltip('Нравится'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Убрать лайк'), findsOneWidget);
    await tester.tap(find.byTooltip('Назад к переписке'));
    await tester.pumpAndSettle();
    expect(find.text('Пост Бориса'), findsOneWidget);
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
