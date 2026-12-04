import 'dart:async';

import 'package:flutter/foundation.dart';

typedef ChatConnection = ({int days, int record, int lastDay, int stage});

/// One account-scoped projection for the chat list and contact profiles.
class ChatConnections extends ChangeNotifier {
  ChatConnections(this._load);

  final Future<Object?> Function() _load;
  Map<String, ChatConnection> _rows = const {};
  String _account = '';
  int _generation = 0;
  bool _loading = false;
  bool _pending = false;
  bool available = false;
  Timer? _timer;
  Timer? _debounce;

  ChatConnection? operator [](String peer) => _rows[peer];

  void setAccount(String account) {
    if (_account == account) return;
    _account = account;
    _generation++;
    _rows = const {};
    available = false;
    _pending = false;
    _timer?.cancel();
    _timer = null;
    _debounce?.cancel();
    if (account.isEmpty) return;
    unawaited(refresh());
  }

  void schedule() {
    if (_account.isEmpty || _debounce?.isActive == true) return;
    _debounce = Timer(const Duration(seconds: 2), refresh);
  }

  Future<void> refresh() async {
    if (_account.isEmpty) return;
    if (_loading) {
      _pending = true;
      return;
    }
    _loading = true;
    final generation = _generation;
    try {
      final result = await _load();
      if (generation != _generation ||
          result is! Map ||
          result['connections'] is! Map) return;
      final entries = result['connections'] as Map;
      final rows = <String, ChatConnection>{};
      for (final entry in entries.entries) {
        final data = entry.value;
        final peer = entry.key;
        if (peer is! String || data is! Map) continue;
        final days = data['days'],
            record = data['record'],
            lastDay = data['lastDay'],
            stage = data['stage'];
        if (days is int &&
            record is int &&
            lastDay is int &&
            stage is int &&
            days >= 0 &&
            record >= days &&
            stage >= 0 &&
            stage <= 4) {
          rows[peer] =
              (days: days, record: record, lastDay: lastDay, stage: stage);
        }
      }
      if (!available || !mapEquals(rows, _rows)) {
        _rows = rows;
        available = true;
        notifyListeners();
      }
    } catch (_) {
      // Old relays and offline devices may keep the last known projection.
    } finally {
      _loading = false;
      if (generation == _generation && _account.isNotEmpty) {
        _timer ??= Timer.periodic(const Duration(minutes: 1), (_) => refresh());
      }
      if (_pending) {
        _pending = false;
        schedule();
      }
    }
  }

  @override
  void dispose() {
    _generation++;
    _account = '';
    _timer?.cancel();
    _debounce?.cancel();
    super.dispose();
  }
}
