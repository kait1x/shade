import 'package:flutter/material.dart';
import '../../profile/presentation/shade_social_profile.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:shade/core/theme/shade_theme.dart';
import 'package:shade/core/widgets/avatar_view.dart';
import 'package:shade/core/widgets/shade_key_identicon.dart';
import 'package:shade/core/widgets/shade_motion.dart';
import 'package:shade/core/widgets/shade_profile_layout.dart';
import 'package:shade/core/widgets/shade_ui.dart';

import 'package:shade/features/stickers/collection.dart';
import 'v2_social.dart';
import 'v2_push.dart';
import 'v2_providers.dart';

class V2ProfileScreen extends ConsumerWidget {
  const V2ProfileScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final result = ref.watch(v2ProfileProvider);
    final profile = result.valueOrNull;
    return Scaffold(
      backgroundColor: context.shadeColor(ShadeColors.black),
      appBar: profile == null
          ? AppBar(title: const Text('Профиль'), actions: [
              IconButton(
                tooltip: 'Настройки',
                icon: const Icon(Icons.settings_outlined),
                onPressed: () => context.push('/settings'),
              ),
            ])
          : null,
      body: profile != null
          ? _ProfileBody(profile: profile)
          : result.when(
              loading: () => const Center(child: ShadeLoadingIndicator()),
              error: (_, __) => SingleChildScrollView(
                child: ShadeEmptyState(
                  icon: Icons.cloud_off_rounded,
                  title: 'Не удалось открыть профиль',
                  description: 'Попробуйте ещё раз.',
                  action: OutlinedButton(
                    onPressed: () => ref.invalidate(v2ProfileProvider),
                    child: const Text('Повторить'),
                  ),
                ),
              ),
              data: (_) => const ShadeEmptyState(
                icon: Icons.person_off_outlined,
                title: 'Профиль пока недоступен',
                description: 'Войдите в Shade на этом устройстве.',
              ),
            ),
    );
  }
}

class _ProfileBody extends ConsumerWidget {
  const _ProfileBody({required this.profile});
  final V2ProfileView profile;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final account = profile.account;
    final social = ref.watch(v2SocialProvider);
    final provider = publicProfileProvider(account);
    final public = ref.watch(provider).valueOrNull;
    final session = ref.watch(v2PublicSessionProvider).valueOrNull;
    final handle = session?.containsKey('handle') == true
        ? session!['handle'] as String?
        : public == null
            ? account
            : public.handle;
    if (social == null) {
      return Center(
          child: TextButton.icon(
        onPressed: () => context.push('/settings'),
        icon: const Icon(Icons.settings_outlined),
        label: const Text('Настройки'),
      ));
    }
    final name =
        public?.name.isNotEmpty == true ? public!.name : handle ?? account;
    final frame = public?.frame ?? AvatarFrame.none;
    Widget preview(AvatarFrame selection, double size) => AvatarView(
          name: name,
          size: size,
          image: public?.image,
          frame: selection,
        );

    bool currentSession() =>
        context.mounted && identical(ref.read(v2SocialProvider), social);

    // The editor can stay open across several saves. Wait for any refresh
    // after a photo/frame change rather than reusing its previous revision.
    Future<PublicProfile> editableProfile() async {
      if (!currentSession()) throw StateError('Profile changed');
      if (ref.read(provider).hasError) ref.invalidate(provider);
      final latest = await ref.read(provider.future);
      if (latest == null || !currentSession()) {
        throw StateError('Profile changed');
      }
      return latest;
    }

    return SafeArea(
      bottom: false,
      child: ShadeSocialProfile(
        key: ValueKey(account),
        viewer: account,
        account: account,
        name: name,
        tag: handle == null ? 'Публичный ник не назначен' : '@$handle',
        aliases: (session?['aliases'] as List?)?.cast<String>() ??
            public?.aliases ??
            const [],
        avatar: preview(frame, 68),
        editableName: public?.name ?? '',
        saveName: (value) async {
          if (!currentSession()) throw StateError('Profile changed');
          await social.name(value.trim());
          if (currentSession()) ref.invalidate(provider);
        },
        currentFrame: frame,
        framePreview: preview,
        saveFrame: (selection) async {
          final latest = await editableProfile();
          try {
            // Omitting image preserves both custom and original photos.
            await social.avatar(latest.revision, selection, false, null);
          } finally {
            // Refresh on conflicts too. Never silently replay a stale edit.
            if (currentSession()) ref.invalidate(provider);
          }
        },
        editAvatar: (editor) async {
          final latest = await editableProfile();
          if (editor.mounted) {
            await editV2ProfileAvatar(editor, ref, social, account, latest);
          }
        },
        settings: () => context.push('/settings'),
        request: social.feed,
        bottomPadding: 92,
        collection:
            StickerCollection(username: account, owner: true, backend: social),
      ),
    );
  }
}

class V2AccountDetails extends ConsumerWidget {
  const V2AccountDetails({
    super.key,
    required this.profile,
    this.devices,
    this.recovery,
    this.notifications,
  });
  final V2ProfileView profile;
  final Widget? devices, recovery, notifications;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final push = ref.watch(androidPushProvider);
    final email = ref.watch(v2EmailProvider).asData?.value;
    final session = ref.watch(v2PublicSessionProvider).asData?.value;
    final fingerprint = profile.genesisDigest;
    final bytes = [
      for (final pair in RegExp(r'[0-9a-fA-F]{2}').allMatches(fingerprint))
        int.parse(pair.group(0)!, radix: 16),
    ];
    final preview = RegExp(r'.{1,4}')
        .allMatches(fingerprint.toUpperCase())
        .take(4)
        .map((part) => part.group(0)!)
        .join(' ');
    final lease = DateTime.fromMillisecondsSinceEpoch(profile.leaseExpiresAt);
    final localizations = MaterialLocalizations.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      ShadeAccountInfo(
        handle: session?.containsKey('handle') == true
            ? session!['handle'] as String?
            : profile.account,
        aliases: (session?['aliases'] as List?)?.cast<String>() ?? const [],
        email: email,
        deviceDescription: profile.sessionId == 'primary'
            ? 'Основное устройство'
            : 'Подключено к аккаунту',
      ),
      ShadeSettingsGroup('Ключ шифрования', children: [
        ShadeSecurityTile(
          icon: bytes.isEmpty
              ? const Icon(Icons.shield_outlined)
              : ShadeKeyIdenticon(bytes: bytes, size: 44),
          preview: preview.isEmpty ? 'Посмотреть код' : '$preview…',
          onTap: () => _showKey(context),
        ),
        if (recovery != null) recovery!,
      ]),
      ShadeSettingsGroup('ПОДКЛЮЧЁННЫЕ УСТРОЙСТВА', children: [
        if (devices != null) devices!,
        ExpansionTile(
          title: const Text('Сведения об устройствах'),
          leading: const Icon(Icons.info_outline_rounded),
          shape: const Border(),
          collapsedShape: const Border(),
          children: [
            ListTile(
              title: const Text('Подключённые устройства'),
              subtitle: Text('${profile.deviceCount} в каталоге'),
              onTap: () => context.push('/devices'),
              trailing: const Icon(Icons.chevron_right_rounded),
            ),
            ListTile(
              title: Text('Ревизия ${profile.revision}'),
              subtitle: Text(
                  'Проверено до ${localizations.formatCompactDate(lease)} · ${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(lease))}'),
            ),
          ],
        ),
      ]),
      if (notifications != null) ...[
        const SizedBox(height: 20),
        ShadeProfileCard(children: [notifications!]),
      ],
      const SizedBox(height: 16),
      TextButton(
          onPressed: () async {
            final ok = await showDialog<bool>(
                context: context,
                builder: (ctx) => AlertDialog(
                        title: const Text('Выйти из Shade?'),
                        content: const Text(
                            'История останется на этом телефоне. Откройте её при следующем входе в тот же аккаунт.'),
                        actions: [
                          TextButton(
                              onPressed: () => Navigator.pop(ctx, false),
                              child: const Text('Отмена')),
                          FilledButton(
                              onPressed: () => Navigator.pop(ctx, true),
                              child: const Text('Выйти'))
                        ]));
            if (ok != true || !context.mounted) return;
            final session = ref.read(v2SessionProvider.notifier);
            try {
              if (push?.enabled == true) await push!.setEnabled(false);
              await session.logout();
            } catch (_) {
              if (context.mounted)
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                    content: Text(
                        'Не удалось завершить сессию. Проверьте подключение.')));
            }
          },
          child: const Text('Выйти из аккаунта')),
    ]);
  }

  Future<void> _showKey(BuildContext context) async {
    await showModalBottomSheet<void>(
      context: context,
      sheetAnimationStyle: ShadeMotion.sheet(context),
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheet) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 4, 24, 32),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Код безопасности', style: Theme.of(sheet).textTheme.titleLarge),
          const SizedBox(height: 8),
          const Text(
              'Передайте этот код другу, чтобы он мог открыть чат с вами.'),
          const SizedBox(height: 16),
          Center(
              child: ShadeKeyIdenticon(
            size: 100,
            bytes: [
              for (final pair in RegExp(r'[0-9a-fA-F]{2}')
                  .allMatches(profile.genesisDigest))
                int.parse(pair.group(0)!, radix: 16)
            ],
          )),
          const SizedBox(height: 16),
          SelectableText(profile.genesisDigest,
              textAlign: TextAlign.center,
              style:
                  const TextStyle(fontFamily: 'monospace', letterSpacing: .6)),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: () =>
                _copy(sheet, profile.genesisDigest, 'Код скопирован'),
            icon: const Icon(Icons.content_copy_rounded),
            label: const Text('Скопировать код'),
          ),
          ExpansionTile(
            title: const Text('Отпечаток ключа аккаунта'),
            tilePadding: EdgeInsets.zero,
            children: [
              SelectableText(profile.rootFingerprint),
              TextButton(
                onPressed: () => _copy(
                    sheet, profile.rootFingerprint, 'Отпечаток скопирован'),
                child: const Text('Скопировать отпечаток'),
              ),
            ],
          ),
        ]),
      ),
    );
  }

  Future<void> _copy(BuildContext context, String value, String message) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }
}
