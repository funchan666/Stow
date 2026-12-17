part of '../main.dart';

Future<void> copyValue(Desk d, String value, {bool short = false}) async {
  await Clipboard.setData(ClipboardData(text: value));
  if (d.active) d.message(short ? 'Share code copied' : 'Link copied');
}

Future<void> _shareLink(Desk d, String address) => d.run(() async {
  await d.api.call('share', {'url': address});
});

Widget shareTools(Desk d, String url) => actionPair(
  primary('Copy link', () => d.run(() => copyValue(d, url)), icon: 'Copy'),
  primary('Share…', () => _shareLink(d, url), secondary: true),
);

class Shares extends StatefulWidget {
  const Shares({super.key});
  @override
  State<Shares> createState() => _SharesState();
}

class _SharesState extends State<Shares> {
  late Desk d;
  LinkShelf get shelf => d.sharing;
  bool editing = false;
  String filter = 'All';
  final selected = <String>{};
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) refresh();
    });
  }

  Future<void> refresh() async {
    if (shelf.busy) return;
    await d.run(shelf.refresh);
    if (mounted)
      setState(() => selected.retainAll(shelf.history.map((r) => r.id)));
  }

  Future<void> create() async {
    await go(context, const Publisher(0));
    if (mounted) await refresh();
  }

  Future<void> stop(Set<String> ids) async {
    if (ids.isEmpty ||
        !await confirm(
          context,
          'Stop sharing?',
          'People with these links will lose access. The originals stay in My drive.',
          'Stop sharing',
        ))
      return;
    if (!mounted) return;
    await d.run(() => shelf.revoke(ids));
    if (mounted)
      setState(() {
        selected.retainAll(shelf.history.map((r) => r.id));
        editing = selected.isNotEmpty;
      });
  }

  void toggle(SharedLink row) => setState(() {
    if (!selected.add(row.id)) selected.remove(row.id);
  });
  Future<void> details(SharedLink row) async {
    final address = row.url;
    final result = await panel<String>(
      context,
      row.title,
      (ctx) => stackOf([
        Text(
          [
            row.label,
            if (row.created != null) 'Created ' + stamp(row.created!),
            if (row.expiry != null) 'Expires ' + stamp(row.expiry!),
            if (row.clicks != null) quantity(row.clicks!, 'view'),
          ].join('  ·  '),
          style: small,
        ),
        if (row.active && address != null) ...[
          SelectableText(address, style: strong.copyWith(color: actionInk)),
          shareTools(d, address),
        ] else if (row.active && row.short != null) ...[
          Text(
            'The full link is unavailable on this device. You can still copy the share code.',
            style: small,
          ),
          line(
            row.short!,
            'Copy',
            () => d.run(() => copyValue(d, row.short!, short: true)),
          ),
        ],
        if (row.active && row.short != null)
          line(
            'View shared files',
            'FilesTab',
            () => Navigator.pop(ctx, 'open'),
          ),
        primary('Stop sharing', () => Navigator.pop(ctx, 'stop'), danger: true),
      ]),
    );
    if (!mounted) return;
    if (result == 'open') incoming(context, row.short, origin: ShareOrigin.own);
    if (result == 'stop') await stop({row.id});
  }

  Widget _historyRow(BuildContext c, SharedLink row) {
    final address = row.url, short = row.short;
    final actions =
        !editing && row.active && (address != null || short != null);
    final copyLabel = address == null ? 'Copy code' : 'Copy link';
    final selectedHere = selected.contains(row.id);
    final time = [
      if (row.created != null) stamp(row.created!),
      if (row.clicks != null) quantity(row.clicks!, 'view'),
    ];
    void openDetails() => details(row);
    void copy() {
      if (!row.active) {
        d.message('This share is no longer active.');
        return;
      }
      d.run(() => copyValue(d, address ?? short!, short: address == null));
    }

    final status = row.active
        ? Container(
            decoration: surface(selectionTint, 16),
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
            child: caption(row.label),
          )
        : Text(row.label, style: small);
    return LayoutBuilder(
      builder: (context, b) {
        final narrow = large(c) || b.maxWidth < 300;
        return stackOf([
          Press(
            editing ? () => toggle(row) : openDetails,
            Container(
              constraints: const BoxConstraints(minHeight: 68),
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Row(
                children: [
                  if (editing)
                    dot(selectedHere)
                  else
                    glyph('Links', 22, row.active ? accent : muted),
                  const SizedBox(width: 13),
                  Expanded(
                    child: stackOf(
                      [
                        Text(
                          row.title,
                          style: strong,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (time.isNotEmpty)
                          Text(time.join('  ·  '), style: small),
                        if (narrow) status,
                      ],
                      gap: 4,
                      align: CrossAxisAlignment.start,
                    ),
                  ),
                  if (!narrow) ...[space, status],
                  if (!actions && !editing) ...[space, arrow()],
                ],
              ),
            ),
            selected: editing ? selectedHere : null,
          ),
          if (actions)
            Padding(
              padding: EdgeInsetsDirectional.only(
                start: narrow ? 0 : 35,
                bottom: 10,
              ),
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Press(
                    copy,
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        glyph('Copy', 17),
                        const SizedBox(width: 7),
                        Flexible(
                          child: Text(
                            copyLabel,
                            style: strong.copyWith(color: accent, fontSize: 14),
                          ),
                        ),
                      ],
                    ),
                    label: '$copyLabel for ${row.title}',
                  ),
                  if (address != null)
                    link('Share…', () {
                      if (row.active) {
                        _shareLink(d, address);
                      } else {
                        d.message('This share is no longer active.');
                      }
                    }),
                  tapIcon('More', 'Manage ${row.title}', openDetails),
                ],
              ),
            ),
        ], gap: 0);
      },
    );
  }

  @override
  Widget build(BuildContext c) {
    d = watch(c);
    final links = shelf.history
        .where((r) => filter == 'All' || (filter == 'Active') == r.active)
        .toList();
    final empty = shelf.history.isEmpty;
    final active = shelf.active;
    return Screen(
      PullToRefresh(
        onRefresh: refresh,
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            if (!empty)
              SliverToBoxAdapter(
                child: inset(
                  stackOf([
                    if (shelf.loaded && shelf.error == null)
                      illustratedSummary(
                        'PineFolder',
                        stackOf([
                          Text('My drive', style: accentLabel),
                          Text(
                            '$active active ${active == 1 ? 'link' : 'links'}',
                            style: heading,
                          ),
                        ], gap: 6),
                      ),
                    fileFilters(
                      const ['All', 'Active', 'Inactive'],
                      filter,
                      (next) => setState(() {
                        filter = next;
                        selected.clear();
                      }),
                      expand: true,
                    ),
                  ], gap: 12),
                  20,
                  12,
                ),
              ),
            if (shelf.error != null)
              SliverToBoxAdapter(child: failed(shelf.error!, refresh)),
            if (links.isEmpty && shelf.error == null)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: !shelf.loaded
                      ? busyText('Checking shares…')
                      : empty
                      ? Empty(
                          'EmptyFlight',
                          'Nothing shared yet',
                          'Choose files from one folder in My drive. You can stop sharing at any time.',
                          action: 'Share files',
                          tap: create,
                          feature: true,
                        )
                      : Empty(
                          'EmptyFind',
                          'No matching shares',
                          'Try another filter.',
                          action: 'Show all',
                          tap: () => setState(() => filter = 'All'),
                        ),
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                sliver: SliverList.builder(
                  itemCount: links.length,
                  itemBuilder: (ctx, i) => KeyedSubtree(
                    key: ValueKey(links[i].id),
                    child: stackOf([
                      if (i > 0) ruleLine(),
                      _historyRow(ctx, links[i]),
                    ], gap: 0),
                  ),
                ),
              ),
          ],
        ),
      ),
      featured: true,
      max: 670,
      leading: 'Shared by me',
      actions: [
        if (!empty)
          link(
            editing ? 'Cancel' : 'Select',
            shelf.busy
                ? null
                : () => setState(() {
                    editing = !editing;
                    selected.clear();
                  }),
          ),
      ],
      footer: empty
          ? null
          : editing
          ? primary(
              'Stop sharing (' + selected.length.toString() + ')',
              selected.isEmpty || shelf.busy ? null : () => stop({...selected}),
              danger: true,
            )
          : primary('Share files', shelf.busy ? null : create),
    );
  }
}

class Publisher extends StatefulWidget {
  const Publisher(
    this.parent, {
    this.initial,
    this.selection = const [],
    super.key,
  });
  final int parent;
  final Entry? initial;
  final List<Entry> selection;
  @override
  State<Publisher> createState() => _PublisherState();
}

class _PublisherState extends State<Publisher> {
  late Desk d;
  List<Entry> files = [];
  final selected = <String>{};
  bool loading = true;
  bool showLink = false, showAll = false;
  List<Entry> published = const [];
  String? error, url;
  @override
  void initState() {
    super.initState();
    if (widget.initial != null) selected.add(widget.initial!.id);
    selected.addAll(widget.selection.map((e) => e.id));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) load();
    });
  }

  Future<void> load() async {
    if (url != null) return;
    if (d.sharing.busy) {
      setState(() {
        loading = false;
        error = 'A share update is still in progress.';
      });
      return;
    }
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final entries = await d.api.tree(parent: widget.parent);
      await d.reload();
      files = entries;
      final previousCount = selected.length;
      selected.retainAll(entries.map((e) => e.id));
      if (selected.length != previousCount) {
        error = 'Some selected items are no longer here. Check the list before creating a link.';
      }
      await d.sharing.refresh();
    } catch (e) {
      error = explain(e);
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  void toggle(Entry item) {
    if (loading || d.sharing.busy || url != null) return;
    if (!selected.contains(item.id) &&
        d.storage.available != null &&
        d.isLocked(item)) {
      lockedFile(context, d, item);
      return;
    }
    if (!selected.contains(item.id) && selected.length >= LinkShelf.maxItems) {
      d.message('Select up to ${LinkShelf.maxItems} files or folders.');
      return;
    }
    setState(() {
      if (!selected.add(item.id)) selected.remove(item.id);
    });
  }

  Future<void> publish(List<Entry> ordered) async {
    if (loading || d.sharing.busy || url != null || ordered.isEmpty) return;
    setState(() => error = null);
    try {
      final result = await d.sharing.publish(ordered);
      if (!mounted) return;
      setState(() {
        published = List<Entry>.unmodifiable(ordered);
        url = result;
      });
      unawaited(d.run(d.sharing.refresh));
    } catch (e) {
      if (mounted)
        setState(
          () => error = d.sharing.uncertain
              ? 'The result is uncertain. Refresh Shared by me before creating another share.'
              : explain(e),
        );
    }
  }

  void history() {
    final nav = Navigator.of(context);
    nav.popUntil((r) => r.isFirst || r.settings.name == 'shares');
    if (!nav.canPop()) nav.push(route(const Shares(), 'shares'));
  }

  Widget _receipt(String address) {
    final n = published.length;
    final folders = published.any((e) => e.folder);
    final countLabel = quantity(n, folders ? 'item' : 'file');
    final visible = showAll ? n : math.min(n, 3);
    return Screen(
      CustomScrollView(
        slivers: [
          SliverLayoutBuilder(
            builder: (c, viewport) => SliverToBoxAdapter(
              child: inset(
                stackOf([
                  art(
                    'DreamPost',
                    height: (viewport.viewportMainAxisExtent * .28)
                        .clamp(78.0, 150.0)
                        .toDouble(),
                  ),
                  Text(
                    'Ready to share',
                    style: heading.copyWith(fontSize: 27, letterSpacing: -.6),
                    textAlign: TextAlign.center,
                  ),
                  Text(
                    n == 1
                        ? published.first.name
                        : n == 2 && !folders
                        ? 'One link for both files.'
                        : 'One link for $countLabel.',
                    style: body.copyWith(color: muted),
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ], gap: 12),
                20,
                28,
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            sliver: SliverList.builder(
              itemCount: visible + 1,
              itemBuilder: (c, i) {
                final item = i == 0 ? null : published[i - 1];
                return Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  decoration: rowSurface(i, visible + 1),
                  child: item == null
                      ? Padding(
                          padding: const EdgeInsets.symmetric(vertical: 15),
                          child: Wrap(
                            alignment: WrapAlignment.spaceBetween,
                            spacing: 10,
                            children: [
                              Text(countLabel, style: strong),
                              Text(d.path(widget.parent), style: small),
                            ],
                          ),
                        )
                      : stackOf([
                          ruleLine(),
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            child: Row(
                              children: [
                                if (!large(c)) ...[Thumb(item), space],
                                Expanded(
                                  child: Text(
                                    item.name,
                                    style: strong.copyWith(fontSize: 15),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                space,
                                Text(
                                  item.folder ? 'Folder' : bytes(item.size),
                                  style: small,
                                ),
                              ],
                            ),
                          ),
                        ], gap: 0),
                );
              },
            ),
          ),
          SliverToBoxAdapter(
            child: inset(
              stackOf([
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 16,
                  children: [
                    if (n > 3)
                      link(
                        showAll ? 'Show fewer' : 'Show all $countLabel',
                        () => setState(() => showAll = !showAll),
                      ),
                    link(
                      showLink ? 'Hide link' : 'Show link',
                      () => setState(() => showLink = !showLink),
                    ),
                  ],
                ),
                if (showLink)
                  Container(
                    decoration: surface(paper, 18),
                    padding: const EdgeInsets.all(16),
                    child: SelectableText(
                      address,
                      style: body.copyWith(color: actionInk),
                    ),
                  ),
              ], gap: 4),
              20,
              10,
            ),
          ),
        ],
      ),
      max: 540,
      featured: true,
      footerOnCanvas: true,
      leading: 'Share',
      footer: stackOf([
        shareTools(d, address),
        Center(
          child: Press(
            history,
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    'Shared by me',
                    style: strong.copyWith(fontSize: 15, color: accent),
                  ),
                ),
                space,
                arrow(),
              ],
            ),
          ),
        ),
      ], gap: 8),
    );
  }

  @override
  Widget build(BuildContext context) {
    d = watch(context);
    if (url != null) return _receipt(url!);
    final index = {for (final item in files) item.id: item};
    final chosen = selected.map((id) => index[id]).whereType<Entry>().toList();
    final busy = d.sharing.busy;
    final atLimit =
        d.member == false &&
        d.sharing.loaded &&
        d.sharing.active >= d.profile['maxLinks'];
    return Screen(
      FileList(
        files,
        actions: false,
        flat: true,
        refresh: () async {
          if (!loading && !busy) await load();
        },
        open: (e) {
          if (loading || busy) return;
          if (d.storage.available != null && d.isLocked(e)) {
            lockedFile(context, d, e);
            return;
          }
          if (e.folder) {
            go(context, Publisher(e.node!));
          } else {
            toggle(e);
          }
        },
        toggle: toggle,
        selected: (e) => selected.contains(e.id),
        headers: [
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            spacing: 12,
            runSpacing: 6,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  glyph('DriveMark', 19),
                  space,
                  Flexible(child: Text(d.path(widget.parent), style: strong)),
                ],
              ),
              Text('Up to ${LinkShelf.maxItems} items', style: small),
            ],
          ),
          if (error != null && !d.sharing.uncertain) failed(error!, load),
        ],
        empty: loading
            ? busyText()
            : error != null
            ? null
            : const Empty(
                'EmptyDirectory',
                'Nothing to share',
                'Upload a file or save one to this folder first.',
              ),
      ),
      leading: 'Share files',
      max: 670,
      featured: true,
      footer: stackOf([
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          children: [
            if (chosen.isNotEmpty) Text('Link name', style: accentLabel),
            Text('${quantity(chosen.length, 'item')} selected', style: small),
          ],
        ),
        if (chosen.isNotEmpty)
          Text(
            chosen.first.name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: strong.copyWith(fontSize: 17),
          ),
        if (chosen.isNotEmpty && !atLimit && !d.sharing.uncertain)
          Text('The first item you select names the link.', style: small),
        if (d.member == false && d.sharing.loaded)
          Text(
            '${d.sharing.active} of ${d.profile['maxLinks']} shares active',
            style: small,
          ),
        if (d.sharing.uncertain && !busy) ...[
          Text(
            'The service did not confirm this share. Check your history before trying again.',
            style: small.copyWith(color: risk),
          ),
          primary('Check Shared by me', history),
        ] else if (atLimit && !busy) ...[
          primary('Manage active shares', history),
          link('View Plus plans', () => go(context, const PlusPage(), 'plus')),
        ] else
          primary(
            busy && !loading ? 'Creating link…' : 'Create link',
            loading || busy || chosen.isEmpty ? null : () => publish(chosen),
            icon: 'Links',
          ),
      ], gap: 7),
    );
  }
}
