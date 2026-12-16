import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/data/chat_connections.dart';
import '../../../core/widgets/shade_connection.dart';
import '../../../core/widgets/shade_glass.dart';
import '../../../core/services/message_image.dart';
import '../../../core/theme/shade_theme.dart';
import '../../../core/widgets/avatar_frame.dart';
import '../../../core/widgets/shade_avatar_frame_picker.dart';
import '../../../core/widgets/shade_motion.dart';
import '../../feed/shade_feed.dart';
import 'profile_share_native.dart'
    if (dart.library.js_interop) 'profile_share_web.dart';
import 'shade_studio_motion.dart';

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
    this.editFrames,
    this.editableName,
    this.saveName,
    this.currentFrame,
    this.framePreview,
    this.saveFrame,
    this.settings,
    this.back,
    this.openChat,
    this.onFollowingChanged,
    this.contact,
    this.connection,
    this.bottomPadding = 32,
  });

  final String viewer, account, name, tag;
  final Widget avatar, collection;
  final FeedRequest request;
  final List<String> aliases;
  final Future<void> Function(BuildContext)? editName, editAvatar, editFrames;
  final String? editableName;
  final Future<void> Function(String name)? saveName;
  final AvatarFrame? currentFrame;
  final ShadeFramePreview? framePreview;
  final Future<void> Function(AvatarFrame frame)? saveFrame;
  final VoidCallback? settings, back, onFollowingChanged;
  final Future<void> Function()? openChat;
  final Widget? contact;
  final ChatConnection? connection;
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

  ValueNotifier<_ProfileIdentity>? _editingIdentity;
  _ProfileIdentity get _identity => (
        name: widget.name,
        tag: widget.tag,
        avatar: widget.avatar,
        editableName: widget.editableName,
        frame: widget.currentFrame,
        framePreview: widget.framePreview,
        profile: _profile,
        banner: _banner,
      );
  bool get _owner => widget.account == widget.viewer;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(ShadeSocialProfile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_owner &&
        oldWidget.account == widget.account &&
        oldWidget.viewer == widget.viewer) {
      final notifier = _editingIdentity;
      // The named route does not rebuild with the profile beneath it.
      if (notifier != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && identical(notifier, _editingIdentity)) {
            notifier.value = _identity;
          }
        });
      }
    }
    if (oldWidget.account == widget.account &&
        oldWidget.viewer == widget.viewer) {
      return;
    }
    // A previous account's open route must never receive this one's data.
    _editingIdentity = null;
    _profile = null;
    _banner = null;
    _failed = false;
    _followingBusy = false;
    _section = 0;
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
    _editingIdentity?.value = _identity;
  }

  Future<void> _follow() async {
    final profile = _profile;
    if (profile == null || _followingBusy) return;
    final generation = _generation;
    final wasFollowing = profile['following'] == true;
    setState(() => _followingBusy = true);
    try {
      final result = await widget.request('feed.follow', {
        'author': widget.account,
        'following': !wasFollowing,
      });
      if (!mounted || generation != _generation) return;
      final following = result is Map ? result['following'] : null;
      if (following is! bool) {
        throw const FormatException('Invalid follow state');
      }
      // The relay already confirms the new state; don't make it depend on
      // downloading the complete profile (including its banner) again.
      setState(() => _profile = {...profile, 'following': following});
      if (following != wasFollowing) widget.onFollowingChanged?.call();
    } catch (_) {
      if (mounted && generation == _generation) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Не удалось изменить подписку')));
      }
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _followingBusy = false);
      }
    }
  }

  Future<void> _edit() async {
    if (!_owner || _editingIdentity != null) return;
    ScaffoldMessenger.maybeOf(context)?.removeCurrentSnackBar();
    final account = widget.account;
    final viewer = widget.viewer;
    final identity = ValueNotifier(_identity);
    _editingIdentity = identity;
    bool currentOwner() =>
        mounted &&
        widget.account == account &&
        widget.viewer == viewer &&
        identical(_editingIdentity, identity);

    // Resolve each action at interaction time. The owner route can receive
    // fresher avatar revisions while this editor is on top of it.
    Future<void> Function(T)? guarded<T>(
      Future<void> Function(T)? Function() read,
    ) =>
        read() == null
            ? null
            : (value) async {
                final action = currentOwner() ? read() : null;
                if (action == null) throw StateError('Profile changed');
                await action(value);
                if (!currentOwner()) throw StateError('Profile changed');
              };
    final route = MaterialPageRoute<void>(
      builder: (_) => _ProfileEditor(
        identity: identity,
        editName: guarded<BuildContext>(() => widget.editName),
        editAvatar: guarded<BuildContext>(() => widget.editAvatar),
        editFrames:
            guarded<BuildContext>(() => widget.editFrames ?? widget.editAvatar),
        saveName: guarded<String>(() => widget.saveName),
        saveFrame: guarded<AvatarFrame>(() => widget.saveFrame),
        saveProfile: (data) async {
          if (!currentOwner()) throw StateError('Profile changed');
          final result = await widget.request('feed.profile.save', data) as Map;
          if (!currentOwner()) throw StateError('Profile changed');
          _generation++;
          _apply(result);
          return result;
        },
      ),
    );
    try {
      await Navigator.of(context).push(route);
    } finally {
      if (identical(_editingIdentity, identity)) _editingIdentity = null;
      // The old route can still paint during its exit transition.
      await route.completed;
      identity.dispose();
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
        // Reserve the cover's space before the image arrives. Late network
        // responses must not move the account actions under a user's finger.
        final height = (bounds.maxWidth * .40).clamp(122.0, 224.0);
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
            padding: EdgeInsets.only(top: height - 54),
            child: _Width(
                child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: TweenAnimationBuilder<double>(
                key: ValueKey((widget.viewer, widget.account)),
                duration: ShadeMotion.duration(context, 240),
                curve: Curves.easeOutCubic,
                tween: Tween(begin: .91, end: 1),
                builder: (_, value, child) => Transform.scale(
                    scale: value,
                    alignment: Alignment.bottomCenter,
                    child: child),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                      color: context.shadeColor(ShadeColors.black),
                      shape: BoxShape.circle),
                  child: Padding(
                      padding: const EdgeInsets.all(4), child: widget.avatar),
                ),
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
                  style: TextStyle(
                    fontSize: 26,
                    height: 1.12,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -.85,
                    color: context.shadeColor(ShadeColors.textPrimary),
                  ))),
          if (!_owner && widget.connection != null)
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 4),
              child:
                  ShadeConnectionBadge(value: widget.connection, profile: true),
            ),
        ]),
        const SizedBox(height: 3),
        SelectableText(widget.tag,
            style: TextStyle(
              fontSize: 14,
              color: context.shadeColor(ShadeColors.textSecondary),
            )),
        if (widget.aliases.isNotEmpty)
          SelectableText(
              'Также ${widget.aliases.map((alias) => '@$alias').join(', ')}',
              style: TextStyle(
                  fontSize: 12,
                  color: context.shadeColor(ShadeColors.textMuted))),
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
                child: ShadeTapScale(
              child: FilledButton(
                onPressed: _edit,
                style: FilledButton.styleFrom(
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
                child: ShadeTapScale(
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
            OutlinedButton.icon(
              onPressed: _followingBusy || profile == null ? null : _follow,
              icon: SizedBox.square(
                dimension: 17,
                child: AnimatedSwitcher(
                  duration: ShadeMotion.duration(context, 160),
                  switchInCurve: Curves.easeOutCubic,
                  transitionBuilder: (child, progress) => ScaleTransition(
                    scale: progress,
                    child: child,
                  ),
                  child: _followingBusy
                      ? const ShadeLoadingIndicator()
                      : Icon(
                          profile?['following'] == true
                              ? Icons.check_rounded
                              : Icons.add_rounded,
                          key: ValueKey(profile?['following'] == true),
                          size: 17,
                        ),
                ),
              ),
              label: Text(profile?['following'] == true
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
        const SizedBox(height: 16),
        DecoratedBox(
          decoration: BoxDecoration(
              color: context.shadeColor(ShadeColors.surfaceDark),
              borderRadius: BorderRadius.circular(14)),
          child: Stack(children: [
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedAlign(
                  duration: ShadeMotion.duration(context, 220),
                  curve: Curves.easeOutCubic,
                  alignment: AlignmentDirectional(_section - 1.0, 0),
                  child: FractionallySizedBox(
                    widthFactor: 1 / 3,
                    heightFactor: 1,
                    child: Padding(
                      padding: const EdgeInsets.all(3),
                      child: DecoratedBox(
                        key: const Key('shade-profile-thumb'),
                        decoration: BoxDecoration(
                          color:
                              context.shadeColor(ShadeColors.surfaceElevated),
                          border: Border.all(
                            color: context.shadeColor(ShadeColors.greyBorder),
                            width: .5,
                          ),
                          borderRadius: BorderRadius.circular(11),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Row(children: [
              for (final (index, label) in const [
                (0, 'Публикации'),
                (1, 'Медиа'),
                (2, 'Подарки')
              ])
                Expanded(child: _tab(context, index, label)),
            ]),
          ]),
        ),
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
                      fontFamily: 'Roboto',
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: context.shadeColor(active
                          ? ShadeColors.textPrimary
                          : ShadeColors.textSecondary),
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
  Widget build(BuildContext context) => Material(
        color: context.shadeColor(ShadeColors.black),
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
              style: TextStyle(
                  fontWeight: FontWeight.w800,
                  color: context.shadeColor(ShadeColors.textPrimary))),
          TextSpan(
              text: word,
              style: TextStyle(
                  color: context.shadeColor(ShadeColors.textSecondary))),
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
      child: ShadeTapScale(
        child: IconButton(
          tooltip: label,
          onPressed: pressed,
          icon: Icon(icon, size: 21),
          style: IconButton.styleFrom(
            minimumSize: const Size.square(48),
            backgroundColor: Colors.transparent,
            foregroundColor: context.shadeColor(ShadeColors.textPrimary),
          ),
        ),
      ));
}

class _Banner extends StatelessWidget {
  const _Banner({
    required this.bytes,
    required this.height,
    required this.alignment,
    this.studio = false,
  });
  final Uint8List? bytes;
  final double height, alignment;
  final bool studio;

  @override
  Widget build(BuildContext context) {
    final canvas = context
        .shadeColor(studio ? ShadeColors.chatListCanvas : ShadeColors.black);
    final ink = context.shadeColor(ShadeColors.textPrimary);
    return SizedBox(
      height: height,
      width: double.infinity,
      child: Stack(fit: StackFit.expand, children: [
        if (bytes != null)
          Image.memory(bytes!,
              fit: BoxFit.cover,
              alignment: Alignment(0, alignment),
              gaplessPlayback: false)
        else
          RepaintBoundary(
            child: CustomPaint(painter: _FoldedCover(canvas, ink)),
          ),
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                canvas.withValues(alpha: bytes == null ? 1 : .12),
                canvas.withValues(alpha: 0),
                canvas.withValues(alpha: 0),
                canvas,
              ],
              stops: const [0, .14, .48, 1],
            ),
          ),
        ),
      ]),
    );
  }
}

/// A static, resolution-independent folded metal print for empty covers.
/// The editor and the profile use the same drawing and crop geometry.
class _FoldedCover extends CustomPainter {
  const _FoldedCover(this.paper, this.ink);
  final Color paper, ink;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final bounds = Offset.zero & size;
    final brush = Paint();
    Color tint(double opacity) => Color.lerp(paper, ink, opacity)!;
    canvas.clipRect(bounds);
    canvas.drawRect(bounds, brush..color = paper);
    void fold(Path edge, Alignment light, List<double> shades) {
      brush.shader = LinearGradient(
        begin: light,
        end: -light,
        colors: shades.map(tint).toList(),
      ).createShader(bounds);
      canvas.drawPath(
        Path.from(edge)
          ..lineTo(w, h)
          ..lineTo(0, h)
          ..close(),
        brush,
      );
      canvas.drawPath(
          edge,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = .7
            ..color = ink.withValues(alpha: .28));
    }

    fold(
      Path()
        ..moveTo(0, .12 * h)
        ..cubicTo(.26 * w, -.23 * h, .27 * w, .96 * h, .65 * w, .26 * h)
        ..cubicTo(.82 * w, -.09 * h, .94 * w, .07 * h, w, .29 * h),
      const Alignment(-.7, -1),
      [.02, .36, .12, .02, .41, .06],
    );
    fold(
      Path()
        ..moveTo(0, .62 * h)
        ..cubicTo(.25 * w, -.58 * h, .33 * w, 1.18 * h, .72 * w, .29 * h)
        ..cubicTo(.85 * w, .03 * h, .94 * w, .02 * h, w, .08 * h),
      const Alignment(-1, .6),
      [.06, .43, .04, .01, .16, .64, .06],
    );
    fold(
      Path()
        ..moveTo(0, .33 * h)
        ..cubicTo(.26 * w, .04 * h, .32 * w, 1.44 * h, .73 * w, .52 * h)
        ..cubicTo(.84 * w, .28 * h, .92 * w, .17 * h, w, .24 * h),
      const Alignment(1, .9),
      [.04, .2, .01, .04, .48, .02],
    );
    fold(
      Path()
        ..moveTo(0, .80 * h)
        ..cubicTo(.26 * w, .30 * h, .36 * w, 1.18 * h, .76 * w, .66 * h)
        ..cubicTo(.84 * w, .55 * h, .92 * w, .34 * h, w, .06 * h),
      const Alignment(-1, -.2),
      [.15, .02, .08, .03, .02, .39],
    );
  }

  @override
  bool shouldRepaint(_FoldedCover oldDelegate) =>
      oldDelegate.ink != ink || oldDelegate.paper != paper;
}

typedef ShadeFramePreview = Widget Function(AvatarFrame frame, double size);
typedef _ProfileIdentity = ({
  String name,
  String tag,
  Widget avatar,
  String? editableName,
  AvatarFrame? frame,
  ShadeFramePreview? framePreview,
  Map? profile,
  Uint8List? banner,
});

enum _ProfileEditTab {
  name('Имя'),
  photo('Фото'),
  frames('Рамки'),
  bio('О себе'),
  cover('Обложка');

  const _ProfileEditTab(this.label);
  final String label;
}

class _ProfileEditor extends StatefulWidget {
  const _ProfileEditor({
    required this.identity,
    required this.saveProfile,
    this.editName,
    this.editAvatar,
    this.editFrames,
    this.saveName,
    this.saveFrame,
  });
  final Future<void> Function(BuildContext)? editName, editAvatar, editFrames;
  final Future<void> Function(String)? saveName;
  final Future<void> Function(AvatarFrame)? saveFrame;
  final Future<Map> Function(Map<String, dynamic>) saveProfile;
  final ValueListenable<_ProfileIdentity> identity;

  @override
  State<_ProfileEditor> createState() => _ProfileEditorState();
}

class _ProfileEditorState extends State<_ProfileEditor> {
  late _ProfileIdentity _identity = widget.identity.value;
  late String _savedName = _identity.editableName ?? '';
  late AvatarFrame _savedFrame = _identity.frame ?? AvatarFrame.none;
  late final _name = TextEditingController(text: _savedName);
  late AvatarFrame _frame = _savedFrame;

  late Map? _profile = _identity.profile;
  String get _savedBio => _profile?['bio'] as String? ?? '';
  double get _savedAlignment =>
      ((_profile?['alignment'] as num?)?.toDouble() ?? 0).clamp(-1.0, 1.0);
  late final _bio = TextEditingController(text: _savedBio);
  late Uint8List? _banner = _identity.banner;
  late double _alignment = _savedAlignment;
  bool _imageChanged = false;

  _ProfileEditTab _section = _ProfileEditTab.name;
  bool _busy = false;
  bool _confirmingClose = false;
  bool _saved = false;
  String? _error;

  bool get _inlineFrames =>
      widget.saveFrame != null && _identity.framePreview != null;

  List<_ProfileEditTab> get _tabs => [
        if (widget.saveName != null || widget.editName != null)
          _ProfileEditTab.name,
        if (widget.editAvatar != null) _ProfileEditTab.photo,
        if (_inlineFrames || widget.editFrames != null) _ProfileEditTab.frames,
        if (_profile != null) ...[_ProfileEditTab.bio, _ProfileEditTab.cover],
      ];

  bool _changed(_ProfileEditTab tab) => switch (tab) {
        _ProfileEditTab.name => _name.text.trim() != _savedName,
        _ProfileEditTab.photo => false,
        _ProfileEditTab.frames => _frame != _savedFrame,
        _ProfileEditTab.bio => _bio.text != _savedBio,
        _ProfileEditTab.cover => _imageChanged || _alignment != _savedAlignment,
      };

  bool get _dirty => _ProfileEditTab.values.any(_changed);
  bool _valid(_ProfileEditTab tab) => switch (tab) {
        _ProfileEditTab.name =>
          _name.text.trim().isNotEmpty && _name.text.trim().length <= 64,
        _ProfileEditTab.bio => _bio.text.length <= 280,
        _ => true,
      };

  @override
  void initState() {
    super.initState();
    widget.identity.addListener(_refresh);
  }

  // Local drafts win over a late initial load or a refresh from the photo
  // editor. Compare incoming values with the last *remote* snapshot: a
  // provider rebuild with stale data must not undo an acknowledged save.
  void _refresh() {
    final next = widget.identity.value;
    setState(() {
      if (_identity.editableName != next.editableName &&
          next.editableName != null) {
        final keep = _changed(_ProfileEditTab.name);
        _savedName = next.editableName!;
        if (!keep && _name.text != _savedName) _name.text = _savedName;
      }
      if (_identity.frame != next.frame && next.frame != null) {
        final keep = _changed(_ProfileEditTab.frames);
        _savedFrame = next.frame!;
        if (!keep) _frame = _savedFrame;
      }
      if (_profile == null && next.profile != null) {
        _profile = next.profile;
        _bio.text = _savedBio;
        _banner = next.banner;
        _alignment = _savedAlignment;
      }
      _identity = next;
    });
  }

  @override
  void dispose() {
    widget.identity.removeListener(_refresh);
    _name.dispose();
    _bio.dispose();
    super.dispose();
  }

  Future<void> _close() async {
    if (_busy || _confirmingClose || !mounted) return;
    if (_dirty) {
      _confirmingClose = true;
      final discard = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Отменить изменения?'),
          content: const Text('Несохранённые изменения профиля пропадут.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Продолжить редактировать'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Не сохранять'),
            ),
          ],
        ),
      );
      _confirmingClose = false;
      if (discard != true || !mounted) return;
    }
    Navigator.of(context).pop();
  }

  void _edit([VoidCallback? change]) => setState(() {
        change?.call();
        _error = null;
        _saved = false;
      });

  Future<void> _run(
    Future<void> Function() action,
    String failure,
  ) async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    _edit(() => _busy = true);
    try {
      await action();
    } catch (error) {
      if (mounted) {
        setState(() => _error = error.toString().contains('Profile changed')
            ? 'Профиль изменился. Откройте редактор заново.'
            : failure);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pick() => _run(() async {
        final file = await ImagePicker().pickImage(
          source: ImageSource.gallery,
          requestFullMetadata: false,
        );
        if (file == null || !mounted) return;
        if (await file.length() > 20 * 1024 * 1024) {
          throw const FormatException('Выберите фото размером до 20 МБ');
        }
        final bytes =
            await compute(prepareBannerImage, await file.readAsBytes());
        if (mounted) {
          setState(() {
            _banner = bytes;
            _alignment = 0;
            _imageChanged = true;
          });
        }
      }, 'Не удалось подготовить фото. Выберите другое изображение до 20 МБ.');

  Future<void> _save(_ProfileEditTab tab) async {
    if (!_changed(tab) || !_valid(tab)) return;
    await _run(() async {
      switch (tab) {
        case _ProfileEditTab.name:
          final name = _name.text.trim();
          await widget.saveName!(name);
          if (!mounted) return;
          _savedName = name;
          _name.text = name;
        case _ProfileEditTab.frames:
          final frame = _frame;
          await widget.saveFrame!(frame);
          if (!mounted) return;
          _savedFrame = frame;
          _frame = frame;
        case _ProfileEditTab.bio:
        case _ProfileEditTab.cover:
          // Feed writes require both fields. Send the *acknowledged* value
          // from the other tab, never that tab's unfinished work.
          final cover = tab == _ProfileEditTab.cover;
          final result = await widget.saveProfile({
            'bio': cover ? _savedBio : _bio.text,
            'revision': _profile?['revision'],
            'alignment': cover ? _alignment : _savedAlignment,
            if (cover && _imageChanged)
              'banner': _banner == null ? null : base64Encode(_banner!),
          });
          if (!mounted) return;
          _profile = result;
          if (cover) {
            _banner = _identity.banner;
            _alignment = _savedAlignment;
            _imageChanged = false;
          } else {
            _bio.text = _savedBio;
          }
          if (!_dirty) {
            Navigator.of(context).pop();
            return;
          }
        case _ProfileEditTab.photo:
          return;
      }
      setState(() => _saved = true);
    }, 'Не удалось сохранить. Проверьте подключение и повторите.');
  }

  Widget _field({required bool bio}) {
    final controller = bio ? _bio : _name;
    final text = bio ? controller.text : controller.text.trim();
    final limit = bio ? 280 : 64;
    final invalid =
        text.length > limit || (!bio && text.isEmpty && _savedName.isNotEmpty);
    final border = OutlineInputBorder(
      borderSide: BorderSide(color: context.shadeColor(ShadeColors.greyBorder)),
      borderRadius: BorderRadius.circular(12),
    );
    return TextField(
      key: ValueKey(
          bio ? 'shade-profile-bio-field' : 'shade-profile-name-field'),
      enabled: !_busy,
      controller: controller,
      maxLines: bio ? 4 : 1,
      maxLength: limit,
      textCapitalization:
          bio ? TextCapitalization.sentences : TextCapitalization.words,
      onChanged: (_) => _edit(),
      decoration: InputDecoration(
        labelText: bio ? 'О себе' : 'Отображаемое имя',
        hintText: bio ? 'Расскажите о себе' : _identity.name,
        floatingLabelBehavior: FloatingLabelBehavior.always,
        fillColor: context.shadeColor(ShadeColors.surfaceDark),
        enabledBorder: border,
        focusedBorder: border.copyWith(
          borderSide:
              BorderSide(color: context.shadeColor(ShadeColors.textPrimary)),
        ),
        counterText: '${text.length} / $limit',
        errorText: invalid
            ? (text.isEmpty ? 'Введите имя' : 'Не более $limit символов')
            : null,
      ),
    );
  }

  Widget _action(IconData icon, String label, VoidCallback? action) => InkWell(
        onTap: _busy ? null : action,
        borderRadius: BorderRadius.circular(10),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 52),
          child: Row(children: [
            const SizedBox(width: 4),
            Icon(icon,
                size: 21, color: context.shadeColor(ShadeColors.textSecondary)),
            const SizedBox(width: 14),
            Expanded(
                child: Text(label,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                    ))),
            const SizedBox(width: 8),
            Icon(Icons.chevron_right_rounded,
                size: 20, color: context.shadeColor(ShadeColors.textMuted)),
          ]),
        ),
      );

  Widget _open(IconData icon, String label,
          Future<void> Function(BuildContext)? action) =>
      _action(
          icon,
          label,
          action == null
              ? null
              : () => _run(() => action(context),
                  'Не удалось открыть настройки профиля.'));

  Widget _panel(_ProfileEditTab tab) => switch (tab) {
        _ProfileEditTab.name => widget.saveName != null
            ? _field(bio: false)
            : _open(Icons.badge_outlined, 'Изменить имя', widget.editName),
        _ProfileEditTab.photo => _open(Icons.add_photo_alternate_outlined,
            'Изменить аватар', widget.editAvatar),
        _ProfileEditTab.frames => _inlineFrames
            ? ShadeAvatarFramePicker(
                key: const ValueKey('shade-profile-editor-frame-picker'),
                selected: _frame,
                onSelected:
                    _busy ? null : (frame) => _edit(() => _frame = frame),
                preview: _identity.framePreview!,
              )
            : _open(Icons.filter_frames_outlined, 'Выбрать рамку',
                widget.editFrames),
        _ProfileEditTab.bio => _field(bio: true),
        _ProfileEditTab.cover => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _action(Icons.add_photo_alternate_outlined,
                  _banner == null ? 'Загрузить фото' : 'Заменить фото', _pick),
              if (_banner != null) ...[
                const Divider(height: 1),
                _alignmentControl(),
                const Divider(height: 1),
                _action(
                    Icons.delete_outline_rounded,
                    'Удалить фото',
                    () => _edit(() {
                          _banner = null;
                          _alignment = 0;
                          _imageChanged = _profile?['banner'] != null;
                        })),
              ],
            ],
          ),
      };

  Widget _alignmentControl() {
    void adjust(double delta) =>
        _edit(() => _alignment = (_alignment + delta).clamp(-1.0, 1.0));
    final slider = Slider(
      value: _alignment,
      min: -1,
      max: 1,
      semanticFormatterCallback: (value) =>
          'Положение обложки ${((value + 1) * 50).round()}%',
      onChanged: _busy ? null : (value) => _edit(() => _alignment = value),
    );
    // The web engine's semantic range input can intercept unrelated taps.
    // The two visible buttons are operable on all supported clients.
    return Row(children: [
      IconButton(
        tooltip: 'Сместить кадр вверх',
        onPressed: _busy || _alignment <= -1 ? null : () => adjust(-.1),
        icon: const Icon(Icons.keyboard_arrow_up_rounded),
      ),
      Expanded(child: kIsWeb ? ExcludeSemantics(child: slider) : slider),
      IconButton(
        tooltip: 'Сместить кадр вниз',
        onPressed: _busy || _alignment >= 1 ? null : () => adjust(.1),
        icon: const Icon(Icons.keyboard_arrow_down_rounded),
      ),
    ]);
  }

  Widget _toolbar(_ProfileEditTab? tab) {
    final enabled = tab != null && _changed(tab) && _valid(tab) && !_busy;
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(4, 2, 8, 2),
      child: Row(children: [
        IconButton(
          onPressed: _busy ? null : _close,
          icon: const Icon(Icons.close_rounded, size: 22),
          tooltip: 'Закрыть редактор',
        ),
        const SizedBox(width: 4),
        const Expanded(
            flex: 5,
            child: Text('Профиль',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 19,
                    letterSpacing: -.4))),
        if (_busy)
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 14),
            child:
                SizedBox.square(dimension: 18, child: ShadeLoadingIndicator()),
          )
        else
          Flexible(
            flex: 6,
            child: Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton(
                key: const ValueKey('shade-profile-editor-save'),
                style: TextButton.styleFrom(
                  minimumSize: const Size(48, 48),
                  foregroundColor: context.shadeColor(ShadeColors.textPrimary),
                  disabledForegroundColor:
                      context.shadeColor(ShadeColors.textMuted),
                  textStyle: const TextStyle(
                      fontFamily: 'Roboto',
                      fontSize: 14,
                      fontWeight: FontWeight.w700),
                ),
                onPressed: enabled ? () => _save(tab) : null,
                child: Text(_saved ? 'Сохранено' : 'Сохранить'),
              ),
            ),
          ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tabs = _tabs;
    final selected = tabs.contains(_section) ? _section : tabs.firstOrNull;
    return PopScope(
      canPop: !_busy && !_dirty,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _close();
      },
      child: Scaffold(
        backgroundColor: context.shadeColor(ShadeColors.chatListCanvas),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _toolbar(selected),
                  Expanded(
                    child: SingleChildScrollView(
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      padding: const EdgeInsets.only(bottom: 24),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _preview(),
                          if (selected != null) ...[
                            _SectionStrip(
                              tabs: tabs,
                              selected: selected,
                              changed: _changed,
                              onSelected: _busy
                                  ? null
                                  : (tab) {
                                      FocusScope.of(context).unfocus();
                                      ShadeMotion.selection(context);
                                      _edit(() => _section = tab);
                                    },
                            ),
                            Padding(
                              padding: EdgeInsets.fromLTRB(
                                  16,
                                  selected == _ProfileEditTab.frames ? 8 : 24,
                                  16,
                                  0),
                              child: ShadeStudioMotion.section(
                                index: tabs.indexOf(selected),
                                child: _panel(selected),
                              ),
                            ),
                          ],
                          if (_profile == null)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
                              child: Text(
                                'Био и обложка доступны после загрузки профиля.',
                                style: TextStyle(
                                    color: context
                                        .shadeColor(ShadeColors.textSecondary)),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  if (_error case final error?)
                    Semantics(
                      liveRegion: true,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                        child: Text(error,
                            style: TextStyle(
                                color: Theme.of(context).colorScheme.error)),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _preview() => LayoutBuilder(
        builder: (context, bounds) {
          final compact = MediaQuery.sizeOf(context).height < 720;
          final width = bounds.maxWidth;
          // Keep the uploaded image's real aspect ratio. Only the generated
          // cover is flexible on short displays.
          final height = compact && _banner == null
              ? 115.0
              : (width * .40).clamp(122.0, 224.0);
          final side = compact ? 96.0 : (width * .33).clamp(104.0, 136.0);
          final bio = _bio.text.trim();
          final name = _name.text.trim();
          final avatar = _identity.framePreview?.call(_frame, side) ??
              SizedBox.square(
                  dimension: side, child: FittedBox(child: _identity.avatar));
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Stack(
                alignment: Alignment.topCenter,
                children: [
                  _Banner(
                      bytes: _banner,
                      height: height,
                      alignment: _alignment,
                      studio: true),
                  Padding(
                    padding: EdgeInsets.only(top: height - side * .72),
                    child: ShadeStudioMotion.frame(
                      key:
                          const ValueKey('shade-profile-editor-preview-avatar'),
                      selection: _frame,
                      child: avatar,
                    ),
                  ),
                ],
              ),
              SizedBox(height: compact ? 6 : 10),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(
                  name.isEmpty ? _identity.name : name,
                  key: const ValueKey('shade-profile-editor-preview-name'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 25,
                      height: 1.12,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -.75),
                ),
              ),
              const SizedBox(height: 4),
              Text(_identity.tag,
                  maxLines: 1,
                  textAlign: TextAlign.center,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 14,
                      color: context.shadeColor(ShadeColors.textSecondary))),
              if (bio.isNotEmpty) ...[
                SizedBox(height: compact ? 6 : 9),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 28),
                  child: Text(bio,
                      key: const ValueKey('shade-profile-editor-preview-bio'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 14, height: 1.38)),
                ),
              ],
              SizedBox(height: compact ? 8 : 22),
            ],
          );
        },
      );
}

class _SectionStrip extends StatelessWidget {
  const _SectionStrip({
    required this.tabs,
    required this.selected,
    required this.changed,
    required this.onSelected,
  });

  final List<_ProfileEditTab> tabs;
  final _ProfileEditTab selected;
  final bool Function(_ProfileEditTab) changed;
  final ValueChanged<_ProfileEditTab>? onSelected;

  @override
  Widget build(BuildContext context) {
    final ink = context.shadeColor(ShadeColors.textPrimary);
    final secondary = context.shadeColor(ShadeColors.textSecondary);
    return Semantics(
      label: 'Разделы редактора профиля',
      child: LayoutBuilder(builder: (context, bounds) {
        final slot = math.max(
          (bounds.maxWidth - 16) / tabs.length,
          MediaQuery.textScalerOf(context).scale(13) * 5,
        );
        return DecoratedBox(
          decoration: BoxDecoration(
            border: Border(
                bottom: BorderSide(
                    color: context.shadeColor(ShadeColors.greyBorder),
                    width: .75)),
          ),
          child: SingleChildScrollView(
            key: const ValueKey('shade-profile-editor-sections'),
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Stack(children: [
              Row(children: [
                for (final (index, tab) in tabs.indexed)
                  Semantics(
                    key: ValueKey('shade-profile-editor-${tab.name}'),
                    button: true,
                    selected: tab == selected,
                    enabled: onSelected != null,
                    hint: changed(tab) ? 'Есть несохранённые изменения' : null,
                    child: InkWell(
                      onTap: onSelected == null
                          ? null
                          : () {
                              if (tab != selected) onSelected!(tab);
                            },
                      child: SizedBox(
                        width: slot,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          child: Column(children: [
                            ExcludeSemantics(
                              child: Stack(clipBehavior: Clip.none, children: [
                                Text('0${index + 1}',
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w500,
                                      letterSpacing: 1,
                                      color: tab == selected ? ink : secondary,
                                    )),
                                if (changed(tab))
                                  PositionedDirectional(
                                    top: 0,
                                    end: -8,
                                    child: DecoratedBox(
                                      decoration: BoxDecoration(
                                          shape: BoxShape.circle, color: ink),
                                      child:
                                          const SizedBox.square(dimension: 4),
                                    ),
                                  ),
                              ]),
                            ),
                            const SizedBox(height: 4),
                            Text(tab.label,
                                maxLines: 1,
                                textAlign: TextAlign.center,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: tab == selected
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  color: tab == selected ? ink : secondary,
                                )),
                          ]),
                        ),
                      ),
                    ),
                  ),
              ]),
              AnimatedPositionedDirectional(
                duration: MediaQuery.accessibleNavigationOf(context)
                    ? Duration.zero
                    : ShadeMotion.duration(context, 190),
                curve: Curves.easeOutCubic,
                bottom: 0,
                start: tabs.indexOf(selected) * slot + 8,
                width: slot - 16,
                child: ColoredBox(color: ink, child: const SizedBox(height: 2)),
              ),
            ]),
          ),
        );
      }),
    );
  }
}
