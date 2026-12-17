part of '../main.dart';

Future<bool> editName(
  BuildContext context,
  Desk d, {
  Entry? item,
  int parent = 0,
}) async {
  final saved = await panel<bool>(
    context,
    item == null ? 'New folder' : 'Rename',
    (c) => _NameForm(d, item, parent),
  );
  return saved == true;
}

class _NameForm extends StatefulWidget {
  const _NameForm(this.desk, this.item, this.parent);
  final Desk desk;
  final Entry? item;
  final int parent;
  @override
  State<_NameForm> createState() => _NameFormState();
}

class _NameFormState extends State<_NameForm> {
  late final name = TextEditingController(text: widget.item?.name ?? '');
  String? issue;
  bool working = false;
  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    if (working || name.text.trim().isEmpty) return;
    FocusScope.of(context).unfocus();
    setState(() {
      working = true;
      issue = null;
    });
    try {
      await widget.desk.change(
        widget.item == null ? 'folder' : 'rename',
        title: name.text,
        parent: widget.parent,
        item: widget.item,
      );
      if (mounted && ModalRoute.isCurrentOf(context) == true) {
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted)
        setState(() {
          working = false;
          issue = explain(e);
        });
    }
  }

  @override
  Widget build(BuildContext c) => stackOf([
    if (widget.item == null)
      Text(widget.desk.path(widget.parent), style: small),
    AbsorbPointer(
      absorbing: working,
      child: field(
        name,
        'Name',
        focus: true,
        submit: (_) => submit(),
        onChanged: (_) => setState(() => issue = null),
      ),
    ),
    if (issue != null) Text(issue!, style: small.copyWith(color: risk)),
    primary(
      working
          ? 'Saving…'
          : widget.item == null
          ? 'Create folder'
          : 'Rename',
      working || name.text.trim().isEmpty ? null : submit,
    ),
  ]);
}

Future<int?> destination(
  BuildContext c,
  Desk d,
  String title, {
  int? moving,
  int initial = 0,
}) async {
  try {
    await d.reload();
  } catch (e) {
    d.report(e);
    return null;
  }
  if (!c.mounted) return null;
  final folders =
      d.inventory.values
          .where(
            (e) => e.personal && !d.under(e.node!, moving) && !d.isLocked(e),
          )
          .toList()
        ..sort((a, b) => d.path(a.node!).compareTo(d.path(b.node!)));
  return panel<int>(
    c,
    title,
    (ctx) => group([
      for (final id in [0, ...folders.map((e) => e.node!)])
        line(
          d.path(id),
          id == 0 ? 'DriveMark' : 'FolderMark',
          () => Navigator.pop(ctx, id),
          end: dot(id == initial),
        ),
    ]),
  );
}

Future<bool> queueUpload(
  BuildContext c,
  Desk d,
  List<Entry> files,
  int target, {
  Transfer? retryJob,
}) async {
  var reviewSpace = false;
  var recheck = false;
  bool visible() => c.mounted && d.active && ModalRoute.isCurrentOf(c) == true;
  while (d.active) {
    try {
      if (reviewSpace) {
        if (recheck) await d.transfers.refreshForUpload();
        if (!visible() || app(c).pending != null) return false;
        final plan = d.transfers.uploadPlan(files, target);
        final choice = await panel<String>(
          c,
          'Upload to My drive',
          (ctx) => _spaceOptions(
            ctx,
            total: plan.total,
            available: plan.available,
            target: target,
            uploading: true,
            queuedBytes: plan.queuedBytes,
            onContinue: () => Navigator.pop(ctx, 'upload'),
          ),
        );
        if (!visible() || choice == null || app(c).pending != null)
          return false;
        if (choice != 'upload') {
          if (choice == 'plus') await go(c, const PlusPage(), 'plus');
          if (choice == 'reward') await d.account('reward');
          if (!visible() || app(c).pending != null) return false;
          recheck = true;
          continue;
        }
      }
      if (retryJob != null) {
        await d.transfers.retry(retryJob);
      } else {
        await d.transfers.upload(files, target);
      }
      return true;
    } catch (error) {
      if (!visible()) {
        d.report(error);
        return false;
      }
      if (error == Issue.space) {
        reviewSpace = true;
        recheck = false;
        continue;
      }
      if (error is UploadCheck) {
        final retry = await confirm(
          c,
          'Upload couldn’t start',
          '${error.message} Your selection is saved on this device.',
          'Try again',
          danger: false,
        );
        if (!retry || !c.mounted || ModalRoute.isCurrentOf(c) != true) {
          return false;
        }
        recheck = true;
        continue;
      }
      if (error is! UploadRestriction) {
        d.report(error);
        return false;
      }
      final plans = await panel<bool>(
        c,
        'Upload limit',
        (ctx) => stackOf([
          Text(explain(error), style: strong),
          Text(
            'Your files are still on this device. Choose them again from Files when you’re ready.',
            style: small,
          ),
          if (watch(ctx).member == false)
            primary('See Plus plans', () => Navigator.pop(ctx, true)),
          link('Close', () => Navigator.pop(ctx, false)),
        ]),
      );
      if (plans == true && c.mounted && d.active)
        await go(c, const PlusPage(), 'plus');
      return false;
    }
  }
  return false;
}

Future<List<Entry>> pickFiles(BuildContext c, Desk d, {int? target}) async {
  if (d.picking) return const [];
  final source = target == null
      ? 'files'
      : await menu(c, 'Upload videos', const [
          Choice(
            'photos',
            'Videos from Photos',
            'PaperMovie',
            detail: 'Select one or more videos from your library.',
          ),
          Choice(
            'videoFiles',
            'Videos from Files',
            'FolderMark',
            detail: 'Browse iCloud Drive or this device.',
          ),
        ]);
  if (source == null ||
      !c.mounted ||
      !d.active ||
      ModalRoute.isCurrentOf(c) != true)
    return const [];
  final List<Entry> items;
  try {
    items = await d.pick(
      source: source,
      upload: target == null
          ? null
          : (files) => queueUpload(c, d, files, target),
    );
  } catch (error) {
    if (error is PlatformException &&
        error.code == 'device-space' &&
        c.mounted &&
        d.active &&
        ModalRoute.isCurrentOf(c) == true) {
      await panel<void>(
        c,
        'Not enough device storage',
        (ctx) => stackOf([
          const Text(
            'Free up space on this device and try again. Check Files for items already imported.',
          ),
          primary('OK', () => Navigator.pop(ctx)),
        ]),
      );
    } else {
      d.report(error);
    }
    return const [];
  }
  if (items.isNotEmpty &&
      target != null &&
      d.active &&
      c.mounted &&
      ModalRoute.isCurrentOf(c) == true) {
    await go(c, const Transfers());
  }
  return items;
}

Future<bool> uploadFiles(BuildContext c, Desk d, List<Entry> files) async {
  final target = await destination(c, d, 'Upload to');
  if (target == null || !c.mounted || !d.active) return false;
  return queueUpload(c, d, files, target);
}

String downloadLabel(Desk d, Entry file) {
  if (d.transfers.localCopy(file)?.offline == true) return 'Offline files';
  if (d.transfers.jobs.any(
    (job) => job.pending && !job.uploading && job.item.id == file.id,
  )) {
    return 'Transfers';
  }
  return 'Download';
}

Future<void> downloadFile(BuildContext c, Desk d, Entry file) =>
    d.run(() async {
      bool current() =>
          c.mounted && d.active && ModalRoute.isCurrentOf(c) == true;
      if (!current()) return;
      // The queue verifies the node again before fetching any bytes.
      if (!d.verified || d.storage.available == null) await d.reload();
      if (!current()) return;
      if (d.storage.available != null && d.isLocked(file)) {
        await lockedFile(c, d, file);
        return;
      }
      final node = d.granted(file);
      final copy = d.transfers.localCopy(node);
      final offline =
          copy != null && copy.offline && await d.localFile(copy).exists();
      if (!current()) return;
      if (!offline) await d.transfers.enqueue(node);
      if (current()) await go(c, Transfers(showOffline: offline));
    });

Future<void> itemMenu(BuildContext context, Desk d, Entry e) async {
  final star = d.isStar(e);
  final action = await menu(
    context,
    e.folder ? 'Folder options' : 'File options',
    [
      Choice(
        'star',
        star ? 'Remove from Starred' : 'Add to Starred',
        star ? 'StarActive' : 'StarTab',
      ),
      if (e.node != null) ...[
        if (!e.folder) Choice('offline', downloadLabel(d, e), 'Transfer'),
        const Choice('share', 'Share', 'Links'),
        const Choice('rename', 'Rename', 'Edit'),
        const Choice('move', 'Move to folder', 'FolderMark'),
      ],
      if (e.device && d.online)
        const Choice('upload', 'Upload to My drive', 'Upload'),
      if (e.device && !e.local!.endsWith('.m3u8'))
        const Choice('export', 'Export a copy', 'Upload'),
      if (d.canSaveToPhotos(e))
        const Choice('photos', 'Save to Photos', 'PaperPhoto'),
      Choice(
        'delete',
        e.offline ? 'Remove offline copy' : 'Delete',
        'Close',
        danger: true,
      ),
    ],
    file: e,
  );
  if (!context.mounted || !d.active || action == null) return;
  await d.run(() async {
    switch (action) {
      case 'star':
        await d.toggleStar(e);
      case 'rename':
        await editName(context, d, item: e);
      case 'move':
        final folder = await destination(
          context,
          d,
          'Move to',
          moving: e.node,
          initial: e.parent!,
        );
        if (folder != null && folder != e.parent)
          await d.change('move', item: e, parent: folder);
      case 'offline':
        await downloadFile(context, d, e);
      case 'share':
        if (d.storage.available != null && d.isLocked(e)) {
          await lockedFile(context, d, e);
          return;
        }
        await go(context, Publisher(e.parent!, initial: e));
      case 'upload':
        if (await uploadFiles(context, d, [e]) &&
            context.mounted &&
            d.active &&
            ModalRoute.isCurrentOf(context) == true) {
          await go(context, const Transfers());
        }
      case 'export':
        await d.api.call('share', {'local': e.local});
      case 'photos':
        await d.saveToPhotos(e);
      case 'delete':
        await deleteItem(context, d, e);
    }
  });
}

Future<void> deleteItem(BuildContext context, Desk d, Entry e) async {
  final detail = e.offline
      ? 'This removes the offline copy. Your file in My drive stays available.'
      : e.device
      ? 'This permanently deletes the local copy and its review.'
      : e.folder
      ? 'This removes the folder and all its contents from My drive.'
      : 'This removes the file from My drive.';
  if (await confirm(
        context,
        e.name,
        detail,
        e.offline ? 'Remove offline copy' : 'Delete',
      ) &&
      d.active) {
    await d.change('delete', item: e);
  }
}

class Browser extends StatefulWidget {
  const Browser({required this.parent, required this.title, super.key});
  final int? parent;
  final String title;
  @override
  State<Browser> createState() => _BrowserState();
}

class _BrowserState extends State<Browser> {
  final filter = TextEditingController();
  final selected = <String>{};
  Timer? debounce;
  int request = 0, revision = -1;
  bool selecting = false, grid = true, loading = false, adding = false;
  List<Entry> entries = [];
  String? issue;
  bool get local => widget.parent == null;
  late Desk d;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    d = watch(context);
    if (!local && d.revision != revision) {
      final version = d.revision;
      loading = true;
      revision = version;
      request++;
      final created = d.inventory[d.createdFolderId];
      final showFirst =
          created != null &&
              created.parent == widget.parent &&
              filter.text.trim().isEmpty
          ? created
          : null;
      if (showFirst != null) entries = _withFolderFirst(entries, showFirst);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && version == d.revision) load(showFirst: showFirst);
      });
    }
  }

  @override
  void dispose() {
    debounce?.cancel();
    filter.dispose();
    super.dispose();
  }

  List<Entry> _withFolderFirst(List<Entry> files, Entry folder) => [
    files.where((e) => e.id == folder.id).firstOrNull ?? folder,
    ...files.where((e) => e.id != folder.id),
  ];

  Future<void> load({Entry? showFirst}) async {
    if (local) {
      await d.reloadLocal();
      return;
    }
    final id = ++request, query = filter.text.trim();
    setState(() {
      loading = true;
      issue = null;
    });
    try {
      final items = await d.api.tree(
        parent: query.isEmpty ? widget.parent : null,
        keyword: query.isEmpty ? null : query,
      );
      if (!mounted || id != request) return;
      // The first page can lag behind the confirmed create response. A
      // subsequent manual refresh uses the server list without this hint.
      entries = showFirst != null && query.isEmpty
          ? _withFolderFirst(items, showFirst)
          : items;
      selected.removeWhere((id) => !entries.any((e) => e.id == id));
      await d.reload();
      if (!mounted || id != request) return;
      for (final file in entries) {
        if (!file.folder) file.size ??= d.resolve(file).size;
      }
    } catch (e) {
      if (mounted && id == request) {
        issue = showFirst == null
            ? explain(e)
            : 'Folder created. Couldn’t refresh the rest of this folder.';
      }
    } finally {
      if (mounted && id == request) setState(() => loading = false);
    }
  }

  Future<void> uploadSelected(List<Entry> picked) async {
    if (adding) return;
    FocusScope.of(context).unfocus();
    setState(() => adding = true);
    try {
      final added = await uploadFiles(context, d, picked);
      if (!added || !mounted || !d.active) return;
      setState(() {
        selected.clear();
        selecting = false;
      });
      if (ModalRoute.isCurrentOf(context) == true)
        go(context, const Transfers());
    } catch (e) {
      d.report(e);
    } finally {
      if (mounted) setState(() => adding = false);
    }
  }

  void search(String value) {
    debounce?.cancel();
    request++;
    setState(() {
      selected.clear();
      if (!local) {
        entries = [];
        loading = true;
      }
    });
    if (!local) debounce = Timer(const Duration(milliseconds: 250), load);
  }

  @override
  Widget build(BuildContext c) {
    final query = filter.text.trim().toLowerCase();
    final list = local
        ? d.devices.where((e) => e.name.toLowerCase().contains(query)).toList()
        : entries;
    final byId = {for (final file in list) file.id: file};
    final picked = selected.map((id) => byId[id]).whereType<Entry>().toList();
    final review = picked.where((e) => !e.folder).toList();
    final error = local ? d.localIssue : issue;
    final canWrite =
        local ||
        widget.parent == 0 ||
        d.inventory[widget.parent]?.personal == true;
    void toggle(Entry e) {
      if (adding) return;
      setState(() {
        if (!selected.add(e.id)) selected.remove(e.id);
      });
    }

    final controls = [
      if (!selecting && !large(c))
        gridButton(grid, () => setState(() => grid = !grid)),
      if (list.isNotEmpty || selecting)
        link(
          selecting ? 'Cancel' : 'Select',
          adding
              ? null
              : () => setState(() {
                  selecting = !selecting;
                  selected.clear();
                }),
        ),
    ];
    return Screen(
      LayoutBuilder(
        builder: (context, bounds) => Column(
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: bounds.maxHeight * .6),
              child: SingleChildScrollView(
                primary: false,
                child: Band(
                  child: inset(
                    field(
                      filter,
                      'Search files',
                      search: true,
                      onChanged: search,
                    ),
                    20,
                    4,
                  ),
                ),
              ),
            ),
            Expanded(
              child: FileList(
                list,
                grid: selecting ? local : grid,
                selectTiles: selecting && local,
                flat: selecting,
                refresh: load,
                actions: !selecting,
                downloads: !local && !selecting,
                toggle: selecting ? toggle : null,
                selected: (e) => selected.contains(e.id),
                open: selecting
                    ? toggle
                    : (e) => openItem(context, e, list, fromFolder: true),
                headers: [
                  if (!selecting && d.transfers.pending > 0)
                    group([transferLine(c, d)]),
                  if (selecting)
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text('${picked.length} selected', style: strong),
                        link(
                          picked.length == list.length
                              ? 'Deselect all'
                              : 'Select all',
                          adding || list.isEmpty
                              ? null
                              : () => setState(() {
                                  if (picked.length == list.length) {
                                    selected.clear();
                                  } else {
                                    selected.addAll(list.map((e) => e.id));
                                  }
                                }),
                        ),
                      ],
                    )
                  else if (canWrite && query.isEmpty)
                    Wrap(
                      spacing: 12,
                      runSpacing: 5,
                      children: [
                        primary(
                          d.picking
                              ? 'Importing…'
                              : local
                              ? 'Import files'
                              : 'Upload videos',
                          d.picking
                              ? null
                              : () => pickFiles(c, d, target: widget.parent),
                          compact: true,
                        ),
                        if (!local)
                          link(
                            'New folder',
                            () => editName(c, d, parent: widget.parent!),
                          ),
                      ],
                    ),
                  if (error != null) failed(error, load),
                ],
                empty: loading
                    ? busyText()
                    : error != null
                    ? null
                    : query.isNotEmpty
                    ? Empty(
                        'EmptyFind',
                        'No matching files',
                        'Try another name.',
                        action: 'Clear search',
                        tap: () {
                          filter.clear();
                          search('');
                        },
                      )
                    : Empty(
                        'EmptyDirectory',
                        local ? 'No local files' : 'This folder is empty',
                        local
                            ? 'Import files to keep them on this device.'
                            : canWrite
                            ? 'Upload videos or create a folder here.'
                            : 'Files will appear here when the folder syncs.',
                      ),
              ),
            ),
          ],
        ),
      ),
      leading: widget.title,
      featured: true,
      actions: controls,
      footer: !selecting ? null : _selectionActions(c, picked, review),
    );
  }

  Widget _selectionActions(
    BuildContext c,
    List<Entry> picked,
    List<Entry> review,
  ) {
    final reviewButton = primary(
      'Review',
      review.isEmpty || adding ? null : () => startReview(c, review),
      secondary: local && d.online,
    );
    if (local) {
      if (!d.online) return reviewButton;
      return actionPair(
        reviewButton,
        primary(
          adding
              ? 'Adding…'
              : picked.isEmpty
              ? 'Upload'
              : 'Upload ${quantity(picked.length, 'file')}',
          adding || picked.isEmpty ? null : () => uploadSelected(picked),
          icon: 'Upload',
        ),
        emphasizeSecond: true,
      );
    }
    final share = primary(
      'Share (${picked.length})',
      picked.isEmpty
          ? null
          : () {
              if (picked.length > LinkShelf.maxItems) {
                d.message(
                  'Select up to ${LinkShelf.maxItems} files or folders.',
                );
                return;
              }
              if (picked.any((e) => e.parent != picked.first.parent)) {
                d.message('Choose files in the same folder.');
                return;
              }
              go(c, Publisher(picked.first.parent!, selection: picked));
            },
      secondary: review.isNotEmpty,
    );
    return review.isEmpty ? share : actionPair(reviewButton, share);
  }
}
