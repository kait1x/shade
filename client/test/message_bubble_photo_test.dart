import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:shade/features/chats/presentation/widgets/message_bubble.dart';

Uint8List photoBytes(int width, int height) =>
    Uint8List.fromList(img.encodeJpg(img.Image(width: width, height: height)));

MessageBubble photoBubble(Uint8List bytes) => MessageBubble(
    text: '',
    timestamp: DateTime(2026, 12, 3),
    isMine: false,
    isImage: true,
    imageData: bytes);

Future<void> loadPhotos(WidgetTester tester, Finder finder) async {
  await tester.runAsync(() async {
    for (final element in finder.evaluate()) {
      await precacheImage((element.widget as Image).image, element);
    }
  });
  await tester.pumpAndSettle();
}

void main() {
  final outgoingBubble = find.byWidgetPredicate((widget) =>
      widget is DecoratedBox &&
      widget.decoration is BoxDecoration &&
      (widget.decoration as BoxDecoration).color == const Color(0xFFE8E8EA));

  testWidgets(
      'menu anchor matches the decorated bubble and supports right-click',
      (tester) async {
    final anchors = <Rect>[];
    var legacyCalls = 0;
    await tester.pumpWidget(MaterialApp(
        builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: child!),
        home: Scaffold(
            body: MessageBubble(
                text: 'A short message',
                timestamp: DateTime(2026, 12, 3),
                isMine: true,
                isEncrypted: true,
                onLongPress: () => legacyCalls++,
                onContextMenu: anchors.add))));
    final expected = tester.getRect(outgoingBubble);

    await tester.longPress(find.text('A short message'));
    await tester.tap(find.text('A short message'),
        buttons: kSecondaryMouseButton, kind: PointerDeviceKind.mouse);

    expect(anchors, [expected, expected]);
    expect(legacyCalls, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('reaction changes keep the message surface stable',
      (tester) async {
    final mine = ValueNotifier<String?>(null);
    final peer = ValueNotifier<String?>(null);
    addTearDown(mine.dispose);
    addTearDown(peer.dispose);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Column(children: [
      ListenableBuilder(
          listenable: Listenable.merge([mine, peer]),
          builder: (_, __) => MessageBubble(
              text: 'A short message',
              timestamp: DateTime(2026, 12, 3),
              isMine: true,
              isEncrypted: true,
              myReaction: mine.value,
              peerReaction: peer.value)),
      const Text('Next message')
    ]))));
    final initialBubble = tester.getRect(outgoingBubble);
    final next = find.text('Next message');
    final initialNext = tester.getTopLeft(next).dy;

    mine.value = '👍';
    await tester.pump();
    expect(tester.getRect(outgoingBubble), initialBubble);
    expect(tester.getTopLeft(next).dy, initialNext);
    await tester.pumpAndSettle();
    final withReaction = tester.getTopLeft(next).dy;
    expect(withReaction, greaterThan(initialNext));
    expect(find.text('👍'), findsOneWidget);

    peer.value = '👍';
    await tester.pumpAndSettle();
    expect(find.text('👍 2'), findsOneWidget);
    expect(tester.getRect(outgoingBubble), initialBubble);
    expect(tester.getTopLeft(next).dy, withReaction);

    mine.value = null;
    peer.value = null;
    await tester.pumpAndSettle();
    expect(tester.getRect(outgoingBubble), initialBubble);
    expect(tester.getTopLeft(next).dy, initialNext);
    expect(tester.takeException(), isNull);
  });

  testWidgets('photo slot stays fixed and status sits over the frame',
      (tester) async {
    final bytes = photoBytes(900, 600);
    Future<void> pump(Uint8List? data) => tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: MessageBubble(
                  text: '',
                  timestamp: DateTime(2026, 12, 3, 10, 30),
                  isMine: true,
                  isImage: true,
                  imageLoading: data == null,
                  photoRatio: 1.5,
                  imageData: data,
                  status: 'read')),
        ));
    final slot = find.byKey(const ValueKey('photo-slot'));
    final plate = find.byKey(const ValueKey('photo-metadata'));

    await pump(null);
    final reserved = tester.getSize(slot);
    expect(find.byIcon(Icons.image_outlined), findsOneWidget);
    await pump(bytes);
    expect(tester.getSize(slot), reserved);
    await loadPhotos(tester, find.byType(Image));
    expect(tester.getSize(slot), reserved);
    final frame = tester.getRect(find.byType(RawImage));
    expect(frame.contains(tester.getRect(plate).center), isTrue);
    expect(find.descendant(of: plate, matching: find.text('10:30')),
        findsOneWidget);
    expect(
        find.descendant(
            of: plate, matching: find.byIcon(Icons.done_all_rounded)),
        findsOneWidget);
    expect(find.text('10:30'), findsOneWidget);
    expect(outgoingBubble, findsNothing);
  });

  testWidgets('wide and tall photos fit a narrow pane without cropping',
      (tester) async {
    final wide = photoBytes(1600, 400);
    final tall = photoBytes(400, 1600);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Center(
                child: SizedBox(
                    width: 240,
                    child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [photoBubble(wide), photoBubble(tall)]))))));

    final images = find.byType(Image);
    await loadPhotos(tester, images);
    for (final (index, ratio) in [(0, 4.0), (1, .25)]) {
      final finder = images.at(index);
      expect(tester.widget<Image>(finder).fit, BoxFit.contain);
      final size = tester.getSize(finder);
      expect(size.aspectRatio, closeTo(ratio, .025));
      final slot = find.byKey(const ValueKey('photo-slot')).at(index);
      expect(tester.getSize(slot).aspectRatio, closeTo(ratio, .025));
      expect(size.width, lessThanOrEqualTo(240));
      expect(size.height, lessThanOrEqualTo(460));
      final raster = tester
          .widget<RawImage>(
              find.descendant(of: finder, matching: find.byType(RawImage)))
          .image!;
      expect(raster.width, lessThan(1600));
      expect(raster.height, lessThan(1600));
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'duplicate photo data has distinct Hero tags and opens full screen',
      (tester) async {
    final bytes = photoBytes(640, 320);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body:
                ListView(children: [photoBubble(bytes), photoBubble(bytes)]))));

    final images = find.byType(Image);
    await loadPhotos(tester, images);
    final heroes = tester.widgetList<Hero>(find.byType(Hero)).toList();
    expect(heroes[0].tag, isNot(heroes[1].tag));

    await tester.tap(images.first);
    await tester.pump();
    await loadPhotos(tester, find.byType(Image));
    final viewer = find.byType(InteractiveViewer);
    final hero = find.descendant(of: viewer, matching: find.byType(Hero));
    expect(tester.getSize(hero).aspectRatio, closeTo(2, .02));
    expect(find.byTooltip('Сохранить фото'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byTooltip('Закрыть фото'));
    await tester.pumpAndSettle();
    expect(viewer, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('corrupt photo shows an error without opening a viewer',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: photoBubble(Uint8List.fromList([1, 2, 3])))));
    final image = find.byType(Image);
    await tester.runAsync(() => precacheImage(
        tester.widget<Image>(image).image, tester.element(image),
        onError: (_, __) {}));
    await tester.pumpAndSettle();

    final error = find.byIcon(Icons.broken_image_outlined);
    expect(error, findsOneWidget);
    await tester.tap(error, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(find.byType(InteractiveViewer), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
