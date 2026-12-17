part of '../main.dart';

void incoming(BuildContext c, String? source) {
  if (source == null) {
    app(c).message('This item has no share code.');
    return;
  }
  if (watch(c).safety.hidesCode(source)) {
    app(c).message('This share is hidden. Manage it in Privacy & safety.');
    return;
  }
  Navigator.of(c).push(_IncomingRoute(source));
}

class _IncomingRoute extends CupertinoPageRoute<void> {
  factory _IncomingRoute(String code, {int? delivery}) =>
      _IncomingRoute._(code, delivery, GlobalKey<_IncomingState>());

  _IncomingRoute._(this.code, this.delivery, this.pageKey)
    : super(
        builder: (_) => Incoming(code, key: pageKey),
        settings: RouteSettings(name: 'incoming/$code'),
      );

  final String code;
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
  String? query, cursor, feed, issue;
  bool busy = false;
  int version = 0;
  List<Entry> results = [];
  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  void reset() {
    version++;
    query = null;
    results = [];
    cursor = null;
    feed = null;
    issue = null;
    busy = false;
  }

  Future<void> search(String value, {bool more = false}) async {
    if (value.isEmpty) return;
    FocusScope.of(context).unfocus();
    if (!more) {
      reset();
      query = value;
      input.text = value;
      d.run(() => d.rememberSearch(value, pasted: widget.initial == value));
    }
    final id = ++version;
    setState(() {
      busy = true;
      issue = null;
    });
    try {
      final page = await d.api.search(value, cursor: cursor, feed: feed);
      if (!mounted || id != version) return;
      cursor = page.cursor;
      feed = page.feed;
      results.addAll(page.items);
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
    final matches = d.safety.visible(results);
    return Screen(
      Column(
        children: [
          inset(
            field(
              input,
              'Name or shared link',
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
                if (query == null) ...[
                  Text(
                    'Search sends this text and your account ID to Stow.',
                    style: small,
                  ),
                  gap,
                  if (history.isEmpty)
                    const Empty(
                      'EmptyFind',
                      'Find shared files',
                      'Search by name or paste a shared link.',
                    )
                  else ...[
                    Row(
                      children: [
                        Expanded(child: caption('Recent searches')),
                        link(
                          'Clear',
                          () => d.run(() => d.patch({'searches': <String>[]})),
                        ),
                      ],
                    ),
                    group([
                      for (final key in history)
                        line(key, 'Search', () => search(key)),
                    ]),
                  ],
                ] else ...[
                  for (final item in matches) sharedLine(c, d, item),
                  if (busy)
                    busyText('Searching…')
                  else if (issue != null)
                    failed(issue!, () => search(query!, more: cursor != null))
                  else if (matches.isEmpty && results.isNotEmpty)
                    hiddenNotice(c, cursor == null ? null : () => search(query!, more: true))
                  else if (results.isEmpty)
                    const Empty(
                      'EmptyFind',
                      'No matching files',
                      'Try another name or check the link.',
                    )
                  else if (cursor != null)
                    link('Load more', () => search(query!, more: true)),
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
  bool loading = true, busy = false, grid = false;
  List<Entry> _items = [];
  Entry? root;
  List<Entry> get files => d.safety.visible(_items);
  String? issue;
  int target = 0;
  int _loadVersion = 0;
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
    } catch (e) {
      if (mounted && version == _loadVersion) issue = explain(e);
    } finally {
      if (mounted && version == _loadVersion) setState(() => loading = false);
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

  Future<void> open(Entry e) async {
    if (loading || busy || !visible || d.safety.hides(e)) return;
    if (e.folder) {
      incoming(context, e.source);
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
        final choice = await panel<String>(
          context,
          e.video ? 'Save to watch' : 'Save to open',
          (ctx) {
            final account = watch(ctx);
            return stackOf([
              fileSummary(ctx, e),
              Text(
                e.video
                    ? 'Save this video to My drive before you play it.'
                    : 'Save this file to My drive to preview it.',
                style: body.copyWith(color: muted),
              ),
              primary('Save to My drive', () => Navigator.pop(ctx, 'save')),
              if (account.member == false)
                primary(
                  'See Plus plans',
                  () => Navigator.pop(ctx, 'plus'),
                  secondary: true,
                ),
              link('Cancel', () => Navigator.pop(ctx)),
            ], gap: 12);
          },
        );
        if (!visible || choice == null) return;
        if (choice == 'plus') {
          await go(context, const PlusPage(), 'plus');
          continue;
        }
        if (choice == 'save') await prepare([e], intended: e);
        return;
      }
    }
  }

  Future<void> prepare(List<Entry> choices, {Entry? intended}) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      while (visible) {
        final offer = await d.plan(choices, target);
        if (!visible) return;
        if (d.member != true || !offer.fits) {
          final choice = await panel<String>(
            context,
            offer.fits ? 'Ready to save' : 'More space needed',
            (ctx) {
              final account = watch(ctx);
              final free = account.member == false;
              final stale =
                  account.storage.available != offer.available ||
                  account.member == null;
              return stackOf([
                Text(
                  bytes(offer.total) +
                      ' required  ·  ' +
                      bytes(offer.available) +
                      ' available',
                  style: strong,
                ),
                Text(d.path(offer.target), style: small),
                if (stale) ...[
                  const Text(
                    'Your storage changed. Check space again before saving.',
                  ),
                  primary('Recheck space', () => Navigator.pop(ctx, 'retry')),
                ] else ...[
                  if (free) ...[
                    illustratedSummary(
                      'MoonFolder',
                      Text('Plus includes $_plusSummary', style: strong),
                    ),
                    primary('See Plus plans', () => Navigator.pop(ctx, 'plus')),
                  ],
                  if (offer.fits)
                    primary(
                      'Continue and save',
                      () => Navigator.pop(ctx, 'save'),
                      secondary: true,
                    )
                  else ...[
                    if (free && account.profile['rewardAvailable'] == true) ...[
                      primary(
                        'Watch an ad for ' + bytes(account.profile['reward']),
                        () => Navigator.pop(ctx, 'reward'),
                        secondary: true,
                      ),
                      Text(
                        'Temporary space resets at 04:00 UTC.',
                        style: small,
                      ),
                    ] else if (free &&
                        account.profile['rewardsExhausted'] == true)
                      Text(
                        'Daily ad rewards used. New rewards are available at 04:00 UTC.',
                        style: small,
                      )
                    else
                      Text(
                        'Free up space or select fewer files.',
                        style: small,
                      ),
                    link('Recheck space', () => Navigator.pop(ctx, 'retry')),
                  ],
                ],
                link('Cancel', () => Navigator.pop(ctx)),
              ], gap: 12);
            },
          );
          if (!visible || choice == null) return;
          if (choice == 'plus') {
            await go(context, const PlusPage(), 'plus');
            continue;
          }
          if (choice == 'reward') {
            await d.account('reward');
            continue;
          }
          if (choice == 'retry') continue;
          if (choice != 'save') return;
        }
        final saved = await d.commit(offer, (key) {
          if (mounted)
            setState(
              () => excluded.addAll(
                files.where((e) => e.virtual == key).map((e) => e.id),
              ),
            );
        });
        if (saved && visible) {
          final owner = app(context);
          await owner.interstitial(
            d,
            ModalRoute.of(context),
            _InterstitialTrigger.saved,
          );
        }
        if (!d.active) return;
        d.message('Saved to My drive');
        if (intended != null && visible && app(context).pending == null) {
          d.granted(intended);
          preview(
            context,
            intended,
            files,
            onMissing: open,
            fromFolder: root?.folder == true,
            openedAfterSave: saved,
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
