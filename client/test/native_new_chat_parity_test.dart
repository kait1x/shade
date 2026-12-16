import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shade/core/services/device_v2/protocol.dart';
import 'package:shade/core/theme/shade_theme.dart';
import 'package:shade/features/v2/presentation/v2_chats_screen.dart';
import 'package:shade/features/v2/presentation/v2_providers.dart';
import 'package:shade/features/v2/presentation/v2_social.dart';
import 'package:shade/features/web/presentation/alpha_app.dart';
import 'package:shade/features/web/presentation/alpha_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Contacts extends Fake implements V2SyncService {
  @override
  String get account => 'alice';
  @override
  String? get lastError => null;
  @override
  Stream<void> get changes => const Stream.empty();
  @override
  Future<List<V2ChatSummary>> chats() async => [];
  final calls = <(String, String?)>[];
  Object? failure;
  @override
  Future<void> confirmContact(String peer, String? genesisDigest) async {
    calls.add((peer, genesisDigest));
    if (failure case final error?) throw error;
  }
}

class _Directory extends Fake implements V2Social {
  final handles = <String>[];
  Future<String?> Function(String) resolve = (name) async => name;
  @override
  Future<String?> resolveHandle(String handle) {
    handles.add(handle);
    return resolve(handle);
  }
}

void main() {
  final nickname = find.byKey(const Key('new-chat-account'));
  final code = find.byKey(const Key('new-chat-digest'));
  final verify = find.byKey(const Key('new-chat-verify'));
  final submit = find.byKey(const Key('new-chat-submit'));

  late _Contacts sync;
  late _Directory directory;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    sync = _Contacts();
    directory = _Directory();
  });

  Future<void> open(WidgetTester tester,
      {Size size = const Size(390, 844)}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final router = GoRouter(routes: [
      GoRoute(path: '/', builder: (_, __) => const V2ChatsScreen()),
      GoRoute(
          path: '/chat/:peer',
          builder: (_, state) => Text('chat:${state.pathParameters['peer']}')),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(ProviderScope(
        overrides: [
          v2SyncProvider.overrideWithValue(sync),
          v2SocialProvider.overrideWithValue(directory),
        ],
        child: MaterialApp.router(
            routerConfig: router, theme: buildShadeTheme())));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Новый чат'));
    await tester.pumpAndSettle();
  }

  Future<void> openVerification(WidgetTester tester) async {
    await tester.ensureVisible(verify);
    await tester.tap(verify);
    await tester.pumpAndSettle();
    expect(code, findsOneWidget);
  }

  testWidgets('verification is opt-in and closing it discards a pending code',
      (tester) async {
    await open(tester);
    expect(code, findsNothing);
    await tester.enterText(nickname, 'bob');
    await openVerification(tester);
    await tester.ensureVisible(code);
    await tester.enterText(code, 'ab' * 32);
    await tester.pumpAndSettle();
    await tester.ensureVisible(verify);
    await tester.tap(verify);
    await tester.pumpAndSettle();
    expect(code, findsNothing);
    await tester.ensureVisible(submit);
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(sync.calls, [('bob', null)]);
    expect(find.text('chat:bob'), findsOneWidget);
  });

  testWidgets('Android opens the full-screen PWA layout and Back cancels',
      (tester) async {
    await open(tester);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Новый разговор'), findsOneWidget);
    expect(find.text('Найдите своих'), findsOneWidget);
    expect(find.text('Никнейм собеседника'), findsOneWidget);
    expect(find.text('Найти собеседника'), findsOneWidget);
    expect(find.text('Одно имя — и вы на связи'), findsOneWidget);
    expect(find.byType(V2ChatsScreen), findsNothing);
    expect(tester.getSize(submit).width, 390 - 48);
    expect(tester.widget<FilledButton>(submit).onPressed, isNull);
    await tester.enterText(nickname, 'ab');
    await tester.pump();
    expect(tester.widget<FilledButton>(submit).onPressed, isNull);
    await tester.enterText(nickname, '@Friend_2');
    await tester.pump();
    expect(tester.widget<FilledButton>(submit).onPressed, isNotNull);
    await tester.tap(find.byTooltip('Назад'));
    await tester.pumpAndSettle();
    expect(find.byType(V2ChatsScreen), findsOneWidget);
    expect(directory.handles, isEmpty);
    expect(sync.calls, isEmpty);
  });

  testWidgets(
      'Native and PWA have matching geometry and never truncate @handle',
      (tester) async {
    await open(tester);
    List<Rect> bounds(Finder input, Finder button) => [
          tester.getRect(find.text('Новый разговор')),
          tester.getRect(find.text('Найдите своих')),
          tester.getRect(input),
          tester.getRect(button),
        ];
    final native = bounds(nickname, submit);
    final requested = <String>[];
    final controller = AlphaController((action, payload) async {
      if (action == 'find') requested.add(payload['account'] as String);
      return null;
    });
    addTearDown(controller.dispose);
    controller.apply({
      'account': 'alice',
      'connected': true,
      'peers': [
        {'account': 'alice', 'favorites': true, 'pinned': true},
      ],
      'messages': [],
    });
    await tester.pumpWidget(ShadeAlphaApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Новый чат'));
    await tester.pumpAndSettle();
    final input = find.byKey(const Key('new-chat-field'));
    final send = find.byKey(const Key('new-chat-find'));
    expect(bounds(input, send), native);
    await tester.enterText(input, '@${'X' * 33}');
    await tester.pump();
    expect(tester.widget<FilledButton>(send).onPressed, isNull);
    await tester.enterText(input, '@${'X' * 32}');
    await tester.pump();
    await tester.tap(send);
    await tester.pumpAndSettle();
    expect(requested, ['x' * 32]);
  });

  testWidgets('Full 32-char handle, digest validation, mismatch and retry',
      (tester) async {
    await open(tester);
    final handle = 'X' * 32;
    await tester.enterText(nickname, '@$handle');
    await openVerification(tester);
    await tester.enterText(code, 'abc');
    await tester.pump();
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(find.textContaining('64 символов'), findsOneWidget);
    expect(directory.handles, isEmpty);
    expect(sync.calls, isEmpty);
    directory.resolve = (_) async => 'canonical';
    sync.failure = ProtocolException('Genesis digest mismatch');
    await tester.enterText(code, ('AB ' * 32).trim());
    await tester.pump();
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(directory.handles, ['x' * 32]);
    expect(sync.calls, [('canonical', 'ab' * 32)]);
    expect(find.textContaining('Код не совпал.'), findsOneWidget);
    sync.failure = null;
    await tester.enterText(code, 'AC' * 32);
    await tester.pump();
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(find.text('chat:canonical'), findsOneWidget);
    expect(sync.calls.last, ('canonical', 'ac' * 32));
  });

  testWidgets('No digest means TOFU, and self skips contact creation',
      (tester) async {
    await open(tester);
    for (final account in ['bob', 'alice']) {
      await tester.enterText(nickname, account);
      await tester.pump();
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(find.text('chat:$account'), findsOneWidget);
      if (account == 'bob') {
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Новый чат'));
        await tester.pumpAndSettle();
      }
    }
    expect(sync.calls, [('bob', null)]);
  });

  testWidgets('Missing contact, duplicate submit and system back during lookup',
      (tester) async {
    await open(tester);
    directory.resolve = (_) async => null;
    await tester.enterText(nickname, 'ghost');
    await tester.pump();
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(find.text('Аккаунт с таким никнеймом не найден.'), findsOneWidget);

    final gate = Completer<String?>();
    directory.resolve = (_) => gate.future;
    await tester.enterText(nickname, 'other');
    await openVerification(tester);
    await tester.pump();
    await tester.tap(submit);
    await tester.tap(submit);
    await tester.pump();
    expect(directory.handles, ['ghost', 'other']);
    expect(tester.widget<TextField>(nickname).enabled, isFalse);
    expect(tester.widget<TextField>(code).enabled, isFalse);
    await tester.binding.handlePopRoute();
    gate.complete('other');
    await tester.pumpAndSettle();
    expect(sync.calls, isEmpty);
    expect(find.byType(V2ChatsScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Narrow phone, keyboard and large text retain scrollable fields',
      (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.8;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await open(tester, size: const Size(320, 640));
    tester.view.viewInsets = const FakeViewPadding(bottom: 270);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    await tester.ensureVisible(nickname);
    await tester.enterText(nickname, 'bob');
    await tester.pumpAndSettle();
    await openVerification(tester);
    await tester.ensureVisible(code);
    await tester.pumpAndSettle();
    expect(code.hitTestable(), findsOneWidget);
    await tester.ensureVisible(submit);
    await tester.pumpAndSettle();
    expect(submit.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
