import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:shade/core/theme/shade_theme.dart';
import 'shade_motion.dart';

class ShadeProfileHeader extends StatelessWidget {
  const ShadeProfileHeader({
    super.key,
    required this.visibleName,
    required this.handle,
    required this.smallAvatar,
    required this.largeAvatar,
    this.leading,
  });

  final String visibleName, handle;
  final Widget smallAvatar, largeAvatar;
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    final topInset = MediaQuery.paddingOf(context).top;
    final textScaler = MediaQuery.textScalerOf(context);
    return SliverAppBar(
      pinned: true,
      leading: leading,
      stretch: true,
      backgroundColor: context.shadeColor(ShadeColors.black),
      surfaceTintColor: Colors.transparent,
      expandedHeight:
          270 + (textScaler.scale(27) - 27) + (textScaler.scale(14) - 14),
      flexibleSpace: LayoutBuilder(builder: (context, constraints) {
        final collapsed =
            constraints.maxHeight <= topInset + kToolbarHeight + 18;
        return FlexibleSpaceBar(
          collapseMode: CollapseMode.pin,
          titlePadding:
              const EdgeInsetsDirectional.only(start: 56, end: 16, bottom: 11),
          expandedTitleScale: 1,
          title: collapsed
              ? Row(children: [
                  smallAvatar,
                  const SizedBox(width: 10),
                  Expanded(
                      child: Text(visibleName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 16, fontWeight: FontWeight.w700))),
                ])
              : null,
          background: ExcludeSemantics(
            excluding: collapsed,
            child: Center(
              child: Padding(
                padding: EdgeInsets.fromLTRB(24, topInset + 52, 24, 20),
                child:
                    Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                  largeAvatar,
                  const SizedBox(height: 12),
                  Text(visibleName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 27,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -.6)),
                  const SizedBox(height: 6),
                  Text(handle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          color: context.shadeColor(ShadeColors.textSecondary),
                          fontSize: 14)),
                ]),
              ),
            ),
          ),
        );
      }),
    );
  }
}

class ShadeAvatarEdit extends StatelessWidget {
  const ShadeAvatarEdit({super.key, required this.avatar, required this.onTap});

  final Widget avatar;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: 'Изменить аватар',
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: Stack(clipBehavior: Clip.none, children: [
            avatar,
            Positioned(
              right: 0,
              bottom: 0,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: context.shadeColor(ShadeColors.surfaceCard),
                  shape: BoxShape.circle,
                  border: Border.all(
                      color: context.shadeColor(ShadeColors.greyBorder),
                      width: 2),
                ),
                child: const Padding(
                  padding: EdgeInsets.all(6),
                  child: Icon(Icons.edit_outlined, size: 15),
                ),
              ),
            ),
          ]),
        ),
      );
}

class ShadeProfileAction extends StatelessWidget {
  const ShadeProfileAction(this.icon, this.label, this.onTap,
      {super.key, this.primary = false});

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final active = onTap != null;
    final highlighted = active && primary;
    final foreground = !active
        ? context.shadeColor(ShadeColors.textMuted)
        : highlighted
            ? context.shadeColor(ShadeColors.black)
            : context.shadeColor(ShadeColors.textPrimary);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(18),
      side: BorderSide(
          color: highlighted
              ? Colors.transparent
              : context.shadeColor(ShadeColors.greyBorder)),
    );
    return ShadeTapScale(
      child: Material(
        color: highlighted
            ? context.shadeColor(ShadeColors.textPrimary)
            : context.shadeColor(ShadeColors.surfaceCard),
        shape: shape,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          customBorder: shape,
          onTap: active
              ? () {
                  ShadeMotion.selection(context);
                  onTap!();
                }
              : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, color: foreground, size: 21),
              const SizedBox(height: 9),
              Text(label,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: foreground)),
            ]),
          ),
        ),
      ),
    );
  }
}

class ShadeProfileSection extends StatelessWidget {
  const ShadeProfileSection(this.label, {super.key});

  final String label;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Semantics(
          header: true,
          child: Text(label,
              style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: context.shadeColor(ShadeColors.textSecondary))),
        ),
      );
}

class ShadeProfileCard extends StatelessWidget {
  const ShadeProfileCard({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Material(
        color: context.shadeColor(ShadeColors.surfaceCard),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
              width: .5, color: context.shadeColor(ShadeColors.greyBorder)),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0)
              Divider(
                  height: 1,
                  indent: 56,
                  color: context.shadeColor(ShadeColors.greyBorder)),
            children[i],
          ],
        ]),
      );
}

/// Settings are pushed on Android and mounted over the current tab on web.
/// This shared view keeps their geometry, navigation and safe areas identical.
class ShadeSettingsView extends StatelessWidget {
  const ShadeSettingsView({
    super.key,
    required this.onBack,
    required this.children,
    this.backTooltip,
  });

  final VoidCallback onBack;
  final String? backTooltip;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SafeArea(
        bottom: false,
        child: CustomScrollView(
          slivers: [
            SliverAppBar(
              pinned: true,
              primary: false,
              toolbarHeight: 56,
              titleSpacing: 0,
              leading: IconButton(
                tooltip: backTooltip ??
                    MaterialLocalizations.of(context).backButtonTooltip,
                onPressed: onBack,
                icon: const Icon(Icons.chevron_left_rounded),
              ),
              title: const Text('Настройки'),
            ),
            SliverToBoxAdapter(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 660),
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                        20, 8, 20, 32 + MediaQuery.paddingOf(context).bottom),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const ShadeProfileCard(
                            children: [ShadeAppearanceTile()]),
                        ...children,
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
}

class ShadeSettingsGroup extends StatelessWidget {
  const ShadeSettingsGroup(this.label, {super.key, required this.children});

  final String label;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ShadeProfileSection(label),
            const SizedBox(height: 8),
            ShadeProfileCard(children: children),
          ],
        ),
      );
}

class ShadeAccountInfo extends StatelessWidget {
  const ShadeAccountInfo({
    super.key,
    required this.handle,
    required this.aliases,
    required this.email,
    required this.deviceDescription,
  });

  final String? handle, email;
  final List<String> aliases;
  final String deviceDescription;

  @override
  Widget build(BuildContext context) {
    final tag = handle == null ? 'Публичный ник не назначен' : '@$handle';
    return ShadeSettingsGroup('Информация', children: [
      ListTile(
        leading: const Icon(Icons.alternate_email_rounded),
        title: Text(tag),
        subtitle: aliases.isEmpty
            ? const Text('Имя пользователя')
            : SelectableText(
                'Также ${aliases.map((name) => '@$name').join(', ')}'),
        onTap: handle == null
            ? null
            : () async {
                var copied = true;
                try {
                  await Clipboard.setData(ClipboardData(text: tag));
                } catch (_) {
                  copied = false;
                }
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                    content: Text(copied
                        ? 'Имя пользователя скопировано'
                        : 'Не удалось скопировать имя пользователя'),
                  ));
                }
              },
      ),
      if (email?.isNotEmpty == true)
        ListTile(
          leading: const Icon(Icons.mail_outline_rounded),
          title: Text(email!, style: const TextStyle(fontSize: 15)),
          subtitle: const Text('Google-аккаунт'),
        ),
      ListTile(
        leading: const Icon(Icons.smartphone_rounded),
        title: const Text('Это устройство'),
        subtitle: Text(deviceDescription),
      ),
    ]);
  }
}

class ShadeSecurityTile extends StatelessWidget {
  const ShadeSecurityTile({
    super.key,
    required this.icon,
    required this.preview,
    required this.onTap,
  });

  final Widget icon;
  final String preview;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ShadeTapScale(
        child: ListTile(
          leading: icon,
          title: const Text('Код безопасности',
              style: TextStyle(fontWeight: FontWeight.w600)),
          subtitle: Text(preview,
              style: TextStyle(
                color: context.shadeColor(ShadeColors.textSecondary),
                fontSize: 12,
                fontFeatures: const [FontFeature.tabularFigures()],
                letterSpacing: .5,
              )),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: onTap,
        ),
      );
}
