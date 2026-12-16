import 'dart:ui' as ui;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shade/core/widgets/avatar_frame.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('all and only the four intended chrome frame assets decode locally',
      () async {
    const ids = ['mercuryFang', 'lockCircuit', 'spectralOrbit', 'razorRelay'];
    expect(
        AvatarFrame.values.where((frame) => frame.isChrome).map((f) => f.name),
        ids);
    for (final id in ids) {
      final raw = await rootBundle.load('assets/avatar_frames/$id.webp');
      expect(raw.lengthInBytes, lessThan(220 * 1024));
      final codec = await ui.instantiateImageCodec(raw.buffer.asUint8List());
      final frame = await codec.getNextFrame();
      try {
        expect(frame.image.width, inInclusiveRange(128, 384));
        expect(frame.image.width, frame.image.height);
        final data = (await frame.image.toByteData())!;
        int alphaAt(int x, int y) =>
            data.getUint8(4 * (y * frame.image.width + x) + 3);
        expect(alphaAt(0, 0), 0);
        expect(alphaAt(frame.image.width - 1, frame.image.height - 1), 0);
      } finally {
        frame.image.dispose();
        codec.dispose();
      }
    }
  });
}
