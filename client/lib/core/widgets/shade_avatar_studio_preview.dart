import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'avatar_frame.dart';
import 'shade_avatar_frame_picker.dart';

/// The same live profile preview surrounds the real crop widget on both clients.
class ShadeAvatarStudioPreview extends StatelessWidget {
  const ShadeAvatarStudioPreview({
    super.key,
    required this.displayName,
    required this.frame,
    required this.editingCrop,
    required this.avatar,
  });

  final String displayName;
  final AvatarFrame frame;
  final bool editingCrop;
  final Widget Function(double size) avatar;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, bounds) {
          final side = math.min(
              editingCrop ? 280.0 : 152.0, math.max(0.0, bounds.maxWidth - 32));
          final name =
              displayName.trim().isEmpty ? 'Профиль Shade' : displayName.trim();
          return DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: const Color(0xFF2C3037)),
              gradient: const RadialGradient(
                radius: .9,
                center: Alignment(0, -.62),
                colors: [Color(0xFF272B33), Color(0xFF111215)],
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 18),
              child: Column(
                children: [
                  const Text(
                    'ПРЕВЬЮ ПРОФИЛЯ',
                    style: TextStyle(
                      color: Color(0xFFAAAFB8),
                      letterSpacing: 1.8,
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 10),
                  avatar(side),
                  const SizedBox(height: 10),
                  Text(
                    name,
                    key: const ValueKey('avatar-studio-display-name'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Color(0xFFF5F5F7),
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -.3,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    editingCrop
                        ? 'Перемещай фото и меняй масштаб'
                        : ShadeAvatarFramePicker.label(frame),
                    textAlign: TextAlign.center,
                    style:
                        const TextStyle(color: Color(0xFFAAAFB8), fontSize: 12),
                  ),
                ],
              ),
            ),
          );
        },
      );
}
