part of '../main.dart';

const _automaticVideoPrompt = RouteSettings(name: 'incoming-video-prompt');

enum ShareOrigin {
  link('Opened from a shared link.'),
  signIn('Stow opened this share automatically at sign-in.'),
  search('Found using your link or code.'),
  collection('From a shared collection suggested by Stow.'),
  own('You created this share.'),
  folder('From a shared folder.');

  const ShareOrigin(this.notice);
  final String notice;
}

void incoming(
  BuildContext c,
  String? source, {
  ShareOrigin origin = ShareOrigin.link,
}) {
  if (source == null) {
    app(c).message('This item has no share code.');
    return;
  }
  if (watch(c).safety.hidesCode(source)) {
    app(c).message('This share is hidden. Manage it in Privacy & safety.');
    return;
  }
  Navigator.of(c).push(_IncomingRoute(source, origin));
}

class _IncomingRoute extends CupertinoPageRoute<void> {
  factory _IncomingRoute(String code, ShareOrigin origin, {int? delivery}) =>
      _IncomingRoute._(code, origin, delivery, GlobalKey<_IncomingState>());

  _IncomingRoute._(this.code, this.origin, this.delivery, this.pageKey)
    : super(
        builder: (_) => Incoming(code, key: pageKey),
        settings: RouteSettings(name: 'incoming/$code'),
      );

  final String code;
  ShareOrigin origin;
  final GlobalKey<_IncomingState> pageKey;
  int? delivery;
}

class Lookup extends StatefulWidget {
  const Lookup({this.initial = '', super.key});
  final String initial;
  @override
  State<Lookup> createState() => _LookupState();
}

class _LookupState extends State<Lookup> {
  late final input = TextEditingController(text: widget.initial);
  late Desk d;
  String? query, issue;
  bool busy = false, hidden = false;
  int version = 0;
  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  void reset() {
    version++;
    query = null;
    hidden = false;
    issue = null;
    busy = false;
  }

  String? _shareFor(String value, List<Entry> hits) {
    final key = searchCode(value);
    if (key != null) {
      if (d.safety.hidesCode(key)) return null;
      final exact = hits.where((item) => item.source == key).firstOrNull;
      if (exact != null) return d.safety.hides(exact) ? null : exact.source;
      final related = hits.where((item) => item.aliases.contains(key));
      if (related.isNotEmpty) {
        if (related.any(d.safety.hides)) return null;
        final first = related.first.source;
        return related.any((item) => item.source != first) ? key : first;
      }
    }
    return d.safety.visible(hits).firstOrNull?.source;
  }

  Future<void> search(String value, {bool retry = false}) async {
    if (value.isEmpty || (busy && value == query)) return;
    FocusScope.of(context).unfocus();
    if (input.text != value) input.text = value;
    setState(() {
      reset();
      query = value;
      busy = true;
    });
    final id = version, desk = d;
    if (!retry) unawaited(desk.run(() => desk.rememberSearch(value)));
    try {
      final page = await desk.api.search(value);
      if (!mounted || id != version || !desk.active || desk != d) return;
      if (ModalRoute.isCurrentOf(context) != true || app(context).pending != null) {
        query = null;
        return;
      }
      if (page.items.isEmpty) return;
      final source = _shareFor(value, page.items);
      if (source == null) {
        hidden = true;
        return;
      }
      incoming(context, source, origin: ShareOrigin.search);
      query = null;
    } catch (e) {
      if (mounted && id == version) issue = explain(e);
    } finally {
      if (mounted && id == version) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext c) {
    d = watch(c);
    final history = d.rememberSearches ? d.strings('searches') : <String>[];
    if (d.safety.unavailable) return const HiddenShares();
    return Screen(
      Column(
        children: [
          inset(
            field(
              input,
              'Shared link or code',
              search: true,
              submit: (v) => search(v),
              focus: widget.initial.isEmpty,
              lines: 3,
              onChanged: (_) => setState(reset),
            ),
            18,
            6,
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 26),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              children: [
                Text(
                  d.rememberSearches
                      ? 'Stow receives your search and account ID. Searches, including links, are saved on this device.'
                      : 'Stow receives your search and account ID. Search history is off.',
                  style: small,
                ),
                gap,
                if (busy)
                  busyText('Searching…')
                else if (issue != null)
                  failed(issue!, () => search(query!, retry: true))
                else if (hidden)
                  hiddenNotice(c)
                else if (query != null)
                  const Empty(
                    'EmptyFind',
                    'No matching share',
                    'Check the link or code and try again.',
                  )
                else if (history.isEmpty)
                  const Empty(
                    'EmptyFind',
                    'Find shared files',
                    'Enter a shared link or code.',
                  ),
                if (history.isNotEmpty) ...[
                  if (busy || query != null) gap,
                  Row(
                    children: [
                      Expanded(child: caption('Recent searches')),
                      link('Clear', () => d.run(d.clearSearches)),
                    ],
                  ),
                  group([
                    for (final key in history)
                      line(key, 'Search', () => search(key), maxLines: 2),
                  ]),
                ],
              ],
            ),
          ),
        ],
      ),
      leading: 'Shared files',
      actions: [
        link(
          'Search',
          busy || input.text.isEmpty ? null : () => search(input.text),
        ),
      ],
    );
  }
}

class Incoming extends StatefulWidget {
  const Incoming(this.linkCode, {super.key});
  final String linkCode;
  @override
  State<Incoming> createState() => _IncomingState();
}

class _IncomingState extends State<Incoming> {
  late Desk d;
  String? get originNotice {
    final route = ModalRoute.of(context);
    return route is _IncomingRoute ? route.origin.notice : null;
  }

  bool loading = true, busy = false, grid = false;
  List<Entry> _items = [];
  Entry? root;
  List<Entry> get files => d.safety.visible(_items);
  String? issue;
  int target = 0;
  int _loadVersion = 0;
  bool _offerSingleVideo = false;
  final excluded = <String>{};
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _loadVersion == 0) load();
    });
  }

  Future<void> load({bool reopening = false}) async {
    if (busy || !mounted || !d.online || d.safety.hidesCode(widget.linkCode)) {
      return;
    }
    final version = ++_loadVersion;
    setState(() {
      if (reopening) {
        root = null;
        _items = [];
        excluded.clear();
        _offerSingleVideo = false;
      }
      loading = true;
      issue = null;
    });
    try {
      final (share, items) = await d.api.incoming(widget.linkCode);
      if (!mounted || version != _loadVersion || !d.active) return;
      root = share;
      _items = items;
      await d.reload();
      if (mounted && version == _loadVersion && d.active) {
        _offerSingleVideo = (version == 1 || reopening) && share.video;
      }
    } catch (e) {
      if (mounted && version == _loadVersion) issue = explain(e);
    } finally {
      if (mounted && version == _loadVersion) {
        setState(() => loading = false);
        offerSingleVideo();
      }
    }
  }

  void offerSingleVideo() {
    if (!_offerSingleVideo ||
        !visible ||
        loading ||
        busy ||
        app(context).pending != null)
      return;
    _offerSingleVideo = false;
    final file = files.singleOrNull;
    if (file != null && file.video && needsSave(file)) {
      unawaited(open(file, automatic: true));
    }
  }

  bool get visible =>
      mounted && ModalRoute.of(context)?.isCurrent == true && d.active;
  bool needsSave(Entry e) {
    try {
      d.granted(e);
      return false;
    } on Issue catch (issue) {
      return issue == Issue.unsaved;
    }
  }

  Future<void> open(Entry e, {bool automatic = false}) async {
    if (loading || busy || !visible || d.safety.hides(e)) return;
    _offerSingleVideo = false;
    if (e.folder) {
      incoming(context, e.source, origin: ShareOrigin.folder);
      return;
    }
    try {
      d.granted(e);
      preview(
        context,
        e,
        files,
        onMissing: open,
        fromFolder: root?.folder == true,
      );
    } on Issue catch (error) {
      if (error == Issue.locked) {
        await lockedFile(context, d, e);
        return;
      }
      if (error != Issue.unsaved) {
        d.report(error);
        return;
      }
      while (visible) {
        final notice = automatic ? originNotice : null;
        final choice = await panel<String>(
          context,
          e.video ? 'Save to watch' : 'Save to open',
          (ctx) {
            final account = watch(ctx);
            return stackOf([
              if (notice != null) Text(notice, style: accentLabel),
              fileSummary(ctx, e),
              Text(
                e.video
                    ? 'Save this video to My drive before streaming it.'
                    : 'Save this file to My drive to preview it.',
                style: body.copyWith(color: muted),
              ),
              primary('Save to My drive', () => Navigator.pop(ctx, 'save')),
              if (account.member == false) ...[
                Text(
                  'Plus includes $_plusSummary',
                  style: small,
                  textAlign: TextAlign.center,
                ),
                primary(
                  'See Plus plans',
                  () => Navigator.pop(ctx, 'plus'),
                  secondary: true,
                ),
              ],
              link('Cancel', () => Navigator.pop(ctx)),
            ], gap: 12);
          },
          settings: automatic ? _automaticVideoPrompt : null,
        );
        if (!visible || choice == null || app(context).pending != null) return;
        automatic = false;
        if (choice == 'plus') {
          await go(context, const PlusPage(), 'plus');
          continue;
        }
        if (choice == 'save') await prepare([e], intended: e);
        return;
      }
    }
  }

  Future<Object?> saveOptions(List<Entry> choices, Quote? checked) {
    late final check = checked == null
        ? d.plan(choices, target)
        : Future<Quote>.value(checked);
    return panel<Object>(
      context,
      'Save to My drive',
      (sheet) => FutureBuilder<Quote>(
        future: check,
        builder: (ctx, snapshot) {
          final account = watch(ctx);
          final free = account.member == false;
          final offer = snapshot.data;
          if (offer == null) {
            return stackOf([
              Text(account.path(target), style: small),
              if (free) _plusBenefits(),
              if (snapshot.hasError) ...[
                Text(explain(snapshot.error!), style: strong),
                primary('Recheck space', () => Navigator.pop(ctx, 'retry')),
              ] else ...[
                busyText('Checking files and available space…'),
                if (free) primary('Continue and save', null, secondary: true),
              ],
              link('Cancel', () => Navigator.pop(ctx)),
            ], gap: 12);
          }
          return _spaceOptions(
            ctx,
            total: offer.total,
            available: offer.available,
            target: offer.target,
            onContinue: () => Navigator.pop(ctx, offer),
          );
        },
      ),
    );
  }

  Future<void> prepare(List<Entry> choices, {Entry? intended}) async {
    if (busy || !visible) return;
    setState(() => busy = true);
    try {
      var confirmSave = d.member != true;
      while (visible) {
        Quote? offer;
        if (!confirmSave) {
          offer = await d.plan(choices, target);
          if (!visible) return;
        }
        if (offer == null || d.member != true || !offer.fits) {
          confirmSave = true;
          final choice = await saveOptions(choices, offer);
          if (!visible || choice == null || app(context).pending != null)
            return;
          if (choice == 'plus') {
            await go(context, const PlusPage(), 'plus');
            continue;
          }
          if (choice == 'reward') {
            await d.account('reward');
            continue;
          }
          if (choice == 'retry') continue;
          if (choice is! Quote) return;
          offer = choice;
        }
        final bool saved;
        try {
          saved = await d.commit(
            offer,
            (key) {
              if (mounted)
                setState(
                  () => excluded.addAll(
                    files.where((e) => e.virtual == key).map((e) => e.id),
                  ),
                );
            },
            onConfirmed: () async {
              if (!visible) return;
              await app(context).interstitial(
                d,
                ModalRoute.of(context),
                _InterstitialTrigger.saved,
              );
            },
          );
        } on Issue catch (error) {
          if (error != Issue.space) rethrow;
          if (!visible || app(context).pending != null) return;
          confirmSave = true;
          continue;
        }
        if (!d.active) return;
        d.message(saved ? 'Saved to My drive' : 'Already in My drive');
        if (intended != null && visible && app(context).pending == null) {
          d.granted(intended);
          preview(
            context,
            intended,
            files,
            onMissing: open,
            fromFolder: root?.folder == true,
            openedAfterSave: true,
          );
        }
        return;
      }
    } catch (e) {
      d.report(e);
    } finally {
      if (mounted) {
        setState(() => busy = false);
        app(context).dispatch();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    d = watch(context);
    if (!d.online) {
      return Screen(
        centered(
          Empty(
            'EmptyFind',
            'Sign in to open this share',
            'Your local files will stay on this device.',
            action: 'Back to sign in',
            tap: app(context).leave,
          ),
        ),
        leading: 'Shared files',
      );
    }
    final share = root;
    if (d.safety.hidesCode(widget.linkCode) || (share != null && d.safety.hides(share))) {
      return Screen(centered(hiddenNotice(context)), leading: 'Shared files');
    }
    final files = this.files;
    final notice = originNotice;
    final selected = files.where((e) => !excluded.contains(e.id)).toList();
    final singleVideo =
        files.length == 1 &&
        files.first.video &&
        !loading &&
        needsSave(files.first);
    return Screen(
      FileList(
        files,
        actions: false,
        downloads: !busy && !loading,
        onMore: busy || loading || share?.folder != true
            ? null
            : (e) => shareOptions(context, d, e),
        grid: grid,
        open: (e) {
          if (!busy) open(e);
        },
        toggle: (e) {
          if (!busy)
            setState(() {
              if (!excluded.add(e.id)) excluded.remove(e.id);
            });
        },
        selected: (e) => !excluded.contains(e.id),
        refresh: load,
        headers: [
          if (notice != null) Text(notice, style: accentLabel),
          if (singleVideo)
            Text('Save this video to My drive to watch it.', style: strong),
          if (files.isNotEmpty)
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                caption(quantity(selected.length, 'item') + ' selected'),
                link(
                  selected.length == files.length
                      ? 'Deselect all'
                      : 'Select all',
                  busy
                      ? null
                      : () => setState(() {
                          if (selected.length == files.length) {
                            excluded.addAll(files.map((e) => e.id));
                          } else {
                            excluded.clear();
                          }
                        }),
                ),
              ],
            ),
          if (issue != null) failed(issue!, load),
        ],
        empty: loading
            ? busyText()
            : issue != null
            ? null
            : _items.isNotEmpty
            ? hiddenNotice(context)
            : Empty(
                'EmptyDirectory',
                'No files here',
                'The sender has not added any files.',
                action: 'Refresh',
                tap: load,
              ),
      ),
      leading: share?.folder == true ? share!.name : 'Shared files',
      actions: [
        if (!large(context))
          gridButton(grid, () => setState(() => grid = !grid)),
        if (share != null)
          tapIcon('More', 'Share safety options', busy || loading
              ? null
              : () => shareOptions(context, d, share)),
      ],
      footer: files.isEmpty
          ? null
          : stackOf([
              line(
                d.path(target),
                'FolderMark',
                busy
                    ? null
                    : () async {
                        final next = await destination(
                          context,
                          d,
                          'Save to',
                          initial: target,
                        );
                        if (mounted && next != null)
                          setState(() => target = next);
                      },
                detail: d.storage.available == null
                    ? 'Check space before saving'
                    : bytes(d.storage.available) + ' available',
              ),
              primary(
                busy
                    ? 'Checking files…'
                    : singleVideo
                    ? 'Save to My drive'
                    : 'Save ' + quantity(selected.length, 'item'),
                loading || busy || selected.isEmpty
                    ? null
                    : () => prepare(
                        selected,
                        intended: singleVideo ? files.first : null,
                      ),
              ),
            ], gap: 4),
    );
  }
}
