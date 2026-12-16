import 'dart:async';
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
    final photo = img.encodePng(img.Image(width: 2, height: 2));
    final pending = Completer<Map<String, String>>();
    var requests = 0;
    final controller = AlphaController((action, payload) async {
      if (action == 'chat.connections') return null;
      expect(action, 'peer.avatar');
      expect(payload['account'], 'bob');
      requests++;
      return pending.future;
    });
    try {
      // The bridge uses apply(), which updates the indexed peer projection.
      controller.apply({
        'account': 'alice',
        'peers': [
          {'account': 'bob', 'avatarDigest': 'photo1', 'frame': 'razorRelay'},
        ],
      });
      await tester.pumpWidget(MaterialApp(
        home: Center(
          child: AccountAvatar(controller: controller, account: 'bob', size: 46),
        ),
      ));

      AvatarView avatar() => tester.widget<AvatarView>(find.byType(AvatarView));
      expect(requests, 1);
      expect(avatar().image, isNull);
      expect(avatar().frame, AvatarFrame.razorRelay);
      pending.complete({'image': base64Encode(photo)});
      await tester.pump();
      expect(avatar().image, orderedEquals(photo));
      expect(avatar().frame, AvatarFrame.razorRelay);
      expect(requests, 1);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
    }
  });
}
