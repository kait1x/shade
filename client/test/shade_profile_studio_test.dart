import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shade/core/database/database_service.dart';
import 'package:shade/core/services/device_v2/repository.dart';
import 'package:shade/core/theme/shade_theme.dart';
import 'package:shade/core/widgets/avatar_view.dart';
import 'package:shade/core/widgets/shade_avatar_frame_picker.dart';
import 'package:shade/features/profile/presentation/shade_social_profile.dart';
import 'package:shade/features/v2/presentation/v2_profile_screen.dart';
import 'package:shade/features/v2/presentation/v2_providers.dart';
import 'package:shade/features/v2/presentation/v2_social.dart';
import 'package:shade/features/web/presentation/alpha_app.dart';
import 'package:shade/features/web/presentation/alpha_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Repo extends Fake implements V2ChatRepository {}

class _Database extends Fake implements DatabaseService {}

// Keep the real V2Social.avatar encoder: assert its HTTP body, not just
// the selected enum. PWA assertions stop at the Flutter → JS bridge.
class _ProfileFixture extends V2Social {
  _ProfileFixture() : super(_Repo(), _Database());

  final writes = <(String, Map<String, dynamic>)>[];
  final identity = <String, dynamic>{
    'displayName': 'Кайтикс',
    'handle': 'kait1x',
    'frame': 'none',
    'revision': 7,
  };

  @override
  Future<PublicProfile> profile(String name) async =>
      PublicProfile(identity, name);

  @override
  Future<Map<String, dynamic>> request(String method, String path,
      [Object? body]) async {
    writes.add(('$method $path', body as Map<String, dynamic>));
    identity.addAll({...body, 'revision': (identity['revision'] as int) + 1});
    return identity;
  }

  @override
  Future<Object?> feed(String operation, Map<String, dynamic> body) async {
    if (operation.endsWith('.save')) writes.add((operation, body));
    return switch (operation) {
      'feed.profile' => {'bio': 'Привет из Shade', 'revision': 3},
      'feed.list' => {'posts': []},
      _ => null,
    };
  }

  Widget app(bool web) {
    if (web) {
      late final AlphaController controller;
      void refresh() => controller.apply({
            'account': 'kait1x',
            'profile': {...identity},
            'connected': true,
          });
      controller = AlphaController((action, data) async {
        if (action == 'profile.save') {
          identity.addAll({...data, 'revision': 8});
          refresh();
        }
        return feed(action, data);
      });
      addTearDown(controller.dispose);
      refresh();
      return ShadeAlphaApp(controller: controller);
    }
    return ProviderScope(
      overrides: [
        v2SocialProvider.overrideWithValue(this),
        v2PublicSessionProvider.overrideWith((_) async => {'handle': 'kait1x'}),
        v2ProfileProvider.overrideWith((_) async => V2ProfileView(
            account: 'kait1x',
            rootFingerprint: 'ab' * 32,
            genesisDigest: 'cd' * 32,
            revision: 1,
            leaseExpiresAt: 1800000000000,
            deviceCount: 1,
            sessionId: 'primary')),
      ],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildShadeTheme(),
        home: const V2ProfileScreen(),
      ),
    );
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  setUpAll(() async {
    // Use the shipped Cyrillic font for the narrow-screen fit checks.
    await (FontLoader('Roboto')
          ..addFont(rootBundle.load('fonts/Roboto/Roboto-Regular.ttf'))
          ..addFont(rootBundle.load('fonts/Roboto/Roboto-Bold.ttf')))
        .load();
  });

  testWidgets(
      'native frame saves await the latest revision, even before a rebuild',
      (tester) async {
    final fixture = _ProfileFixture();
    await tester.pumpWidget(fixture.app(false));
    await tester.pumpAndSettle();
    final owner =
        tester.widget<ShadeSocialProfile>(find.byType(ShadeSocialProfile));
    // Keep the original callback. The profile below the editor has not
    // rebuilt between these two saves, but the cached revision is stale.
    await owner.saveFrame!(AvatarFrame.mercuryFang);
    await owner.saveFrame!(AvatarFrame.none);
    expect(fixture.writes.map((entry) => entry.$1),
        ['PUT /profile/avatar', 'PUT /profile/avatar']);
    expect(fixture.writes.map((entry) => entry.$2), [
      {'frame': 'mercuryFang', 'revision': 7},
      {'frame': 'none', 'revision': 8},
    ]);
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final web in [false, true]) {
    for (final compact in [true, false]) {
      final size = compact ? const Size(360, 640) : const Size(390, 844);
      testWidgets(
          '${web ? "PWA" : "native"} studio at $size: frame-only save '
          'keeps live bio draft, reduced motion: $compact', (tester) async {
        final view = tester.view;
        view.devicePixelRatio = 1;
        view.physicalSize = size;
        view.padding = const FakeViewPadding(top: 24, bottom: 14);
        view.viewPadding = view.padding;
        addTearDown(view.reset);
        final platform = tester.platformDispatcher;
        platform.accessibilityFeaturesTestValue =
            FakeAccessibilityFeatures(disableAnimations: compact);
        addTearDown(platform.clearAccessibilityFeaturesTestValue);
        platform.textScaleFactorTestValue = compact ? 1.2 : 1;
        addTearDown(platform.clearTextScaleFactorTestValue);
        final fixture = _ProfileFixture();
        await tester.pumpWidget(fixture.app(web));
        await tester.pumpAndSettle();
        if (web) {
          await tester.tap(find.text('Профиль'));
          await tester.pumpAndSettle();
        }
        final open = find.text('Редактировать профиль');
        await tester.ensureVisible(open);
        await tester.tap(open);
        await tester.pumpAndSettle();

        Finder editor(String target) =>
            find.byKey(Key('shade-profile-editor-$target'));
        final strip = editor('sections');
        final horizontal = find.descendant(
          of: strip,
          matching: find.byWidgetPredicate((widget) =>
              widget is Scrollable &&
              axisDirectionToAxis(widget.axisDirection) == Axis.horizontal),
        );
        expect(horizontal, findsOneWidget);
        final bio = editor('bio');
        final frames = editor('frames');
        final field = find.byKey(const Key('shade-profile-bio-field'));
        await tester.ensureVisible(bio);
        await tester.tap(bio);
        await tester.pumpAndSettle();
        const draft = 'Делаю Shade';
        await tester.enterText(field, draft);
        view.viewInsets = const FakeViewPadding(bottom: 260);
        await tester.pumpAndSettle();
        expect(tester.testTextInput.isVisible, isTrue);
        expect(tester.getCenter(field).dy, lessThan(size.height - 260));
        expect(tester.widget<Text>(editor('preview-bio')).data, draft);

        // A single tap while typing opens the actual catalog, not a second CTA.
        expect(frames.hitTestable(), findsOneWidget);
        await tester.tap(frames);
        await tester.pump();
        expect(tester.testTextInput.isVisible, isFalse);
        view.resetViewInsets();
        if (compact) {
          await tester.pump();
          expect(field, findsNothing);
          expect(find.byType(ShadeAvatarFramePicker), findsOneWidget);
        }
        await tester.pumpAndSettle();
        final picker = find.byType(ShadeAvatarFramePicker);
        expect(picker, findsOneWidget);
        expect(strip, findsOneWidget);
        expect(find.text('Выбрать рамку'), findsNothing);
        final choice = find.text('Mercury Fang').hitTestable();
        expect(choice, findsOneWidget);
        AvatarFrame preview() => tester
            .widget<AvatarFrameDecoration>(
              find.descendant(
                of: editor('preview-avatar'),
                matching: find.byType(AvatarFrameDecoration),
              ),
            )
            .frame;
        expect(preview(), AvatarFrame.none);
        await tester.tap(choice);
        await tester.pumpAndSettle();
        expect(preview(), AvatarFrame.mercuryFang);
        expect(fixture.writes, isEmpty);
        await tester.tap(bio);
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(field).controller!.text, draft);
        await tester.tap(frames);
        await tester.pumpAndSettle();
        expect(preview(), AvatarFrame.mercuryFang);
        expect(fixture.writes, isEmpty);

        await tester.tap(editor('save'));
        await tester.pumpAndSettle();
        expect(fixture.writes.single.$1,
            web ? 'profile.save' : 'PUT /profile/avatar');
        expect(fixture.writes.single.$2, {
          'frame': 'mercuryFang',
          if (!web) 'revision': 7,
        });
        expect(picker, findsOneWidget);
        expect(preview(), AvatarFrame.mercuryFang);
        await tester.tap(bio);
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(field).controller!.text, draft);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('Отменить изменения?'), findsOneWidget);
        await tester.tap(find.text('Не сохранять'));
        await tester.pumpAndSettle();
        expect(strip, findsNothing);
        expect(fixture.writes, hasLength(1));
        expect(find.text('Привет из Shade'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }
}
