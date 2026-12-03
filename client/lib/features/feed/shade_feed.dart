import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/services/message_image.dart';
import '../../core/widgets/avatar_view.dart';

typedef FeedRequest = Future<Object?> Function(String, Map<String, dynamic>);

class ShadeFeed extends StatefulWidget {
  const ShadeFeed({
    super.key,
    required this.viewer,
    required this.request,
    this.author,
    this.avatar,
    this.bottomPadding = 24,
  });

  final String viewer;
  final FeedRequest request;
  final String? author;
  final Widget Function(String, double)? avatar;
  final double bottomPadding;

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

class _ShadeFeedState extends State<ShadeFeed> {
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

  Future<void> _load({bool more = false}) async {
    if (_busy.isNotEmpty || _changingFollow) return;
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
          _posts.removeAt(index);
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
    if (mounted && published == true) await _load();
  }

  Widget _avatar(String account, double size) =>
      widget.avatar?.call(account, size) ??
      AvatarView(name: account, size: size);

  Future<void> _open(String account) async {
    if (account == widget.author) return;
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
      if (author != null)
        ListTile(
          leading: _avatar(author, 44),
          title: Text(_handleLabel(_authorHandle, author, pending: _loading)),
          subtitle: _aliases.isEmpty
              ? const Text('Публикации')
              : SelectableText('Также ${_aliases.map((name) => '@$name').join(', ')}'),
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
          title:
              Text(author == null ? 'Лента пока пуста' : 'Публикаций пока нет'),
          subtitle: author == null
              ? const Text('Найдите людей и подпишитесь на них')
              : null,
          trailing: author == null
              ? TextButton(onPressed: _find, child: const Text('Найти'))
              : null,
        ),
      for (final post in _posts)
        _PostCard(
          key: ValueKey(post['id']),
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

class _PostCard extends StatefulWidget {
  const _PostCard(
      {super.key,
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

  Future<Uint8List> _loadPhoto() async {
    final result =
        await widget.request('feed.photo', {'id': widget.post['id']}) as Map;
    return base64Decode(result['photo'] as String);
  }

  @override
  Widget build(BuildContext context) {
    final post = widget.post;
    final liked = post['liked'] == true;
    final author = post['author'] as String;
    final time = DateTime.fromMillisecondsSinceEpoch(post['createdAt'] as int);
    final locale = MaterialLocalizations.of(context);
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            onTap: widget.onAuthor,
            leading: widget.avatar,
            title: Text(_handleLabel(
                post.containsKey('handle') ? post['handle'] as String? : author,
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
          if (_photo != null)
            FutureBuilder<Uint8List>(
              future: _photo,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return TextButton(
                      onPressed: () => setState(() => _photo = _loadPhoto()),
                      child: const Text('Повторить загрузку фото'));
                }
                final photo = snapshot.data;
                return photo == null
                    ? const SizedBox(
                        height: 130,
                        child: Center(child: CircularProgressIndicator()))
                    : ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 520),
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
                  icon: Icon(liked ? Icons.favorite : Icons.favorite_border,
                      color:
                          liked ? Theme.of(context).colorScheme.error : null),
                  label: Text('${post['likes']}',
                      semanticsLabel:
                          '${liked ? 'Убрать лайк' : 'Нравится'}, ${post['likes']}'),
                ),
              ),
            ),
          ),
        ],
      ),
    );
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
  Uint8List? _photo;
  bool _picking = false;
  bool _sending = false;
  String? _error;
  String? _lastId;
  String? _lastText;
  Uint8List? _lastPhoto;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    setState(() {
      _picking = true;
      _error = null;
    });
    try {
      final file = await ImagePicker().pickImage(source: ImageSource.gallery);
      if (file == null) return;
      if (await file.length() > 20 * 1024 * 1024) {
        throw const FormatException('Выберите фото размером до 20 МБ');
      }
      final bytes =
          await compute(prepareMessageImage, await file.readAsBytes());
      if (bytes.length > 800000) {
        throw const FormatException('Выберите фото меньшего размера');
      }
      if (mounted) setState(() => _photo = bytes);
    } catch (error) {
      if (mounted) {
        setState(() => _error =
            error is FormatException && error.message != 'Invalid image'
                ? error.message
                : 'Не удалось открыть выбранное фото');
      }
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _publish() async {
    final text = _text.text.trim();
    final photo = _photo;
    if (_sending || _picking || (text.isEmpty && photo == null)) return;
    if (text.length > 4000) {
      setState(() => _error = 'Сократите текст публикации');
      return;
    }
    if (_lastId == null || _lastText != text || !identical(_lastPhoto, photo)) {
      final random = Random.secure();
      _lastId = List.generate(
              16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'))
          .join();
      _lastText = text;
      _lastPhoto = photo;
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
              ] else
                OutlinedButton.icon(
                    onPressed: _sending || _picking ? null : _pick,
                    icon: const Icon(Icons.image_outlined),
                    label: const Text('Добавить фото')),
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
                          (_photo == null && _text.text.trim().isEmpty)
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
      return (result['accounts'] as List).cast<String>()
          .map((account) => (account: account, handle: account)).toList();
    }
    return people.cast<Map>().map((person) => (
      account: person['account'] as String,
      handle: person['handle'] as String,
    )).toList();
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
