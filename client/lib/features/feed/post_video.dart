import 'dart:async';
import 'package:flutter/foundation.dart';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import 'post_video_source_io.dart'
    if (dart.library.js_interop) 'post_video_source_web.dart';
import 'shade_feed.dart';

Future<void> showPostVideo(
        BuildContext context, FeedRequest request, String id) =>
    showDialog<void>(
      context: context,
      builder: (_) => _PostVideo(request: request, id: id),
    );

class _PostVideo extends StatefulWidget {
  const _PostVideo({required this.request, required this.id});

  final FeedRequest request;
  final String id;

  @override
  State<_PostVideo> createState() => _PostVideoState();
}

class _PostVideoState extends State<_PostVideo> {
  VideoPlayerController? _player;
  Future<void> Function()? _release;
  bool _failed = false;
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final result = await widget.request('feed.video', {
        'id': widget.id,
        if (kIsWeb) 'stream': true,
      }) as Map;
      if (!mounted) return;
      final (player, release) =
          await postVideoSource(result);
      if (!mounted) {
        await player.dispose();
        await release();
        return;
      }
      _player = player;
      _release = release;
      await player.initialize();
      if (mounted) setState(() => _ready = true);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _closePlayer() async {
    try {
      await _player?.dispose();
    } finally {
      await _release?.call();
    }
  }

  @override
  void dispose() {
    unawaited(_closePlayer().catchError((Object _) {}));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final player = _player;
    return Dialog(
      backgroundColor: Colors.black,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Align(
              alignment: Alignment.centerRight,
              child: CloseButton(color: Colors.white)),
          Flexible(
            child: _failed
                ? const Padding(
                    padding: EdgeInsets.all(24),
                    child: Text('Не удалось воспроизвести видео',
                        style: TextStyle(color: Colors.white)))
                : !_ready || player == null
                    ? const Padding(
                        padding: EdgeInsets.all(24),
                        child: CircularProgressIndicator())
                    : AspectRatio(
                        aspectRatio: player.value.aspectRatio,
                        child: VideoPlayer(player)),
          ),
          if (_ready && player != null)
            ValueListenableBuilder<VideoPlayerValue>(
              valueListenable: player,
              builder: (_, value, __) => Row(children: [
                IconButton(
                  color: Colors.white,
                  tooltip: value.isPlaying ? 'Пауза' : 'Воспроизвести',
                  icon: Icon(value.isPlaying
                      ? Icons.pause_rounded
                      : Icons.play_arrow_rounded),
                  onPressed: () async {
                    try {
                      if (value.isPlaying) {
                        await player.pause();
                      } else {
                        if (value.isCompleted)
                          await player.seekTo(Duration.zero);
                        await player.play();
                      }
                    } catch (_) {
                      if (mounted) setState(() => _failed = true);
                    }
                  },
                ),
                Expanded(
                    child: Padding(
                  padding: const EdgeInsets.only(right: 14),
                  child: VideoProgressIndicator(player, allowScrubbing: true),
                )),
              ]),
            ),
        ]),
      ),
    );
  }
}
