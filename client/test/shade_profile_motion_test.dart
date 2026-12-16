import 'dart:async';

import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shade/core/theme/shade_theme.dart';
import 'package:shade/features/profile/presentation/shade_social_profile.dart';
import 'package:shade/features/v2/presentation/v2_providers.dart';
import 'package:shade/features/v2/presentation/v2_settings_screen.dart';
import 'package:shade/features/v2/presentation/v2_social.dart';
import 'package:shade/features/web/presentation/alpha_app.dart';
import 'package:shade/features/web/presentation/alpha_controller.dart';

class _LocalSession extends V2SessionNotifier {
  _LocalSession(super.ref);

  @override
  Future<void> restore() async {}
}

Future<void> _phone(WidgetTester tester, {double width = 390}) async {
  await tester.binding.setSurfaceSize(Size(width, 844));
  addTearDown(() => tester.binding.setSurfaceSize(null));
}

void main() {
  for (final reduced in [false, true]) {
    testWidgets('profile thumb follows the tab, reduced motion: $reduced',
        (tester) async {
      await _phone(tester, width: 320);
      await tester.pumpWidget(MaterialApp(
        theme: buildShadeLightTheme(),
        home: Scaffold(
          body: MediaQuery(
            data: MediaQueryData(
                disableAnimations: reduced,
                textScaler: const TextScaler.linear(1.3)),
            child: ShadeSocialProfile(
              account: 'alex',
              viewer: 'alex',
              name: 'Алексей',
              tag: '@alex',
              avatar: const CircleAvatar(radius: 34),
              collection: const Text('Стена'),
              request: (op, _) async => op == 'feed.profile'
                  ? {'bio': 'Фотограф', 'posts': 1}
                  : {'posts': []},
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(Theme.of(tester.element(find.text('Алексей'))).brightness,
          Brightness.light);
      // AnimatedDefaultTextStyle replaces the inherited font; retain
      // Cyrillic glyphs on renderers with no system fallback.
      expect(
          DefaultTextStyle.of(tester.element(find.text('Публикации')))
              .style
              .fontFamily,
          'Roboto');
      final thumb = find.byKey(const Key('shade-profile-thumb'));
      final start = tester.getCenter(thumb).dx;
      final end = tester.getCenter(find.text('Подарки')).dx;
      expect(start, closeTo(tester.getCenter(find.text('Публикации')).dx, 1));
      await tester.tap(find.text('Подарки'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 65));
      final x = tester.getCenter(thumb).dx;
      expect(x,
          reduced ? closeTo(end, 1) : allOf(greaterThan(start), lessThan(end)));
      await tester.pumpAndSettle();
      expect(tester.getCenter(thumb).dx, closeTo(end, 1));
      expect(find.text('Стена'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
      'follow feedback waits for server confirmation and locks repeat taps',
      (tester) async {
    await _phone(tester);
    final ack = Completer<Object?>();
    var calls = 0;
    await tester.pumpWidget(MaterialApp(
      theme: buildShadeTheme(),
      home: Scaffold(
        body: ShadeSocialProfile(
          account: 'alex',
          viewer: 'alice',
          name: 'Алексей',
          tag: '@alex',
          avatar: const CircleAvatar(radius: 34),
          collection: const SizedBox.shrink(),
          request: (op, _) async {
            if (op == 'feed.follow') {
              calls++;
              return ack.future;
            }
            return op == 'feed.profile' ? {'following': false} : {'posts': []};
          },
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Подписаться'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('Вы подписаны'), findsNothing);
    await tester.tap(find.text('Подписаться'));
    expect(calls, 1);
    ack.complete({'following': true});
    await tester.pumpAndSettle();
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('Вы подписаны'), findsOneWidget);
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
  });

  testWidgets(
      'native and PWA settings share layout and preserve native/bridge actions',
      (tester) async {
    await _phone(tester);
    // Ahem assigns a square to every letter: «Основное устройство» wraps
    // there, while «Текущий браузер» does not. Compare with the app typeface.
    await tester.runAsync(() async {
      await (FontLoader('Roboto')
            ..addFont(rootBundle.load('fonts/Roboto/Roboto-Regular.ttf'))
            ..addFont(rootBundle.load('fonts/Roboto/Roboto-Bold.ttf')))
          .load();
    });
    await tester.pumpWidget(ProviderScope(
      overrides: [
        v2SessionProvider.overrideWith(_LocalSession.new),
        v2SyncProvider.overrideWithValue(null),
        v2ProfileProvider.overrideWith((_) async => V2ProfileView(
            account: 'alice',
            rootFingerprint: 'ab' * 32,
            genesisDigest: 'cd' * 32,
            revision: 3,
            leaseExpiresAt: 1800000000000,
            deviceCount: 1,
            sessionId: 'primary')),
        v2PublicSessionProvider.overrideWith((_) async => {'handle': 'alice'}),
      ],
      child:
          MaterialApp(theme: buildShadeTheme(), home: const V2SettingsScreen()),
    ));
    await tester.pumpAndSettle();
    final labels = [
      'Настройки',
      'Светлая тема',
      '@alice',
      'Это устройство',
      'Код безопасности'
    ];
    final nativeOffsets = {
      for (final label in labels) label: tester.getTopLeft(find.text(label))
    };
    final nativeSubtitleHeight =
        tester.getSize(find.text('Основное устройство')).height;
    expect(find.text('cd' * 32), findsNothing);
    await tester.tap(find.text('Код безопасности'));
    await tester.pumpAndSettle();
    expect(find.text('cd' * 32), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    final calls = <String>[];
    final controller = AlphaController((action, data) async {
      calls.add(action);
      return switch (action) {
        'feed.profile' => {'bio': 'Привет'},
        'feed.list' => {'posts': []},
        'stickers.load' => {'revision': 0, 'inventory': [], 'wall': []},
        _ => null,
      };
    });
    controller.apply({
      'account': 'alice',
      'platform': 'ios',
      'profile': {'handle': 'alice'},
      'connected': true,
      'key': {'seed': 'ab' * 32, 'digest': 'cd' * 32},
    });
    addTearDown(controller.dispose);
    final original = debugDefaultTargetPlatformOverride;
    try {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      await tester.pumpWidget(ShadeAlphaApp(controller: controller));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Профиль'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Настройки'));
      await tester.pumpAndSettle();
    } finally {
      debugDefaultTargetPlatformOverride = original;
    }
    expect(tester.getSize(find.text('Текущий браузер')).height,
        closeTo(nativeSubtitleHeight, 1));
    for (final label in labels) {
      final web = tester.getTopLeft(find.text(label));
      expect(web.dx, closeTo(nativeOffsets[label]!.dx, 1), reason: label);
      expect(web.dy, closeTo(nativeOffsets[label]!.dy, 1), reason: label);
    }
    await tester.tap(find.text('Код безопасности'));
    await tester.pumpAndSettle();
    expect(calls.where((op) => op == 'identity'), hasLength(1));
    expect(tester.takeException(), isNull);
  });
}
