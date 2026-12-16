import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shade/core/theme/shade_theme.dart';
import 'package:shade/core/widgets/shade_coming_soon.dart';
import 'package:shade/core/widgets/shade_welcome.dart';

Widget _host(Widget page,
        {bool light = false, bool reduced = false, double scale = 1}) =>
    MaterialApp(
      theme: light ? buildShadeLightTheme() : buildShadeTheme(),
      home: Scaffold(
        body: MediaQuery(
          data: MediaQueryData(
            padding: const EdgeInsets.only(top: 28, bottom: 80),
            textScaler: TextScaler.linear(scale),
            disableAnimations: reduced,
          ),
          child: page,
        ),
      ),
    );

void main() {
  testWidgets('welcome matches the light theme and skips motion during sign-in',
      (tester) async {
    await tester.pumpWidget(_host(
        ShadeWelcomeLayout(
          fillScreen: true,
          card: (_) => const [
            ShadeGoogleButton(onPressed: null, progress: 'Подключаем…')
          ],
          footer: const [],
        ),
        light: true,
        reduced: true));
    expect(
        tester
            .widget<Text>(find.text('Свои люди.\nЛичные разговоры.'))
            .textAlign,
        TextAlign.center);
    expect(
        tester
            .widget<Text>(find.textContaining('Место для ваших'))
            .style
            ?.color,
        buildShadeLightTheme().colorScheme.onSurfaceVariant);
    expect(find.text('Подключаем…'), findsOneWidget);
    expect(tester.hasRunningAnimations, isFalse);
  });

  for (final (page, heading, subtitle) in const [
    (ShadeComingSoon.search(), 'Поиск', 'Глобальный поиск в разработке'),
    (ShadeComingSoon.events(), 'События', 'Социальные события в разработке'),
  ]) {
    testWidgets('$heading has a finite entrance and no fake controls',
        (tester) async {
      await tester.pumpWidget(_host(page));
      expect(find.text(heading), findsOneWidget);
      expect(find.text(subtitle), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      expect(find.byType(IconButton), findsNothing);
      final art = find.byKey(const Key('shade-discovery-art'));
      CustomPainter? painter() => tester.widget<CustomPaint>(art).painter;
      final initial = painter();
      await tester.pump(const Duration(milliseconds: 135));
      expect(painter(), isNot(same(initial)));
      await tester.pump(const Duration(milliseconds: 450));
      expect(tester.hasRunningAnimations, isFalse);
      final resting = painter();
      await tester.pump(const Duration(seconds: 5));
      expect(painter(), same(resting));
    });

    testWidgets('$heading fits a small, light, reduced-motion phone',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 480));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester
          .pumpWidget(_host(page, light: true, reduced: true, scale: 1.8));
      expect(tester.hasRunningAnimations, isFalse);
      expect(
          tester.getTopLeft(find.text(heading)).dy, greaterThanOrEqualTo(28));
      final caption = find.text(subtitle);
      final text = tester.widget<Text>(caption);
      expect(text.style?.color,
          buildShadeLightTheme().colorScheme.onSurfaceVariant);
      await tester.ensureVisible(caption);
      await tester.pumpAndSettle();
      expect(tester.getBottomRight(caption).dy, lessThanOrEqualTo(400.1));
      expect(tester.takeException(), isNull);
    });
  }
}
