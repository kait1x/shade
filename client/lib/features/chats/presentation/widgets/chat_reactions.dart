import 'package:flutter/material.dart';
import 'package:shade/core/services/device_v2/payload.dart';

class ChatReactionPicker extends StatelessWidget {
  const ChatReactionPicker(
      {super.key,
      required this.selected,
      required this.onPick,
      this.compact = false});
  final String? selected;
  final bool compact;
  final ValueChanged<String?> onPick;

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.symmetric(
            horizontal: compact ? 7 : 12, vertical: compact ? 2 : 4),
        child: Wrap(alignment: WrapAlignment.center, spacing: 2, children: [
          for (final emoji in chatReactionEmojis)
            IconButton(
              tooltip: selected == emoji
                  ? 'Снять реакцию $emoji'
                  : 'Поставить реакцию $emoji',
              isSelected: selected == emoji,
              style: IconButton.styleFrom(
                  backgroundColor: selected == emoji
                      ? Theme.of(context).colorScheme.surfaceContainerHighest
                      : null),
              onPressed: () => onPick(selected == emoji ? null : emoji),
              icon: Text(emoji, style: TextStyle(fontSize: compact ? 22 : 24)),
            ),
        ]),
      );
}
