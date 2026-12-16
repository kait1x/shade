import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shade/core/widgets/shade_profile_layout.dart';

import 'v2_providers.dart';
import 'v2_profile_screen.dart';
import 'v2_push.dart';
import 'v2_recovery_setup.dart';

class V2SettingsScreen extends ConsumerWidget {
  const V2SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(v2ProfileProvider).valueOrNull;
    final push = ref.watch(androidPushProvider);
    final repository = ref.read(v2SessionProvider.notifier).repository;
    final snapshot = repository?.accountSnapshot;
    final devices = ListTile(
      leading: const Icon(Icons.devices_outlined),
      title: const Text('Устройства'),
      subtitle: const Text('Подключение и перенос переписки'),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: () => context.push('/devices'),
    );
    final recovery = repository != null &&
            snapshot?['recovery'] != null &&
            snapshot?['genesis'] != null
        ? ListTile(
            leading: const Icon(Icons.key_outlined),
            title: const Text('Настроить восстановление'),
            subtitle: const Text('Сохранить фразу и файл'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => V2RecoverySetup(repository: repository))),
          )
        : null;
    final notifications = push == null
        ? null
        : SwitchListTile(
            secondary: const Icon(Icons.notifications_outlined),
            title: const Text('Уведомления о сообщениях'),
            value: push.enabled,
            onChanged: push.busy
                ? null
                : (value) async {
                    try {
                      await push.setEnabled(value);
                    } catch (error) {
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                        content: Text(error is StateError
                            ? error.message
                            : 'Не удалось изменить уведомления. Проверьте разрешения и подключение.'),
                      ));
                    }
                  },
          );
    return Scaffold(
      body: ShadeSettingsView(
        onBack: () => Navigator.of(context).maybePop(),
        children: [
          if (profile != null)
            V2AccountDetails(
              profile: profile,
              devices: devices,
              recovery: recovery,
              notifications: notifications,
            )
          else
            ShadeSettingsGroup('Устройства и доступ', children: [
              devices,
              if (recovery != null) recovery,
              if (notifications != null) notifications,
            ]),
        ],
      ),
    );
  }
}
