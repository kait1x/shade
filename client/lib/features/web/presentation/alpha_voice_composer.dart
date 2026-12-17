import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:shade/features/chats/presentation/widgets/voice_capture_rail.dart';
import 'package:shade/features/chats/presentation/widgets/voice_waveform.dart';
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
  ) builder;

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
  Offset _drag = Offset.zero;
  bool _sendFailed = false;
  Timer? _timer;
  Timer? _minimum;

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
    _minimum?.cancel();
    _elapsed.stop();
    final token = _token;
    _token = null;
    _phase = _VoicePhase.idle;
    _locked = false;
    _drag = Offset.zero;
    _sendFailed = false;
    if (token != null) unawaited(_cancelBridge(controller, token));
  }

  void _cancel() {
    if (_phase == _VoicePhase.idle) return;
    setState(() => _discard(widget.controller));
  }

  void _error(String fallback, [Object? error]) {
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
      // Match the native recorder: a quick near-tap must not send a fragment.
      _minimum =
          Timer(const Duration(milliseconds: 220), () => _minimum = null);
      setState(() => _phase = _VoicePhase.recording);
      _timer = Timer.periodic(const Duration(milliseconds: 100), (_) {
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
        setState(() => _drag = delta);
      case VoiceHoldIntent.cancel:
        _cancel();
      case VoiceHoldIntent.lock:
        setState(() {
          _locked = true;
          _drag = Offset.zero;
        });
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
    if (_minimum?.isActive == true) {
      _cancel();
      _error('Слишком короткая запись');
      return;
    }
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

  Future<void> _submit() async {
    final token = _token;
    if (token == null || _phase != _VoicePhase.ready) return;
    setState(() {
      _phase = _VoicePhase.sending;
      _sendFailed = false;
    });
    try {
      final sent = await widget.controller
          .dispatch('voice.inline.send', {'token': token});
      if (!_owns(token)) return;
      if (sent != true) throw StateError('Не отправлено');
      _cancel();
    } catch (_) {
      if (!_owns(token)) return;
      // Keep Retry reachable instead of hiding it under a bottom SnackBar.
      setState(() {
        _phase = _VoicePhase.ready;
        _sendFailed = true;
      });
    }
  }

  Widget _mic(BuildContext context, Widget fallback) => Listener(
        onPointerCancel: (_) => _cancel(),
        child: RawGestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          gestures: {
            LongPressGestureRecognizer: GestureRecognizerFactoryWithHandlers<
                LongPressGestureRecognizer>(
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
          child: IgnorePointer(
            ignoring: _phase != _VoicePhase.idle,
            // The IconButton's Tooltip otherwise wins the touch long-press.
            // Manual mode preserves both its semantic label and mouse hover.
            child: TooltipTheme(
              data: TooltipTheme.of(context)
                  .copyWith(triggerMode: TooltipTriggerMode.manual),
              child: ExcludeFocus(
                excluding: _phase != _VoicePhase.idle,
                child: fallback,
              ),
            ),
          ),
        ),
      );

  Widget? _panel() {
    if (_phase == _VoicePhase.idle) return null;
    final lockedRecording = _locked && _phase == _VoicePhase.recording;
    final ready = _phase == _VoicePhase.ready;
    return VoiceCaptureRail(
      key: const ValueKey('pwa-voice-inline-panel'),
      elapsed: _elapsed.elapsed,
      locked: _locked,
      drag: _drag,
      status: switch (_phase) {
        _VoicePhase.starting => 'Подключаем микрофон…',
        _VoicePhase.finishing => 'Готовим запись…',
        _VoicePhase.sending => 'Отправляем…',
        _ => null,
      },
      error: _sendFailed ? 'Не отправилось. Можно повторить' : null,
      onCancel: _phase == _VoicePhase.sending ? null : _cancel,
      onStop: lockedRecording ? () => unawaited(_finish(sendNow: false)) : null,
      onSend: ready
          ? () => unawaited(_submit())
          : lockedRecording
              ? () => unawaited(_finish(sendNow: true))
              : null,
      preview: ready
          ? _DraftPlayer(
              key: ValueKey(_token),
              token: _token!,
              controller: widget.controller,
              elapsed: _elapsed.elapsed,
            )
          : null,
    );
  }

  @override
  Widget build(BuildContext context) => widget.builder(_mic, _panel());
}

/// The draft has no message reference. Keep it local, scoped by recorder token,
/// and use the same envelope decoder and preview controls as sent voice notes.
class _DraftPlayer extends StatefulWidget {
  const _DraftPlayer({
    super.key,
    required this.token,
    required this.controller,
    required this.elapsed,
  });

  final int token;
  final AlphaController controller;
  final Duration elapsed;

  @override
  State<_DraftPlayer> createState() => _DraftPlayerState();
}

class _DraftPlayerState extends State<_DraftPlayer> {
  VoiceWaveformData _wave = const VoiceWaveformData.empty();
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  bool _playing = false;
  bool _seekable = false;
  bool _busy = false;
  int _revision = 0;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    unawaited(_loadWave());
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _loadWave() async {
    try {
      final result = await widget.controller.dispatch(
        'voice.inline.waveform',
        {'token': widget.token},
      );
      if (mounted) setState(() => _wave = VoiceWaveformData.fromMap(result));
    } catch (_) {
      // An unsupported codec should not prevent playback, retry or deletion.
    }
  }

  Duration _seconds(Object? value) =>
      value is num && value.isFinite && value > 0
          ? Duration(milliseconds: (value * 1000).round())
          : Duration.zero;

  Future<void> _update(String action, [Duration? seek]) async {
    if (_busy) return;
    _poll?.cancel();
    final polling = action == 'voice.inline.status';
    final revision = ++_revision;
    if (!polling) setState(() => _busy = true);
    try {
      final state = await widget.controller.dispatch(action, {
        'token': widget.token,
        if (seek != null) 'position': seek.inMilliseconds / 1000,
      });
      if (!mounted || revision != _revision || state is! Map) return;
      setState(() {
        _playing = state['playing'] == true;
        _position = _seconds(state['position']);
        _duration = _seconds(state['duration']);
        _seekable = true;
      });
      if (_playing) {
        _poll = Timer(const Duration(milliseconds: 200),
            () => unawaited(_update('voice.inline.status')));
      }
    } catch (_) {
      if (!mounted || revision != _revision) return;
      setState(() => _playing = false);
      if (!polling) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('Не удалось прослушать запись.')),
        );
      }
    } finally {
      if (mounted && !polling) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final duration = _duration > Duration.zero
        ? _duration
        : _wave.duration > 0
            ? _seconds(_wave.duration)
            : widget.elapsed;
    return VoiceClipPreview(
      duration: duration,
      position: _position,
      samples: _wave.samples,
      playing: _playing,
      tooltip: 'Прослушать или приостановить',
      onListen: _busy ? null : () => unawaited(_update('voice.inline.listen')),
      onSeek: !_seekable || _busy || duration <= Duration.zero
          ? null
          : (position) => unawaited(_update('voice.inline.seek', position)),
    );
  }
}
