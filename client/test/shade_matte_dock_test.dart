import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shade/core/theme/shade_theme.dart';
import 'package:shade/core/widgets/shade_tab_dock.dart';

void main() {
  testWidgets('Shade dock is one matte capsule with five working destinations',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.platformDispatcher.textScaleFactorTestValue = 1.8;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    var selected = 2;
    await tester.pumpWidget(MaterialApp(
      theme: buildShadeTheme(),
      home: StatefulBuilder(
        builder: (context, setState) => Scaffold(
          bottomNavigationBar: ShadeTabDock(
            selectedIndex: selected,
            onSelected: (index) => setState(() => selected = index),
          ),
        ),
      ),
    ));
    final dock = find.byType(ShadeTabDock);
    final within = (Finder child) => find.descendant(of: dock, matching: child);
    expect(within(find.byType(BackdropFilter)), findsOneWidget);
    final shape = tester.widget<ClipRRect>(within(find.byType(ClipRRect)));
    expect(shape.borderRadius.resolve(TextDirection.ltr).topLeft.x,
        greaterThanOrEqualTo(30));
    for (final box
        in tester.widgetList<DecoratedBox>(within(find.byType(DecoratedBox)))) {
      final decoration = box.decoration as BoxDecoration;
      expect(decoration.gradient, isNull);
    }
    final pill = tester
        .widget<DecoratedBox>(find.byKey(const ValueKey('shade-dock-pill')));
    expect((pill.decoration as BoxDecoration).border, isNull);
    expect(pill.child, isNull);
    const labels = ['Лента', 'Поиск', 'Чаты', 'События', 'Профиль'];
    for (var index = 0; index < labels.length; index++) {
      final label = within(find.text(labels[index]));
      expect(label.hitTestable(), findsOneWidget);
      await tester.tap(label);
      await tester.pumpAndSettle();
      expect(selected, index);
    }
    expect(tester.takeException(), isNull);
  });
}
