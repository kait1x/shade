import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

import 'chat_location_map.dart';

const _media = MethodChannel('com.shade.app/chat_media');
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

Future<void> recordChatVoice(
    BuildContext context, Future<void> Function(Uint8List) send) async {
  FocusManager.instance.primaryFocus?.unfocus();
  final permission = await Permission.microphone.request();
  if (!context.mounted) return;
  if (!permission.isGranted) {
    _showError(context, 'Разрешите доступ к микрофону в настройках Android');
    return;
  }
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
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

  Future<void> _cancelRecording() =>
      _media.invokeMethod<void>('voice.cancel').catchError((Object _) {});

  Future<void> _start() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _media.invokeMethod<void>('voice.start');
      if (!mounted || _backgrounded) {
        await _cancelRecording();
        return;
      }
      _elapsed
        ..reset()
        ..start();
      _recording = true;
      _timer = Timer.periodic(const Duration(milliseconds: 250), (_) {
        if (_elapsed.elapsed.inSeconds >= 60) {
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
      _clip = await _media.invokeMethod<Uint8List>('voice.finish');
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
  Widget build(BuildContext context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Голосовое сообщение',
                    style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 8),
                if (_error != null) Text(_error!),
                if (_clip != null) ...[
                  NativeVoicePlayer(
                      key: ObjectKey(_clip),
                      id: 'preview',
                      bytes: _clip!,
                      mine: false),
                  FilledButton(
                      onPressed: _busy ? null : _send,
                      child: const Text('Отправить')),
                  TextButton(
                      onPressed:
                          _busy ? null : () => setState(() => _clip = null),
                      child: const Text('Записать заново')),
                ] else ...[
                  Text(_recording
                      ? '${_time(_elapsed.elapsed.inMilliseconds)} / 1:00'
                      : 'До 1 минуты'),
                  FilledButton(
                      onPressed: _busy ? null : (_recording ? _finish : _start),
                      child: Text(_recording ? 'Остановить' : 'Начать запись')),
                ],
              ]),
        ),
      );
}

String _time(int ms) {
  final seconds = ms ~/ 1000;
  return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
}

class NativeVoicePlayer extends StatefulWidget {
  const NativeVoicePlayer(
      {super.key, required this.id, required this.bytes, required this.mine});
  final String id;
  final Uint8List bytes;
  final bool mine;
  @override
  State<NativeVoicePlayer> createState() => _NativeVoicePlayerState();
}

class _NativeVoicePlayerState extends State<NativeVoicePlayer> {
  Timer? _timer;
  bool _busy = false;
  bool _playing = false;
  bool _loading = false;
  bool _polling = false;
  int _position = 0;
  int _duration = 0;

  Future<void> _toggle() async {
    if (_busy || _loading) return;
    _busy = true;
    try {
      final status = await _media.invokeMapMethod<String, dynamic>(
          'voice.play', {'id': widget.id, 'bytes': widget.bytes});
      if (!mounted) return;
      _update(status ?? {});
      _timer ??=
          Timer.periodic(const Duration(milliseconds: 300), (_) => _poll());
    } catch (_) {
      if (mounted) _showError(context, 'Не удалось воспроизвести запись');
    } finally {
      _busy = false;
    }
  }

  Future<void> _poll() async {
    if (_polling) return;
    _polling = true;
    try {
      final status = await _media.invokeMapMethod<String, dynamic>(
              'voice.status', {'id': widget.id}) ??
          {};
      if (!mounted) return;
      if (status.isEmpty && _loading)
        _showError(context, 'Не удалось воспроизвести запись');
      _update(status);
    } catch (_) {
      if (mounted) _update({});
    } finally {
      _polling = false;
    }
  }

  void _update(Map<String, dynamic> status) {
    setState(() {
      _playing = status['playing'] == true;
      _loading = status['loading'] == true;
      _duration = status['duration'] as int? ?? 0;
      _position = (status['position'] as int? ?? 0).clamp(0, _duration);
    });
    if (!_playing && !_loading) {
      _timer?.cancel();
      _timer = null;
    }
  }

  Future<void> _seek(double value) async {
    try {
      await _media.invokeMethod<void>(
          'voice.seek', {'id': widget.id, 'ms': value.round()});
      await _poll();
    } catch (_) {
      _showError(context, 'Не удалось перемотать запись');
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    unawaited(_media.invokeMethod<void>(
        'voice.release', {'id': widget.id}).catchError((Object _) {}));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color =
        widget.mine ? Colors.black87 : Theme.of(context).colorScheme.onSurface;
    return SizedBox(
        width: 256,
        child: Row(children: [
          IconButton(
              tooltip: _playing ? 'Пауза' : 'Воспроизвести',
              onPressed: _loading ? null : _toggle,
              color: color,
              icon: Icon(
                  _playing ? Icons.pause_rounded : Icons.play_arrow_rounded)),
          Expanded(
              child: Slider(
                  value: _position.toDouble(),
                  max: _duration > 0 ? _duration.toDouble() : 1,
                  activeColor: color,
                  onChanged: _duration == 0
                      ? null
                      : (value) => setState(() => _position = value.round()),
                  onChangeEnd: _seek)),
          Text(_duration == 0 ? 'ГС' : _time(_playing ? _position : _duration),
              style: TextStyle(color: color)),
        ]));
  }
}
