import 'package:flutter_test/flutter_test.dart';
import 'package:shade/core/data/shade_drafts.dart';

void main() {
  test('failure keeps the draft; edits that return to the same text survive',
      () {
    final drafts = ShadeDrafts();
    addTearDown(drafts.dispose);
    drafts.write('bob', 'original');
    final rejected = drafts.beginSend('bob')!;
    expect(drafts.beginSend('bob'), isNull);
    drafts.endSend(rejected, accepted: false);
    expect(drafts.textFor('bob'), 'original');
    final accepted = drafts.beginSend('bob')!;
    drafts.write('bob', '');
    drafts.write('bob', 'original');
    drafts.endSend(accepted, accepted: true);
    expect(drafts.textFor('bob'), 'original');
    drafts.endSend(drafts.beginSend('bob')!, accepted: true);
    expect(drafts.textFor('bob'), isEmpty);
  });

  test('a late send cannot recreate a closed session draft', () {
    final drafts = ShadeDrafts();
    drafts.write('bob', 'private');
    final send = drafts.beginSend('bob')!;
    drafts.dispose();
    drafts.endSend(send, accepted: true);
    drafts.write('bob', 'stale');
    expect(drafts.textFor('bob'), isEmpty);
    expect(drafts.beginSend('bob'), isNull);
  });
}
