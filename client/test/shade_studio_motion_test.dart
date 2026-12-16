import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shade/features/profile/presentation/shade_studio_motion.dart';

Widget _host(
  Widget child, {
  TextDirection direction = TextDirection.ltr,
  MediaQueryData media = const MediaQueryData(),
}) =>
    MediaQuery(
      data: media,
      child: Directionality(
        textDirection: direction,
        child: Center(child: child),
      ),
    );

void main() {
  for (final direction in TextDirection.values) {
    testWidgets('one active panel follows tab order in $direction',
        (tester) async {
      final focus = FocusNode();
      addTearDown(focus.dispose);
      Future<void> select(int index) => tester.pumpWidget(_host(
            ShadeStudioMotion.section(
              index: index,
              child: Focus(
                key: ValueKey(index),
                focusNode: index == 1 ? focus : null,
                child: Semantics(
                  container: true,
                  label: 'panel $index',
                  child: const SizedBox(width: 320, height: 48),
                ),
              ),
            ),
            direction: direction,
          ));
      double x(int index) => tester.getCenter(find.byKey(ValueKey(index))).dx;
      await select(0);
      final origin = x(0);
      final sign = direction == TextDirection.ltr ? 1 : -1;
      await select(1);
      expect(find.bySemanticsLabel('panel 0'), findsNothing);
      expect(find.bySemanticsLabel('panel 1'), findsOneWidget);
      expect(find.byKey(const ValueKey(0), skipOffstage: false), findsNothing);
      focus.requestFocus();
      await tester.pump(const Duration(milliseconds: 45));
      final displacement = (x(1) - origin) * sign;
      expect(displacement, inExclusiveRange(0, 10));
      // Typing or validating the same panel must not replay its entrance.
      await select(1);
      expect(focus.hasFocus, isTrue);
      expect((x(1) - origin) * sign, closeTo(displacement, .01));
      await select(0);
      expect(find.bySemanticsLabel('panel 1'), findsNothing);
      expect((x(0) - origin) * sign, lessThan(0));
      await tester.pump(const Duration(milliseconds: 240));
      expect(x(0), origin);
      expect(focus.hasFocus, isFalse);
    });
  }

  testWidgets('only frame changes scale the preview, not layout or crop',
      (tester) async {
    var builds = 0;
    const key = ValueKey('preview');
    final preview = Builder(builder: (_) {
      builds++;
      return const SizedBox.square(key: key, dimension: 152);
    });
    Future<void> select(String? frame, {bool crop = false}) =>
        tester.pumpWidget(_host(ShadeStudioMotion.frame(
          selection: frame,
          enabled: !crop,
          child: preview,
        )));
    final avatar = find.byKey(key);
    await select(null);
    final original = tester.getRect(avatar);
    await select('mercuryFang');
    expect(tester.getRect(avatar).width, lessThan(original.width));
    expect(tester.getSize(avatar), original.size);
    final before = builds;
    await tester.pump(const Duration(milliseconds: 60));
    expect(tester.getRect(avatar).center, original.center);
    await tester.pump(const Duration(milliseconds: 140));
    expect(tester.getRect(avatar), original);
    expect(builds, before);
    await select('mercuryFang');
    expect(tester.getRect(avatar), original);
    await select(null);
    expect(tester.getRect(avatar).width, lessThan(original.width));
    await select(null, crop: true);
    expect(tester.getRect(avatar), original);
    await select('lockCircuit', crop: true);
    expect(tester.getRect(avatar), original);
  });

  for (final media in const [
    MediaQueryData(disableAnimations: true),
    MediaQueryData(accessibleNavigation: true),
  ]) {
    testWidgets(
        'accessibility stops both transitions: '
        'disableAnimations=${media.disableAnimations}', (tester) async {
      const panel = ValueKey('panel');
      const avatar = ValueKey('avatar');
      Future<void> select(int index, {bool reduced = false}) =>
          tester.pumpWidget(_host(
            Column(mainAxisSize: MainAxisSize.min, children: [
              ShadeStudioMotion.section(
                index: index,
                child: const SizedBox(key: panel, width: 256, height: 60),
              ),
              ShadeStudioMotion.frame(
                selection: index,
                child: const SizedBox.square(key: avatar, dimension: 120),
              ),
            ]),
            media: reduced ? media : const MediaQueryData(),
          ));
      Rect rect(Key key) => tester.getRect(find.byKey(key));
      await select(0);
      final start = (rect(panel), rect(avatar));
      await select(1);
      expect(rect(panel), isNot(start.$1));
      expect(rect(avatar), isNot(start.$2));
      await select(1, reduced: true);
      expect((rect(panel), rect(avatar)), start);
      await select(2, reduced: true);
      expect((rect(panel), rect(avatar)), start);
      await select(2);
      expect((rect(panel), rect(avatar)), start);
      expect(tester.binding.transientCallbackCount, 0);
    });
  }
}
