import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/material.dart';
import 'package:shade/core/widgets/shade_connection.dart';
import 'package:shade/core/data/chat_connections.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shade/core/widgets/avatar_view.dart';
import 'package:shade/core/widgets/shade_chat_list.dart';
import 'package:shade/core/widgets/shade_new_chat.dart';
import 'package:shade/core/widgets/shade_avatar_frame_picker.dart';
import 'package:shade/core/widgets/shade_tab_dock.dart';
import 'package:shade/features/web/presentation/alpha_app.dart';
import 'package:shade/features/profile/presentation/shade_social_profile.dart';
import 'package:shade/features/web/presentation/alpha_controller.dart';

void main() {
  testWidgets('PWA chat rows, message date and scroll clearance at 320 px',
      (tester) async {
    final view = tester.view;
    view.physicalSize = const Size(320, 620);
    view.devicePixelRatio = 1;
    view.padding = const FakeViewPadding(bottom: 25);
    view.viewPadding = view.padding;
    addTearDown(view.resetPhysicalSize);
    addTearDown(view.resetDevicePixelRatio);
    addTearDown(view.resetPadding);
    addTearDown(view.resetViewPadding);
    addTearDown(view.resetViewInsets);
    const peerCount = 64;
    final controller = AlphaController((_, __) async => null);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day, 8, 41);
    controller.apply({
      'account': 'alice',
      'connected': true,
      'peers': [for (var index = 0; index < peerCount; index++)
        {'account': 'peer_$index', 'pinned': true}],
      'messages': [for (var index = 0; index < peerCount; index++)
        {'ref': 'm$index', 'from': 'peer_$index', 'to': 'alice',
          'text': 'Сообщение $index', 'status': 'received',
          'createdAt': today.subtract(Duration(days: index)).millisecondsSinceEpoch}],
    });
    await tester.pumpWidget(ShadeAlphaApp(controller: controller));
    await tester.pumpAndSettle();
    expect(find.text('Непрочитанные'), findsNothing);
    expect(find.text('Избранные'), findsNothing);
    expect(find.text('08:41'), findsOneWidget);
    final first = find.byKey(const ValueKey('peer_0'));
    expect(tester.getSize(first).height, 66);
    final avatar = find.descendant(of: first, matching: find.byType(AvatarView));
    expect(tester.getSize(avatar), const Size.square(46));
    final scroll = find.byKey(const PageStorageKey('web-chats-scroll'));
    final button = find.byKey(const ValueKey('v2-compose'));
    expect(find.descendant(
        of: find.byType(SliverAppBar), matching: button), findsOneWidget);
    expect(tester.getBottomLeft(button).dy,
        lessThan(tester.getTopLeft(find.byKey(const Key('v2-chat-search'))).dy));
    final initialButton = tester.getRect(button);
    expect(tester.getBottomLeft(scroll).dy,
        greaterThan(tester.getTopLeft(find.byType(ShadeTabDock)).dy));
    expect(tester.getBottomLeft(button).dy, lessThan(tester.getCenter(scroll).dy));
    final position = tester.state<ScrollableState>(
        find.descendant(of: scroll, matching: find.byType(Scrollable)).first)
        .position;
    position.jumpTo(position.maxScrollExtent);
    await tester.pumpAndSettle();
    final last = find.byKey(const ValueKey('peer_${peerCount - 1}'));
    expect(last.hitTestable(), findsOneWidget);
    expect(tester.getTopLeft(last).dy,
        greaterThanOrEqualTo(tester.getTopLeft(scroll).dy));
    expect(tester.getBottomLeft(last).dy,
        lessThanOrEqualTo(tester.getTopLeft(find.byType(ShadeTabDock)).dy - 16));
    expect(tester.getBottomLeft(button).dy,
        lessThan(tester.getTopLeft(find.byType(ShadeTabDock)).dy));

    // Browser controls can reduce the visible viewport while at the end.
    view.physicalSize = const Size(320, 570);
    await tester.pumpAndSettle();
    expect(position.extentAfter, 0);
    expect(last.hitTestable(), findsOneWidget);
    expect(tester.getBottomLeft(last).dy,
        lessThanOrEqualTo(tester.getTopLeft(find.byType(ShadeTabDock)).dy - 16));

    expect(tester.getRect(button), initialButton);
    position.jumpTo(0);
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const Key('v2-chat-search')), 'Сообщение');
    view.viewInsets = const FakeViewPadding(bottom: 240);
    await tester.pumpAndSettle();
    expect(button, findsNothing);
    expect(find.byType(ShadeTabDock), findsNothing);
    view.resetViewInsets();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Новый чат'));
    await tester.pumpAndSettle();
    expect(find.byType(ShadeNewChatForm), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
  });

  testWidgets('typing updates only the affected chat row', (tester) async {
    final c = AlphaController((_, __) async => null);
    final state = {
      'account': 'alice',
      'peers': [
        {'account': 'bob', 'pinned': true},
        {'account': 'eve', 'pinned': true},
      ],
      'messages': [],
    };
    c.apply(state);
    await tester.pumpWidget(ShadeAlphaApp(controller: c));
    await tester.pumpAndSettle();
    ShadeChatRow row(String peer) => tester.widget(find.descendant(
        of: find.byKey(ValueKey(peer)), matching: find.byType(ShadeChatRow)));
    final bob = row('bob');
    final eve = row('eve');
    c.apply({...state, 'typing': {'bob': DateTime.now().millisecondsSinceEpoch + 5000}});
    await tester.pump();
    expect(row('bob'), isNot(same(bob)));
    expect(row('eve'), same(eve));
    expect(find.text('Печатает…'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    c.dispose();
  });

  testWidgets('Connection expires at the server deadline even while offline',
      (tester) async {
    var online = true;
    final connections = ChatConnections(() async {
      if (!online) throw StateError('Offline');
      return {
        'serverTime': 20002 * 86400000 - 3000,
        'connections': {
          'peer': {'days': 3, 'record': 5, 'lastDay': 20000, 'stage': 1},
        },
      };
    });
    connections.setAccount('alice');
    await tester.pump();
    expect(connections['peer']?.days, 3);
    online = false;
    await tester.pump(const Duration(seconds: 1));
    expect(connections['peer']?.days, 3);
    await tester.pump(const Duration(seconds: 3));
    expect(connections['peer'], isNull);
    connections.dispose();
  });

  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets('mobile web uses the shared chat presentation and controls',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final calls = <String>[];
    final controller = AlphaController((action, _) async {
      calls.add(action);
      return null;
    });
    addTearDown(controller.dispose);
    controller.apply({
      'account': 'alice',
      'connected': true,
      'typing': {'bob': DateTime.now().millisecondsSinceEpoch + 3000},
      'peers': [
        {'account': 'alice', 'favorites': true, 'pinned': true},
        {'account': 'bob', 'name': 'Боб', 'pinned': true},
        {'account': 'charlie', 'name': 'Чарли', 'pinned': true},
      ],
      'messages': [
        {'from': 'bob', 'to': 'alice', 'createdAt': 1, 'text': 'Привет'},
        {
          'from': 'alice',
          'to': 'charlie',
          'createdAt': 2,
          'text': 'Приветствие'
        },
      ],
    });
    await tester.pumpWidget(ShadeAlphaApp(controller: controller));
    await tester.pumpAndSettle();

    expect(find.byType(ShadeChatsHeader), findsOneWidget);
    expect(find.byType(ShadeComposeButton), findsOneWidget);
    expect(find.byType(ShadeTabDock), findsOneWidget);
    expect(find.byType(ShadeChatRow), findsNWidgets(3));
    expect(find.text('Боб'), findsOneWidget);

    expect(find.text('Печатает…'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    expect(find.text('Печатает…'), findsNothing);

    await tester.enterText(find.byType(TextField), 'charlie');
    await tester.pumpAndSettle();
    expect(find.byType(ShadeChatRow), findsOneWidget);
    await tester.tap(find.byTooltip('Очистить поиск'));
    await tester.pumpAndSettle();
    FocusManager.instance.primaryFocus?.unfocus();
    Finder tab(String label) => find.descendant(
        of: find.byType(ShadeTabDock), matching: find.text(label));
    expect(find.text('Боб'), findsOneWidget);
    expect(find.text('Чарли'), findsOneWidget);
    expect(find.text('Непрочитанные'), findsNothing);
    await tester.tap(tab('Поиск'));
    await tester.pumpAndSettle();
    expect(find.text('Глобальный поиск в разработке'), findsOneWidget);
    await tester.tap(tab('События'));
    await tester.pumpAndSettle();
    expect(find.text('Социальные события в разработке'), findsOneWidget);
    await tester.tap(tab('Чаты'));
    await tester.pumpAndSettle();
    expect(find.text('Чарли'), findsOneWidget);

    await tester.longPress(find.text('Боб'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Добавить в избранные'));
    await tester.pumpAndSettle();
    expect(find.text('Боб'), findsOneWidget);
    expect(find.text('Избранное'), findsOneWidget);
    expect(find.text('Избранные'), findsNothing);
    expect(find.byIcon(Icons.star_border_rounded), findsOneWidget);

    await tester.longPress(find.text('Боб'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Закрепить чат'));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('Боб')).dy,
        lessThan(tester.getTopLeft(find.text('Чарли')).dy));
    expect(find.byIcon(Icons.push_pin_outlined), findsOneWidget);

    await tester.tap(find.byTooltip('Новый чат'));
    await tester.pumpAndSettle();
    expect(calls, contains('refresh'));
    expect(find.byType(ShadeChatsHeader), findsNothing);
    expect(tester.takeException(), isNull);
  });
  testWidgets('profile edits bio and opens media, gifts and account settings',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(375, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final requests = <(String, Map<String, dynamic>)>[];
    final profile = <String, dynamic>{
      'bio': 'Привет из SHADE',
      'banner': null,
      'alignment': 0,
      'revision': 1,
      'posts': 1,
      'followers': 2,
      'followingCount': 11,
    };
    final controller = AlphaController((action, data) async {
      requests.add((action, data));
      return switch (action) {
        'feed.profile' => profile,
        'feed.profile.save' => {...profile, 'bio': data['bio'], 'revision': 2},
        'feed.list' => data['mediaOnly'] == true
            ? {
                'posts': [
                  {'id': 'video-one', 'author': 'alice', 'hasVideo': true}
                ]
              }
            : {'posts': []},
        'stickers.load' => {'revision': 0, 'inventory': [], 'wall': []},
        _ => null,
      };
    });
    addTearDown(controller.dispose);
    controller.apply({
      'account': 'alice',
      'profile': {'displayName': 'Alice', 'handle': 'alice'},
      'connected': true,
    });
    await tester.pumpWidget(ShadeAlphaApp(controller: controller));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Профиль'));
    await tester.pumpAndSettle();
    expect(find.byType(ShadeSocialProfile), findsOneWidget);
    expect(find.byTooltip('Назад'), findsNothing);
    expect(find.text('1\u00a0публикация'), findsOneWidget);
    expect(find.text('2\u00a0подписчика'), findsOneWidget);
    expect(find.text('11\u00a0подписок'), findsOneWidget);
    expect(find.text('Alice'), findsOneWidget);
    String? copied;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const shareChannel = MethodChannel('com.shade.app/profile_share');
    messenger.setMockMethodCallHandler(shareChannel, (_) async => false);
    addTearDown(() => messenger.setMockMethodCallHandler(shareChannel, null));
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData')
        copied = (call.arguments as Map)['text'] as String?;
      return null;
    });
    addTearDown(() =>
        messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    final shareButton = find.byTooltip('Поделиться');
    expect(tester.getSize(shareButton), const Size(48, 48));
    await tester.tap(shareButton);
    await tester.pumpAndSettle();
    expect(copied, '@alice');

    expect(find.text('Привет из SHADE'), findsOneWidget);
    await tester.tap(find.text('Редактировать профиль'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('shade-profile-name-field')), findsOneWidget);
    expect(find.byKey(const ValueKey('shade-profile-editor-sections')), findsOneWidget);
    final bioTab = find.byKey(const ValueKey('shade-profile-editor-bio'));
    final framesTab = find.byKey(const ValueKey('shade-profile-editor-frames'));
    final bioField = find.byKey(const ValueKey('shade-profile-bio-field'));
    await tester.ensureVisible(bioTab);
    await tester.tap(bioTab);
    await tester.pumpAndSettle();
    await tester.enterText(bioField, 'Новое био');
    await tester.pumpAndSettle();
    final liveBio = find.byKey(const ValueKey('shade-profile-editor-preview-bio'));
    expect(tester.widget<Text>(liveBio).data, 'Новое био');
    await tester.ensureVisible(framesTab);
    await tester.tap(framesTab);
    await tester.pumpAndSettle();
    expect(find.byType(ShadeAvatarFramePicker), findsOneWidget);
    expect(find.text('Выбрать рамку'), findsNothing);
    expect(bioField, findsNothing);
    await tester.ensureVisible(bioTab);
    await tester.tap(bioTab);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(bioField).controller!.text, 'Новое био');
    await tester.tap(find.byKey(const Key('shade-profile-editor-save')));
    await tester.pumpAndSettle();
    expect(find.text('Новое био'), findsOneWidget);
    expect(
        requests
            .lastWhere((request) => request.$1 == 'feed.profile.save')
            .$2['revision'],
        1);

    await tester.tap(find.text('Медиа'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);
    expect(
        requests.any((request) =>
            request.$1 == 'feed.list' && request.$2['mediaOnly'] == true),
        isTrue);
    await tester.tap(find.text('Подарки').first);
    await tester.pumpAndSettle();
    expect(find.text('Коллекция'), findsOneWidget);
    expect(find.text('Стена'), findsOneWidget);
    expect(
        tester
            .getSize(find.byKey(const ValueKey('shade-collection-Стена')))
            .height,
        greaterThanOrEqualTo(48));
    expect(tester.getTopLeft(find.text('Оформить')).dy,
        lessThan(tester.getTopLeft(find.text('Стена')).dy));
    await tester.tap(find.text('Книжка'));
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<Semantics>(
                find.byKey(const ValueKey('shade-collection-Книжка')))
            .properties
            .selected,
        isTrue);

    await tester.tap(find.byTooltip('Настройки'));
    await tester.pumpAndSettle();
    expect(find.text('ПОДКЛЮЧЁННЫЕ УСТРОЙСТВА'), findsOneWidget);
    expect(find.text('Ключ шифрования'), findsOneWidget);
    await tester.tap(find.byTooltip('Назад'));
    await tester.pumpAndSettle();
    expect(find.text('Alice'), findsOneWidget);

    await tester.tap(find.text('Чаты'));
    await tester.pumpAndSettle();
    expect(find.byType(ShadeChatsHeader), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'wide web preserves the chat without reading it behind another tab',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1100, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final reads = <num>[];
    final controller = AlphaController((action, data) async {
      if (action == 'read') reads.add(data['until'] as num);
      return null;
    });
    addTearDown(controller.dispose);

    final snapshot = {
      'account': 'alice',
      'connected': true,
      'selected': 'bob',
      'peers': [
        {'account': 'bob', 'pinned': true}
      ],
    };
    Map<String, Object> message(int at) => {
          'ref': 'message-$at',
          'from': 'bob',
          'to': 'alice',
          'createdAt': at,
          'text': 'Сообщение $at',
        };
    controller.apply({
      ...snapshot,
      'messages': [message(1)]
    });
    await tester.pumpWidget(ShadeAlphaApp(controller: controller));
    await tester.pumpAndSettle();
    expect(reads, contains(1));

    await tester.tap(find.text('Поиск'));
    await tester.pumpAndSettle();
    controller.apply({
      ...snapshot,
      'messages': [message(1), message(2)]
    });
    await tester.pumpAndSettle();
    expect(reads, isNot(contains(2)));

    await tester.tap(find.text('Чаты'));
    await tester.pumpAndSettle();
    expect(reads, contains(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'long profile text wraps and every dock label fits its active pill',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 780));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.platformDispatcher.textScaleFactorTestValue = 1.8;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final name = 'Очень длинное отображаемое имя ' * 2;
    const tag = '@long_username_with_32_characters';
    final bio = 'Подробная биография с несколькими строками. ' * 6;
    final tab = ValueNotifier<int>(4);
    addTearDown(tab.dispose);
    await tester.pumpWidget(MaterialApp(
      home: ValueListenableBuilder<int>(
        valueListenable: tab,
        builder: (context, index, _) => Scaffold(
          body: ShadeSocialProfile(
            viewer: 'alice',
            account: 'alice',
            name: name,
            tag: tag,
            avatar: const CircleAvatar(radius: 34),
            collection: const SizedBox.shrink(),
            request: (action, _) async => action == 'feed.profile'
                ? {'bio': bio, 'posts': 1, 'followers': 2, 'followingCount': 11}
                : {'posts': []},
          ),
          bottomNavigationBar: ShadeTabDock(
              selectedIndex: index, onSelected: (value) => tab.value = value),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    for (final finder in [find.text(name), find.text(tag), find.text(bio)]) {
      expect(finder, findsOneWidget);
      final box = tester.getRect(finder);
      expect(box.left, greaterThanOrEqualTo(0));
      expect(box.right, lessThanOrEqualTo(320));
    }

    for (final label in ['Профиль', 'Лента', 'Поиск', 'Чаты', 'События']) {
      final text = find.descendant(
          of: find.byType(ShadeTabDock), matching: find.text(label));
      await tester.tap(text);
      await tester.pumpAndSettle();
      final pill =
          tester.getRect(find.byKey(const ValueKey('shade-dock-pill')));
      final caption = tester.getRect(text);
      expect(pill.left, lessThanOrEqualTo(caption.left));
      expect(pill.right, greaterThanOrEqualTo(caption.right));
      expect(pill.bottom, greaterThanOrEqualTo(caption.bottom));
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('PWA shows and refreshes the same connection in the chat list',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var days = 3;
    var reachable = false;
    final controller = AlphaController((action, _) async {
      if (action == 'chat.connections') {
        if (!reachable) throw StateError('Offline until the first message snapshot');
        return {'serverTime': 20000 * 86400000, 'connections': {'bobby': {
          'days': days, 'record': days, 'stage': days >= 7 ? 2 : 1, 'lastDay': 20000,
        }}};
      }
      return null;
    });
    final snapshot = {
      'account': 'alice', 'connected': true,
      'peers': [{'account': 'bobby', 'pinned': true}],
    };
    controller.apply(snapshot);
    await tester.pumpWidget(ShadeAlphaApp(controller: controller));
    await tester.pumpAndSettle();
    final badge = find.byType(ShadeConnectionBadge);
    expect(badge, findsNothing);
    reachable = true;
    controller.apply(snapshot);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(badge, findsOneWidget);
    expect(tester.widget<ShadeConnectionBadge>(badge).value?.days, 3);
    days = 7;
    controller.apply(snapshot);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(tester.widget<ShadeConnectionBadge>(badge).value?.days, 7);
    await tester.tap(badge);
    await tester.pumpAndSettle();
    expect(find.text('Рекорд: 7 дн.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
  });

  testWidgets('Write from a feed profile opens the chat by account ID',
      (tester) async {
    final snapshot = <String, dynamic>{'account': 'alice', 'connected': true};
    late AlphaController controller;
    Map<String, dynamic>? target;
    controller = AlphaController((action, payload) async {
      if (action == 'feed.profile') return {'following': false};
      if (action == 'feed.list') {
        return {
          'posts': [
            if (payload['author'] == null)
              {
                'id': 'post',
                'author': 'opaque_author',
                'handle': 'author',
                'createdAt': 1700000000000,
                'text': 'Публикация',
                'likes': 0,
              }
          ],
        };
      }
      if (action == 'select') {
        target = payload;
        controller.apply({
          ...snapshot,
          'selected': payload['account'],
          'peers': [
            {'account': payload['account'], 'pinned': true},
          ],
        });
      }
      return null;
    });
    controller.apply(snapshot);
    await tester.pumpWidget(ShadeAlphaApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Лента'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('@author'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Написать'));
    await tester.pumpAndSettle();
    expect(target, {'account': 'opaque_author', 'start': true});
    expect(find.byType(ShadeSocialProfile), findsNothing);
    expect(find.byKey(const Key('message-field')), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
  });

  testWidgets('Connection stages, fading and reduced motion at narrow width',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    Future<void> show(int days, int stage, {bool reduced = false}) =>
        tester.pumpWidget(MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(
                disableAnimations: reduced,
                textScaler: TextScaler.linear(1.5)),
            child: Scaffold(
              body: Column(children: [
                ShadeConnectionBadge(
                    value: (days: days, record: 30, lastDay: 20000, stage: stage)),
                ShadeConnectionDetails(
                    value: (days: days, record: 30, lastDay: 20000, stage: stage)),
              ]),
            ),
          ),
        ));

    await show(3, 1);
    final badgeTransitions = find.descendant(
        of: find.byType(ShadeConnectionBadge),
        matching: find.byType(ScaleTransition));
    expect(find.text('Зарождение'), findsOneWidget);
    await show(7, 2);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Рост'), findsOneWidget);
    expect(badgeTransitions, findsNWidgets(2));
    await tester.pumpAndSettle();
    await show(15, 3);
    expect(find.text('Стабильность'), findsOneWidget);
    await show(30, 4, reduced: true);
    expect(find.text('Сила'), findsOneWidget);
    expect(badgeTransitions, findsNothing);
    await show(0, 0, reduced: true);
    expect(find.bySemanticsLabel('Связь угасла'), findsOneWidget);
    expect(find.text('Рекорд: 30 дн.'), findsOneWidget);
    expect(find.text('Связь притихла. Рекорд сохраняется.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
