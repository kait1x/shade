import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shade/core/widgets/shade_motion.dart';

void main() {
  testWidgets('a screen arrives once without remounting its input',
      (tester) async {
    Future<void> render(int tab, {bool reduced = false}) =>
        tester.pumpWidget(MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(disableAnimations: reduced),
            child: Scaffold(
              body: ShadeScreenEntrance(
                activation: tab,
                child: const TextField(),
              ),
            ),
          ),
        ));

    Offset offset() => tester
        .widget<SlideTransition>(find.descendant(
          of: find.byType(ShadeScreenEntrance),
          matching: find.byType(SlideTransition),
        ))
        .position
        .value;

    await render(2);
    expect(offset(), Offset.zero);
    await tester.enterText(find.byType(TextField), 'draft');
    await render(1);
    expect(offset().dy, greaterThan(0));
    await tester.pump(const Duration(milliseconds: 100));
    expect(offset().dy, inExclusiveRange(0, .018));
    final midpoint = offset();
    await render(1);
    expect(offset().dy, lessThanOrEqualTo(midpoint.dy));
    await tester.pump(const Duration(milliseconds: 250));
    expect(offset(), Offset.zero);
    expect(find.text('draft'), findsOneWidget);

    await render(3);
    expect(offset().dy, greaterThan(0));
    await render(3, reduced: true);
    expect(offset(), Offset.zero);
    await render(4, reduced: true);
    expect(offset(), Offset.zero);
    expect(find.text('draft'), findsOneWidget);
  });

  testWidgets('overlay appears immediately with OS reduced motion',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: true),
        child: ShadeScreenEntrance(
          activation: 'settings',
          openOnMount: true,
          lateral: true,
          child: Text('Настройки'),
        ),
      ),
    ));
    final slide = tester.widget<SlideTransition>(find.descendant(
      of: find.byType(ShadeScreenEntrance),
      matching: find.byType(SlideTransition),
    ));
    expect(slide.position.value, Offset.zero);
  });
}
