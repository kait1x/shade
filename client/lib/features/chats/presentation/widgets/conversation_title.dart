import 'package:flutter/material.dart';
import 'package:shade/core/theme/shade_theme.dart';

class ConversationTitle extends StatelessWidget {
  const ConversationTitle(
      {super.key,
      required this.avatar,
      required this.name,
      this.status,
      this.onOpenProfile});

  final Widget avatar;
  final String name;
  final String? status;
  final VoidCallback? onOpenProfile;

  @override
  Widget build(BuildContext context) => InkWell(
        key: const Key('conversation-profile'),
        onTap: onOpenProfile,
        borderRadius: BorderRadius.circular(12),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(children: [
            avatar,
            const SizedBox(width: 10),
            Expanded(
                child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 17,
                        height: 1.16,
                        fontWeight: FontWeight.w600,
                        color: context.shadeColor(ShadeColors.textPrimary))),
                if (status != null) ...[
                  const SizedBox(height: 2),
                  Text(status!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 12,
                          height: 1.16,
                          color:
                              context.shadeColor(ShadeColors.textSecondary))),
                ],
              ],
            )),
          ]),
        ),
      );
}
