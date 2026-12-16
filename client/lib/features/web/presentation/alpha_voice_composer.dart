import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shade/features/chats/presentation/widgets/voice_hold_intent.dart';

import 'alpha_controller.dart';

enum _VoicePhase { idle, starting, recording, finishing, ready, sending }

/// The gesture layer is kept mounted for the whole drag. Only the composer
/// content is replaced, so locking does not lose the original pointer.
class AlphaVoiceComposer extends StatefulWidget {
  const AlphaVoiceComposer({
    super.key,
    required this.controller,
    required this.peer,
    required this.active,
    required this.builder,
  });

  final AlphaController controller;
  final String peer;
  final bool active;
  final Widget Function(
    Widget Function(BuildContext, Widget) voiceButtonBuilder,
    Widget? panel,
  )
  builder;

  @override
  State<AlphaVoiceComposer> createState() => _AlphaVoiceComposerState();
}

class _AlphaVoiceComposerState extends State<AlphaVoiceComposer>
    with WidgetsBindingObserver {
  static int _nextToken = 0;
  static const _limit = Duration(seconds: 60);
  final _elapsed = Stopwatch();
  _VoicePhase _phase = _VoicePhase.idle;
  int? _token;
  bool _locked = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didUpdateWidget(AlphaVoiceComposer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.active ||
        oldWidget.peer != widget.peer ||
        oldWidget.controller != widget.controller) {
      _discard(oldWidget.controller);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Permission prompts can make the app briefly inactive. Only actual
    // departure/backgrounding should cancel the pending request.
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _cancel();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _discard(widget.controller);
    super.dispose();
  }

  bool _owns(int token) => mounted && widget.active && _token == token;

  Future<void> _cancelBridge(AlphaController controller, int token) async {
    try {
      await controller.act('voice.inline.cancel', {'token': token});
    } catch (_) {
      // The page can have unloaded already; its bridge owns final cleanup.
    }
  }

  void _discard(AlphaController controller) {
    _timer?.cancel();
    _elapsed.stop();
    final token = _token;
    _token = null;
    _phase = _VoicePhase.idle;
    _locked = false;
    if (token != null) unawaited(_cancelBridge(controller, token));
  }

  void _cancel() {
    if (_phase == _VoicePhase.idle) return;
    setState(() => _discard(widget.controller));
  }

  void _error(String fallback, Object error) {
    final text = error is StateError ? error.message : fallback;
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _start() async {
    if (!widget.active || _phase != _VoicePhase.idle) return;
    FocusManager.instance.primaryFocus?.unfocus();
    final token = ++_nextToken;
    _elapsed.reset();
    setState(() {
      _token = token;
      _phase = _VoicePhase.starting;
    });
    try {
      final started = await widget.controller.dispatch('voice.inline.start', {
        'token': token,
        'account': widget.peer,
      });
      if (!_owns(token)) return;
      if (started != true) {
        _cancel();
        return;
      }
      _elapsed.start();
      setState(() => _phase = _VoicePhase.recording);
      _timer = Timer.periodic(const Duration(milliseconds: 250), (_) {
        if (!_owns(token)) return;
        // A timeout enters a preview, never sends spontaneously.
        if (_elapsed.elapsed >= _limit) {
          unawaited(_finish(sendNow: false));
        } else {
          setState(() {});
        }
      });
    } catch (error) {
      if (!_owns(token)) return;
      _cancel();
      _error('Не удалось включить микрофон.', error);
    }
  }

  void _move(LongPressMoveUpdateDetails details) {
    if (_locked ||
        (_phase != _VoicePhase.starting && _phase != _VoicePhase.recording)) {
      return;
    }
    final delta = details.offsetFromOrigin;
    switch (voiceHoldIntent(dx: delta.dx, dy: delta.dy)) {
      case VoiceHoldIntent.record:
        break;
      case VoiceHoldIntent.cancel:
        _cancel();
      case VoiceHoldIntent.lock:
        setState(() => _locked = true);
    }
  }

  void _release() {
    if (_locked) return;
    if (_phase == _VoicePhase.starting) {
      // Releasing while the permission prompt is open isn't consent to send
      // any audio that arrives after the gesture has ended.
      _cancel();
    } else if (_phase == _VoicePhase.recording) {
      unawaited(_finish(sendNow: true));
    }
  }

  Future<void> _finish({required bool sendNow}) async {
    final token = _token;
    if (token == null || _phase != _VoicePhase.recording) return;
    _timer?.cancel();
    _elapsed.stop();
    setState(() => _phase = _VoicePhase.finishing);
    try {
      final finished = await widget.controller.dispatch('voice.inline.finish', {
        'token': token,
      });
      if (!_owns(token)) return;
      if (finished != true) {
        _cancel();
        return;
      }
      setState(() => _phase = _VoicePhase.ready);
      if (sendNow) await _submit();
    } catch (error) {
      if (!_owns(token)) return;
      _cancel();
      _error('Не удалось сохранить запись.', error);
    }
  }

  Future<void> _listen() async {
    final token = _token;
    if (token == null || _phase != _VoicePhase.ready) return;
    try {
      await widget.controller.act('voice.inline.listen', {'token': token});
    } catch (error) {
      if (_owns(token)) _error('Не удалось прослушать запись.', error);
    }
  }

  Future<void> _submit() async {
    final token = _token;
    if (token == null || _phase != _VoicePhase.ready) return;
    setState(() => _phase = _VoicePhase.sending);
    try {
      await widget.controller.dispatch('voice.inline.send', {'token': token});
      if (_owns(token)) _cancel();
    } catch (error) {
      if (!_owns(token)) return;
      // The clip stays available for replay and another explicit Send.
      setState(() => _phase = _VoicePhase.ready);
      _error('Не удалось отправить. Запись сохранена.', error);
    }
  }

  Widget _mic(BuildContext context, Widget fallback) => Listener(
    onPointerCancel: (_) => _cancel(),
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      excludeFromSemantics: true,
      onLongPressStart: (_) => unawaited(_start()),
      onLongPressMoveUpdate: _move,
      onLongPressEnd: (_) => _release(),
      child: IgnorePointer(
        ignoring: _phase != _VoicePhase.idle,
        // The IconButton's Tooltip otherwise wins the touch long-press.
        // Manual mode preserves both its semantic label and mouse hover.
        child: TooltipTheme(
          data: TooltipTheme.of(context)
              .copyWith(triggerMode: TooltipTriggerMode.manual),
          child: fallback,
        ),
      ),
    ),
  );

  Widget? _panel() {
    if (_phase == _VoicePhase.idle) return null;
    final seconds = _elapsed.elapsed.inSeconds.clamp(0, _limit.inSeconds);
    final time =
        '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
    final ready = _phase == _VoicePhase.ready;
    final recording = _phase == _VoicePhase.recording;
    final sending = _phase == _VoicePhase.sending;
    final label = switch (_phase) {
      _VoicePhase.starting => 'Подключаем микрофон…',
      _VoicePhase.recording when _locked => 'Запись закреплена',
      _VoicePhase.recording => '← Отмена   ↑ Закрепить',
      _VoicePhase.finishing => 'Готовим запись…',
      _VoicePhase.sending => 'Отправляем…',
      _ => 'Запись готова',
    };
    return Row(
      key: const ValueKey('pwa-voice-inline-panel'),
      children: [
        if (!sending)
          IconButton(
            tooltip: 'Удалить запись',
            onPressed: _cancel,
            icon: const Icon(Icons.delete_outline_rounded, size: 20),
          ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 6),
            child: Text(
              '$time · $label',
              key: const ValueKey('pwa-voice-inline-status'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelMedium,
            ),
          ),
        ),
        if (_locked && recording) ...[
          IconButton(
            tooltip: 'Остановить и прослушать',
            onPressed: () => unawaited(_finish(sendNow: false)),
            icon: const Icon(Icons.stop_circle_outlined, size: 21),
          ),
          IconButton(
            tooltip: 'Отправить голосовое',
            onPressed: () => unawaited(_finish(sendNow: true)),
            icon: const Icon(Icons.arrow_upward_rounded, size: 21),
          ),
        ],
        if (ready) ...[
          IconButton(
            tooltip: 'Прослушать или приостановить',
            onPressed: () => unawaited(_listen()),
            icon: const Icon(Icons.play_arrow_rounded, size: 21),
          ),
          IconButton(
            tooltip: 'Отправить голосовое',
            onPressed: () => unawaited(_submit()),
            icon: const Icon(Icons.arrow_upward_rounded, size: 21),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) => widget.builder(_mic, _panel());
}
