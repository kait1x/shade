import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shade/features/chats/presentation/widgets/message_input.dart';
import 'package:shade/features/chats/presentation/widgets/native_chat_media.dart';
import 'package:shade/features/chats/presentation/widgets/native_voice_composer.dart';

void main() {
  const permissions = MethodChannel('flutter.baseflow.com/permissions/methods');
  const media = MethodChannel('com.shade.app/chat_media');
  final clip = Uint8List(500);
  final calls = <String>[];
  final sent = <Uint8List>[];
  final failures = <Object>[];
  Completer<void>? startGate;
  Completer<void>? finishGate;
  Completer<void>? permissionGate;

  Future<void> mount(WidgetTester tester, {bool enabled = true}) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: NativeVoiceComposer(
              enabled: enabled,
              send: (bytes) async {
                if (failures.isNotEmpty) throw failures.removeAt(0);
                sent.add(bytes);
              },
              builder: (manual, decorate, panel) => MessageInput(
                onSend: (_) {},
                onImageSelected: (_) {},
                onVoiceRecord: manual,
                voiceButtonBuilder: decorate,
                voiceRecordingPanel: panel,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Future<TestGesture> hold(
    WidgetTester tester, {
    bool letCaptureStart = true,
  }) async {
    final pointer = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('voice-hold'))),
    );
    await tester.pump(const Duration(milliseconds: 260));
    await tester.pump();
    if (letCaptureStart) await tester.pump(const Duration(milliseconds: 300));
    return pointer;
  }

  setUp(() {
    calls.clear();
    sent.clear();
    failures.clear();
    startGate = null;
    finishGate = null;
    permissionGate = null;
    final binding = TestWidgetsFlutterBinding.ensureInitialized();
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final messenger = binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(permissions, (call) async {
      await permissionGate?.future;
      return {for (final permission in call.arguments as List) permission: 1};
    });
    messenger.setMockMethodCallHandler(media, (call) async {
      calls.add(call.method);
      if (call.method == 'voice.start') await startGate?.future;
      if (call.method == 'voice.finish') {
        await finishGate?.future;
        return clip;
      }
      return null;
    });
  });
  tearDown(() {
    final messenger =
        TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(permissions, null);
    messenger.setMockMethodCallHandler(media, null);
  });

  testWidgets('hold and release uses existing native voice attachment route', (
    tester,
  ) async {
    await mount(tester);
    final pointer = await hold(tester);
    expect(calls, ['voice.start']);
    expect(find.text('Влево — отмена'), findsOneWidget);
    expect(find.byTooltip('Прикрепить фото'), findsNothing);
    expect(find.byTooltip('Голосовое сообщение'), findsNothing);
    expect(find.byKey(const Key('voice-lock-guide')), findsOneWidget);
    expect(find.textContaining(RegExp(r'^0:\d\d,\d$')), findsOneWidget);
    await pointer.up();
    await tester.pumpAndSettle();
    expect(calls, ['voice.start', 'voice.finish']);
    expect(sent.single, orderedEquals(clip));
  });

  testWidgets('slide left cancels and release never sends', (tester) async {
    await mount(tester);
    final pointer = await hold(tester);
    await pointer.moveBy(const Offset(-100, 0));
    await tester.pump();
    await pointer.up();
    await tester.pumpAndSettle();
    expect(calls, ['voice.start', 'voice.cancel']);
    expect(sent, isEmpty);
  });

  testWidgets('slide up locks; stop previews and explicit send sends once', (
    tester,
  ) async {
    await mount(tester);
    final pointer = await hold(tester);
    await pointer.moveBy(const Offset(0, -80));
    await pointer.up();
    await tester.pump();
    expect(calls, ['voice.start']);
    expect(find.text('Отмена'), findsOneWidget);
    expect(find.byKey(const Key('voice-lock-guide')), findsNothing);
    await tester.tap(find.byTooltip('Остановить и прослушать'));
    await tester.pumpAndSettle();
    expect(find.byType(NativeVoicePlayer), findsOneWidget);
    expect(sent, isEmpty);
    await tester.tap(find.byTooltip('Отправить голосовое'));
    await tester.pumpAndSettle();
    expect(sent.single, orderedEquals(clip));
    expect(calls.where((method) => method == 'voice.finish'), hasLength(1));
  });

  testWidgets(
    'narrow screen: lock, preview and discard stay usable above system gestures',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      tester.view.padding = const FakeViewPadding(bottom: 28);
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(() {
        tester.view.reset();
        tester.platformDispatcher.clearTextScaleFactorTestValue();
      });
      await mount(tester);
      final pointer = await hold(tester);
      final timer = find.byKey(const Key('voice-record-clock'));
      final mic = find.byKey(const Key('voice-record-mic'));
      expect(tester.getCenter(timer).dy, closeTo(tester.getCenter(mic).dy, 1));
      expect(tester.getBottomLeft(mic).dy, lessThanOrEqualTo(612));
      await pointer.moveBy(const Offset(0, -80));
      await pointer.up();
      await tester.pump();
      expect(find.byTooltip('Прикрепить фото'), findsNothing);
      final stop = find.byTooltip('Остановить и прослушать');
      final send = find.byTooltip('Отправить голосовое');
      expect(
        tester.getBottomLeft(stop).dy,
        lessThan(tester.getTopLeft(send).dy),
      );
      expect(tester.getCenter(timer).dy, closeTo(tester.getCenter(send).dy, 1));
      expect(tester.getSize(send).shortestSide, greaterThanOrEqualTo(48));
      await tester.tap(stop);
      await tester.pumpAndSettle();
      expect(find.byType(NativeVoicePlayer), findsOneWidget);
      expect(find.byTooltip('Воспроизвести').hitTestable(), findsOneWidget);
      expect(send.hitTestable(), findsOneWidget);
      await tester.tap(find.byTooltip('Удалить запись'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Прикрепить фото'), findsOneWidget);
      expect(find.byTooltip('Голосовое сообщение'), findsOneWidget);
      expect(sent, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('lock and tap Cancel discards without finalizing', (
    tester,
  ) async {
    await mount(tester);
    final pointer = await hold(tester);
    await pointer.moveBy(const Offset(0, -80));
    await pointer.up();
    await tester.pump();
    await tester.tap(find.text('Отмена'));
    await tester.pumpAndSettle();
    expect(calls, ['voice.start', 'voice.cancel']);
    expect(sent, isEmpty);
  });

  testWidgets('release while awaiting permission never starts the recorder', (
    tester,
  ) async {
    permissionGate = Completer<void>();
    await mount(tester);
    final pointer = await hold(tester, letCaptureStart: false);
    await pointer.up();
    permissionGate!.complete();
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
    expect(sent, isEmpty);
  });

  testWidgets('release during native startup cancels once even after reply', (
    tester,
  ) async {
    startGate = Completer<void>();
    await mount(tester);
    final pointer = await hold(tester, letCaptureStart: false);
    expect(calls, ['voice.start']);
    await pointer.up();
    await tester.pump();
    expect(calls, ['voice.start', 'voice.cancel']);
    startGate!.complete();
    await tester.pumpAndSettle();
    expect(calls, ['voice.start', 'voice.cancel']);
    expect(sent, isEmpty);
  });

  testWidgets('background releases a locked recorder without a send', (
    tester,
  ) async {
    await mount(tester);
    final pointer = await hold(tester);
    await pointer.moveBy(const Offset(0, -80));
    await pointer.up();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pumpAndSettle();
    expect(calls, ['voice.start', 'voice.cancel']);
    expect(sent, isEmpty);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });

  testWidgets('leaving during finish discards the late recording result', (
    tester,
  ) async {
    finishGate = Completer<void>();
    await mount(tester);
    final pointer = await hold(tester);
    await pointer.up();
    await tester.pump();
    expect(calls, ['voice.start', 'voice.finish']);
    await mount(tester, enabled: false);
    expect(calls, ['voice.start', 'voice.finish', 'voice.cancel']);
    finishGate!.complete();
    await tester.pumpAndSettle();
    expect(sent, isEmpty);
  });

  testWidgets('failed send retains the voice preview for a retry', (
    tester,
  ) async {
    failures.add(StateError('offline'));
    await mount(tester);
    final pointer = await hold(tester);
    await pointer.up();
    await tester.pumpAndSettle();
    expect(find.byType(NativeVoicePlayer), findsOneWidget);
    expect(sent, isEmpty);
    expect(find.text('Не отправилось. Можно повторить'), findsOneWidget);
    final retry = find.byTooltip('Отправить голосовое').hitTestable();
    expect(retry, findsOneWidget, reason: 'Retry must not be obscured');
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(sent, hasLength(1));
    expect(sent.single, orderedEquals(clip));
    expect(find.text('Не отправилось. Можно повторить'), findsNothing);
    expect(calls.where((method) => method == 'voice.finish'), hasLength(1));
  });
}
