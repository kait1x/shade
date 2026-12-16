import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shade/core/widgets/avatar_frame.dart';
import 'package:shade/features/web/presentation/alpha_avatar_editor.dart';

void main() {
  testWidgets('frames entry opens at the catalog and saves only the selection',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final saves = <(AvatarFrame, bool)>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<bool>(
              builder: (_) => AlphaAvatarEditor(
                initialImage: null,
                initialName: 'Кайтикс',
                initialFrame: AvatarFrame.none,
                initialFocusFrames: true,
                save: ({required frame, required replaceImage, image}) async {
                  saves.add((frame, replaceImage));
                  expect(image, isNull);
                },
              ),
            )),
            child: const Text('Открыть рамки'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('Открыть рамки'));
    await tester.pumpAndSettle();
    final frame = find.text('Mercury Fang').hitTestable();
    expect(frame, findsOneWidget);
    expect(saves, isEmpty);
    await tester.tap(frame);
    await tester.pumpAndSettle();
    expect(saves, isEmpty);
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    expect(saves, [(AvatarFrame.mercuryFang, false)]);
    expect(find.text('Открыть рамки'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
