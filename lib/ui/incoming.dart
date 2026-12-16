part of '../main.dart';

void incoming(BuildContext c, String? source) {
  if (source == null) {
    app(c).message('This item has no share code.');
    return;
  }
  go(c, Incoming(source), 'incoming/$source');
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
  void initState() {
    super.initState();
    if (widget.initial.isNotEmpty)
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) search(widget.initial);
      });
  }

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
      if (value.trim().isNotEmpty)
        d.run(
          () => d.patch({
            'searches': {value, ...d.strings('searches')}.take(15).toList(),
          }),
        );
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
    final history = d.strings('searches');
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
                  for (final item in results)
                    fileLine(c, item, () => incoming(c, item.source)),
                  if (busy)
                    busyText('Searching…')
                  else if (issue != null)
                    failed(issue!, () => search(query!, more: cursor != null))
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
  List<Entry> files = [];
  String title = 'Shared files';
  String? issue;
  int target = 0;
  final excluded = <String>{};
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) load();
    });
  }

  Future<void> load() async {
    if (busy || !mounted) return;
    setState(() {
      loading = true;
      issue = null;
    });
    try {
      final (name, items) = await d.api.incoming(widget.linkCode);
      if (!mounted) return;
      title = name;
      files = items;
      await d.reload();
    } catch (e) {
      issue = explain(e);
    } finally {
      if (mounted) setState(() => loading = false);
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
    if (loading || busy || !visible) return;
    if (e.folder) {
      incoming(context, e.source);
      return;
    }
    try {
      d.granted(e);
      preview(context, e, files, onMissing: open);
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
                      Text(
                        'Plus includes 10 TB, faster transfers and no ads.',
                        style: strong,
                      ),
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
        await d.commit(offer, (key) {
          if (mounted)
            setState(
              () => excluded.addAll(
                files.where((e) => e.virtual == key).map((e) => e.id),
              ),
            );
        });
        if (intended != null && visible) {
          d.granted(intended);
          preview(context, intended, files, onMissing: open);
        }
        return;
      }
    } catch (e) {
      d.report(e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    d = watch(context);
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
            : Empty(
                'EmptyDirectory',
                'No files here',
                'The sender has not added any files.',
                action: 'Refresh',
                tap: load,
              ),
      ),
      leading: title,
      actions: [
        if (!large(context))
          gridButton(grid, () => setState(() => grid = !grid)),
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
