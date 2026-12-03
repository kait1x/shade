import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:shade/core/widgets/shade_motion.dart';
import 'package:gal/gal.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shade/core/theme/shade_theme.dart';

import 'chat_location_map.dart';
import 'chat_photo_size.dart';

bool groupChatMessages(DateTime a, DateTime b) =>
    DateUtils.isSameDay(a, b) &&
    a.difference(b).abs() < const Duration(minutes: 5);

/// Grouped, flat bubbles with independent delivery semantics.
class MessageBubble extends StatefulWidget {
  final String text;
  final DateTime timestamp;
  final bool isMine;
  final bool isEncrypted;
  final bool isImage;
  final bool imageLoading;
  final Uint8List? imageData;
  final double? photoRatio;
  final String? deliveryLabel;
  final String status; // 'sent', 'delivered', 'read'
  final VoidCallback? onLongPress;
  final ValueChanged<Rect>? onContextMenu;
  final Widget? voicePlayer;
  final String? myReaction;
  final String? peerReaction;
  final VoidCallback? onOpenLocation;
  final bool groupedWithPrevious;
  final bool groupedWithNext;
  final String? replyText;
  final String? replySender;

  const MessageBubble({
    super.key,
    required this.text,
    required this.timestamp,
    required this.isMine,
    this.isEncrypted = false,
    this.isImage = false,
    this.imageLoading = false,
    this.imageData,
    this.photoRatio,
    this.status = 'sent',
    this.deliveryLabel,
    this.onLongPress,
    this.onContextMenu,
    this.voicePlayer,
    this.myReaction,
    this.peerReaction,
    this.onOpenLocation,
    this.groupedWithPrevious = false,
    this.groupedWithNext = false,
    this.replyText,
    this.replySender,
  });

  @override
  State<MessageBubble> createState() => _MessageBubbleState();
}

class _MessageBubbleState extends State<MessageBubble> {
  final _bubbleKey = GlobalKey();
  final _photoKey = GlobalKey();
  final _photoHeroTag = Object();
  bool _pressed = false;

  EdgeInsets get _bubbleMargin =>
      EdgeInsets.fromLTRB(12, widget.groupedWithPrevious ? 3 : 10, 12, 0);

  void _openContextMenu() {
    final callback = widget.onContextMenu;
    final box = _bubbleKey.currentContext?.findRenderObject();
    if (callback != null && box is RenderBox && box.hasSize) {
      final innerRect = _bubbleMargin.deflateRect(Offset.zero & box.size);
      callback(MatrixUtils.transformRect(box.getTransformTo(null), innerRect));
    } else {
      widget.onLongPress?.call();
    }
  }

  void _openPhoto(Uint8List bytes, ImageProvider preview) {
    final box = _photoKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize || box.size.isEmpty) return;
    final photoSize = box.size;
    Navigator.of(context).push(PageRouteBuilder<void>(
      transitionDuration: ShadeMotion.duration(context, 220),
      reverseTransitionDuration: ShadeMotion.duration(context, 180),
      pageBuilder: (_, __, ___) => _FullScreenImage(
        imageData: bytes,
        preview: preview,
        photoSize: photoSize,
        heroTag: _photoHeroTag,
      ),
      transitionsBuilder: (_, animation, __, child) =>
          FadeTransition(opacity: animation, child: child),
    ));
  }

  Widget _photoPreview(BuildContext context, BoxConstraints bounds,
      Uint8List? bytes, Widget metadata) {
    final maxWidth = (bounds.maxWidth * .64).clamp(0.0, 440.0);
    final maxHeight = math.min(maxWidth, 300.0);
    final ratio =
        widget.photoRatio ?? (bytes == null ? null : chatPhotoRatio(bytes));
    final size = applyBoxFit(
            BoxFit.contain, Size(ratio ?? 4 / 3, 1), Size(maxWidth, maxHeight))
        .destination;
    final width = size.width;
    final height = size.height;
    final pixelRatio = MediaQuery.devicePixelRatioOf(context);
    final preview = bytes == null
        ? null
        : _BoundedPhotoImage(
            bytes,
            maxWidth: ((ratio == null ? maxWidth : width) * pixelRatio)
                .ceil()
                .clamp(1, 1080),
            maxHeight: ((ratio == null ? maxHeight : height) * pixelRatio)
                .ceil()
                .clamp(1, 1080),
          );
    Widget statusPlate() => DecoratedBox(
          key: const ValueKey('photo-metadata'),
          decoration: BoxDecoration(
              color: const Color(0xB8000000),
              borderRadius: BorderRadius.circular(9)),
          child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              child: metadata),
        );
    Widget placeholder({required bool loading}) =>
        Stack(fit: StackFit.expand, children: [
          ColoredBox(color: context.shadeColor(ShadeColors.incomingBubble)),
          Center(
              child: Icon(
                  loading ? Icons.image_outlined : Icons.broken_image_outlined,
                  semanticLabel:
                      loading ? 'Загрузка фото' : 'Фото недоступно')),
          Positioned(right: 6, bottom: 6, child: statusPlate()),
        ]);
    Widget slot(Widget child) => SizedBox.fromSize(
          key: ratio == null || preview == null
              ? const ValueKey('photo-slot')
              : null,
          size: size,
          child:
              ClipRRect(borderRadius: BorderRadius.circular(14), child: child),
        );
    if (preview == null) return slot(placeholder(loading: widget.imageLoading));
    final photo = HeroMode(
      enabled: !MediaQuery.disableAnimationsOf(context),
      child: Hero(
        tag: _photoHeroTag,
        child: Image(
          image: preview,
          width: ratio == null ? null : width,
          height: ratio == null ? null : height,
          fit: BoxFit.contain,
          semanticLabel: 'Открыть фото',
          frameBuilder: (_, child, frame, __) {
            if (frame == null) return slot(placeholder(loading: true));
            return ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: Stack(children: [
                GestureDetector(
                    key: _photoKey,
                    onTap: () => _openPhoto(bytes!, preview),
                    child: child),
                Positioned(
                    right: 6,
                    bottom: 6,
                    child: IgnorePointer(child: statusPlate())),
              ]),
            );
          },
          errorBuilder: (_, __, ___) => slot(placeholder(loading: false)),
        ),
      ),
    );
    // An unrecognized header may still be supported by the platform codec.
    if (ratio == null) {
      return ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth, maxHeight: maxHeight),
        child: photo,
      );
    }
    return SizedBox.fromSize(
        key: const ValueKey('photo-slot'), size: size, child: photo);
  }

  void _press(bool value) {
    if (_pressed != value) setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final MessageBubble(
      :text,
      :timestamp,
      :isMine,
      :isEncrypted,
      :isImage,
      :imageData,
      :status,
      :groupedWithPrevious,
      :groupedWithNext,
      :replyText,
      :replySender
    ) = widget;
    final hasMenu = widget.onContextMenu != null || widget.onLongPress != null;
    final alignment = isMine ? Alignment.centerRight : Alignment.centerLeft;
    const outer = Radius.circular(16);
    const joined = Radius.circular(6);
    final point = widget.onOpenLocation == null ? null : chatCoordinates(text);
    final plainText =
        !isImage && widget.voicePlayer == null && widget.onOpenLocation == null;
    final metadata = Semantics(
        label: isMine ? _statusLabel : null,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _formatTimestamp(timestamp),
              style: TextStyle(
                fontSize: 11,
                color: isImage
                    ? Colors.white
                    : isMine
                        ? Colors.black54
                        : context.shadeColor(ShadeColors.textSecondary),
              ),
            ),
            if (isMine) ...[
              const SizedBox(width: 4),
              ExcludeSemantics(
                  child: AnimatedSwitcher(
                      duration: ShadeMotion.duration(context, 160),
                      child: KeyedSubtree(
                          key: ValueKey(status),
                          child: _buildStatusIcon(overPhoto: isImage)))),
            ],
          ],
        ));

    return GestureDetector(
      onTapDown: hasMenu ? (_) => _press(true) : null,
      onTapUp: hasMenu ? (_) => _press(false) : null,
      onTapCancel: hasMenu ? () => _press(false) : null,
      onLongPress: hasMenu ? _openContextMenu : null,
      onSecondaryTap: widget.onContextMenu != null ? _openContextMenu : null,
      child: LayoutBuilder(
          builder: (context, bounds) => _withReactions(
                context,
                alignment,
                AnimatedScale(
                    scale: _pressed && !MediaQuery.disableAnimationsOf(context)
                        ? .985
                        : 1,
                    alignment:
                        isMine ? Alignment.centerRight : Alignment.centerLeft,
                    duration: ShadeMotion.duration(context, 160),
                    curve: Curves.easeOutCubic,
                    child: Container(
                      key: _bubbleKey,
                      constraints: BoxConstraints(
                        maxWidth: (bounds.maxWidth * .80).clamp(0.0, 560.0),
                      ),
                      margin: _bubbleMargin,
                      padding: isImage
                          ? EdgeInsets.zero
                          : EdgeInsets.symmetric(
                              horizontal: 11,
                              vertical: widget.voicePlayer == null ? 8 : 3),
                      decoration: BoxDecoration(
                        color: isImage
                            ? Colors.transparent
                            : isMine
                                ? const Color(0xFFE8E8EA)
                                : context
                                    .shadeColor(ShadeColors.incomingBubble),
                        borderRadius: BorderRadius.only(
                          topLeft:
                              !isMine && groupedWithPrevious ? joined : outer,
                          bottomLeft:
                              !isMine && groupedWithNext ? joined : outer,
                          topRight:
                              isMine && groupedWithPrevious ? joined : outer,
                          bottomRight:
                              isMine && groupedWithNext ? joined : outer,
                        ),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          // Reply preview
                          if (replyText != null && replySender != null)
                            Container(
                              margin: const EdgeInsets.only(bottom: 8),
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: (isMine
                                        ? Colors.black
                                        : context
                                            .shadeColor(ShadeColors.violet))
                                    .withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(8),
                                border: Border(
                                  left: BorderSide(
                                    color: isMine
                                        ? Colors.black.withValues(alpha: 0.5)
                                        : context.shadeColor(ShadeColors.cyan),
                                    width: 2,
                                  ),
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    replySender,
                                    style: TextStyle(
                                      color: isMine
                                          ? Colors.black.withValues(alpha: 0.7)
                                          : context
                                              .shadeColor(ShadeColors.cyan),
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  Text(
                                    replyText,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: (isMine
                                              ? Colors.black
                                              : context.shadeColor(
                                                  ShadeColors.textSecondary))
                                          .withValues(alpha: 0.7),
                                      fontSize: 13,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          if (isImage)
                            _photoPreview(context, bounds, imageData, metadata),
                          if (widget.voicePlayer != null) widget.voicePlayer!,
                          if (widget.onOpenLocation != null) ...[
                            if (point != null)
                              SizedBox(
                                  width: 280,
                                  child: ChatLocationMap(point: point)),
                            TextButton.icon(
                              onPressed: widget.onOpenLocation,
                              style: TextButton.styleFrom(
                                foregroundColor: isMine
                                    ? Colors.black
                                    : context
                                        .shadeColor(ShadeColors.textPrimary),
                              ),
                              icon: const Icon(Icons.location_on_outlined),
                              label: const Text('Открыть карту'),
                            ),
                          ],
                          if (plainText)
                            Wrap(
                              spacing: 8,
                              runSpacing: 2,
                              alignment: WrapAlignment.end,
                              crossAxisAlignment: WrapCrossAlignment.end,
                              children: [
                                Text(
                                    isEncrypted
                                        ? text
                                        : 'Не удалось расшифровать сообщение',
                                    style: TextStyle(
                                      color: isMine
                                          ? const Color(0xFF171719)
                                          : context.shadeColor(
                                              ShadeColors.textPrimary),
                                      fontSize: 16,
                                      height: 1.28,
                                    )),
                                metadata,
                              ],
                            )
                          else if (!isImage)
                            Padding(
                              padding: EdgeInsets.only(
                                  top: widget.voicePlayer == null ? 4 : 0),
                              child: metadata,
                            ),
                        ],
                      ),
                    )),
              )),
    );
  }

  Widget _withReactions(
      BuildContext context, Alignment alignment, Widget bubble) {
    final mine = widget.myReaction;
    final peer = widget.peerReaction;
    final emojis = {mine, peer}.whereType<String>();
    return Align(
      alignment: alignment,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment:
            widget.isMine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          bubble,
          AnimatedSize(
            duration: ShadeMotion.duration(context, 180),
            curve: Curves.easeOutCubic,
            alignment: widget.isMine ? Alignment.topRight : Alignment.topLeft,
            child: emojis.isEmpty
                ? const SizedBox.shrink()
                : Padding(
                    padding: const EdgeInsets.fromLTRB(12, 1, 12, 0),
                    child: Wrap(
                      spacing: 4,
                      runSpacing: 4,
                      children: [
                        for (final emoji in emojis)
                          _ReactionChip(
                            key: ValueKey((emoji, mine == emoji, mine == peer)),
                            emoji: emoji,
                            selected: mine == emoji,
                            shared: mine == peer,
                          ),
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  String _formatTimestamp(DateTime time) {
    return '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
  }

  String get _statusLabel =>
      widget.deliveryLabel ??
      switch (widget.status) {
        'queued' => 'Ожидает соединения',
        'read' => 'Прочитано',
        'delivered' => 'Доставлено',
        _ => 'Отправлено',
      };

  Widget _buildStatusIcon({required bool overPhoto}) {
    final muted = overPhoto ? Colors.white70 : Colors.black54;
    switch (widget.status) {
      case 'blocked':
        return Tooltip(
            message: widget.deliveryLabel ?? 'Отправка заблокирована',
            child: Icon(Icons.error_outline_rounded, size: 14, color: muted));
      case 'queued':
        return Tooltip(
            message: 'Ожидает соединения',
            child: Icon(Icons.schedule_rounded, size: 14, color: muted));
      case 'read':
        return Tooltip(
            message: 'Прочитано',
            child: Icon(Icons.done_all_rounded,
                size: 15,
                color: overPhoto ? Colors.white : const Color(0xFF181818)));
      case 'delivered':
        return Tooltip(
            message: 'Доставлено',
            child: Icon(Icons.done_all_rounded, size: 15, color: muted));
      default: // sent
        return Tooltip(
            message: 'Отправлено',
            child: Icon(Icons.done_rounded, size: 15, color: muted));
    }
  }
}

class _ReactionChip extends StatelessWidget {
  const _ReactionChip({
    super.key,
    required this.emoji,
    required this.selected,
    required this.shared,
  });

  final String emoji;
  final bool selected;
  final bool shared;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(begin: .82, end: 1),
        duration: ShadeMotion.duration(context, 240),
        curve: Curves.easeOutBack,
        builder: (_, scale, child) =>
            Transform.scale(scale: scale, child: child),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: context.shadeColor(
                selected ? ShadeColors.greyBorder : ShadeColors.incomingBubble),
            border: Border.all(
                color: context.shadeColor(
                    selected ? ShadeColors.textMuted : ShadeColors.greyBorder)),
            borderRadius: BorderRadius.circular(12),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 31, minHeight: 23),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              child: Text(
                shared ? '$emoji 2' : emoji,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.15,
                  color: context.shadeColor(ShadeColors.textPrimary),
                ),
              ),
            ),
          ),
        ),
      );
}

class _BoundedPhotoImage extends MemoryImage {
  const _BoundedPhotoImage(super.bytes,
      {required this.maxWidth, required this.maxHeight});

  final int maxWidth;
  final int maxHeight;

  @override
  ImageStreamCompleter loadImage(
          MemoryImage key, ImageDecoderCallback decode) =>
      super.loadImage(
          key,
          (buffer, {getTargetSize}) =>
              decode(buffer, getTargetSize: (width, height) {
                final scale = math.min(
                    1.0, math.min(maxWidth / width, maxHeight / height));
                return ui.TargetImageSize(
                  width: math.max(1, (width * scale).round()),
                  height: math.max(1, (height * scale).round()),
                );
              }));

  @override
  bool operator ==(Object other) =>
      other is _BoundedPhotoImage &&
      super == other &&
      maxWidth == other.maxWidth &&
      maxHeight == other.maxHeight;

  @override
  int get hashCode => Object.hash(super.hashCode, maxWidth, maxHeight);
}

class _FullScreenImage extends StatelessWidget {
  final Uint8List imageData;
  final ImageProvider preview;
  final Size photoSize;
  final Object heroTag;

  const _FullScreenImage({
    required this.imageData,
    required this.preview,
    required this.photoSize,
    required this.heroTag,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: GestureDetector(
        onTap: () => Navigator.of(context).pop(),
        child: Container(
          color: Colors.black,
          child: Stack(
            children: [
              Positioned.fill(
                child: LayoutBuilder(builder: (context, bounds) {
                  final fitted =
                      applyBoxFit(BoxFit.contain, photoSize, bounds.biggest)
                          .destination;
                  final thumbnail = Image(image: preview, fit: BoxFit.contain);
                  return InteractiveViewer(
                    minScale: .5,
                    maxScale: 4,
                    child: Center(
                      child: HeroMode(
                        enabled: !MediaQuery.disableAnimationsOf(context),
                        child: Hero(
                          tag: heroTag,
                          flightShuttleBuilder: (_, animation, __, ___, ____) =>
                              AnimatedBuilder(
                            animation: animation,
                            child: thumbnail,
                            builder: (_, child) => ClipRRect(
                              borderRadius: BorderRadius.circular(
                                  14 * (1 - animation.value)),
                              child: child,
                            ),
                          ),
                          child: SizedBox.fromSize(
                            size: fitted,
                            child: Image(
                              image: _BoundedPhotoImage(imageData,
                                  maxWidth: 2048, maxHeight: 2048),
                              fit: BoxFit.contain,
                              semanticLabel: 'Фото',
                              frameBuilder: (_, child, frame, __) =>
                                  frame == null ? thumbnail : child,
                              errorBuilder: (_, __, ___) => thumbnail,
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                }),
              ),
              // Top bar with close + download
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: SafeArea(
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        IconButton(
                          tooltip: 'Закрыть фото',
                          icon: const Icon(Icons.close_rounded,
                              color: Colors.white, size: 28),
                          onPressed: () => Navigator.of(context).pop(),
                        ),
                        IconButton(
                          tooltip: 'Сохранить фото',
                          icon: const Icon(Icons.download_rounded,
                              color: Colors.white),
                          onPressed: () => _saveImage(context),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _saveImage(BuildContext context) async {
    try {
      // Save to temp file first, then to gallery
      final dir = await getTemporaryDirectory();
      final file = File(
          '${dir.path}/shade_${DateTime.now().millisecondsSinceEpoch}.jpg');
      await file.writeAsBytes(imageData);

      await Gal.putImage(file.path);

      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Фото сохранено'),
            backgroundColor: context.shadeColor(ShadeColors.greenAccent),
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Ошибка сохранения'),
            backgroundColor: Color(0xFFEF4444),
          ),
        );
      }
    }
  }
}
