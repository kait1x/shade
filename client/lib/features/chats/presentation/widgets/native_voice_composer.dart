import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'native_chat_media.dart';
import 'voice_hold_intent.dart';
import 'voice_recording_indicator.dart';

typedef VoiceMicDecorator = Widget Function(BuildContext, Widget fallback);

enum _Phase { idle, starting, recording, finishing, preview, sending }

/// Holds one recorder session. Message, reply and attachment state remain
/// with the surrounding conversation.
class NativeVoiceComposer extends StatefulWidget {
  const NativeVoiceComposer({
    super.key,
    required this.enabled,
    required this.send,
    required this.builder,
  });

  final bool enabled;
  final Future<void> Function(Uint8List) send;
  final Widget Function(
    VoidCallback openManual,
    VoiceMicDecorator decorateMic,
    Widget? panel,
  )
  builder;

  @override
  State<NativeVoiceComposer> createState() => _NativeVoiceComposerState();
}

class _NativeVoiceComposerState extends State<NativeVoiceComposer>
    with WidgetsBindingObserver {
  final _elapsed = Stopwatch();
  _Phase _phase = _Phase.idle;
  Timer? _timer;
  Timer? _minimum;
  Uint8List? _clip;
  bool _pressed = false;
  bool _locked = false;
  bool _nativeMayBeActive = false;
  bool _longEnough = false;
  bool _sendFailed = false;
  bool _foreground = true;
  bool _manualOpen = false;
  int _operation = 0;

  bool get _enabled =>
      widget.enabled &&
      _foreground &&
      (ModalRoute.of(context)?.isCurrent ?? true);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final state = WidgetsBinding.instance.lifecycleState;
    _foreground = state == null || state == AppLifecycleState.resumed;
  }

  @override
  void didUpdateWidget(covariant NativeVoiceComposer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabled && !widget.enabled) _abort(rebuild: false);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    // Permission prompts interrupt the gesture too. Require a fresh hold
    // instead of starting after the user returns from a system prompt.
    if (!_foreground && _phase != _Phase.idle) _abort();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _abort(rebuild: false);
    super.dispose();
  }

  bool _owns(int operation) => mounted && _enabled && _operation == operation;

  void _report(String error) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(error)));
    }
  }

  void _abort({bool rebuild = true}) {
    _operation++;
    _timer?.cancel();
    _minimum?.cancel();
    _elapsed.stop();
    // Calls are FIFO: cancel covers an already queued native start too.
    // Its late reply must not send another cancel into a later session.
    if (_nativeMayBeActive) unawaited(cancelNativeVoiceCapture());
    _nativeMayBeActive = false;
    _pressed = false;
    _locked = false;
    _longEnough = false;
    _clip = null;
    _sendFailed = false;
    _phase = _Phase.idle;
    if (rebuild && mounted) setState(() {});
  }

  Future<void> _openManual() async {
    if (!_enabled || _phase != _Phase.idle || _manualOpen) return;
    _manualOpen = true;
    try {
      await recordChatVoice(context, widget.send);
    } finally {
      _manualOpen = false;
    }
  }

  Future<void> _start() async {
    if (!_enabled || _phase != _Phase.idle || _manualOpen) return;
    final operation = ++_operation;
    _pressed = true;
    _locked = false;
    _longEnough = false;
    _elapsed.reset();
    setState(() => _phase = _Phase.starting);
    try {
      final granted = await requestNativeVoicePermission();
      if (!_owns(operation)) return;
      if (!granted) {
        _abort();
        _report('Разрешите доступ к микрофону в настройках Android');
        return;
      }
      if (!_pressed && !_locked) return;
      _nativeMayBeActive = true;
      await startNativeVoiceCapture();
      if (!_owns(operation)) return;
      _elapsed.start();
      _minimum = Timer(const Duration(milliseconds: 220), () {
        _longEnough = true;
      });
      _timer = Timer.periodic(const Duration(milliseconds: 100), (_) {
        if (_elapsed.elapsed >= VoiceRecordingIndicator.limit) {
          unawaited(_finish(sendNow: false));
        } else {
          setState(() {});
        }
      });
      setState(() => _phase = _Phase.recording);
    } catch (_) {
      if (!_owns(operation)) return;
      _abort();
      _report('Не удалось включить микрофон');
    }
  }

  void _move(LongPressMoveUpdateDetails details) {
    if (!_pressed ||
        _locked ||
        (_phase != _Phase.starting && _phase != _Phase.recording))
      return;
    final intent = voiceHoldIntent(
      dx: details.offsetFromOrigin.dx,
      dy: details.offsetFromOrigin.dy,
    );
    if (intent == VoiceHoldIntent.cancel) {
      _abort();
    } else if (intent == VoiceHoldIntent.lock) {
      setState(() => _locked = true);
    }
  }

  void _release() {
    if (!_pressed) return;
    _pressed = false;
    if (_locked) return;
    if (_phase == _Phase.starting) {
      _abort();
    } else if (_phase == _Phase.recording) {
      unawaited(_finish(sendNow: true));
    }
  }

  Future<void> _finish({required bool sendNow}) async {
    if (_phase != _Phase.recording) return;
    if (!_longEnough) {
      _abort();
      _report('Слишком короткая запись');
      return;
    }
    final operation = _operation;
    _pressed = false;
    _timer?.cancel();
    _minimum?.cancel();
    _elapsed.stop();
    setState(() => _phase = _Phase.finishing);
    try {
      final clip = await finishNativeVoiceCapture();
      if (!_owns(operation)) return;
      _nativeMayBeActive = false;
      if (clip == null || clip.length < 128) {
        _abort();
        _report('Запись не сохранилась. Попробуйте ещё раз');
        return;
      }
      _clip = clip;
      if (sendNow) {
        await _send();
      } else {
        setState(() => _phase = _Phase.preview);
      }
    } catch (_) {
      if (!_owns(operation)) return;
      _abort();
      _report('Запись не сохранилась. Попробуйте ещё раз');
    }
  }

  Future<void> _send() async {
    final clip = _clip;
    final operation = _operation;
    if (!_owns(operation) || clip == null || _phase == _Phase.sending) return;
    setState(() {
      _phase = _Phase.sending;
      _sendFailed = false;
    });
    try {
      await widget.send(clip);
      if (_owns(operation)) _abort();
    } catch (_) {
      if (!_owns(operation)) return;
      // A bottom snackbar would cover the very action needed to retry.
      setState(() {
        _phase = _Phase.preview;
        _sendFailed = true;
      });
    }
  }

  Widget _decorateMic(BuildContext context, Widget fallback) => Listener(
    onPointerCancel: (_) {
      if (_pressed) _abort();
    },
    child: RawGestureDetector(
      key: const Key('voice-hold'),
      behavior: HitTestBehavior.opaque,
      excludeFromSemantics: true,
      gestures: {
        LongPressGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
              () => LongPressGestureRecognizer(
                duration: const Duration(milliseconds: 220),
              ),
              (gesture) {
                gesture.onLongPressStart = (_) => unawaited(_start());
                gesture.onLongPressMoveUpdate = _move;
                gesture.onLongPressEnd = (_) => _release();
              },
            ),
      },
      child: fallback,
    ),
  );

  Widget _panel(BuildContext context) {
    final color = Theme.of(context).colorScheme;
    final clip = _clip;
    final recording = _phase == _Phase.recording;
    final waiting = _phase == _Phase.starting || _phase == _Phase.finishing;
    final sending = _phase == _Phase.sending;
    final canReview = clip != null && !sending;
    final controls = _locked || clip != null;
    final seconds = _elapsed.elapsed.inSeconds;
    final elapsed =
        '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
    final label = switch (_phase) {
      _Phase.starting => 'Подключаем микрофон…',
      _Phase.finishing => 'Сохраняем запись…',
      _Phase.sending => 'Отправляем…',
      _Phase.preview =>
        _sendFailed ? 'Не отправилось. Можно повторить' : 'Предпрослушивание',
      _Phase.recording =>
        _locked ? 'Запись закреплена' : '← Отмена   ↑ Закрепить',
      _Phase.idle => '',
    };
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (clip != null)
          NativeVoicePlayer(
            key: ObjectKey(clip),
            id: 'preview-${identityHashCode(clip)}',
            bytes: clip,
            mine: false,
          ),
        Row(
          children: [
            if (controls)
              IconButton(
                tooltip: 'Удалить запись',
                onPressed: sending ? null : () => _abort(),
                icon: const Icon(Icons.delete_outline_rounded, size: 20),
              )
            else
              const SizedBox(width: 12),
            if (recording)
              Icon(Icons.fiber_manual_record, color: color.error, size: 10),
            const SizedBox(width: 6),
            if (recording)
              Text(
                elapsed,
                style: TextStyle(color: color.onSurface, fontSize: 13),
              ),
            const SizedBox(width: 8),
            Expanded(
              child: Semantics(
                liveRegion: _sendFailed,
                child: Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: _sendFailed ? color.error : color.onSurfaceVariant,
                    fontSize: 12,
                  ),
                ),
              ),
            ),
            if (_locked && (waiting || recording))
              IconButton(
                tooltip: 'Остановить и прослушать',
                onPressed: recording ? () => _finish(sendNow: false) : null,
                icon: const Icon(Icons.stop_circle_outlined, size: 22),
              ),
            if (controls && (recording || clip != null))
              IconButton(
                tooltip: 'Отправить голосовое',
                onPressed: canReview
                    ? _send
                    : recording
                    ? () => _finish(sendNow: true)
                    : null,
                icon: const Icon(Icons.arrow_upward_rounded, size: 20),
              ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => widget.builder(
    () => unawaited(_openManual()),
    _decorateMic,
    _phase == _Phase.idle ? null : _panel(context),
  );
}
