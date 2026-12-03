import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shade/features/chats/presentation/widgets/message_bubble.dart';
import 'package:shade/features/web/presentation/alpha_app.dart';
import 'package:shade/features/web/presentation/alpha_controller.dart';

Map<String, dynamic> message(String ref, String from, String to, int time) =>
    {'ref': ref, 'from': from, 'to': to, 'createdAt': time, 'text': ref};

void main() {
  test(
      'status-only projections preserve indexed chat history and refresh read counts',
      () {
    final controller = AlphaController((_, __) async => null);
    addTearDown(controller.dispose);
    final data = {
      'account': 'alice',
      'messages': [
        message('later', 'bob', 'alice', 20),
        message('saved', 'alice', 'alice', 15),
        message('earlier', 'alice', 'bob', 10),
      ],
    };
    controller.apply(data);
    final chat = controller.conversation('bob');
    expect(chat.map((msg) => msg['ref']), ['earlier', 'later']);
    expect(controller.conversation('alice').single['ref'], 'saved');
    expect(controller.unread('bob'), 1);
    controller.apply({
      'account': 'alice',
      'messagesUnchanged': true,
      'readUntil': {'bob': 20}
    });
    expect(identical(controller.conversation('bob'), chat), isTrue);
    expect(controller.unread('bob'), 0);
    controller.apply({'account': 'alice', 'messages': []});
    expect(controller.conversation('bob'), isEmpty);
    controller.apply(data);
    controller.apply({'account': 'another', 'messagesUnchanged': true});
    expect(controller.messages, isEmpty);
  });

  testWidgets(
      'a photo is loaded only for a visible chat and reused on presence changes',
      (tester) async {
    final photo = Completer<String>();
    final bytes = File('web/favicon.png').readAsBytesSync();
    var loads = 0;
    final controller = AlphaController((action, body) async {
      if (action == 'message.photo') {
        expect(body['ref'], 'photo');
        loads++;
        return photo.future;
      }
      return null;
    });
    addTearDown(controller.dispose);
    final state = {
      'account': 'alice',
      'peers': [
        {'account': 'bob', 'pinned': true}
      ],
      'messages': [
        {
          ...message('photo', 'bob', 'alice', 20),
          'media': {'mime': 'image/png'}
        }
      ],
    };
    controller.apply(state);
    await tester.pumpWidget(ShadeAlphaApp(controller: controller));
    await tester.pump();
    expect(loads, 0);
    controller.apply({...state, 'selected': 'bob'});
    await tester.pumpAndSettle();
    expect(loads, 1);
    expect(find.text('Загрузка фото…'), findsOneWidget);
    photo.complete(base64Encode(bytes));
    await tester.pumpAndSettle();
    final finder = find.byType(MessageBubble);
    expect(tester.widget<MessageBubble>(finder).imageData, isA<Uint8List>());
    controller.apply({
      'account': 'alice',
      'selected': 'bob',
      'messagesUnchanged': true,
      'peers': state['peers'],
      'presence': {
        'bob': {'online': true}
      }
    });
    await tester.pumpAndSettle();
    expect(loads, 1);
    expect(tester.widget<MessageBubble>(finder).imageData, bytes);
  });
}
