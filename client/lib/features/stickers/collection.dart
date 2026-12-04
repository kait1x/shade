import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:shade/core/theme/shade_theme.dart';
import 'package:shade/core/widgets/shade_motion.dart';
import 'package:shade/core/widgets/shade_glass.dart';
import 'repository.dart';
import 'vinyl.dart';
import 'aluminium.dart';

class StickerCollection extends StatefulWidget {
  final String username;
  final bool owner;
  // Transport seam: native callers pass the v1 repository and its reconnect
  // stream; the web alpha injects its own adapter. No platform services are
  // read here, so the whole widget compiles for Flutter web.
  final StickerBackend backend;
  final Stream<bool>? reloadStream;
  const StickerCollection(
      {super.key,
      required this.username,
      required this.owner,
      required this.backend,
      this.reloadStream});
  @override
  State<StickerCollection> createState() => _CollectionState();
}

class _CollectionState extends State<StickerCollection> {
  Collection? data;
  List<Placement> wall = [];
  bool book = false, editing = false, busy = false;
  String? error, selected;
  StreamSubscription<bool>? reconnect;
  int page = 0;
  double baseScale = 1, baseRotation = 0;
  @override
  void initState() {
    super.initState();
    reconnect = widget.reloadStream?.listen((online) {
      if (online && !busy && !editing && mounted) load();
    });
    load();
  }

  @override
  void dispose() {
    reconnect?.cancel();
    super.dispose();
  }

  Future<void> load() async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final d = await widget.backend.load(widget.username, widget.owner);
      if (mounted) {
        setState(() {
          data = d;
          wall = d.wall;
          editing = false;
          selected = null;
          page = 0;
        });
      }
    } catch (e) {
      if (mounted)
        setState(
            () => error = 'Не удалось загрузить подарки. Попробуйте обновить.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> save() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final result = await widget.backend.save(data!.revision, wall);
      if (mounted) {
        setState(() {
          data = Collection({
            ...result,
            'inventory': [
              for (final g in data!.gifts)
                {
                  'giftId': g.id,
                  'stickerId': g.art,
                  'note': g.note,
                  'fromUsername': g.from
                }
            ]
          });
          wall = data!.wall;
          editing = false;
          selected = null;
        });
      }
    } catch (e) {
      if (mounted)
        setState(
            () => error = 'Не удалось сохранить стену. Повторите попытку.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void inspect(Gift g) => showDialog(
      context: context,
      builder: (_) => VinylViewer(g.art, from: g.from, note: g.note));
  void startEdit() {
    setState(() {
      wall = [for (final p in data!.wall) Placement.parse(p.json(0))];
      editing = true;
      book = false;
    });
  }

  void add(Gift g) {
    if (wall.length >= 32 || wall.any((p) => p.id == g.id)) return;
    setState(() {
      wall.add(Placement(g.id));
      selected = g.id;
    });
  }

  @override
  Widget build(BuildContext ctx) {
    final gifts = data?.gifts ?? [];
    return Padding(
        padding: const EdgeInsets.only(top: 6),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(
                child: Text('Коллекция',
                    style: Theme.of(ctx)
                        .textTheme
                        .titleMedium
                        ?.copyWith(fontWeight: FontWeight.w700))),
            if (widget.owner && !book && data != null)
              TextButton.icon(
                icon: Icon(editing ? Icons.check : Icons.tune, size: 16),
                onPressed: busy
                    ? null
                    : editing
                        ? save
                        : startEdit,
                label: Text(editing ? 'Готово' : 'Оформить'),
              ),
            if (!widget.owner)
              TextButton.icon(
                  onPressed: () async {
                    final sent = await showDialog<bool>(
                        context: ctx,
                        builder: (_) => GiftDialog(widget.username,
                            backend: widget.backend));
                    if (sent == true && mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Подарок отправлен')));
                      load();
                    }
                  },
                  icon: const Icon(Icons.card_giftcard),
                  label: const Text('Подарить'))
          ]),
          if (!editing)
            Wrap(spacing: 6, children: [
              _CollectionMode(
                book: book,
                onChanged: (value) => setState(() => book = value),
              ),
              if (!busy)
                IconButton(
                    tooltip: 'Обновить подарки',
                    icon: const Icon(Icons.refresh, size: 18),
                    onPressed: load)
            ]),
          if (!editing) const SizedBox(height: 8),
          if (error != null)
            Text(error!, style: const TextStyle(color: Colors.redAccent)),
          if (busy) const LinearProgressIndicator(),
          if (book) ...[
            if (data != null) _book(gifts),
          ] else ...[
            LayoutBuilder(builder: (ctx, b) {
              final w = b.maxWidth, h = w * .69, side = w * .23;
              // The saved wall can reference a gift the inventory list does
              // not contain (partial load, server-side cleanup); skip such
              // placements instead of crashing the whole collection.
              final giftsById = {for (final g in gifts) g.id: g};
              return Container(
                  height: h,
                  decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(18),
                      boxShadow: const [
                        BoxShadow(
                            color: Colors.black38,
                            blurRadius: 16,
                            offset: Offset(0, 6))
                      ]),
                  clipBehavior: Clip.antiAlias,
                  child: Stack(children: [
                    const Positioned.fill(child: ReferenceLid()),
                    for (final p in wall)
                      if (giftsById[p.id] != null)
                        Positioned(
                            key: ValueKey(p.id),
                            left: p.x * (w - side),
                            top: p.y * (h - side),
                            width: side,
                            height: side,
                            child: Transform.rotate(
                                angle: p.rotation,
                                child: Transform.scale(
                                    scale: p.scale,
                                    child: GestureDetector(
                                        behavior: HitTestBehavior.opaque,
                                        onTap: () {
                                          if (editing) {
                                            setState(() => selected = p.id);
                                          } else {
                                            final g = giftsById[p.id];
                                            if (g != null) inspect(g);
                                          }
                                        },
                                        onScaleStart: editing && !busy
                                            ? (d) {
                                                baseScale = p.scale;
                                                baseRotation = p.rotation;
                                                setState(() {
                                                  wall.remove(p);
                                                  wall.add(p);
                                                  selected = p.id;
                                                });
                                              }
                                            : null,
                                        onScaleUpdate: editing && !busy
                                            ? (d) => setState(() {
                                                  p.x = (p.x +
                                                          d.focalPointDelta.dx /
                                                              (w - side))
                                                      .clamp(0, 1);
                                                  p.y = (p.y +
                                                          d.focalPointDelta.dy /
                                                              (h - side))
                                                      .clamp(0, 1);
                                                  p.scale =
                                                      (baseScale * d.scale)
                                                          .clamp(.5, 2);
                                                  p.rotation = math.atan2(
                                                      math.sin(baseRotation +
                                                          d.rotation),
                                                      math.cos(baseRotation +
                                                          d.rotation));
                                                })
                                            : null,
                                        child: DecoratedBox(
                                            decoration: BoxDecoration(
                                                border:
                                                    selected == p.id && editing
                                                        ? Border.all(
                                                            color: Colors.amber,
                                                            width: 2)
                                                        : null),
                                            child:
                                                stamp(giftsById[p.id]!.art))))))
                  ]));
            }),
            if (widget.owner && data != null && editing)
              Wrap(spacing: 8, children: [
                TextButton(
                    onPressed: busy
                        ? null
                        : () {
                            setState(() {
                              wall = data!.wall;
                              editing = false;
                              error = null;
                              selected = null;
                            });
                          },
                    child: const Text('Отмена')),
                if (selected != null)
                  TextButton(
                      onPressed: busy
                          ? null
                          : () => setState(() {
                                wall.removeWhere((v) => v.id == selected);
                                selected = null;
                              }),
                      child: const Text('Снять'))
              ]),
            if (editing)
              SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(children: [
                    for (final g
                        in gifts.where((g) => !wall.any((p) => p.id == g.id)))
                      InkWell(
                          onTap: busy ? null : () => add(g),
                          child: Padding(
                              padding: const EdgeInsets.all(5),
                              child: stamp(g.art)))
                  ]))
          ],
          if (!busy && data != null && gifts.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Text('Здесь появятся подаренные стикеры',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(ctx).colorScheme.onSurfaceVariant)),
            ),
        ]));
  }

  Future<void> inspectGroup(List<Gift> gifts) async {
    if (!widget.owner || gifts.length == 1) {
      inspect(gifts.first);
      return;
    }
    final chosen = await showModalBottomSheet<Gift>(
        context: context,
        showDragHandle: true,
        builder: (ctx) => SafeArea(
            child: ListView.builder(
                shrinkWrap: true,
                itemCount: gifts.length,
                itemBuilder: (_, i) => ListTile(
                    leading: stamp(gifts[i].art, size: 40),
                    title: Text('от @${gifts[i].from}'),
                    subtitle: Text(gifts[i].note ?? ''),
                    onTap: () => Navigator.pop(ctx, gifts[i])))));
    if (mounted && chosen != null) inspect(chosen);
  }

  Widget _book(List<Gift> gifts) {
    final groups = <String, List<Gift>>{};
    for (final g in gifts) {
      groups.putIfAbsent(g.art, () => []).add(g);
    }
    final entries = groups.entries.toList();
    if (entries.isEmpty) {
      return const Padding(
          padding: EdgeInsets.all(24),
          child: Text('В книжке пока нет наклеек'));
    }
    final pages = (entries.length / 2).ceil();
    return Column(children: [
      SizedBox(
          height: 140 + MediaQuery.textScalerOf(context).scale(66),
          child: PageView.builder(
              itemCount: pages,
              onPageChanged: (i) => setState(() => page = i),
              itemBuilder: (ctx, i) => Row(children: [
                    for (final e in entries.skip(i * 2).take(2))
                      Expanded(
                          child: Padding(
                              padding: const EdgeInsets.all(4),
                              child: ShadeFrosted(
                                  child: Column(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                    InkWell(
                                        onTap: () => inspectGroup(e.value),
                                        child: stamp(e.key)),
                                    Text(stickerNames[e.key] ?? ''),
                                    Text('×${e.value.length}'),
                                    if (widget.owner)
                                      TextButton(
                                          onPressed: wall.length >= 32 ||
                                                  e.value.every((g) => wall
                                                      .any((p) => p.id == g.id))
                                              ? null
                                              : () {
                                                  final available = e.value
                                                      .where((g) => !wall.any(
                                                          (p) => p.id == g.id));
                                                  if (available.isEmpty) return;
                                                  startEdit();
                                                  add(available.first);
                                                },
                                          child: const Text('Наклеить на стену',
                                              textAlign: TextAlign.center))
                                  ]))))
                  ]))),
      Text('${page + 1} / $pages')
    ]);
  }
}

class _CollectionMode extends StatelessWidget {
  const _CollectionMode({required this.book, required this.onChanged});

  final bool book;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: 184,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: context.shadeColor(ShadeColors.surfaceCard),
            borderRadius: BorderRadius.circular(12),
            border:
                Border.all(color: context.shadeColor(ShadeColors.greyBorder)),
          ),
          child: Stack(children: [
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedAlign(
                  duration: ShadeMotion.duration(context, 200),
                  curve: Curves.easeInOutCubic,
                  alignment: book
                      ? AlignmentDirectional.centerEnd
                      : AlignmentDirectional.centerStart,
                  child: FractionallySizedBox(
                    widthFactor: .5,
                    heightFactor: 1,
                    child: Padding(
                      padding: const EdgeInsets.all(3),
                      child: DecoratedBox(
                          decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(9),
                        color: context.shadeColor(ShadeColors.surfaceElevated),
                        border: Border.all(
                            color: context.shadeColor(ShadeColors.greyBorder)),
                      )),
                    ),
                  ),
                ),
              ),
            ),
            Material(
              type: MaterialType.transparency,
              child: Row(children: [
                Expanded(child: _segment(context, 'Стена', false)),
                Expanded(child: _segment(context, 'Книжка', true)),
              ]),
            ),
          ]),
        ),
      );

  Widget _segment(BuildContext context, String label, bool value) {
    final active = value == book;
    return Semantics(
      key: ValueKey('shade-collection-$label'),
      button: true,
      selected: active,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () {
          if (active) return;
          ShadeMotion.selection(context);
          onChanged(value);
        },
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: AnimatedDefaultTextStyle(
                  duration: ShadeMotion.duration(context, 180),
                  style: TextStyle(
                    color: context.shadeColor(active
                        ? ShadeColors.textPrimary
                        : ShadeColors.textSecondary),
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                  child: Text(label, maxLines: 1),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class GiftDialog extends StatefulWidget {
  final String to;
  final StickerBackend backend;
  const GiftDialog(this.to, {super.key, required this.backend});
  @override
  State<GiftDialog> createState() => _GiftDialogState();
}

class _GiftDialogState extends State<GiftDialog> {
  static const _art = 'flowers';
  String note = '', request = '', error = '';
  bool busy = false;
  Future<void> send() async {
    if (busy) return;
    if (request.isEmpty) {
      final r = math.Random.secure();
      request = List.generate(
          16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
    }
    setState(() => busy = true);
    try {
      await widget.backend.gift(widget.to, _art, note, request);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          error = '$e';
          busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext c) => AlertDialog(
          title: Text('Подарок для @${widget.to}'),
          content: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
            stamp(_art, size: 110),
            Text(stickerNames[_art]!),
            TextField(
                enabled: !busy,
                maxLength: 240,
                decoration: const InputDecoration(labelText: 'Личная записка'),
                onChanged: (v) {
                  note = v;
                  request = '';
                }),
            if (error.isNotEmpty)
              Text(error, style: const TextStyle(color: Colors.redAccent))
          ])),
          actions: [
            TextButton(
                onPressed: busy ? null : () => Navigator.pop(c),
                child: const Text('Отмена')),
            FilledButton(
                onPressed: busy ? null : send,
                child: Text(busy ? 'Отправка…' : 'Подарить'))
          ]);
}
