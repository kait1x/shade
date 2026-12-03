import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum ShadeChatFilter {
  all('Все', 'Начните разговор', 'Найдите собеседника по никнейму.'),
  unread('Непрочитанные', 'Всё прочитано',
      'Здесь появятся непрочитанные переписки.'),
  favorites('Избранные', 'Нет избранных чатов',
      'Добавьте переписку через меню чата.');

  const ShadeChatFilter(this.label, this.emptyTitle, this.emptyDescription);
  final String label, emptyTitle, emptyDescription;

  bool includes({required int unreadCount, required bool favorite}) =>
      switch (this) {
        all => true,
        unread => unreadCount > 0,
        favorites => favorite,
      };
}

enum ShadeChatAction { pin, favorite }

class ShadeChatPreferences extends ChangeNotifier {
  ShadeChatPreferences(this.account) {
    _ready = _load();
  }

  final String account;
  late final Future<void> _ready;
  SharedPreferences? _storage;
  bool _disposed = false;

  Future<void> _load() async {
    try {
      _storage = await SharedPreferences.getInstance();
    } on Exception {
      return;
    }
    if (!_disposed) notifyListeners();
  }

  String _key(String peer, ShadeChatAction action) {
    final digest = sha256.convert(utf8.encode('$account:$peer'));
    return 'shade.chat.${action.name}.$digest';
  }

  bool pinned(String peer) => _has(peer, ShadeChatAction.pin);
  bool favorite(String peer) => _has(peer, ShadeChatAction.favorite);

  bool _has(String peer, ShadeChatAction action) =>
      peer != account && _storage?.getBool(_key(peer, action)) == true;

  int order(String peer) => peer == account ? 0 : (pinned(peer) ? 1 : 2);

  Future<bool> toggle(String peer, ShadeChatAction action) async {
    await _ready;
    final storage = _storage;
    if (_disposed || account.isEmpty || peer == account || storage == null) {
      return false;
    }
    final key = _key(peer, action);
    final oldValue = storage.getBool(key) == true;
    try {
      final saved = oldValue
          ? await storage.remove(key)
          : await storage.setBool(key, true);
      if (saved) {
        if (!_disposed) notifyListeners();
        return true;
      }
    } on Exception {
      // The preference cache is updated before the platform write completes.
    }
    try {
      await storage.reload();
      if (!_disposed) notifyListeners();
    } on Exception {
      // Leave the displayed state unchanged when the store is unavailable.
    }
    return false;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
