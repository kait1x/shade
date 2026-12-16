import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shade/core/theme/shade_theme.dart';

class ShadeSearchMessage {
  const ShadeSearchMessage({required this.ref, required this.text});
  final String ref;
  final String text;
}

String _fold(String value) => value.toLowerCase().replaceAll('ё', 'е');

/// Input is the currently available, decrypted history in chronological
/// order. The search makes no requests and never writes queries to storage.
List<String> findShadeChatMatches(
    Iterable<ShadeSearchMessage> messages, String query) {
  final needle = _fold(query.trim());
  if (needle.isEmpty) return const [];
  final found = <String>[
    for (final message in messages)
      if (message.ref.isNotEmpty && _fold(message.text).contains(needle))
        message.ref,
  ];
  final seen = <String>{};
  return found.reversed.where(seen.add).toList(growable: false);
}

class ShadeChatSearchBar extends StatefulWidget {
  const ShadeChatSearchBar({
    super.key,
    required this.revision,
    required this.messages,
    required this.selectedRef,
    required this.onSelect,
    required this.onClose,
  });

  /// Identity of the history snapshot, used to avoid rescanning on rebuilds.
  final Object revision;
  final Iterable<ShadeSearchMessage> Function() messages;
  final String? selectedRef;
  final ValueChanged<String?> onSelect;
  final VoidCallback onClose;

  @override
  State<ShadeChatSearchBar> createState() => _ShadeChatSearchBarState();
}

class _ShadeChatSearchBarState extends State<ShadeChatSearchBar> {
  final _field = TextEditingController();
  String _query = '';
  List<String> _matches = const [];

  List<String> _scan() => _query.trim().isEmpty
      ? const []
      : findShadeChatMatches(widget.messages(), _query);

  void _changed(String value) {
    setState(() {
      _query = value;
      _matches = _scan();
    });
    widget.onSelect(_matches.firstOrNull);
  }

  @override
  void didUpdateWidget(covariant ShadeChatSearchBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(widget.revision, oldWidget.revision)) return;
    final matches = _matches = _scan();
    final selected = widget.selectedRef;
    if (_query.trim().isEmpty ||
        matches.contains(selected) ||
        selected == matches.firstOrNull) {
      return;
    }
    // The parent may have rebuilt because a message was removed or synced.
    // Defer selection; never set parent state while it is building.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          identical(matches, _matches) &&
          selected == widget.selectedRef) {
        widget.onSelect(matches.firstOrNull);
      }
    });
  }

  void _move(int step) {
    final at = _matches.indexOf(widget.selectedRef ?? '');
    final next = at + step;
    if (next >= 0 && next < _matches.length) widget.onSelect(_matches[next]);
  }

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final at = _matches.indexOf(widget.selectedRef ?? '');
    final active = _query.trim().isNotEmpty;
    final description = !active
        ? 'Поиск по истории на этом устройстве'
        : _matches.isEmpty
            ? 'Ничего не найдено'
            : at < 0
                ? 'Совпадений: ${_matches.length}'
                : '${at + 1} из ${_matches.length}';
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): widget.onClose
      },
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: context.shadeColor(ShadeColors.surfaceCard),
          border: Border(
            bottom:
                BorderSide(color: context.shadeColor(ShadeColors.greyBorder)),
          ),
        ),
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 4, 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('conversation-search-field'),
                    controller: _field,
                    autofocus: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    textInputAction: TextInputAction.search,
                    maxLength: 180,
                    onChanged: _changed,
                    onSubmitted: (_) => _move(1),
                    decoration: InputDecoration(
                      hintText: 'Слово или фраза',
                      prefixIcon: const Icon(Icons.search_rounded),
                      suffixIcon: _query.isEmpty
                          ? null
                          : IconButton(
                              tooltip: 'Очистить запрос',
                              icon: const Icon(Icons.clear_rounded),
                              onPressed: () {
                                _field.clear();
                                _changed('');
                              },
                            ),
                      isDense: true,
                      counterText: '',
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Закрыть поиск',
                  onPressed: widget.onClose,
                  icon: const Icon(Icons.close_rounded),
                ),
              ]),
              Row(children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsetsDirectional.fromSTEB(8, 5, 0, 5),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        description,
                        style: TextStyle(
                          color: context.shadeColor(ShadeColors.textSecondary),
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ),
                ),
                if (_matches.isNotEmpty) ...[
                  IconButton(
                    tooltip: 'Старее',
                    onPressed: at < _matches.length - 1 ? () => _move(1) : null,
                    icon: const Icon(Icons.keyboard_arrow_up_rounded),
                  ),
                  IconButton(
                    tooltip: 'Новее',
                    onPressed: at > 0 ? () => _move(-1) : null,
                    icon: const Icon(Icons.keyboard_arrow_down_rounded),
                  ),
                ],
              ]),
            ],
          ),
        ),
      ),
    );
  }
}

/// Put the chosen message at the leading edge of Flutter's center sliver.
/// The two sides of the timeline still build lazily, so variable-height rows
/// do not need to be measured or scrolled through to reach an old match.
class ShadeAnchoredChatHistory extends StatelessWidget {
  const ShadeAnchoredChatHistory({
    super.key,
    required this.reverseCount,
    required this.targetIndex,
    required this.reverseBuilder,
    this.padding = EdgeInsets.zero,
  });

  final int reverseCount;
  final int targetIndex;
  final IndexedWidgetBuilder reverseBuilder;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    assert(targetIndex >= 0 && targetIndex < reverseCount);
    const center = ValueKey('shade-search-center-sliver');
    final sidePadding =
        padding.resolve(Directionality.of(context)).copyWith(top: 0, bottom: 0);
    return CustomScrollView(
      key: const ValueKey('conversation-search-history'),
      primary: false,
      anchor: .35,
      center: center,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        SliverPadding(
          padding: sidePadding,
          sliver: SliverList.builder(
            itemCount: reverseCount - 1 - targetIndex,
            itemBuilder: (context, index) =>
                reverseBuilder(context, targetIndex + index + 1),
          ),
        ),
        SliverPadding(
          key: center,
          padding: sidePadding,
          sliver: SliverList.builder(
            itemCount: targetIndex + 1,
            itemBuilder: (context, index) {
              final row = reverseBuilder(context, targetIndex - index);
              if (index != 0) return row;
              return Semantics(
                selected: true,
                child: DecoratedBox(
                  key: const ValueKey('conversation-search-hit'),
                  decoration: BoxDecoration(
                    color: context
                        .shadeColor(ShadeColors.textPrimary)
                        .withValues(alpha: .10),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: context
                          .shadeColor(ShadeColors.textPrimary)
                          .withValues(alpha: .24),
                    ),
                  ),
                  child: row,
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
