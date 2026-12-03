import 'dart:io';
import 'dart:convert';

import 'package:video_player/video_player.dart';

Future<(VideoPlayerController, Future<void> Function())> postVideoSource(
    Map result) async {
  final bytes = base64Decode(result['video'] as String);
  final folder = await Directory.systemTemp.createTemp('shade-video-');
  try {
    final file = await File('${folder.path}/post.mp4').writeAsBytes(bytes);
    return (
      VideoPlayerController.file(file),
      () => folder.delete(recursive: true)
    );
  } catch (_) {
    await folder.delete(recursive: true);
    rethrow;
  }
}
