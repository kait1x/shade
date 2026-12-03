import 'package:video_player/video_player.dart';

Future<(VideoPlayerController, Future<void> Function())> postVideoSource(
    Map result) async {
  final relative = Uri.parse(result['url'] as String);
  if (relative.hasAuthority || relative.hasScheme ||
      !RegExp(r'^/api/v2/feed-media/[a-f0-9]{32}$').hasMatch(relative.path)) {
    throw const FormatException('Invalid video source');
  }
  return (VideoPlayerController.networkUrl(Uri.base.resolveUri(relative)), () async {});
}
