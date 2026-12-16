import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shade/features/web/presentation/alpha_controller.dart';

void main() {
  test('owner preview and frame tiles share bytes, including an empty photo',
      () async {
    final requests = <Completer<Object?>>[];
    final controller = AlphaController((action, data) async {
      if (action != 'profile.avatar') return null;
      final request = Completer<Object?>();
      requests.add(request);
      return request.future;
    });
    addTearDown(controller.dispose);
    controller.apply({'account': 'alice'});
    final tiles = List.generate(6, (_) => controller.avatarImage('a'));
    expect(requests, hasLength(1));
    requests.single.complete({'image': base64Encode([1, 2, 3])});
    final bytes = await Future.wait(tiles);
    expect(bytes.first, [1, 2, 3]);
    expect(bytes.every((image) => identical(image, bytes.first)), isTrue);

    final empty = controller.avatarImage('b');
    requests.last.complete({'image': null});
    expect(await empty, isNull);
    expect(await controller.avatarImage('b'), isNull);
    expect(requests, hasLength(2));
  });

  test('failed reads retry; old account completions cannot poison a preview',
      () async {
    final oldPhoto = Completer<Object?>();
    var reads = 0;
    final controller = AlphaController((action, data) async {
      if (action != 'profile.avatar') return null;
      reads++;
      if (reads == 1) return oldPhoto.future;
      if (reads == 2) throw StateError('offline');
      return {'image': base64Encode([2])};
    });
    addTearDown(controller.dispose);
    controller.apply({'account': 'alice'});
    final pending = controller.avatarImage('digest');
    controller.apply({'account': 'bob'});
    await expectLater(controller.avatarImage('digest'), throwsStateError);
    expect(await controller.avatarImage('digest'), [2]);
    oldPhoto.complete({'image': base64Encode([1])});
    expect(await pending, isNull);
    expect(await controller.avatarImage('digest'), [2]);
    expect(reads, 3);
  });
}
