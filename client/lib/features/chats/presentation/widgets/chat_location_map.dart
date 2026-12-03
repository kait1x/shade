import 'package:flutter/material.dart';

final _location =
    RegExp(r'^📍 Геопозиция\n(-?\d{1,2}\.\d{5}), (-?\d{1,3}\.\d{5})$');

({double lat, double lon})? chatCoordinates(String text) {
  final match = _location.firstMatch(text);
  if (match == null || match.end != text.length) return null;
  final lat = double.parse(match[1]!);
  final lon = double.parse(match[2]!);
  return lat.abs() <= 90 && lon.abs() <= 180 ? (lat: lat, lon: lon) : null;
}

/// Bundled Natural Earth map. Rendering and selecting a point use no tile service.
class ChatLocationMap extends StatelessWidget {
  const ChatLocationMap({super.key, required this.point, this.onPick});
  final ({double lat, double lon})? point;
  final ValueChanged<({double lat, double lon})>? onPick;

  @override
  Widget build(BuildContext context) => Semantics(
        image: true,
        label: onPick == null
            ? 'Геопозиция на обзорной карте'
            : 'Выбрать точку на обзорной карте',
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: AspectRatio(
            aspectRatio: 2,
            child: LayoutBuilder(builder: (context, bounds) {
              final width = bounds.maxWidth;
              final height = bounds.maxHeight;
              final location = point;
              const marker = 13.0;
              return GestureDetector(
                onTapUp: onPick == null
                    ? null
                    : (details) {
                        final offset = details.localPosition;
                        onPick!(
                          (
                            lat: (90 - offset.dy / height * 180)
                                .clamp(-90, 90)
                                .toDouble(),
                            lon: (offset.dx / width * 360 - 180)
                                .clamp(-180, 180)
                                .toDouble()
                          ),
                        );
                      },
                child: Stack(fit: StackFit.expand, children: [
                  Image.asset('assets/maps/world.png',
                      fit: BoxFit.fill, excludeFromSemantics: true),
                  if (location != null)
                    Positioned(
                      left: ((location.lon + 180) / 360 * width - marker / 2)
                          .clamp(0, (width - marker).clamp(0, double.infinity))
                          .toDouble(),
                      top: ((90 - location.lat) / 180 * height - marker / 2)
                          .clamp(0, (height - marker).clamp(0, double.infinity))
                          .toDouble(),
                      child: const SizedBox.square(
                          dimension: marker,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                                color: Color(0xFFFF685C),
                                shape: BoxShape.circle,
                                border: Border.fromBorderSide(
                                    BorderSide(color: Colors.white, width: 2))),
                          )),
                    ),
                ]),
              );
            }),
          ),
        ),
      );
}
