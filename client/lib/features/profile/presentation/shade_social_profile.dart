import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/data/chat_connections.dart';
import '../../../core/widgets/shade_connection.dart';
import '../../../core/widgets/shade_glass.dart';
import '../../../core/services/message_image.dart';
import '../../../core/theme/shade_theme.dart';
import '../../../core/widgets/shade_logo.dart';
import '../../../core/widgets/shade_motion.dart';
import '../../feed/shade_feed.dart';
import 'profile_share_native.dart'
    if (dart.library.js_interop) 'profile_share_web.dart';

class ShadeSocialProfile extends StatefulWidget {
  const ShadeSocialProfile({
    super.key,
    required this.viewer,
    required this.account,
    required this.name,
    required this.tag,
    required this.avatar,
    required this.request,
    required this.collection,
    this.aliases = const [],
    this.editName,
    this.editAvatar,
    this.settings,
    this.back,
    this.openChat,
    this.contact,
    this.connection,
    this.connectionAvailable = false,
    this.bottomPadding = 32,
  });

  final String viewer, account, name, tag;
  final Widget avatar, collection;
  final FeedRequest request;
  final List<String> aliases;
  final Future<void> Function(BuildContext)? editName, editAvatar;
  final VoidCallback? settings, back;
  final Future<void> Function()? openChat;
  final Widget? contact;
  final ChatConnection? connection;
  final bool connectionAvailable;
  final double bottomPadding;

  @override
  State<ShadeSocialProfile> createState() => _ShadeSocialProfileState();
}

class _ShadeSocialProfileState extends State<ShadeSocialProfile> {
  Map? _profile;
  Uint8List? _banner;
  bool _failed = false;
  bool _followingBusy = false;
  bool _openingChat = false;
  int _section = 0;
  int _generation = 0;

  bool get _owner => widget.account == widget.viewer;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final generation = ++_generation;
    try {
      final result = await widget
          .request('feed.profile', {'author': widget.account}) as Map;
      if (mounted && generation == _generation) _apply(result);
    } catch (_) {
      if (mounted && generation == _generation) setState(() => _failed = true);
    }
  }

  void _apply(Map result) {
    final source = result['banner'];
    Uint8List? image;
    if (source is String) {
      final current = _profile?['banner'];
      image = source == current ? _banner : base64Decode(source);
    }
    setState(() {
      _profile = result;
      _banner = image;
      _failed = false;
    });
  }

  Future<void> _follow() async {
    setState(() => _followingBusy = true);
    try {
      await widget.request('feed.follow', {
        'author': widget.account,
        'following': _profile?['following'] != true
      });
      if (mounted) await _load();
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Не удалось изменить подписку')));
    } finally {
      if (mounted) setState(() => _followingBusy = false);
    }
  }

  Future<void> _edit() async {
    final profile = _profile;
    final result = await ShadeGlass.showSheet<Map>(
      context,
      builder: (_) => _ProfileEditor(
        profile: profile,
        banner: _banner,
        request: widget.request,
        editName: widget.editName,
        editAvatar: widget.editAvatar,
      ),
    );
    if (mounted && result != null) {
      _generation++;
      _apply(result);
    }
  }

  Future<void> _message() async {
    final openChat = widget.openChat;
    if (openChat == null || _openingChat) return;
    setState(() => _openingChat = true);
    try {
      await openChat();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Не удалось открыть переписку')));
      }
    } finally {
      if (mounted) setState(() => _openingChat = false);
    }
  }

  Future<void> _share(BuildContext context) async {
    final tag = widget.tag;
    final shared = await shareProfileText('Профиль SHADE · $tag');
    if (shared || !context.mounted) return;
    try {
      await Clipboard.setData(ClipboardData(text: tag));
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Никнейм скопирован')),
        );
      }
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Не удалось скопировать никнейм')),
        );
      }
    }
  }

  Widget _header(BuildContext context) {
    final profile = _profile;
    final bio = profile?['bio'] as String? ?? '';
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      LayoutBuilder(builder: (context, bounds) {
        final height = _banner == null
            ? 100.0
            : (bounds.maxWidth * .43).clamp(142.0, 270.0);
        return Stack(children: [
          _Banner(
              bytes: _banner,
              height: height,
              alignment: (profile?['alignment'] as num?)?.toDouble() ?? 0),
          PositionedDirectional(
            top: 5,
            start: 10,
            end: 10,
            child: Row(children: [
              if (!_owner && widget.back != null)
                _ProfileIcon(
                    icon: Icons.arrow_back_rounded,
                    label: 'Назад к переписке',
                    pressed: widget.back!),
              const Spacer(),
              if (widget.settings case final settings?)
                _ProfileIcon(
                    icon: Icons.settings_outlined,
                    label: 'Настройки',
                    pressed: settings),
            ]),
          ),
          Padding(
            padding: EdgeInsets.only(top: height - 44),
            child: _Width(
                child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: DecoratedBox(
                decoration: const BoxDecoration(
                    color: Colors.black, shape: BoxShape.circle),
                child: Padding(
                    padding: const EdgeInsets.all(4), child: widget.avatar),
              ),
            )),
          ),
        ]);
      }),
      _Width(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const SizedBox(height: 4),
        Row(children: [
          Flexible(
              child: Text(widget.name,
                  style: const TextStyle(
                    fontSize: 29,
                    height: 1.12,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -.85,
                    color: ShadeColors.textPrimary,
                  ))),
          if (!_owner &&
              (widget.connectionAvailable || widget.connection != null))
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 4),
              child:
                  ShadeConnectionBadge(value: widget.connection, profile: true),
            ),
        ]),
        const SizedBox(height: 3),
        SelectableText(widget.tag,
            style: const TextStyle(
              fontSize: 14,
              color: ShadeColors.textSecondary,
            )),
        if (widget.aliases.isNotEmpty)
          SelectableText(
              'Также ${widget.aliases.map((alias) => '@$alias').join(', ')}',
              style:
                  const TextStyle(fontSize: 12, color: ShadeColors.textMuted)),
        if (bio.isNotEmpty)
          Padding(
              padding: const EdgeInsets.only(top: 9),
              child: Text(bio,
                  style: const TextStyle(fontSize: 14, height: 1.38))),
        if (_owner && profile != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Wrap(spacing: 16, runSpacing: 6, children: [
              _Count(
                  profile['posts'], ('публикация', 'публикации', 'публикаций')),
              _Count(profile['followers'],
                  ('подписчик', 'подписчика', 'подписчиков')),
              _Count(profile['followingCount'],
                  ('подписка', 'подписки', 'подписок')),
            ]),
          ),
        if (_failed)
          TextButton.icon(
            onPressed: _load,
            icon: const Icon(Icons.refresh_rounded, size: 18),
            label: const Text('Повторить загрузку профиля'),
          ),
        const SizedBox(height: 9),
        if (_owner)
          Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
            Expanded(
                child: ShadeFrosted(
              radius: 12,
              child: OutlinedButton(
                onPressed: _edit,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(48, 48),
                  visualDensity: VisualDensity.standard,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
                child: const Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.edit_outlined, size: 18),
                  SizedBox(width: 8),
                  Flexible(
                      child: Text('Редактировать профиль',
                          textAlign: TextAlign.center)),
                ]),
              ),
            )),
            const SizedBox(width: 8),
            SizedBox.square(
                dimension: 48,
                child: ShadeFrosted(
                  radius: 12,
                  child: IconButton.outlined(
                    tooltip: 'Поделиться',
                    onPressed: widget.tag.startsWith('@')
                        ? () => _share(context)
                        : null,
                    icon: const Icon(Icons.ios_share_rounded, size: 18),
                    style: IconButton.styleFrom(
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                )),
          ])
        else
          Wrap(spacing: 8, runSpacing: 8, children: [
            if (widget.openChat != null)
              FilledButton.icon(
                onPressed: _openingChat ? null : _message,
                icon: const Icon(Icons.chat_bubble_outline, size: 17),
                label: const Text('Написать'),
              ),
            OutlinedButton(
              onPressed: _followingBusy || profile == null ? null : _follow,
              child: Text(profile?['following'] == true
                  ? 'Вы подписаны'
                  : 'Подписаться'),
            ),
            if (widget.contact != null)
              OutlinedButton(
                  onPressed: () => ShadeGlass.showSheet<void>(
                        context,
                        builder: (_) => ConstrainedBox(
                          constraints: BoxConstraints(
                              maxHeight:
                                  MediaQuery.sizeOf(context).height * .72),
                          child: SingleChildScrollView(child: widget.contact!),
                        ),
                      ),
                  child: const Text('Настройки контакта')),
          ]),
        const SizedBox(height: 9),
        const Divider(height: 1, color: ShadeColors.greyBorder),
        ShadeFrosted(
            radius: 12,
            child: Stack(alignment: Alignment.bottomCenter, children: [
              Row(children: [
                for (final (index, label) in const [
                  (0, 'Публикации'),
                  (1, 'Медиа'),
                  (2, 'Подарки')
                ])
                  Expanded(child: _tab(context, index, label)),
              ]),
              Positioned.fill(
                child: IgnorePointer(
                  child: AnimatedAlign(
                    duration: ShadeMotion.duration(context, 230),
                    curve: Curves.easeInOutCubic,
                    alignment: AlignmentDirectional((_section - 1) * .75, 1),
                    child: FractionallySizedBox(
                      widthFactor: .11,
                      child: Container(
                        height: 2,
                        decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(2)),
                      ),
                    ),
                  ),
                ),
              ),
            ])),
        const Divider(height: 1, color: ShadeColors.greyBorder),
        const SizedBox(height: 12),
      ])),
    ]);
  }

  Widget _tab(BuildContext context, int index, String label) {
    final active = _section == index;
    return Semantics(
        selected: active,
        button: true,
        child: InkWell(
          splashFactory: NoSplash.splashFactory,
          highlightColor: Colors.transparent,
          hoverColor: Colors.transparent,
          onTap: () {
            if (active) return;
            ShadeMotion.selection(context);
            setState(() => _section = index);
          },
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 8),
              child: Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: AnimatedDefaultTextStyle(
                    duration: ShadeMotion.duration(context, 180),
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: active
                          ? ShadeColors.textPrimary
                          : const Color(0xFFB4B4BA),
                    ),
                    child: Text(label, maxLines: 1),
                  ),
                ),
              ),
            ),
          ),
        ));
  }

  @override
  Widget build(BuildContext context) => Theme(
        data: buildShadeTheme(),
        child: Builder(
            builder: (context) => Material(
                  color: Colors.black,
                  child: ShadeFeed(
                    viewer: widget.viewer,
                    author: widget.account,
                    request: widget.request,
                    bottomPadding: widget.bottomPadding,
                    profileHeader: _header(context),
                    collection: widget.collection,
                    showCollection: _section == 2,
                    media: _section == 1,
                    onPostsChanged: _load,
                  ),
                )),
      );
}

class _Count extends StatelessWidget {
  const _Count(this.number, this.label);
  final Object? number;
  final (String, String, String) label;

  @override
  Widget build(BuildContext context) {
    final count = number;
    if (count is! int) return const SizedBox.shrink();
    final word = count % 100 >= 11 && count % 100 <= 14
        ? label.$3
        : switch (count % 10) {
            1 => label.$1,
            2 || 3 || 4 => label.$2,
            _ => label.$3,
          };
    return Text.rich(
        TextSpan(children: [
          TextSpan(
              text: '$count\u00a0',
              style: const TextStyle(
                  fontWeight: FontWeight.w800, color: ShadeColors.textPrimary)),
          TextSpan(
              text: word,
              style: const TextStyle(color: ShadeColors.textSecondary)),
        ]),
        style: const TextStyle(fontSize: 13));
  }
}

class _Width extends StatelessWidget {
  const _Width({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Center(
          child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 660),
        child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: SizedBox(width: double.infinity, child: child)),
      ));
}

class _ProfileIcon extends StatelessWidget {
  const _ProfileIcon(
      {required this.icon, required this.label, required this.pressed});
  final IconData icon;
  final String label;
  final VoidCallback pressed;

  @override
  Widget build(BuildContext context) => ShadeFrosted(
      blur: true,
      radius: 24,
      child: IconButton(
        tooltip: label,
        onPressed: pressed,
        icon: Icon(icon, size: 21),
        style: IconButton.styleFrom(
            backgroundColor: Colors.transparent, foregroundColor: Colors.white),
      ));
}

class _Banner extends StatelessWidget {
  const _Banner(
      {required this.bytes, required this.height, required this.alignment});
  final Uint8List? bytes;
  final double height, alignment;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: height,
        width: double.infinity,
        child: Stack(fit: StackFit.expand, children: [
          if (bytes != null)
            Image.memory(bytes!,
                fit: BoxFit.cover,
                alignment: Alignment(0, alignment),
                gaplessPlayback: true)
          else
            const ColoredBox(
                color: Color(0xff171719),
                child: Align(
                  alignment: Alignment(.87, -.28),
                  child: Opacity(opacity: .24, child: ShadeLogo(size: 71)),
                )),
          const DecoratedBox(
              decoration: BoxDecoration(
                  gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Color(0x16000000),
              Colors.transparent,
              Color(0xdd000000),
              Colors.black
            ],
            stops: [0, .28, .83, 1],
          ))),
        ]),
      );
}

class _ProfileEditor extends StatefulWidget {
  const _ProfileEditor(
      {required this.profile,
      required this.banner,
      required this.request,
      this.editName,
      this.editAvatar});
  final Map? profile;
  final Future<void> Function(BuildContext)? editName, editAvatar;
  final Uint8List? banner;
  final FeedRequest request;

  @override
  State<_ProfileEditor> createState() => _ProfileEditorState();
}

class _ProfileEditorState extends State<_ProfileEditor> {
  late final _bio =
      TextEditingController(text: widget.profile?['bio'] as String? ?? '');
  late Uint8List? _banner = widget.banner;
  late double _alignment =
      (widget.profile?['alignment'] as num?)?.toDouble() ?? 0;
  bool _imageChanged = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _bio.dispose();
    super.dispose();
  }

  Future<void> _editIdentity(Future<void> Function(BuildContext) action) async {
    setState(() => _busy = true);
    try {
      await action(context);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pick() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final file = await ImagePicker().pickImage(source: ImageSource.gallery);
      if (file == null) return;
      if (await file.length() > 20 * 1024 * 1024) {
        throw const FormatException('Выберите фото размером до 20 МБ');
      }
      final bytes = await compute(prepareBannerImage, await file.readAsBytes());
      if (mounted)
        setState(() {
          _banner = bytes;
          _alignment = 0;
          _imageChanged = true;
        });
    } catch (_) {
      if (mounted)
        setState(() => _error =
            'Не удалось подготовить фото. Выберите другое изображение до 20 МБ.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    final banner = _banner;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await widget.request('feed.profile.save', {
        'bio': _bio.text,
        'revision': widget.profile?['revision'],
        'alignment': _alignment,
        if (_imageChanged)
          'banner': banner == null ? null : base64Encode(banner),
      }) as Map;
      if (mounted) Navigator.pop(context, result);
    } catch (error) {
      if (mounted)
        setState(() => _error = error.toString().contains('Profile changed')
            ? 'Профиль обновили на другом устройстве. Закройте редактор и обновите экран.'
            : 'Не удалось сохранить профиль. Проверьте подключение.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !_busy,
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
              20, 0, 20, 24 + MediaQuery.viewInsetsOf(context).bottom),
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Редактировать профиль',
                    style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 12),
                Wrap(spacing: 8, runSpacing: 4, children: [
                  if (widget.editName case final editName?)
                    TextButton.icon(
                      onPressed: _busy ? null : () => _editIdentity(editName),
                      icon: const Icon(Icons.badge_outlined, size: 18),
                      label: const Text('Изменить имя'),
                    ),
                  if (widget.editAvatar case final editAvatar?)
                    TextButton.icon(
                      onPressed: _busy ? null : () => _editIdentity(editAvatar),
                      icon: const Icon(Icons.account_circle_outlined, size: 18),
                      label: const Text('Изменить аватар'),
                    ),
                ]),
                if (widget.profile == null)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child:
                        Text('Био и обложка доступны после загрузки профиля.'),
                  )
                else ...[
                  _Banner(bytes: _banner, height: 170, alignment: _alignment),
                  if (_banner != null)
                    Slider(
                        value: _alignment,
                        min: -1,
                        max: 1,
                        semanticFormatterCallback: (value) =>
                            'Положение обложки ${((value + 1) * 50).round()}%',
                        onChanged: _busy
                            ? null
                            : (value) => setState(() => _alignment = value)),
                  Wrap(spacing: 8, children: [
                    TextButton.icon(
                        onPressed: _busy ? null : _pick,
                        icon: const Icon(Icons.photo_outlined),
                        label: Text(_banner == null
                            ? 'Загрузить фото'
                            : 'Заменить фото')),
                    if (_banner != null)
                      TextButton(
                          onPressed: _busy
                              ? null
                              : () => setState(() {
                                    _banner = null;
                                    _alignment = 0;
                                    _imageChanged = true;
                                  }),
                          child: const Text('Удалить фото')),
                  ]),
                  TextField(
                      controller: _bio,
                      maxLines: 3,
                      maxLength: 280,
                      enabled: !_busy,
                      decoration: const InputDecoration(labelText: 'О себе')),
                  if (_error != null) Text(_error!),
                  const SizedBox(height: 12),
                  FilledButton(
                      onPressed: _busy ? null : _save,
                      child: Text(_busy ? 'Подождите…' : 'Сохранить')),
                ],
              ]),
        ),
      );
}
