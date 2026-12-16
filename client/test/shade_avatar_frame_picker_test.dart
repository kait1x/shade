import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'package:shade/core/widgets/avatar_frame.dart';
import 'package:shade/core/widgets/avatar_view.dart';
import 'package:shade/core/widgets/shade_avatar_frame_picker.dart';

import 'package:shade/features/web/presentation/alpha_avatar_editor.dart';
import 'package:shade/features/web/presentation/alpha_app.dart';
import 'package:shade/features/web/presentation/alpha_controller.dart';

void main() {
  testWidgets(
      'Y2K catalog hides legacy choices and selects a large-preview style',
      (tester) async {
    AvatarFrame current = AvatarFrame.silver;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 276,
            child: StatefulBuilder(
              builder: (context, setState) => ShadeAvatarFramePicker(
                selected: current,
                onSelected: (frame) => setState(() => current = frame),
                preview: (frame, size) => SizedBox.square(
                  key: ValueKey(frame),
                  dimension: size,
                ),
              ),
            ),
          ),
        ),
      ),
    ));
    expect(find.text('Y2K'), findsOneWidget);
    expect(find.text('Silver'), findsNothing);
    expect(find.text('Graphite'), findsNothing);
    expect(find.text('Без рамки'), findsOneWidget);
    expect(find.text('Razor Relay'), findsOneWidget);
    expect(tester.getSize(find.byKey(const ValueKey(AvatarFrame.lockCircuit))),
        const Size.square(52));
    await tester.tap(find.text('Lock Circuit'));
    await tester.pumpAndSettle();
    expect(current, AvatarFrame.lockCircuit);
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
      'PWA editor sends the chosen Y2K frame without replacing the photo',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    AvatarFrame? saved;
    bool? replaced;
    await tester.pumpWidget(MaterialApp(
      home: const Scaffold(body: Text('Профиль')),
      initialRoute: '/avatar',
      routes: {
        '/avatar': (context) => AlphaAvatarEditor(
              initialImage: null,
              initialName: 'Кайтикс',
              initialFrame: AvatarFrame.none,
              save: ({
                required AvatarFrame frame,
                required bool replaceImage,
                Uint8List? image,
              }) async {
                saved = frame;
                replaced = replaceImage;
              },
            ),
      },
    ));
    await tester.ensureVisible(find.text('Razor Relay'));
    await tester.tap(find.text('Razor Relay'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Сохранить'));
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    expect(saved, AvatarFrame.razorRelay);
    expect(replaced, false);
    expect(find.text('Профиль'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('PWA peers keep the frame after the real photo loads',
      (tester) async {
    final photo = base64Encode(img.encodePng(img.Image(width: 2, height: 2)));
    final controller = AlphaController((action, payload) async {
      expect(action, 'peer.avatar');
      expect(payload['account'], 'bob');
      return {'image': photo};
    })
      ..data = {
        'account': 'alice',
        'peers': [
          {'account': 'bob', 'avatarDigest': 'photo1', 'frame': 'razorRelay'},
        ],
      };
    addTearDown(controller.dispose);
    await tester.pumpWidget(MaterialApp(
      home: Center(
        child: AccountAvatar(controller: controller, account: 'bob', size: 46),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final avatar = tester.widget<AvatarView>(find.byType(AvatarView));
    expect(avatar.image, isNotNull);
    expect(avatar.frame, AvatarFrame.razorRelay);
  });
}
