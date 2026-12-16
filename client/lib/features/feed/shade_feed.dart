import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/services/message_image.dart';
import '../../core/theme/shade_theme.dart';
import '../../core/widgets/avatar_view.dart';
import '../../core/widgets/shade_glass.dart';
import '../../core/widgets/shade_motion.dart';
import '../../core/widgets/shade_states.dart';
import '../chats/presentation/widgets/chat_photo_size.dart';
import 'post_video.dart';

typedef FeedRequest = Future<Object?> Function(String, Map<String, dynamic>);

class ShadeFeed extends StatefulWidget {
  const ShadeFeed({
    super.key,
    required this.viewer,
    required this.request,
    this.author,
    this.avatar,
    this.bottomPadding = 24,
    this.refreshVersion = 0,
    this.profileHeader,
    this.collection,
    this.media = false,
    this.showCollection = false,
    this.onPostsChanged,
    this.openAuthor,
  });

  final String viewer;
  final FeedRequest request;
  final String? author;
  final Widget Function(String, double)? avatar;
  final double bottomPadding;
  final int refreshVersion;
  final Widget? profileHeader, collection;
  final bool media, showCollection;
  final VoidCallback? onPostsChanged;
  final Future<void> Function(String)? openAuthor;

  static Future<void> profile(
      BuildContext context, String viewer, String author, FeedRequest request,
      {Widget Function(String, double)? avatar}) {
    return Navigator.of(context, rootNavigator: true).push<void>(
      MaterialPageRoute(
          builder: (_) => ShadeFeed(
              viewer: viewer,
              author: author,
              request: request,
              avatar: avatar)),
    );
  }

  @override
  State<ShadeFeed> createState() => _ShadeFeedState();
}

// Only compressed bytes live here. Flutter owns the decoded image cache.
class _FeedPhotos {
  static final _accounts = <String, _FeedPhotos>{};
  static _FeedPhotos acquire(String account) {
    final cache = _accounts.putIfAbsent(account, _FeedPhotos.new);
    cache._users++;
    return cache;
  }

  int _users = 0;
  int _bytes = 0;
  final _images = <String, Uint8List>{};
  final _pending = <String, Future<Uint8List>>{};
  final _queue = Queue<void Function()>();
  int _active = 0;

  void release(String account) {
    if (--_users == 0) {
      _accounts.remove(account);
      _images.clear();
      _bytes = 0;
    }
  }

  Future<Uint8List> load(String key, String id, FeedRequest request) {
    final hit = _images.remove(key);
    if (hit != null) {
      _images[key] = hit;
      return SynchronousFuture(hit);
    }
    return _pending.putIfAbsent(key, () {
      final result = Completer<Uint8List>();
      _queue.add(() async {
        _active++;
        try {
          if (_users == 0) throw StateError('Feed closed');
          final data = await request('feed.photo', {'id': id}) as Map;
          final encoded = data['photo'] as String;
          final bytes = !kIsWeb && encoded.length > 32768
              ? await compute(base64Decode, encoded)
              : base64Decode(encoded);
          if (_users > 0) {
            _images[key] = bytes;
            _bytes += bytes.length;
            while (_bytes > 50 * 1024 * 1024 || _images.length > 256) {
              _bytes -= _images.remove(_images.keys.first)!.length;
            }
          }
          result.complete(bytes);
        } catch (e, stack) {
          result.completeError(e, stack);
        } finally {
          _pending.remove(key);
          _active--;
          scheduleMicrotask(_pump);
        }
      });
      scheduleMicrotask(_pump);
      return result.future;
    });
  }

  void _pump() {
    if (_active < 3 && _queue.isNotEmpty) _queue.removeFirst()();
  }
}

String _photoKey(Map<String, dynamic> post) =>
    "${post['author']}:${post['id']}:${post['createdAt']}";

class _ShadeFeedState extends State<ShadeFeed>
    with SingleTickerProviderStateMixin {
  late _FeedPhotos _photos;
  bool _pageFailed = false;
  final _scroll = ScrollController();

  void _prefetch() {
    if (!_scroll.hasClients ||
        _next == null ||
        _pageFailed ||
        _failed ||
        _more ||
        _loading ||
        widget.showCollection) {
      return;
    }
    final position = _scroll.position;
    if (position.pixels > 0 &&
        position.extentAfter < position.viewportDimension * 2) {
      _load(more: true);
    }
  }

  late final _profileFade = AnimationController(vsync: this, value: 1);

  @override
  void dispose() {
    _scroll.dispose();
    _photos.release(widget.viewer);
    _profileFade.dispose();
    super.dispose();
  }

  final _posts = <Map<String, dynamic>>[];
  String? _authorHandle;
  List<String> _aliases = const [];
  final _busy = <String>{};
  Map<String, dynamic>? _next;
  int _loadVersion = 0;
  bool _loading = true;
  bool _more = false;
  bool _failed = false;
  bool _following = false;
  bool _changingFollow = false;

  bool get _own => widget.author == null || widget.author == widget.viewer;

  @override
  void initState() {
    super.initState();
    _photos = _FeedPhotos.acquire(widget.viewer);
    _scroll.addListener(_prefetch);
    _load();
  }

  @override
  void didUpdateWidget(ShadeFeed oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.profileHeader != null &&
        (oldWidget.media != widget.media ||
            oldWidget.showCollection != widget.showCollection)) {
      final duration = ShadeMotion.duration(context, 180);
      if (duration != Duration.zero) {
        _profileFade.value = .45;
        _profileFade.animateTo(1,
            duration: duration, curve: Curves.easeOutCubic);
      }
    }
    if (oldWidget.viewer != widget.viewer) {
      _photos.release(oldWidget.viewer);
      _photos = _FeedPhotos.acquire(widget.viewer);
    }
    final changedAccount =
        oldWidget.viewer != widget.viewer || oldWidget.author != widget.author;
    if (changedAccount) {
      _authorHandle = null;
      _aliases = const [];
      _following = false;
    }
    if (changedAccount || oldWidget.media != widget.media) {
      _posts.clear();
      _next = null;
      _load();
    } else if (oldWidget.refreshVersion != widget.refreshVersion) {
      _load();
    }
  }

  Future<void> _load({bool more = false}) async {
    if (more && (_busy.isNotEmpty || _changingFollow)) return;
    if (more && (_loading || _more || _next == null)) return;
    final version = ++_loadVersion;
    setState(() {
      _loading = !more;
      _more = more;
      _pageFailed = false;
      _failed = false;
    });
    try {
      final result = await widget.request('feed.list', {
        'author': widget.author,
        if (more) 'before': _next,
        if (widget.media) 'mediaOnly': true,
      }) as Map;
      if (!mounted || version != _loadVersion) return;
      final rows = (result['posts'] as List)
          .map((item) => Map<String, dynamic>.from(item as Map));
      setState(() {
        if (!more) _posts.clear();
        final seen = _posts.map((post) => post['id']).toSet();
        _posts.addAll(rows.where((post) => seen.add(post['id'])));
        _next = (result['next'] as Map?)?.cast<String, dynamic>();
        _following = result['following'] == true;
        _authorHandle = result.containsKey('handle')
            ? result['handle'] as String?
            : widget.author;
        _aliases = (result['aliases'] as List?)?.cast<String>() ?? const [];
      });
    } catch (_) {
      if (mounted && version == _loadVersion) {
        setState(() {
          _pageFailed = more;
          _failed = !more;
        });
      }
    } finally {
      if (mounted && version == _loadVersion) {
        setState(() {
          _loading = false;
          _more = false;
        });
      }
    }
  }

  void _error(String message) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _follow() async {
    setState(() => _changingFollow = true);
    try {
      final result = await widget.request('feed.follow',
          {'author': widget.author, 'following': !_following}) as Map;
      if (mounted) setState(() => _following = result['following'] == true);
    } catch (_) {
      _error('Не удалось изменить подписку');
    } finally {
      if (mounted) setState(() => _changingFollow = false);
    }
  }

  Future<void> _changePost(Map<String, dynamic> post,
      {bool delete = false}) async {
    final id = post['id'] as String;
    if (delete) {
      final confirmed = await showDialog<bool>(
        context: context,
        animationStyle: ShadeMotion.sheet(context),
        builder: (context) => AlertDialog(
          title: const Text('Удалить публикацию?'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Отмена')),
            FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Удалить')),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
    }
    if (_loading || _busy.contains(id)) return;
    _busy.add(id);
    try {
      final result = await widget.request(delete ? 'feed.delete' : 'feed.like',
          {'id': id, if (!delete) 'liked': post['liked'] != true});
      if (!mounted) return;
      final index = _posts.indexWhere((item) => item['id'] == id);
      if (index < 0) return;
      if (delete) {
        setState(() => _posts.removeAt(index));
        widget.onPostsChanged?.call();
      } else {
        _posts[index].addAll(Map<String, dynamic>.from(result as Map));
      }
    } catch (_) {
      _error(delete
          ? 'Не удалось удалить публикацию'
          : 'Не удалось изменить лайк');
    } finally {
      _busy.remove(id);
    }
  }

  Future<void> _compose() async {
    final published =
        await Navigator.of(context, rootNavigator: true).push<bool>(
      PageRouteBuilder<bool>(
        transitionDuration: ShadeMotion.duration(
            context, ShadeMotion.screenDuration.inMilliseconds),
        reverseTransitionDuration: ShadeMotion.duration(context, 180),
        pageBuilder: (_, __, ___) => _PostComposer(request: widget.request),
        transitionsBuilder: (context, animation, _, child) =>
            ShadeMotion.screen(context, animation, child, lateral: true),
      ),
    );
    if (mounted && published == true) {
      await _load();
      if (mounted) widget.onPostsChanged?.call();
    }
  }

  Widget _avatar(String account, double size) =>
      widget.avatar?.call(account, size) ??
      AvatarView(name: account, size: size);

  Future<void> _open(String account) async {
    if (account == widget.author) return;
    if (widget.openAuthor case final open?) {
      await open(account);
      if (account == widget.viewer) return;
    } else {
      await ShadeFeed.profile(context, widget.viewer, account, widget.request,
          avatar: widget.avatar);
    }
    if (mounted) await _load();
  }

  Future<void> _find() async {
    final account = await showDialog<String>(
        context: context,
        animationStyle: ShadeMotion.sheet(context),
        builder: (_) => _FindAuthor(request: widget.request));
    if (mounted && account != null) await _open(account);
  }

  @override
  Widget build(BuildContext context) {
    final author = widget.author;
    final items = <Widget>[
      if (author != null && widget.profileHeader == null)
        ListTile(
          leading: _avatar(author, 44),
          title: Text(_handleLabel(_authorHandle, author, pending: _loading)),
          subtitle: _aliases.isEmpty
              ? const Text('Публикации')
              : SelectableText(
                  'Также ${_aliases.map((name) => '@$name').join(', ')}'),
          trailing: _own
              ? null
              : OutlinedButton(
                  onPressed: _loading || _more || _changingFollow || _failed
                      ? null
                      : _follow,
                  child: Text(_following ? 'Вы подписаны' : 'Подписаться'),
                ),
        ),
      if (_loading) const Center(child: ShadeLoadingIndicator()),
      if (!_loading && _failed)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            children: [
              const Text('Не удалось загрузить публикации'),
              TextButton(
                onPressed: () => _load(),
                child: const Text('Повторить'),
              ),
            ],
          ),
        ),
      if (!_loading && !_failed && _posts.isEmpty)
        ListTile(
          title: Text(author == null
              ? 'Лента пока пуста'
              : widget.media
                  ? 'Медиа пока нет'
                  : 'Публикаций пока нет'),
          subtitle: author == null
              ? const Text('Найдите людей и подпишитесь на них')
              : null,
          trailing: author == null
              ? TextButton(onPressed: _find, child: const Text('Найти'))
              : null,
        ),
      if (!_loading && _failed)
        _FeedNotice(
          icon: Icons.cloud_off_rounded,
          title: 'Не удалось загрузить публикации',
          action: TextButton.icon(
              onPressed: () => _load(),
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Повторить')),
        ),
      if (!_loading && !_failed && _posts.isEmpty)
        if (author == null)
          ShadeMessageArrival(
            animate: !MediaQuery.disableAnimationsOf(context),
            child: ShadeEmptyState(
              icon: Icons.dynamic_feed_outlined,
              title: 'Лента пока пуста',
              description: 'Найдите людей и подпишитесь на них',
              action: ShadeTapScale(
                child: FilledButton.icon(
                  onPressed: _find,
                  icon: const Icon(Icons.person_search_outlined),
                  label: const Text('Найти'),
                ),
              ),
            ),
          )
        else
          _FeedNotice(
              icon:
                  widget.media ? Icons.image_outlined : Icons.article_outlined,
              title: widget.media ? 'Медиа пока нет' : 'Публикаций пока нет'),
      if (widget.media)
        for (var index = 0; index < _posts.length; index += 3)
          Row(key: ValueKey(_posts[index]['id']), children: [
            for (var column = 0; column < 3; column++)
              Expanded(
                  child: Padding(
                padding: const EdgeInsets.all(2),
                child: index + column < _posts.length
                    ? _MediaTile(
                        photos: _photos,
                        key: ValueKey(
                            (widget.viewer, _photoKey(_posts[index + column]))),
                        post: _posts[index + column],
                        request: widget.request)
                    : const SizedBox.shrink(),
              )),
          ])
      else
        for (final post in _posts)
          _PostCard(
            photos: _photos,
            key: ValueKey((widget.viewer, _photoKey(post))),
            post: post,
            avatar: _avatar(post['author'] as String, 38),
            request: widget.request,
            onAuthor: () => _open(post['author'] as String),
            onLike: _loading ? null : () => _changePost(post),
            onDelete: post['author'] == widget.viewer
                ? () => _changePost(post, delete: true)
                : null,
          ),
      if (_next != null && !_loading && !_failed)
        Center(
            child: TextButton(
                onPressed: _more ? null : () => _load(more: true),
                child: Text(_more
                    ? 'Загрузка…'
                    : _pageFailed
                        ? 'Повторить'
                        : 'Показать ещё'))),
    ];
    if (widget.profileHeader case final header?) {
      return RefreshIndicator(
        onRefresh: () async {
          widget.onPostsChanged?.call();
          await _load();
        },
        child: CustomScrollView(
          controller: _scroll,
          scrollCacheExtent: const ScrollCacheExtent.viewport(2),
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(child: header),
            SliverLayoutBuilder(
                builder: (context, section) => SliverFadeTransition(
                      opacity: _profileFade,
                      sliver: SliverMainAxisGroup(slivers: [
                        SliverToBoxAdapter(
                            child: _ProfileFeedWidth(
                          child: Offstage(
                            offstage: !widget.showCollection,
                            child: TickerMode(
                                enabled: widget.showCollection,
                                child: widget.collection ??
                                    const SizedBox.shrink()),
                          ),
                        )),
                        if (!widget.showCollection) ...[
                          if (_own && !widget.media)
                            SliverToBoxAdapter(
                                child: _ProfileFeedWidth(
                                    child: Align(
                              alignment: AlignmentDirectional.centerEnd,
                              child: TextButton.icon(
                                onPressed: _compose,
                                icon: const Icon(Icons.add_rounded, size: 18),
                                label: const Text('Новая публикация'),
                              ),
                            ))),
                          SliverList.builder(
                            itemCount: items.length,
                            itemBuilder: (_, index) => _ProfileFeedWidth(
                                key: items[index].key, child: items[index]),
                          ),
                        ],
                        // Keep the tabs in place when switching from a long panel to an empty one.
                        SliverLayoutBuilder(builder: (context, tail) {
                          final content = tail.precedingScrollExtent -
                              section.precedingScrollExtent;
                          final minimum = section.viewportMainAxisExtent -
                              widget.bottomPadding -
                              48;
                          return SliverToBoxAdapter(
                              child: SizedBox(
                                  height: max(0.0, minimum - content)));
                        }),
                      ]),
                    )),
            SliverToBoxAdapter(child: SizedBox(height: widget.bottomPadding)),
          ],
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(
        centerTitle: false,
        titleSpacing: author == null ? 18 : 0,
        toolbarHeight: 64,
        title: Text(author == null ? 'Лента' : 'Публикации',
            style: const TextStyle(
                fontSize: 25,
                fontWeight: FontWeight.w700,
                letterSpacing: -.55)),
        actions: [
          if (author == null)
            ShadeTapScale(
                child: IconButton(
                    tooltip: 'Найти людей',
                    onPressed: _find,
                    icon: const Icon(Icons.person_search_outlined))),
          if (_own)
            ShadeTapScale(
                child: IconButton.filled(
                    tooltip: 'Создать публикацию',
                    onPressed: _compose,
                    style: IconButton.styleFrom(
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(13)),
                    ),
                    icon: Icon(Icons.add_rounded,
                        color: Theme.of(context).colorScheme.onPrimary))),
          const SizedBox(width: 12),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: LayoutBuilder(builder: (context, constraints) {
          final margin = max(16.0, (constraints.maxWidth - 620) / 2);
          return ListView.builder(
            controller: _scroll,
            scrollCacheExtent: const ScrollCacheExtent.viewport(2),
            physics: const AlwaysScrollableScrollPhysics(),
            padding:
                EdgeInsets.fromLTRB(margin, 4, margin, widget.bottomPadding),
            itemCount: items.length,
            itemBuilder: (_, index) => items[index],
          );
        }),
      ),
    );
  }
}

class _FeedNotice extends StatelessWidget {
  const _FeedNotice({required this.icon, required this.title, this.action});
  final IconData icon;
  final String title;
  final Widget? action;

  @override
  Widget build(BuildContext context) => ShadeMessageArrival(
        animate: !MediaQuery.disableAnimationsOf(context),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 24),
          child: Column(children: [
            Icon(icon,
                size: 28, color: context.shadeColor(ShadeColors.textSecondary)),
            const SizedBox(height: 8),
            Text(title, textAlign: TextAlign.center),
            if (action != null) action!,
          ]),
        ),
      );
}

class _ProfileFeedWidth extends StatelessWidget {
  const _ProfileFeedWidth({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 660),
          child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: child),
        ),
      );
}

class _MediaTile extends StatefulWidget {
  final _FeedPhotos photos;
  const _MediaTile(
      {super.key,
      required this.photos,
      required this.post,
      required this.request});
  final Map<String, dynamic> post;
  final FeedRequest request;

  @override
  State<_MediaTile> createState() => _MediaTileState();
}

class _MediaTileState extends State<_MediaTile> {
  late Future<Uint8List> _photo = _loadPhoto();

  Future<Uint8List> _loadPhoto() => widget.photos.load(
      _photoKey(widget.post), widget.post['id'] as String, widget.request);

  @override
  Widget build(BuildContext context) {
    final id = widget.post['id'] as String;
    if (widget.post['hasVideo'] == true) {
      return AspectRatio(
        aspectRatio: 1,
        child: Tooltip(
          message: 'Воспроизвести видео',
          child: FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xff1b1b1d),
              foregroundColor: Colors.white,
              padding: const EdgeInsets.all(4),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(9)),
            ),
            onPressed: () => showPostVideo(context, widget.request, id),
            child: const Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.play_arrow_rounded, size: 28),
                SizedBox(height: 4),
                FittedBox(
                    fit: BoxFit.scaleDown, child: Text('Видео', maxLines: 1)),
              ],
            ),
          ),
        ),
      );
    }
    return AspectRatio(
        aspectRatio: 1,
        child: FutureBuilder(
          future: _photo,
          builder: (context, snapshot) {
            final bytes = snapshot.data;
            if (snapshot.hasError) {
              return IconButton(
                  tooltip: 'Загрузить фото снова',
                  icon: const Icon(Icons.refresh_rounded),
                  onPressed: () => setState(() {
                        _photo = _loadPhoto();
                      }));
            }
            if (bytes == null) {
              return ColoredBox(
                  color: context.shadeColor(ShadeColors.surfaceCard));
            }
            return _FeedPhoto(bytes: bytes, thumbnail: true);
          },
        ));
  }
}

/// Both surfaces use the same bytes and zoom route; tapping never re-fetches.
class _FeedPhoto extends StatelessWidget {
  const _FeedPhoto({required this.bytes, this.thumbnail = false});
  final Uint8List bytes;
  final bool thumbnail;

  void _view(BuildContext context) => showDialog<void>(
        context: context,
        animationStyle: ShadeMotion.sheet(context),
        builder: (_) => Dialog.fullscreen(
          backgroundColor: Colors.black,
          child: Stack(fit: StackFit.expand, children: [
            InteractiveViewer(
              child: Image.memory(bytes,
                  fit: BoxFit.contain, semanticLabel: 'Фото публикации'),
            ),
            Align(
              alignment: AlignmentDirectional.topEnd,
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: CloseButton(
                    color: Colors.white,
                    style:
                        IconButton.styleFrom(backgroundColor: Colors.black54)),
              ),
            ),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: 'Открыть фотографию',
        child: ClipRRect(
          borderRadius: BorderRadius.circular(thumbnail ? 9 : 12),
          child: InkWell(
            onTap: () => _view(context),
            child: Image.memory(
              bytes,
              fit: thumbnail ? BoxFit.cover : BoxFit.contain,
              semanticLabel: thumbnail ? null : 'Фото публикации',
              // Resolve cache hits immediately, fade in newly decoded frames only.
              frameBuilder: (context, child, frame, sync) =>
                  sync || MediaQuery.disableAnimationsOf(context)
                      ? child
                      : AnimatedOpacity(
                          opacity: frame == null ? 0 : 1,
                          duration: const Duration(milliseconds: 170),
                          curve: Curves.easeOutCubic,
                          child: child,
                        ),
            ),
          ),
        ),
      );
}

class _PostCard extends StatefulWidget {
  final _FeedPhotos photos;
  const _PostCard(
      {super.key,
      required this.photos,
      required this.post,
      required this.request,
      required this.avatar,
      required this.onAuthor,
      required this.onLike,
      required this.onDelete});
  final Map<String, dynamic> post;
  final Widget avatar;
  final FeedRequest request;
  final VoidCallback onAuthor;
  final Future<void> Function()? onLike;
  final VoidCallback? onDelete;

  @override
  State<_PostCard> createState() => _PostCardState();
}

class _PostCardState extends State<_PostCard> {
  bool _liking = false;
  Future<void> _like() async {
    setState(() => _liking = true);
    try {
      await widget.onLike!();
    } finally {
      if (mounted) setState(() => _liking = false);
    }
  }

  Future<Widget>? _photo;

  @override
  void initState() {
    super.initState();
    if (widget.post['hasPhoto'] == true) _photo = _loadPhoto();
  }

  // Reserve the frame before decoding. A like or rebuild must not parse the
  // image header again or move the controls while the photo fades in.
  Future<Widget> _loadPhoto() => widget.photos
      .load(_photoKey(widget.post), widget.post['id'] as String, widget.request)
      .then<Widget>(
        (bytes) => AspectRatio(
          aspectRatio: chatPhotoRatio(bytes) ?? 1,
          child: _FeedPhoto(bytes: bytes),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final post = widget.post;
    final liked = post['liked'] == true;
    final author = post['author'] as String;
    final time = DateTime.fromMillisecondsSinceEpoch(post['createdAt'] as int);
    String pair(int value) => value.toString().padLeft(2, '0');
    // Match the Russian app copy even when the host browser is in English.
    final stamp = '${pair(time.day)}.${pair(time.month)}.${time.year}'
        ' · ${pair(time.hour)}:${pair(time.minute)}';
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: ShadeFrosted(
        radius: 16,
        child: Material(
          type: MaterialType.transparency,
          clipBehavior: Clip.antiAlias,
          borderRadius: BorderRadius.circular(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ListTile(
                onTap: widget.onAuthor,
                contentPadding: const EdgeInsets.only(left: 14, right: 6),
                minLeadingWidth: 38,
                horizontalTitleGap: 10,
                minTileHeight: 66,
                leading: widget.avatar,
                title: Text(
                  _handleLabel(
                      post.containsKey('handle')
                          ? post['handle'] as String?
                          : author,
                      author),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 15,
                      letterSpacing: -.2),
                ),
                subtitle: Text(stamp,
                    style: TextStyle(
                        color: context.shadeColor(ShadeColors.textSecondary),
                        fontSize: 12,
                        fontFeatures: const [FontFeature.tabularFigures()])),
                trailing: widget.onDelete == null
                    ? null
                    : IconButton(
                        tooltip: 'Удалить публикацию',
                        icon:
                            const Icon(Icons.delete_outline_rounded, size: 20),
                        color: context.shadeColor(ShadeColors.textSecondary),
                        onPressed: _liking ? null : widget.onDelete,
                      ),
              ),
              if ((post['text'] as String).isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 0, 14, 6),
                  child: SelectableText(post['text'] as String,
                      style: const TextStyle(fontSize: 15, height: 1.4)),
                ),
              if (post['hasVideo'] == true)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
                  child: ShadeTapScale(
                    child: FilledButton.tonalIcon(
                      onPressed: () => showPostVideo(
                          context, widget.request, post['id'] as String),
                      icon: const Icon(Icons.play_circle_outline_rounded),
                      label: const Text('Воспроизвести видео'),
                    ),
                  ),
                ),
              if (_photo != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 4, 10, 0),
                  child: FutureBuilder<Widget>(
                    future: _photo,
                    builder: (context, snapshot) {
                      if (snapshot.hasError) {
                        return TextButton(
                            onPressed: () => setState(() {
                                  _photo = _loadPhoto();
                                }),
                            child: const Text('Повторить загрузку фото'));
                      }
                      final photo = snapshot.data;
                      return photo == null
                          ? const SizedBox(
                              height: 130,
                              child: Center(child: ShadeLoadingIndicator()))
                          : ConstrainedBox(
                              constraints: const BoxConstraints(maxHeight: 520),
                              child: photo,
                            );
                    },
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 0, 10, 4),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: _Reaction(
                      liked: liked,
                      likes: '${post['likes']}',
                      onTap: _liking || widget.onLike == null ? null : _like),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Animate only the acknowledged change, never the post or its media subtree.
class _Reaction extends StatelessWidget {
  const _Reaction(
      {required this.liked, required this.likes, required this.onTap});
  final bool liked;
  final String likes;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final label = liked ? 'Убрать лайк' : 'Нравится';
    final duration = ShadeMotion.duration(context, 210);
    final glyph = Row(
      key: ValueKey((liked, likes)),
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
            size: 19),
        const SizedBox(width: 6),
        Text(likes,
            style: const TextStyle(
                fontWeight: FontWeight.w700,
                fontFeatures: [FontFeature.tabularFigures()])),
      ],
    );
    return Semantics(
      selected: liked,
      child: Tooltip(
        message: label,
        excludeFromSemantics: true,
        child: TextButton(
          onPressed: onTap,
          style: TextButton.styleFrom(
            minimumSize: const Size(58, 34),
            tapTargetSize: MaterialTapTargetSize.padded,
            animationDuration: duration,
            foregroundColor: liked ? colors.onPrimary : colors.onSurface,
            backgroundColor: liked
                ? colors.primary
                : colors.onSurface.withValues(alpha: .065),
            padding: const EdgeInsets.symmetric(horizontal: 12),
          ),
          child: Semantics(
            label: '$label, $likes',
            excludeSemantics: true,
            child: duration == Duration.zero
                ? glyph
                : AnimatedSwitcher(
                    duration: duration,
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    transitionBuilder: _pulse,
                    child: glyph,
                  ),
          ),
        ),
      ),
    );
  }

  static Widget _pulse(Widget child, Animation<double> animation) =>
      FadeTransition(
        opacity: animation,
        child: ScaleTransition(
          scale: animation.drive(Tween(begin: .72, end: 1.0)),
          child: child,
        ),
      );
}

class _PostComposer extends StatefulWidget {
  const _PostComposer({required this.request});
  final FeedRequest request;

  @override
  State<_PostComposer> createState() => _PostComposerState();
}

class _PostComposerState extends State<_PostComposer> {
  final _text = TextEditingController();
  Uint8List? _photo, _video;
  String? _videoName;
  bool _picking = false;
  bool _sending = false;
  String? _error;
  String? _lastId;
  String? _lastText;
  Uint8List? _lastPhoto, _lastVideo;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _pick({bool video = false}) async {
    setState(() {
      _picking = true;
      _error = null;
    });
    try {
      final picker = ImagePicker();
      final file = video
          ? await picker.pickVideo(source: ImageSource.gallery)
          : await picker.pickImage(source: ImageSource.gallery);
      if (file == null) return;
      if (video) {
        if (await file.length() > 1100000 ||
            !file.name.toLowerCase().endsWith('.mp4')) {
          throw const FormatException('Выберите MP4 размером до 1,1 МБ');
        }
        final bytes = await file.readAsBytes();
        if (mounted) {
          setState(() {
            _photo = null;
            _video = bytes;
            _videoName = file.name;
          });
        }
        return;
      }
      if (await file.length() > 20 * 1024 * 1024) {
        throw const FormatException('Выберите фото размером до 20 МБ');
      }
      final bytes =
          await compute(prepareMessageImage, await file.readAsBytes());
      if (bytes.length > 800000) {
        throw const FormatException('Выберите фото меньшего размера');
      }
      if (mounted) {
        setState(() {
          _photo = bytes;
          _video = null;
          _videoName = null;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() => _error =
            error is FormatException && error.message != 'Invalid image'
                ? error.message
                : 'Не удалось открыть выбранный файл');
      }
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _publish() async {
    final text = _text.text.trim();
    final photo = _photo;
    final video = _video;
    if (_sending ||
        _picking ||
        (text.isEmpty && photo == null && video == null)) {
      return;
    }
    if (text.length > 4000) {
      setState(() => _error = 'Сократите текст публикации');
      return;
    }
    if (_lastId == null ||
        _lastText != text ||
        !identical(_lastPhoto, photo) ||
        !identical(_lastVideo, video)) {
      final random = Random.secure();
      _lastId = List.generate(
              16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'))
          .join();
      _lastText = text;
      _lastPhoto = photo;
      _lastVideo = video;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await widget.request('feed.create', {
        'id': _lastId,
        'text': text,
        if (photo != null) 'photo': base64Encode(photo),
        if (video != null) 'video': base64Encode(video),
      });
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Не удалось опубликовать. Попробуйте ещё раз.');
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Widget _attachment() {
    final busy = _sending || _picking;
    if (_photo case final photo?) {
      return Column(children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: SizedBox(
              height: 200, child: Image.memory(photo, fit: BoxFit.contain)),
        ),
        TextButton(
          onPressed: busy ? null : () => setState(() => _photo = null),
          child: const Text('Убрать фото'),
        ),
      ]);
    }
    if (_video != null) {
      return Column(children: [
        Text(_videoName ?? 'Видео',
            maxLines: 2, overflow: TextOverflow.ellipsis),
        TextButton(
          onPressed: busy ? null : () => setState(() => _video = null),
          child: const Text('Убрать видео'),
        ),
      ]);
    }
    return Wrap(spacing: 8, runSpacing: 4, children: [
      ShadeTapScale(
        child: OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 12)),
          onPressed: busy ? null : _pick,
          icon: const Icon(Icons.image_outlined, size: 18),
          label: const Text('Добавить фото'),
        ),
      ),
      ShadeTapScale(
        child: OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 12)),
          onPressed: busy ? null : () => _pick(video: true),
          icon: const Icon(Icons.movie_outlined, size: 18),
          label: const Text('Добавить MP4'),
        ),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final secondary = context.shadeColor(ShadeColors.textSecondary);
    final duration = ShadeMotion.duration(context, 190);
    return PopScope(
      canPop: !_sending,
      child: Scaffold(
        appBar: AppBar(
          titleSpacing: 0,
          toolbarHeight: 64,
          title: const Text('Новая публикация'),
        ),
        body: SafeArea(
          top: false,
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 652),
              child: ListView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                children: [
                  ShadeFrosted(
                    radius: 16,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          TextField(
                            controller: _text,
                            enabled: !_sending,
                            minLines: 5,
                            maxLines: 12,
                            maxLength: 4000,
                            decoration: const InputDecoration(
                              hintText: 'Что нового?',
                              contentPadding: EdgeInsets.fromLTRB(4, 12, 4, 0),
                              filled: false,
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: InputBorder.none,
                            ),
                          ),
                          const Divider(height: 20),
                          AnimatedSize(
                            duration: duration,
                            alignment: Alignment.topLeft,
                            curve: Curves.easeOutCubic,
                            child: Align(
                              alignment: AlignmentDirectional.centerStart,
                              child: _attachment(),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(children: [
                    Icon(Icons.public_rounded, size: 16, color: secondary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text('Публикацию увидят пользователи Shade',
                          style: TextStyle(color: secondary, fontSize: 13)),
                    ),
                  ]),
                  if (_error case final message?)
                    ShadeMessageArrival(
                      animate: duration != Duration.zero,
                      child: Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Text(message,
                            style: TextStyle(
                                color: Theme.of(context).colorScheme.error)),
                      ),
                    ),
                  const SizedBox(height: 18),
                  ValueListenableBuilder<TextEditingValue>(
                    valueListenable: _text,
                    builder: (context, value, child) => FilledButton(
                      style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 48)),
                      onPressed: _sending ||
                              _picking ||
                              (_photo == null &&
                                  _video == null &&
                                  value.text.trim().isEmpty)
                          ? null
                          : _publish,
                      child: child!,
                    ),
                    child: AnimatedSwitcher(
                      duration: duration,
                      child: Text(_sending ? 'Публикуем…' : 'Опубликовать',
                          key: ValueKey(_sending)),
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
}

String _handleLabel(String? handle, String account, {bool pending = false}) {
  if (handle != null) return '@$handle';
  return pending ? 'Профиль' : 'Прежний аккаунт ($account)';
}

typedef _Person = ({String account, String handle});

class _FindAuthor extends StatefulWidget {
  const _FindAuthor({required this.request});
  final FeedRequest request;
  @override
  State<_FindAuthor> createState() => _FindAuthorState();
}

class _FindAuthorState extends State<_FindAuthor> {
  final _query = TextEditingController();
  late Future<List<_Person>> _results = _find('');

  Future<List<_Person>> _find(String query) async {
    final result = await widget.request('feed.people', {'query': query}) as Map;
    final people = result['people'] as List?;
    if (people == null) {
      return (result['accounts'] as List)
          .cast<String>()
          .map((account) => (account: account, handle: account))
          .toList();
    }
    return people
        .cast<Map>()
        .map((person) => (
              account: person['account'] as String,
              handle: person['handle'] as String,
            ))
        .toList();
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  void _search() {
    final query =
        _query.text.trim().toLowerCase().replaceFirst(RegExp(r'^@'), '');
    final results = _find(query);
    setState(() {
      _results = results;
    });
  }

  @override
  Widget build(BuildContext context) => Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        constraints: const BoxConstraints(maxWidth: 408, maxHeight: 432),
        insetAnimationDuration: ShadeMotion.duration(context, 160),
        clipBehavior: Clip.antiAlias,
        child: CustomScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
                child: Row(children: [
                  const Expanded(
                      child: Text('Найти людей',
                          style: TextStyle(
                              fontSize: 19,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -.3))),
                  IconButton(
                      tooltip: 'Закрыть',
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close_rounded)),
                ]),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
                child: TextField(
                  controller: _query,
                  maxLength: 33,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) => _search(),
                  decoration: InputDecoration(
                    counterText: '',
                    labelText: 'Никнейм',
                    suffixIcon: IconButton(
                      tooltip: 'Найти',
                      onPressed: _search,
                      icon: const Icon(Icons.search_rounded),
                    ),
                  ),
                ),
              ),
            ),
            FutureBuilder<List<_Person>>(
              future: _results,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const SliverToBoxAdapter(
                    child: Padding(
                        padding: EdgeInsets.all(20),
                        child: Center(child: ShadeLoadingIndicator())),
                  );
                }
                if (snapshot.hasError || snapshot.data!.isEmpty) {
                  return SliverToBoxAdapter(
                      child: _FeedNotice(
                    icon: snapshot.hasError
                        ? Icons.cloud_off_rounded
                        : Icons.person_search_outlined,
                    title: snapshot.hasError
                        ? 'Не удалось найти людей'
                        : 'Никого не нашли',
                  ));
                }
                final accounts = snapshot.data!;
                return SliverList.builder(
                  itemCount: accounts.length,
                  itemBuilder: (context, index) {
                    final person = accounts[index];
                    return ListTile(
                      leading: AvatarView(name: person.handle, size: 36),
                      title: Text('@${person.handle}',
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                      trailing:
                          const Icon(Icons.chevron_right_rounded, size: 18),
                      onTap: () => Navigator.pop(context, person.account),
                    );
                  },
                );
              },
            ),
          ],
        ),
      );
}
