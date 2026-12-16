import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/services/message_image.dart';
import '../../core/widgets/avatar_view.dart';
import '../../core/widgets/shade_motion.dart';
import '../../core/widgets/shade_glass.dart';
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
  final Widget? profileHeader, collection;
  final bool media, showCollection;
  final VoidCallback? onPostsChanged;
  final ValueChanged<String>? openAuthor;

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

// One feed owns compressed bytes only. The server reserves each post ID even
// after deletion; changing viewer or author discards this cache entirely.
class _FeedPhotos {
  static const _maxBytes = 16 * 1024 * 1024;
  final _images = <String, Uint8List>{};
  final _pending = <String, Future<Uint8List>>{};
  int _bytes = 0;

  void clear() {
    _images.clear();
    _pending.clear();
    _bytes = 0;
  }

  void remove(String id) {
    _pending.remove(id);
    _bytes -= _images.remove(id)?.length ?? 0;
  }

  Future<Uint8List> load(String id, FeedRequest request) {
    final hit = _images.remove(id);
    if (hit != null) {
      _images[id] = hit;
      return SynchronousFuture(hit);
    }
    return _pending[id] ?? _start(id, request);
  }

  Future<Uint8List> _start(String id, FeedRequest request) async {
    final download = _download(id, request);
    _pending[id] = download;
    try {
      final bytes = await download;
      // A late completion must not populate a new viewer's cache.
      if (_pending[id] == download && bytes.length <= _maxBytes) {
        _images[id] = bytes;
        _bytes += bytes.length;
        while (_bytes > _maxBytes || _images.length > 128) {
          remove(_images.keys.first);
        }
      }
      return bytes;
    } finally {
      if (_pending[id] == download) _pending.remove(id);
    }
  }

  Future<Uint8List> _download(String id, FeedRequest request) async {
    final result = await request('feed.photo', {'id': id}) as Map;
    return base64Decode(result['photo'] as String);
  }
}

class _ShadeFeedState extends State<ShadeFeed>
    with SingleTickerProviderStateMixin {
  final _photos = _FeedPhotos();
  late final _profileFade = AnimationController(vsync: this, value: 1);

  @override
  void dispose() {
    _photos.clear();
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
    final changedAccount =
        oldWidget.viewer != widget.viewer || oldWidget.author != widget.author;
    if (changedAccount) {
      _photos.clear();
      _authorHandle = null;
      _aliases = const [];
      _following = false;
    }
    if (changedAccount || oldWidget.media != widget.media) {
      _posts.clear();
      _next = null;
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
      if (mounted && version == _loadVersion) setState(() => _failed = true);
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
    if (_loading || _more || _busy.contains(id)) return;
    setState(() => _busy.add(id));
    try {
      final result = await widget.request(delete ? 'feed.delete' : 'feed.like',
          {'id': id, if (!delete) 'liked': post['liked'] != true});
      if (!mounted) return;
      setState(() {
        final index = _posts.indexWhere((item) => item['id'] == id);
        if (index < 0) return;
        if (delete) {
          _photos.remove(id);
          _posts.removeAt(index);
          widget.onPostsChanged?.call();
        } else {
          _posts[index] = Map<String, dynamic>.from(result as Map);
        }
      });
    } catch (_) {
      _error(delete
          ? 'Не удалось удалить публикацию'
          : 'Не удалось изменить лайк');
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  Future<void> _compose() async {
    final published =
        await Navigator.of(context, rootNavigator: true).push<bool>(
      MaterialPageRoute(builder: (_) => _PostComposer(request: widget.request)),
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
      open(account);
      return;
    }
    await ShadeFeed.profile(context, widget.viewer, account, widget.request,
        avatar: widget.avatar);
    if (mounted) await _load();
  }

  Future<void> _find() async {
    final account = await showDialog<String>(
        context: context, builder: (_) => _FindAuthor(request: widget.request));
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
      if (_loading) const Center(child: CircularProgressIndicator()),
      if (!_loading && _failed)
        ListTile(
            title: const Text('Не удалось загрузить публикации'),
            trailing: TextButton(
                onPressed: () => _load(), child: const Text('Повторить'))),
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
      if (widget.media)
        for (var index = 0; index < _posts.length; index += 3)
          Row(key: ValueKey(_posts[index]['id']), children: [
            for (var column = 0; column < 3; column++)
              Expanded(
                  child: Padding(
                padding: const EdgeInsets.all(2),
                child: index + column < _posts.length
                    ? _MediaTile(
                        key: ValueKey((
                          widget.viewer,
                          widget.author,
                          _posts[index + column]['id']
                        )),
                        photos: _photos,
                        post: _posts[index + column],
                        request: widget.request)
                    : const SizedBox.shrink(),
              )),
          ])
      else
        for (final post in _posts)
          _PostCard(
            key: ValueKey((widget.viewer, widget.author, post['id'])),
            photos: _photos,
            post: post,
            avatar: _avatar(post['author'] as String, 36),
            request: widget.request,
            onAuthor: () => _open(post['author'] as String),
            onLike: _loading || _more || _busy.contains(post['id'])
                ? null
                : () => _changePost(post),
            onDelete:
                !_busy.contains(post['id']) && post['author'] == widget.viewer
                    ? () => _changePost(post, delete: true)
                    : null,
          ),
      if (_next != null && !_loading && !_failed)
        Center(
            child: TextButton(
                onPressed: _more ? null : () => _load(more: true),
                child: Text(_more ? 'Загрузка…' : 'Показать ещё'))),
    ];
    if (widget.profileHeader case final header?) {
      return RefreshIndicator(
        onRefresh: () async {
          widget.onPostsChanged?.call();
          await _load();
        },
        child: CustomScrollView(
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
        title: Text(author == null ? 'Лента' : 'Публикации'),
        actions: [
          if (author == null)
            IconButton(
                tooltip: 'Найти людей',
                onPressed: _find,
                icon: const Icon(Icons.person_search_outlined)),
          if (_own)
            IconButton(
                tooltip: 'Создать публикацию',
                onPressed: _compose,
                icon: const Icon(Icons.add_rounded)),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: LayoutBuilder(builder: (context, constraints) {
          final margin = max(12.0, (constraints.maxWidth - 620) / 2);
          return ListView.builder(
            physics: const AlwaysScrollableScrollPhysics(),
            padding:
                EdgeInsets.fromLTRB(margin, 12, margin, widget.bottomPadding),
            itemCount: items.length,
            itemBuilder: (_, index) => items[index],
          );
        }),
      ),
    );
  }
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
  const _MediaTile(
      {super.key,
      required this.photos,
      required this.post,
      required this.request});
  final _FeedPhotos photos;
  final Map<String, dynamic> post;
  final FeedRequest request;

  @override
  State<_MediaTile> createState() => _MediaTileState();
}

class _MediaTileState extends State<_MediaTile> {
  late Future<Uint8List> _photo = _loadPhoto();

  Future<Uint8List> _loadPhoto() =>
      widget.photos.load(widget.post['id'] as String, widget.request);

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
            if (bytes == null)
              return const ColoredBox(color: Color(0xff171719));
            return Semantics(
                button: true,
                label: 'Открыть фотографию',
                child: GestureDetector(
                  onTap: () => showDialog<void>(
                      context: context,
                      builder: (context) => Dialog(
                            backgroundColor: Colors.black,
                            child: Stack(
                                alignment: AlignmentDirectional.topEnd,
                                children: [
                                  InteractiveViewer(
                                      child: Image.memory(bytes,
                                          fit: BoxFit.contain)),
                                  const CloseButton(color: Colors.white),
                                ]),
                          )),
                  child: ClipRRect(
                      borderRadius: BorderRadius.circular(9),
                      child: Image.memory(bytes, fit: BoxFit.cover)),
                ));
          },
        ));
  }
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
  final VoidCallback? onLike;
  final VoidCallback? onDelete;

  @override
  State<_PostCard> createState() => _PostCardState();
}

class _PostCardState extends State<_PostCard> {
  Future<Uint8List>? _photo;

  @override
  void initState() {
    super.initState();
    if (widget.post['hasPhoto'] == true) _photo = _loadPhoto();
  }

  Future<Uint8List> _loadPhoto() =>
      widget.photos.load(widget.post['id'] as String, widget.request);

  @override
  Widget build(BuildContext context) {
    final post = widget.post;
    final liked = post['liked'] == true;
    final author = post['author'] as String;
    final time = DateTime.fromMillisecondsSinceEpoch(post['createdAt'] as int);
    final locale = MaterialLocalizations.of(context);
    return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: ShadeFrosted(
            child: Material(
                type: MaterialType.transparency,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ListTile(
                        onTap: widget.onAuthor,
                        leading: widget.avatar,
                        title: Text(_handleLabel(
                            post.containsKey('handle')
                                ? post['handle'] as String?
                                : author,
                            author)),
                        subtitle: Text(
                            '${locale.formatShortDate(time)} · ${locale.formatTimeOfDay(TimeOfDay.fromDateTime(time))}'),
                        trailing: widget.onDelete == null
                            ? null
                            : IconButton(
                                tooltip: 'Удалить публикацию',
                                icon: const Icon(Icons.delete_outline),
                                onPressed: widget.onDelete,
                              ),
                      ),
                      if ((post['text'] as String).isNotEmpty)
                        Padding(
                            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                            child: SelectableText(post['text'] as String)),
                      if (widget.post['hasVideo'] == true)
                        TextButton.icon(
                          onPressed: () => showPostVideo(context,
                              widget.request, widget.post['id'] as String),
                          icon: const Icon(Icons.play_circle_outline_rounded),
                          label: const Text('Воспроизвести видео'),
                        ),
                      if (_photo != null)
                        FutureBuilder<Uint8List>(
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
                                    child: Center(
                                        child: CircularProgressIndicator()))
                                : ConstrainedBox(
                                    constraints:
                                        const BoxConstraints(maxHeight: 520),
                                    child: Image.memory(photo,
                                        fit: BoxFit.contain,
                                        semanticLabel: 'Фото публикации'),
                                  );
                          },
                        ),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Semantics(
                          selected: liked,
                          child: Tooltip(
                            message: liked ? 'Убрать лайк' : 'Нравится',
                            child: TextButton.icon(
                              onPressed: widget.onLike,
                              icon: Icon(
                                  liked
                                      ? Icons.favorite
                                      : Icons.favorite_border,
                                  color: liked
                                      ? Theme.of(context).colorScheme.error
                                      : null),
                              label: Text('${post['likes']}',
                                  semanticsLabel:
                                      '${liked ? 'Убрать лайк' : 'Нравится'}, ${post['likes']}'),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ))));
  }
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
        if (mounted)
          setState(() {
            _photo = null;
            _video = bytes;
            _videoName = file.name;
          });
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
      if (mounted)
        setState(() {
          _photo = bytes;
          _video = null;
          _videoName = null;
        });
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
        (text.isEmpty && photo == null && video == null)) return;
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

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !_sending,
        child: Scaffold(
          appBar: AppBar(title: const Text('Новая публикация')),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              TextField(
                controller: _text,
                enabled: !_sending,
                minLines: 5,
                maxLines: 12,
                maxLength: 4000,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(hintText: 'Что нового?'),
              ),
              if (_photo != null) ...[
                SizedBox(
                    height: 200,
                    child: Image.memory(_photo!, fit: BoxFit.contain)),
                TextButton(
                    onPressed: _sending || _picking
                        ? null
                        : () => setState(() => _photo = null),
                    child: const Text('Убрать фото')),
              ] else if (_video != null) ...[
                Text(_videoName ?? 'Видео'),
                TextButton(
                  onPressed: _sending || _picking
                      ? null
                      : () => setState(() => _video = null),
                  child: const Text('Убрать видео'),
                ),
              ] else
                Wrap(spacing: 10, children: [
                  OutlinedButton.icon(
                      onPressed: _sending || _picking ? null : _pick,
                      icon: const Icon(Icons.image_outlined),
                      label: const Text('Добавить фото')),
                  OutlinedButton.icon(
                      onPressed: _sending || _picking
                          ? null
                          : () => _pick(video: true),
                      icon: const Icon(Icons.movie_outlined),
                      label: const Text('Добавить MP4')),
                ]),
              const SizedBox(height: 12),
              const Text('Публикацию увидят пользователи Shade'),
              if (_error != null)
                Text(_error!,
                    style:
                        TextStyle(color: Theme.of(context).colorScheme.error)),
              const SizedBox(height: 12),
              FilledButton(
                  onPressed: _sending ||
                          _picking ||
                          (_photo == null &&
                              _video == null &&
                              _text.text.trim().isEmpty)
                      ? null
                      : _publish,
                  child: Text(_sending ? 'Публикуем…' : 'Опубликовать')),
            ],
          ),
        ),
      );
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
    setState(() => _results = _find(query));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Найти людей'),
        content: SizedBox(
          width: 380,
          height: 300,
          child: Column(children: [
            TextField(
              controller: _query,
              maxLength: 33,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _search(),
              decoration: InputDecoration(
                  labelText: 'Никнейм',
                  suffixIcon: IconButton(
                      tooltip: 'Найти',
                      onPressed: _search,
                      icon: const Icon(Icons.search))),
            ),
            Expanded(
                child: FutureBuilder<List<_Person>>(
              future: _results,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snapshot.hasError)
                  return const Center(child: Text('Не удалось найти людей'));
                final accounts = snapshot.data!;
                if (accounts.isEmpty)
                  return const Center(child: Text('Никого не нашли'));
                return ListView.builder(
                    itemCount: accounts.length,
                    itemBuilder: (context, index) {
                      final person = accounts[index];
                      return ListTile(
                          leading: AvatarView(name: person.handle, size: 36),
                          title: Text('@${person.handle}'),
                          onTap: () => Navigator.pop(context, person.account));
                    });
              },
            )),
          ]),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Закрыть'))
        ],
      );
}
