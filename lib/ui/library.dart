part of '../main.dart';

String quantity(int n, String word) => n == 1 ? '1 $word' : '$n ' + word + 's';
String stamp(DateTime time) {
  final t = time.toLocal();
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  return months[t.month - 1] +
      ' ' +
      t.day.toString() +
      ', ' +
      t.year.toString();
}

String subtitle(Desk d, Entry e) => [
  if (d.isLocked(e)) 'Locked',
  if (e.folder) 'Folder',
  if (e.size != null) bytes(e.size),
  if (e.date != null) stamp(e.date!),
  if (d.proof(e.id)['decision'] != null) d.proof(e.id)['decision'],
].join('  ·  ');

Widget fileSummary(BuildContext c, Entry item) {
  final d = watch(c), current = d.resolve(item);
  final info = subtitle(d, current);
  final title = stackOf([
    Text(
      current.name,
      style: strong,
      maxLines: 3,
      overflow: TextOverflow.ellipsis,
    ),
    if (info.isNotEmpty) Text(info, style: small),
  ], gap: 4);
  if (!current.video || d.videoCover(item) == null) {
    return Row(
      children: [
        Thumb(item),
        space,
        Expanded(child: title),
      ],
    );
  }
  return stackOf([
    Align(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: math.min(440.0, MediaQuery.sizeOf(c).height * .5),
        ),
        child: AspectRatio(aspectRatio: 16 / 9, child: Thumb(item, big: true)),
      ),
    ),
    title,
  ], gap: 12);
}

class Thumb extends StatelessWidget {
  const Thumb(
    this.item, {
    this.big = false,
    this.selectedTile = false,
    this.featured = false,
    super.key,
  });
  final Entry item;
  final bool big, selectedTile, featured;
  @override
  Widget build(BuildContext context) {
    final d = watch(context), e = d.resolve(item);
    final cover = d.videoCover(item);
    final copy = d.transfers.localPhoto(e);
    final fallback = featured
        ? art('MoonFox', fit: BoxFit.cover)
        : Padding(padding: EdgeInsets.all(big ? 14 : 3), child: art(e.art));
    final pixels = big ? 768 : 190;
    Widget picture = fallback;
    if (copy != null) {
      picture = Image.file(
        d.localFile(copy),
        key: ValueKey(copy.starKey),
        fit: selectedTile ? BoxFit.contain : BoxFit.cover,
        cacheWidth: pixels,
        errorBuilder: (_, error, stack) => fallback,
        excludeFromSemantics: true,
      );
    } else if (cover != null) {
      picture = Image.network(
        cover,
        key: ValueKey((d.api.session, item.id, cover)),
        fit: BoxFit.cover,
        cacheWidth: pixels,
        errorBuilder: (_, error, stack) => fallback,
        excludeFromSemantics: true,
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(
        big ? (selectedTile ? panelRadius : 21) : 16,
      ),
      child: Container(
        color: big ? well : Colors.transparent,
        width: big ? double.infinity : 48,
        height: big ? null : 48,
        child: picture,
      ),
    );
  }
}

Widget starButton(Desk d, Entry item) {
  final on = d.isStar(item);
  return tapIcon(
    on ? 'StarActive' : 'StarTab',
    (on ? 'Remove from Starred, ' : 'Add to Starred, ') + item.name,
    () {
      HapticFeedback.selectionClick();
      d.run(() => d.toggleStar(item));
    },
    color: on ? accent : muted,
    selected: on,
  );
}

Future<void> lockedFile(BuildContext c, Desk d, Entry file) async {
  final choice = await panel<String>(
    c,
    file.folder ? 'Folder locked' : 'File locked',
    (ctx) => stackOf([
      fileSummary(ctx, file),
      const Text(
        'Free up space to unlock this item. It still counts toward your storage.',
      ),
      ..._spaceUpgrades(ctx, watch(ctx)),
      if (d.member == false)
        link('Manage space', () => Navigator.pop(ctx, 'manage'))
      else
        primary('Manage space', () => Navigator.pop(ctx, 'manage')),
      if (file.node != null)
        link(
          'Delete from My drive',
          () => Navigator.pop(ctx, 'delete'),
          color: risk,
        ),
      link('Cancel', () => Navigator.pop(ctx)),
    ]),
  );
  if (!c.mounted || !d.active) return;
  if (choice == 'manage') {
    await go(c, const Browser(parent: 0, title: 'My drive'));
  } else if (choice == 'plus' || choice == 'reward') {
    await d.run(() async {
      if (choice == 'plus') {
        await go(c, const PlusPage(), 'plus');
      } else {
        await d.account('reward');
      }
      if (!d.active) return;
      await d.account('refresh');
      await d.reload();
    });
  } else if (choice == 'delete') {
    await d.run(() => deleteItem(c, d, file));
  }
}

void openItem(
  BuildContext context,
  Entry file,
  List<Entry> pool, {
  bool fromFolder = false,
}) {
  if (file.folder && file.node != null) {
    final d = watch(context);
    if (d.storage.available != null && d.isLocked(file)) {
      lockedFile(context, d, file);
      return;
    }
    go(context, Browser(parent: file.node, title: file.name));
    return;
  }
  preview(context, file, pool, fromFolder: fromFolder);
}

Widget fileLine(
  BuildContext c,
  Entry item,
  VoidCallback tap, {
  VoidCallback? more,
  VoidCallback? choose,
  bool selected = false,
  String? detail,
  bool trailingChoice = false,
}) {
  final d = watch(c);
  final sub = detail ?? subtitle(d, item);
  final selectOnTap = trailingChoice && choose != null && !item.folder;
  return Row(
    children: [
      if (choose != null && !trailingChoice)
        Press(
          choose,
          dot(selected),
          label: 'Select ' + item.name,
          selected: selected,
        ),
      Expanded(
        child: Press(
          tap,
          Padding(
            padding: EdgeInsets.symmetric(vertical: choose == null ? 9 : 12),
            child: Row(
              children: [
                if (!large(c)) ...[Thumb(item), const SizedBox(width: 12)],
                Expanded(
                  child: stackOf(
                    [
                      Text(
                        item.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: strong,
                      ),
                      if (sub.isNotEmpty) Text(sub, style: small),
                    ],
                    gap: 3,
                    align: CrossAxisAlignment.start,
                  ),
                ),
                if (more == null && item.folder) arrow(),
                if (selectOnTap)
                  SizedBox(width: 44, child: Center(child: dot(selected))),
              ],
            ),
          ),
          selected: selectOnTap ? selected : null,
        ),
      ),
      if (trailingChoice && choose != null && item.folder)
        Press(
          choose,
          dot(selected),
          selected: selected,
          label: 'Select ' + item.name,
        ),
      if (more != null) tapIcon('More', 'More actions for ' + item.name, more),
    ],
  );
}

Widget fileTile(
  BuildContext c,
  Entry file,
  VoidCallback open, {
  Widget? download,
  VoidCallback? more,
  VoidCallback? choose,
  bool selected = false,
}) {
  final d = watch(c);
  final status = d.isLocked(file)
      ? 'Locked'
      : d.proof(file.id)['decision'] ??
            (file.folder ? 'Folder' : bytes(file.size));
  return Column(
    children: [
      Expanded(
        child: Stack(
          fit: StackFit.expand,
          children: [
            Press(
              open,
              SizedBox.expand(child: Thumb(file, big: true)),
              label: 'Open ' + file.name,
            ),
            Positioned(
              top: 2,
              right: 2,
              child: DecoratedBox(
                decoration: surface(paper, 24),
                child: choose == null
                    ? starButton(d, file)
                    : Press(
                        choose,
                        dot(selected),
                        label: 'Select ' + file.name,
                        selected: selected,
                      ),
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 5),
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Press(
              open,
              stackOf([
                Text(
                  file.name,
                  style: strong.copyWith(fontSize: 14),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  status,
                  style: small,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ], gap: 2),
            ),
          ),
          if (more != null)
            tapIcon('More', 'More actions for ' + file.name, more),
        ],
      ),
      if (download != null) download,
    ],
  );
}

Widget _selectionTile(
  BuildContext c,
  Entry file,
  bool selected,
  VoidCallback choose,
) {
  return Press(
    choose,
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: AnimatedContainer(
            duration: ease(c, 150),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(panelRadius + 4),
              border: Border.all(
                width: 2,
                color: selected ? indicator : Colors.transparent,
              ),
            ),
            padding: const EdgeInsets.all(2),
            child: Stack(
              fit: StackFit.expand,
              children: [
                Thumb(file, big: true, selectedTile: true),
                PositionedDirectional(
                  top: 8,
                  end: 8,
                  child: Container(
                    padding: const EdgeInsets.all(1.5),
                    decoration: surface(paper, 16),
                    child: dot(selected),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          file.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: strong.copyWith(fontSize: 15),
        ),
        Text(
          bytes(file.size),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: small.copyWith(fontSize: 13),
        ),
      ],
    ),
    label: 'Select ${file.name}, ${bytes(file.size)}',
    selected: selected,
  );
}

String _recentDetail(Desk d, Entry file) => [
  if (d.isLocked(file)) 'Locked',
  if (file.size != null) bytes(file.size),
  file.device
      ? 'On this device'
      : file.offline
      ? 'Offline'
      : 'My drive',
  if (d.proof(file.id)['decision'] != null) d.proof(file.id)['decision'],
].join('  ·  ');

class FileList extends StatelessWidget {
  const FileList(
    this.files, {
    this.grid = false,
    this.flat = false,
    this.selectTiles = false,
    this.open,
    this.toggle,
    this.selected,
    this.headers = const [],
    this.refresh,
    this.empty,
    this.actions = true,
    this.downloads = false,
    this.onMore,
    super.key,
  });
  final List<Entry> files;
  final bool grid, actions, flat, selectTiles, downloads;
  final List<Widget> headers;
  final Widget? empty;
  final ValueChanged<Entry>? open, toggle, onMore;
  final bool Function(Entry)? selected;
  final Future<void> Function()? refresh;
  @override
  Widget build(BuildContext c) {
    final d = watch(c);
    Widget cell(BuildContext context, int i) {
      final e = files[i];
      void enter() {
        if (open != null) {
          open!(e);
        } else {
          openItem(context, e, files);
        }
      }

      final more = onMore != null
          ? () => onMore!(e)
          : actions
          ? () => itemMenu(context, d, e)
          : null;
      final choose = toggle == null ? null : () => toggle!(e);
      final on = selected?.call(e) ?? false;
      Widget? download;
      if (downloads && !e.folder) {
        try {
          final node = d.granted(e);
          download = link(
            downloadLabel(d, node),
            () => downloadFile(c, d, node),
          );
        } on Issue {
        }
      }
      if (grid && !large(context) && selectTiles && choose != null) {
        return _selectionTile(context, e, on, choose);
      }
      if (grid && !large(context))
        return fileTile(
          context,
          e,
          enter,
          download: download,
          more: more,
          choose: choose,
          selected: on,
        );
      if (flat && choose != null) {
        final previous = i > 0 && selected?.call(files[i - 1]) == true;
        return Padding(
          padding: const EdgeInsets.only(bottom: 3),
          child: AnimatedContainer(
            duration: ease(context, 140),
            decoration: surface(on ? selectionTint : Colors.transparent, 22),
            padding: const EdgeInsetsDirectional.only(start: 8),
            child: stackOf([
              if (i > 0 && !on && !previous) ruleLine(large(context) ? 0 : 60),
              fileLine(
                context,
                e,
                enter,
                more: more,
                choose: choose,
                selected: on,
                trailingChoice: true,
              ),
            ], gap: 0),
          ),
        );
      }
      return Container(
        decoration: rowSurface(i, files.length),
        padding: EdgeInsetsDirectional.fromSTEB(
          14,
          i == 0 ? 4 : 0,
          6,
          i == files.length - 1 ? 4 : 0,
        ),
        child: Column(
          children: [
            if (i > 0) ruleLine(large(context) ? 0 : 60),
            LayoutBuilder(
              builder: (ctx, bounds) {
                final below =
                    large(ctx) ||
                    bounds.maxWidth < (choose == null ? 320 : 374);
                final row = fileLine(
                  ctx,
                  e,
                  enter,
                  more: more,
                  choose: choose,
                  selected: on,
                  detail: flat ? _recentDetail(d, e) : null,
                );
                if (download == null) return row;
                if (below) {
                  return stackOf([
                    row,
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: download,
                    ),
                  ], gap: 0);
                }
                return Row(
                  children: [
                    Expanded(child: row),
                    download,
                  ],
                );
              },
            ),
          ],
        ),
      );
    }

    final list = CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        if (headers.isNotEmpty)
          SliverToBoxAdapter(child: inset(stackOf(headers), 20, 10)),
        if (files.isEmpty && empty != null)
          SliverLayoutBuilder(
            builder: (_, constraints) => SliverToBoxAdapter(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: math.max(
                    0.0,
                    constraints.viewportMainAxisExtent -
                        constraints.precedingScrollExtent,
                  ),
                ),
                child: Center(child: empty),
              ),
            ),
          )
        else
          SliverPadding(
            padding: flat && toggle != null && !selectTiles
                ? const EdgeInsets.fromLTRB(12, 5, 12, 24)
                : const EdgeInsets.fromLTRB(20, 4, 20, 24),
            sliver: grid && !large(c)
                ? SliverLayoutBuilder(
                    builder: (ctx, box) {
                      final count = math.max(
                        1,
                        ((box.crossAxisExtent + 14) / 154).floor(),
                      );
                      final cols = selectTiles && count > 2 && count.isOdd
                          ? count - 1
                          : count;
                      final width =
                          (box.crossAxisExtent - (cols - 1) * 14) / cols;
                      return SliverGrid.builder(
                        itemCount: files.length,
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: cols,
                          mainAxisExtent: selectTiles
                              ? width * .62 +
                                    math.max(
                                      54.0,
                                      MediaQuery.textScalerOf(ctx).scale(15) *
                                              2.7 +
                                          10,
                                    )
                              : width * .76 + 83 + (downloads ? 44 : 0),
                          mainAxisSpacing: 14,
                          crossAxisSpacing: 14,
                        ),
                        itemBuilder: cell,
                      );
                    },
                  )
                : SliverList.builder(
                    itemBuilder: cell,
                    itemCount: files.length,
                  ),
          ),
      ],
    );
    return refresh == null
        ? list
        : PullToRefresh(onRefresh: () => d.run(refresh!), child: list);
  }
}

enum Order {
  newest('Newest first'),
  oldest('Oldest first'),
  alphabetical('Name (A–Z)'),
  size('Largest first');

  const Order(this.label);
  final String label;
  List<Entry> apply(Iterable<Entry> items) => switch (this) {
    Order.newest => items.toList(),
    Order.oldest => items.toList().reversed.toList(),
    Order.alphabetical =>
      items.toList()
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase())),
    Order.size =>
      items.toList()..sort((a, b) => (b.size ?? -1).compareTo(a.size ?? -1)),
  };
}

Widget sortButton(BuildContext c, Order order, ValueChanged<Order> change) =>
    tapIcon('List', 'Sort by ' + order.label, () async {
      final result = await menu(c, 'Sort files', [
        for (final o in Order.values)
          Choice(o.name, o.label, null, selected: o == order),
      ]);
      if (result != null && c.mounted) change(Order.values.byName(result));
    });
Widget gridButton(bool grid, VoidCallback change) =>
    tapIcon(grid ? 'List' : 'Grid', grid ? 'Show list' : 'Show grid', change);

Widget _resumeFile(BuildContext c, Entry file, List<Entry> files, bool opened) {
  final d = watch(c);
  void resume() => preview(c, file, files);
  final locked = d.isLocked(file);
  final headline = locked
      ? 'Locked'
      : opened
      ? 'Last opened'
      : 'Recent file';
  final label = stackOf([
    Text(headline, style: accentLabel),
    Text(
      file.name,
      style: sectionTitle,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    ),
  ], gap: 3);
  final actions = Wrap(
    alignment: WrapAlignment.end,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      Press(
        resume,
        smallAction('Open', filled: true),
        label: 'Open ${file.name}',
      ),
      tapIcon(
        'More',
        'More actions for ${file.name}',
        () => itemMenu(c, d, file),
      ),
    ],
  );
  return featureSurface(
    Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
      child: stackOf([
        ExcludeSemantics(
          child: Press(
            resume,
            LayoutBuilder(
              builder: (context, box) => SizedBox(
                height: (box.maxWidth / landscapeRatio)
                    .clamp(108.0, 265.0)
                    .toDouble(),
                width: box.maxWidth,
                child: Thumb(file, big: true, featured: true),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(11, 13, 0, 13),
          child: LayoutBuilder(
            builder: (context, b) {
              if (large(context) || b.maxWidth < 275) {
                return stackOf([
                  label,
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: actions,
                  ),
                ], gap: 6);
              }
              return Row(
                children: [
                  Expanded(child: label),
                  space,
                  actions,
                ],
              );
            },
          ),
        ),
      ], gap: 0),
    ),
  );
}

class Recents extends StatefulWidget {
  const Recents({super.key});
  @override
  State<Recents> createState() => _RecentsState();
}

class _RecentsState extends State<Recents> {
  String filter = 'All';
  Order order = Order.newest;
  @override
  Widget build(BuildContext c) {
    final d = watch(c), pool = d.recent;
    final collections = d.safety.visible(d.collections);
    final items = order.apply(
      pool.where(
        (e) => filter == 'All' || (filter == 'Drive') == (e.local == null),
      ),
    );
    final opened = items
        .where((e) => e.starKey == d.record['lastOpened'])
        .firstOrNull;
    final recentIds = d.strings('recents').toSet();
    final last =
        opened ??
        pool
            .where((e) => recentIds.contains(e.id) && items.contains(e))
            .firstOrNull;
    final remaining = items.where((e) => e != last).toList();
    final changes = ChangeList(d.proofs);
    final batch = d.batchIds;
    final headers = <Widget>[
      if (batch.isNotEmpty || pool.isNotEmpty || changes.open.isNotEmpty)
        group([
          if (batch.isNotEmpty)
            batchLine(c, d)
          else if (pool.isNotEmpty)
            line(
              'Start a review',
              'SheetMark',
              () => chooseReview(c, d),
              detail: 'Mark files and track changes by timestamp.',
            ),
          if (changes.open.isNotEmpty)
            changesLine(c, changes),
        ], indent: 38),
      if (last != null) _resumeFile(c, last, items, opened != null),
      if (d.transfers.pending > 0) group([transferLine(c, d)]),
      if (d.problem != null) failed(d.problem!, () => d.run(d.refresh)),
      if (d.localIssue != null) failed(d.localIssue!, d.reloadLocal),
      if (d.collectionIssue != null)
        failed(d.collectionIssue!, () => d.run(d.refreshHome)),
      if (collections.isNotEmpty) ...[
        stackOf([
          caption('Shared collections'),
          Text(
            'Suggested by Stow. Save files to add them to My drive.',
            style: small,
          ),
        ], gap: 4),
        group([
          for (final entry in collections) sharedLine(c, d, entry),
        ]),
      ],
      if (pool.isNotEmpty)
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (d.online)
              fileFilters(
                const ['All', 'Drive', 'Device'],
                filter,
                (next) => setState(() => filter = next),
              )
            else
              caption('On this device'),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                sortButton(c, order, (o) => setState(() => order = o)),
                if (d.transfers.pending == 0)
                  tapIcon(
                    'Transfer',
                    'File transfers',
                    () => go(c, const Transfers()),
                  ),
                if (d.online)
                  tapIcon(
                    'Upload',
                    'Upload videos',
                    () => pickFiles(c, d, target: 0),
                  ),
              ],
            ),
          ],
        ),
    ];
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 690),
        child: Column(
          children: [
            if (d.online) inset(searchEntry(c, plus: true), 20, 12),
            Expanded(
              child: FileList(
                remaining,
                flat: true,
                open: (file) => openItem(c, file, items),
                headers: headers,
                refresh: d.refreshHome,
                empty: last != null
                    ? null
                    : pool.isNotEmpty
                    ? Empty(
                        'EmptyFind',
                        'No files in this view',
                        'Try a different location.',
                        action: 'Show all files',
                        tap: () => setState(() => filter = 'All'),
                      )
                    : d.problem != null || d.localIssue != null
                    ? null
                    : d.online && !d.verified
                    ? busyText('Checking My drive…')
                    : Empty(
                        'EmptyRecent',
                        'No recent files',
                        'Review files on this device. Mark changes at specific moments in video or audio.',
                        action: d.picking ? 'Importing…' : 'Import to review',
                        tap: d.picking ? null : () => chooseReview(c, d, fromDevice: true),
                        feature: headers.isEmpty,
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class Starred extends StatefulWidget {
  const Starred({super.key});
  @override
  State<Starred> createState() => _StarredState();
}

class _StarredState extends State<Starred> {
  final query = TextEditingController();
  bool pending = false, grid = true;
  Order order = Order.newest;
  @override
  void dispose() {
    query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext c) {
    final d = watch(c), saved = d.starred;
    if (saved.isEmpty) {
      if (d.online && d.stars.isNotEmpty && !d.verified)
        return d.opening
            ? busyText()
            : centered(
                failed(
                  'Could not check starred files.',
                  () => d.run(d.refresh),
                ),
              );
      return centered(
        Empty(
          'EmptyStar',
          'No starred files',
          'Tap the star on a file to keep it here.',
          action: 'Browse files',
          tap: () => browse(c),
          feature: true,
        ),
      );
    }
    final decisions = d.proofs;
    final shown = order.apply(
      saved.where(
        (e) =>
            (!pending || !e.folder && decisions[e.id] == null) &&
            e.name.toLowerCase().contains(query.text.trim().toLowerCase()),
      ),
    );
    final review = shown.where((e) => !e.folder).toList();
    return Column(
      children: [
        Band(
          child: inset(
            Row(
              children: [
                Expanded(
                  child: field(
                    query,
                    'Search starred files',
                    search: true,
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                if (!large(c))
                  gridButton(grid, () => setState(() => grid = !grid)),
              ],
            ),
            18,
            10,
          ),
        ),
        Expanded(
          child: FileList(
            shown,
            grid: grid,
            headers: [
              Wrap(
                spacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  fileFilters(
                    const ['All', 'To review'],
                    pending ? 'To review' : 'All',
                    (next) => setState(() => pending = next == 'To review'),
                  ),
                  sortButton(c, order, (o) => setState(() => order = o)),
                ],
              ),
            ],
            empty: Empty(
              query.text.isEmpty ? 'EmptyNotes' : 'EmptyFind',
              query.text.isEmpty ? 'All caught up' : 'No matching files',
              query.text.isEmpty
                  ? 'No starred files are waiting for review.'
                  : 'Try a different name or filter.',
              action: 'Show all starred files',
              tap: () => setState(() {
                pending = false;
                query.clear();
              }),
            ),
          ),
        ),
        if (review.isNotEmpty && MediaQuery.viewInsetsOf(c).bottom == 0)
          Band(
            bottom: true,
            child: inset(
              primary(
                'Review ' + quantity(review.length, 'file'),
                () => startReview(c, review),
              ),
            ),
          ),
      ],
    );
  }
}
