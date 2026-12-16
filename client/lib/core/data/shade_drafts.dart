import 'package:flutter/foundation.dart';

typedef ShadeDraftBinding = ({ShadeDrafts store, String peer});

class _DraftEntry {
  const _DraftEntry(this.text);
  final String text;
}

class ShadeDraftSend {
  const ShadeDraftSend._(this._peer, this._entry);
  final String _peer;
  final _DraftEntry? _entry;
}

/// Session-local plaintext. Never writes to preferences, disk or the relay.
class ShadeDrafts extends ChangeNotifier {
  static const _limit = 32;
  final _entries = <String, _DraftEntry>{};
  final _sending = <String, ShadeDraftSend>{};
  bool _closed = false;

  String textFor(String peer) => _entries[peer]?.text ?? '';
  bool sending(String peer) => _sending.containsKey(peer);

  void write(String peer, String text) {
    if (_closed || textFor(peer) == text) return;
    _entries.remove(peer);
    if (text.isNotEmpty) {
      _entries[peer] = _DraftEntry(text);
      if (_entries.length > _limit) _entries.remove(_entries.keys.first);
    }
    notifyListeners();
  }

  ShadeDraftSend? beginSend(String peer) {
    if (_closed || sending(peer)) return null;
    final attempt = ShadeDraftSend._(peer, _entries[peer]);
    _sending[peer] = attempt;
    notifyListeners();
    return attempt;
  }

  void endSend(ShadeDraftSend attempt, {required bool accepted}) {
    final peer = attempt._peer;
    if (_closed || !identical(_sending[peer], attempt)) return;
    _sending.remove(peer);
    // Comparing entry identities also protects a draft deleted and retyped
    // verbatim while the older send is still in flight.
    if (accepted && identical(_entries[peer], attempt._entry)) {
      _entries.remove(peer);
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _closed = true;
    _entries.clear();
    _sending.clear();
    super.dispose();
  }
}
