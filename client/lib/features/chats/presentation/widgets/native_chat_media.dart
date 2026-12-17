import 'dart:async';
import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shade/core/widgets/shade_motion.dart';

import 'chat_location_map.dart';
import 'voice_capture_rail.dart';
import 'voice_recording_indicator.dart';
import 'voice_waveform.dart';

const _media = MethodChannel('com.shade.app/chat_media');
final _activeVoiceId = ValueNotifier<String?>(null);
void _showError(BuildContext context, String message) {
  if (context.mounted)
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
}

Future<void> openChatLocation(BuildContext context, String text) async {
  final point = chatCoordinates(text);
  if (point == null) return;
  try {
    await _media.invokeMethod<void>(
        'location.open', {'lat': point.lat, 'lon': point.lon});
  } catch (_) {
    _showError(context, 'Не удалось открыть карту');
  }
}

Future<void> shareChatLocation(
    BuildContext context, Future<void> Function(String) send) async {
  FocusManager.instance.primaryFocus?.unfocus();
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => _LocationSheet(send: send),
  );
}

class _LocationSheet extends StatefulWidget {
  const _LocationSheet({required this.send});
  final Future<void> Function(String) send;

  @override
  State<_LocationSheet> createState() => _LocationSheetState();
}

class _LocationSheetState extends State<_LocationSheet> {
  ({double lat, double lon})? _point;
  bool _locating = false;
  bool _sending = false;
  String? _error;

  Future<void> _locate() async {
    setState(() {
      _locating = true;
      _error = null;
    });
    try {
      final permission = await Permission.locationWhenInUse.request();
      if (!mounted) return;
      if (!permission.isGranted) {
        setState(
            () => _error = 'Разрешите геопозицию или выберите точку на карте');
        return;
      }
      final point =
          await _media.invokeMapMethod<String, double>('location.get');
      final lat = point?['lat'];
      final lon = point?['lon'];
      if (lat == null || lon == null || lat.abs() > 90 || lon.abs() > 180) {
        throw StateError('Location unavailable');
      }
      if (mounted) setState(() => _point = (lat: lat, lon: lon));
    } catch (_) {
      if (mounted)
        setState(() => _error =
            'Не удалось определить местоположение. Выберите точку на карте');
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  Future<void> _send(String text) async {
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await widget.send(text);
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted)
        setState(() {
          _sending = false;
          _error = 'Не удалось отправить точку';
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    final point = _point;
    final coordinates = point == null
        ? null
        : '${point.lat.toStringAsFixed(5)}, ${point.lon.toStringAsFixed(5)}';
    final enabled = !_locating && !_sending;
    return SafeArea(
        child: SingleChildScrollView(
            child: Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Геопозиция', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            ChatLocationMap(
                point: point,
                onPick: enabled
                    ? (value) => setState(() {
                          _point = value;
                          _error = null;
                        })
                    : null),
            const SizedBox(height: 8),
            Text(_error ?? coordinates ?? 'Выберите точку на карте'),
            OutlinedButton.icon(
              onPressed: enabled ? _locate : null,
              icon: const Icon(Icons.my_location_rounded),
              label: Text(_locating
                  ? 'Определяем местоположение…'
                  : 'Моё местоположение'),
            ),
            FilledButton(
                onPressed: enabled && coordinates != null
                    ? () => _send('📍 Геопозиция\n$coordinates')
                    : null,
                child: const Text('Отправить точку')),
          ]),
    )));
  }
}

Future<bool> requestNativeVoicePermission() async =>
    (await Permission.microphone.request()).isGranted;

Future<void> startNativeVoiceCapture() async {
  await _media.invokeMethod<void>('voice.start');
  _activeVoiceId.value = null;
}

Future<Uint8List?> finishNativeVoiceCapture() =>
    _media.invokeMethod<Uint8List>('voice.finish');

Future<void> cancelNativeVoiceCapture() =>
    _media.invokeMethod<void>('voice.cancel').catchError((Object _) {});

Future<void> recordChatVoice(
    BuildContext context, Future<void> Function(Uint8List) send) async {
  FocusManager.instance.primaryFocus?.unfocus();
  final granted = await requestNativeVoicePermission();
  if (!context.mounted) return;
  if (!granted) {
    _showError(context, 'Разрешите доступ к микрофону в настройках Android');
    return;
  }
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    sheetAnimationStyle: ShadeMotion.sheet(context),
    builder: (_) => _VoiceSheet(send: send),
  );
}

class _VoiceSheet extends StatefulWidget {
  const _VoiceSheet({required this.send});
  final Future<void> Function(Uint8List) send;
  @override
  State<_VoiceSheet> createState() => _VoiceSheetState();
}

class _VoiceSheetState extends State<_VoiceSheet> with WidgetsBindingObserver {
  final _elapsed = Stopwatch();
  Timer? _timer;
  Uint8List? _clip;
  String? _error;
  bool _recording = false;
  bool _busy = false;
  bool _backgrounded = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _backgrounded = true;
      if (_recording) {
        _timer?.cancel();
        _elapsed.stop();
        unawaited(_cancelRecording());
        setState(() {
          _recording = false;
          _error = 'Запись прервана';
        });
      }
    } else if (state == AppLifecycleState.resumed) {
      _backgrounded = false;
    }
  }

  Future<void> _cancelRecording() => cancelNativeVoiceCapture();

  Future<void> _start() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await startNativeVoiceCapture();
      if (!mounted || _backgrounded) {
        await _cancelRecording();
        return;
      }
      _elapsed
        ..reset()
        ..start();
      _recording = true;
      _timer = Timer.periodic(const Duration(milliseconds: 250), (_) {
        if (_elapsed.elapsed >= VoiceRecordingIndicator.limit) {
          unawaited(_finish());
        } else {
          setState(() {});
        }
      });
    } catch (_) {
      _error = 'Не удалось включить микрофон';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _finish() async {
    if (!_recording || _busy) return;
    _timer?.cancel();
    _elapsed.stop();
    setState(() {
      _busy = true;
      _recording = false;
    });
    try {
      _clip = await finishNativeVoiceCapture();
    } catch (_) {
      _error = 'Запись не сохранилась. Попробуйте ещё раз';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _send() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.send(_clip!);
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted)
        setState(() {
          _busy = false;
          _error = 'Не удалось отправить. Запись сохранена в этом окне';
        });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    if (_recording) unawaited(_cancelRecording());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final duration = ShadeMotion.duration(context, 180);
    final ready = _clip != null;
    final action = ready ? 'Отправить' : (_recording ? 'Остановить' : 'Начать запись');
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Голосовое сообщение',
                style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 12),
            VoiceRecordingIndicator(elapsed: _elapsed.elapsed, active: _recording),
            const SizedBox(height: 8),
            if (_error case final error?)
              Semantics(
                liveRegion: true,
                child: Text(error,
                    style: TextStyle(color: Theme.of(context).colorScheme.error)),
              ),
            AnimatedSize(
              duration: duration,
              alignment: Alignment.topCenter,
              curve: Curves.easeOutCubic,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (ready)
                    NativeVoicePlayer(
                      key: ObjectKey(_clip),
                      id: 'preview-${identityHashCode(_clip)}',
                      bytes: _clip!,
                      mine: false,
                    ),
                  FilledButton(
                    onPressed: _busy
                        ? null
                        : (ready ? _send : (_recording ? _finish : _start)),
                    child: duration == Duration.zero
                        ? Text(action)
                        : AnimatedSwitcher(
                            duration: duration,
                            layoutBuilder: (current, _) =>
                                current ?? const SizedBox.shrink(),
                            child: Text(action, key: ValueKey(action)),
                          ),
                  ),
                  if (ready)
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () => setState(() {
                              _clip = null;
                              _elapsed.reset();
                            }),
                      child: const Text('Записать заново'),
                    ),
                  TextButton(
                    onPressed: _busy ? null : () => Navigator.pop(context),
                    child: Text(_recording ? 'Отменить' : 'Закрыть'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _time(int ms) {
  final seconds = ms ~/ 1000;
  return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
}

class NativeVoicePlayer extends StatefulWidget {
  const NativeVoicePlayer(
      {super.key,
      required this.id,
      required this.bytes,
      required this.mine,
      this.previewDuration});
  final Duration? previewDuration;
  final String id;
  final Uint8List bytes;
  final bool mine;
  @override
  State<NativeVoicePlayer> createState() => _NativeVoicePlayerState();
}

class _NativeVoicePlayerState extends State<NativeVoicePlayer>
    with WidgetsBindingObserver {
  Timer? _timer;
  VoiceWaveformData _waveform = const VoiceWaveformData.empty();
  bool _loadingWaveform = false;
  bool _backgrounded = false;
  bool _busy = false;
  bool _ready = false;
  bool _playing = false;
  bool _loading = false;
  bool _polling = false;
  int _position = 0;
  int _playerDuration = 0;
  int _statusGeneration = 0;
  int _waveformGeneration = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _activeVoiceId.addListener(_activeVoiceChanged);
    unawaited(_loadWaveform());
  }

  @override
  void didUpdateWidget(NativeVoicePlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.id != oldWidget.id) {
      _release(oldWidget.id);
      _statusGeneration++;
      _waveformGeneration++;
      _timer?.cancel();
      _timer = null;
      _ready =
          _playing = _loading = _polling = _busy = _loadingWaveform = false;
      _position = _playerDuration = 0;
      _waveform = const VoiceWaveformData.empty();
      unawaited(_loadWaveform());
    }
  }

  Future<void> _loadWaveform() async {
    if (_backgrounded || _loadingWaveform || _waveform.duration > 0) return;
    _loadingWaveform = true;
    final id = widget.id;
    final generation = _waveformGeneration;
    try {
      final result = await _media.invokeMethod<Object?>(
        'voice.waveform',
        {'id': id, 'bytes': widget.bytes},
      );
      if (mounted && generation == _waveformGeneration) {
        setState(() => _waveform = VoiceWaveformData.fromMap(result));
      }
    } catch (_) {
      // The player can still show and seek using playback metadata.
    } finally {
      if (mounted && generation == _waveformGeneration)
        _loadingWaveform = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (_backgrounded) {
        _backgrounded = false;
        unawaited(_loadWaveform());
      }
    } else if (!_backgrounded) {
      _backgrounded = true;
      _statusGeneration++;
      _waveformGeneration++;
      _busy = _loadingWaveform = false;
      if (_activeVoiceId.value == widget.id) {
        _activeVoiceId.value = null;
      }
    }
  }

  void _activeVoiceChanged() {
    if (_activeVoiceId.value != widget.id && (_ready || _loading)) {
      _update({});
    }
  }

  Future<void> _toggle() async {
    if (_backgrounded || _busy || _loading) return;
    final id = widget.id;
    final generation = ++_statusGeneration;
    _busy = true;
    try {
      final status = await _media.invokeMapMethod<String, dynamic>(
          'voice.play', {'id': id, 'bytes': widget.bytes});
      if (!mounted || generation != _statusGeneration) return;
      if (status != null && status.isNotEmpty) _activeVoiceId.value = id;
      _update(status ?? {});
      unawaited(_loadWaveform());
    } catch (_) {
      if (mounted && generation == _statusGeneration) {
        _showError(context, 'Не удалось воспроизвести запись');
      }
    } finally {
      if (mounted && generation == _statusGeneration) _busy = false;
    }
  }

  Future<void> _poll() async {
    if (_polling || _busy) return;
    final id = widget.id;
    final generation = _statusGeneration;
    _polling = true;
    try {
      final status = await _media
              .invokeMapMethod<String, dynamic>('voice.status', {'id': id}) ??
          {};
      if (!mounted ||
          widget.id != id ||
          generation != _statusGeneration ||
          _activeVoiceId.value != id) {
        return;
      }
      if (status.isEmpty && _loading) {
        _showError(context, 'Не удалось воспроизвести запись');
      }
      _update(status);
    } catch (_) {
      if (mounted && generation == _statusGeneration) _update({});
    } finally {
      if (mounted && widget.id == id) _polling = false;
    }
  }

  void _update(Map<String, dynamic> status) {
    setState(() {
      _playing = status['playing'] == true;
      _loading = status['loading'] == true;
      _ready = status.containsKey('duration');
      _playerDuration = status['duration'] as int? ?? 0;
      _position = (status['position'] as int? ?? 0).clamp(0, _duration);
    });
    if (_playing || _loading) {
      _timer ??=
          Timer.periodic(const Duration(milliseconds: 250), (_) => _poll());
    } else {
      _timer?.cancel();
      _timer = null;
    }
  }

  int get _duration =>
      _playerDuration > 0 ? _playerDuration : _waveform.duration.round();

  Future<void> _seek(double value) async {
    if (_backgrounded || _busy) return;
    final id = widget.id;
    final position = value.round();
    final generation = ++_statusGeneration;
    _busy = true;
    try {
      final moved = await _media
          .invokeMethod<bool>('voice.seek', {'id': id, 'ms': position});
      if (!mounted || generation != _statusGeneration) return;
      if (moved == true) {
        setState(() => _position = position);
      } else {
        _update({});
      }
    } catch (_) {
      if (mounted && generation == _statusGeneration) {
        _showError(context, 'Не удалось перемотать запись');
      }
    } finally {
      if (mounted && generation == _statusGeneration) _busy = false;
    }
  }

  void _release(String id) {
    if (_activeVoiceId.value == id) _activeVoiceId.value = null;
    unawaited(_media.invokeMethod<void>(
        'voice.release', {'id': id}).catchError((Object _) {}));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _activeVoiceId.removeListener(_activeVoiceChanged);
    _timer?.cancel();
    _release(widget.id);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final preview = widget.previewDuration;
    if (preview != null) {
      return VoiceClipPreview(
        samples: _waveform.samples,
        position: Duration(milliseconds: _position),
        duration: _duration > 0 ? Duration(milliseconds: _duration) : preview,
        playing: _playing,
        onListen: _loading ? null : _toggle,
        onSeek: _ready && _duration > 0
            ? (value) => _seek(value.inMilliseconds.toDouble())
            : null,
      );
    }
    final color =
        widget.mine ? Colors.black87 : Theme.of(context).colorScheme.onSurface;
    return SizedBox(
        width: 248,
        child: Row(children: [
          IconButton(
              style: IconButton.styleFrom(
                  minimumSize: const Size.square(44),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap),
              tooltip: _playing ? 'Пауза' : 'Воспроизвести',
              onPressed: _loading ? null : _toggle,
              color: color,
              icon: AnimatedSwitcher(
                duration: ShadeMotion.duration(context, 180),
                child: Icon(
                  _playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                  key: ValueKey(_playing),
                ),
              )),
          Expanded(
              child: VoiceWaveform(
                  samples: _waveform.samples,
                  position: _position.toDouble(),
                  duration: _duration.toDouble(),
                  color: color,
                  onSeek: _ready && _duration > 0 ? _seek : null)),
          const SizedBox(width: 6),
          Text(
            _ready
                ? '${_time(_position)} / ${_time(_duration)}'
                : _time(_duration),
            style: TextStyle(
              color: color,
              fontSize: 11,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ]));
  }
}
