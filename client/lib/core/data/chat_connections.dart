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
  Timer? _expiry;
  static const _dayMs = 86400000;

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
    _expiry?.cancel();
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
    final elapsed = Stopwatch()..start();
    try {
      final result = await _load();
      if (generation != _generation ||
          result is! Map ||
          result['connections'] is! Map) return;
      final entries = result['connections'] as Map;
      final serverTime = result['serverTime'];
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
            days >= 3 &&
            record >= days &&
            stage ==
                (days >= 30
                    ? 4
                    : days >= 15
                        ? 3
                        : days >= 7
                            ? 2
                            : 1) &&
            serverTime is int &&
            (lastDay + 2) * _dayMs > serverTime + elapsed.elapsedMilliseconds) {
          rows[peer] =
              (days: days, record: record, lastDay: lastDay, stage: stage);
        }
      }
      _expiry?.cancel();
      if (!available || !mapEquals(rows, _rows)) {
        _rows = rows;
        available = true;
        notifyListeners();
      }
      if (serverTime is int) {
        _expireAt(serverTime + elapsed.elapsedMilliseconds);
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

  void _expireAt(int now) {
    if (_rows.isEmpty) return;
    final boundary = _rows.values
        .map((row) => (row.lastDay + 2) * _dayMs)
        .reduce((a, b) => a < b ? a : b);
    final delay = Duration(milliseconds: boundary > now ? boundary - now : 0);
    final tick = Stopwatch()..start();
    _expiry = Timer(delay, () {
      final estimate = now + tick.elapsedMilliseconds;
      final cutoff = estimate > boundary ? estimate : boundary;
      _rows = Map.of(_rows)
        ..removeWhere((_, row) => (row.lastDay + 2) * _dayMs <= cutoff);
      notifyListeners();
      _expireAt(cutoff);
      unawaited(refresh());
    });
  }

  @override
  void dispose() {
    _generation++;
    _account = '';
    _timer?.cancel();
    _debounce?.cancel();
    _expiry?.cancel();
    super.dispose();
  }
}
