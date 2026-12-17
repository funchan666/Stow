part of '../main.dart';

Future<void> preview(
  BuildContext context,
  Entry file,
  List<Entry> list, {
  ValueChanged<Entry>? onMissing,
  bool fromBatch = false,
  bool fromFolder = false,
  bool openedAfterSave = false,
  int? startAt,
}) async {
  final files = list.where((e) => !e.folder).toList();
  final index = files.indexWhere((f) => f.id == file.id);
  if (index < 0) return;
  // A saved share and its My drive entry should lead to the same review and resume point.
  final desk = watch(context);
  if (desk.storage.available != null && desk.isLocked(file)) {
    await lockedFile(context, desk, file);
    return;
  }
  for (var i = 0; i < files.length; i++) {
    final source = files[i];
    if (source.node != null || source.local != null) continue;
    try {
      final copy = desk.granted(source);
      // A bound node can have a custom name without its original extension.
      if (source.video) copy.isMovie = true;
      files[i] = copy;
    } on Issue {
      // Keep unsaved neighbors in order. Opening one still requires access.
    }
  }
  FocusScope.of(context).unfocus();
  final source = ModalRoute.of(context);
  final owner = app(context);
  var playedVideo = false;
  final page = route<Entry>(
    Preview(
      files,
      index,
      fromBatch: fromBatch,
      startAt: startAt,
      openedAfterSave: openedAfterSave,
      onVideoPlayback: () => playedVideo = true,
    ),
    'preview',
    full: true,
  );
  final blocked = await Navigator.push<Entry>(context, page);
  if (blocked == null && fromFolder && playedVideo) {
    // Let the player leave the screen before presenting over its source folder.
    await page.completed;
    await owner.interstitial(desk, source, _InterstitialTrigger.folderReturn);
    return;
  }
  if (blocked == null || !context.mounted || !desk.active) return;
  if (desk.isLocked(blocked)) {
    await lockedFile(context, desk, blocked);
  } else {
    onMissing?.call(blocked);
  }
}

class Preview extends StatefulWidget {
  const Preview(
    this.files,
    this.initial, {
    required this.onVideoPlayback,
    required this.openedAfterSave,
    this.fromBatch = false,
    this.startAt,
    super.key,
  });
  final List<Entry> files;
  final int initial;
  final VoidCallback onVideoPlayback;
  final bool openedAfterSave;
  final int? startAt;
  final bool fromBatch;
  @override
  State<Preview> createState() => _PreviewState();
}

class _PreviewState extends State<Preview> {
  late Desk d;
  late int index = widget.initial;
  Entry get item {
    final entry = widget.files[index];
    if (!entry.offline) return entry;
    return d.transfers.offline.where((file) => file.id == entry.id).firstOrNull ??
        entry;
  }
  bool get player => item.audio || item.video || local?.video == true;
  bool get document => !player && !item.photo;
  bool get multiple => widget.files.length > 1;
  int generation = 0;
  String tag = '';
  Entry? local;
  String? remote, problem;
  String? replacing;
  bool ready = false,
      teaching = false,
      hintFits = false,
      playing = false,
      controls = true,
      editing = false;
  final invited = <String>{};
  String get lessonKey => item.video ? 'videoTutorial' : 'tutorial';
  double pull = 0;
  Timer? hide, lesson;
  late StreamSubscription<Json> events;
  @override
  void initState() {
    super.initState();
    events = mediaEvents.stream.listen((e) {
      if (!mounted || e['tag'] != tag) return;
      switch (e['state']) {
        case 'failed':
          lesson?.cancel();
          setState(() {
            teaching = false;
            problem = local?.offline == true
                ? 'This offline copy could not be opened.'
                : 'This file could not be opened.';
            controls = true;
            playing = false;
          });
        case 'playing':
          playing = true;
          invite();
          scheduleHide();
          if (item.video) widget.onVideoPlayback();
        case 'paused':
          setState(() {
            playing = false;
            controls = true;
          });
        case 'ready':
          invite();
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) prepare(openedByTap: !widget.openedAfterSave);
    });
  }

  @override
  void dispose() {
    events.cancel();
    lesson?.cancel();
    hide?.cancel();
    super.dispose();
  }

  void scheduleHide() {
    hide?.cancel();
    hide = Timer(const Duration(seconds: 3), () {
      if (mounted &&
          playing &&
          !editing &&
          pull == 0 &&
          !MediaQuery.accessibleNavigationOf(context))
        setState(() => controls = false);
    });
  }

  void invite() {
    final key = lessonKey;
    if (!multiple ||
        !hintFits ||
        invited.contains(key) ||
        d.record[key] == true ||
        (item.video && !playing) ||
        ModalRoute.isCurrentOf(context) != true ||
        editing ||
        pull != 0 ||
        MediaQuery.accessibleNavigationOf(context))
      return;
    invited.add(key);
    lesson?.cancel();
    setState(() => teaching = true);
    lesson = Timer(const Duration(milliseconds: 2700), () {
      if (!mounted || !teaching || key != lessonKey) return;
      setState(() => teaching = false);
      if (hintFits && ModalRoute.isCurrentOf(context) == true) rememberLesson();
    });
  }

  void rememberLesson() {
    final key = lessonKey;
    if (d.record[key] == true) return;
    invited.add(key);
    d.run(
      () => d.patch({'tutorial': true, if (key == 'videoTutorial') key: true}),
    );
  }

  Future<void> prepare({bool openedByTap = false}) async {
    final ticket = ++generation;
    final original = item;
    tag = DateTime.now().microsecondsSinceEpoch.toString();
    bool current() => mounted && ticket == generation && d.active;
    Future<void> checkPlay() {
      return app(context).interstitial(
        d,
        ModalRoute.of(context),
        _InterstitialTrigger.videoPlay,
      );
    }
    setState(() {
      problem = null;
      ready = false;
      local = null;
      remote = null;
      playing = false;
      controls = true;
    });
    try {
      // A shared file can be renamed without an extension. Check once, when
      // its type is known, and always before creating the player.
      final knownVideo = original.video;
      if (openedByTap && knownVideo) {
        await checkPlay();
        if (!current()) return;
      }
      Entry file = original;
      if (original.local == null) {
        // An already verified download can play without a fresh network read.
        // localCopy still checks the current account, node and lock status.
        final cached = d.transfers.localCopy(original);
        if (cached == null ||
            !cached.offline ||
            !await d.localFile(cached).exists()) {
          if (!current()) return;
          await d.reload();
        }
        if (!current()) return;
        file = d.granted(original);
        final copy = d.transfers.localCopy(file);
        if (copy != null && await d.localFile(copy).exists()) {
          file = copy;
        } else {
          if (!current()) return;
          file = await d.media(original);
          if (!current()) return;
          if (file.video) original.isMovie = true;
          if (player) {
            remote = file.stream ?? file.file ?? file.previewFile;
          } else {
            file = await d.transfers.cached(file);
          }
        }
        if (!current()) return;
        d.granted(original);
      }
      if (file.local != null) {
        if (!await d.localFile(file).exists())
          throw const Issue('This file is no longer on your device.');
        if (!current()) return;
        local = file;
        if (file.video) original.isMovie = true;
      }
      if (openedByTap && !knownVideo && original.video) {
        await checkPlay();
        if (!current()) return;
        d.granted(original);
      }
      if (!current()) return;
      await d.mark([original], opened: true);
      if (current()) setState(() => ready = true);
    } catch (e) {
      if (current() &&
          (e == Issue.locked ||
              (e == Issue.unsaved && original.node == null)) &&
          ModalRoute.isCurrentOf(context) == true) {
        Navigator.pop(context, original);
        return;
      }
      if (current()) setState(() => problem = explain(e));
    }
  }

  void step(int direction) {
    if (index + direction < 0 || index + direction >= widget.files.length)
      return;
    hide?.cancel();
    lesson?.cancel();
    setState(() {
      index += direction;
      pull = 0;
      teaching = false;
    });
    prepare();
  }

  Future<void> download() async {
    if (editing) return;
    final ticket = generation;
    final file = item;
    editing = true;
    hide?.cancel();
    try {
      if (player && ready) {
        await d.run(() async {
          await d.api.call('pause', {'tag': tag});
        });
      }
      if (mounted && ticket == generation && d.active) {
        await downloadFile(context, d, file);
      }
    } finally {
      editing = false;
    }
  }

  Future<void> review() async {
    if (editing) return;
    editing = true;
    final current = index;
    hide?.cancel();
    lesson?.cancel();
    setState(() {
      teaching = false;
      controls = true;
    });
    int? playhead;
    if (player && ready)
      await d.run(() async {
        playhead = count(await d.api.call('pause', {'tag': tag}));
      });
    bool stillHere() =>
        mounted &&
        d.active &&
        current == index &&
        ModalRoute.isCurrentOf(context) == true;
    try {
      if (!stillHere()) return;
      final progress = d.reviewProgress(widget.files, current);
      final returnToBatch = widget.fromBatch && progress.next == null;
      final advance = await panel<bool>(
        context,
        'Review file',
        (c) => ReviewEditor(
          d,
          widget.files[current],
          progress,
          returnToBatch: returnToBatch,
          playhead: playhead,
        ),
      );
      if (advance != true || !stillHere()) return;
      if (returnToBatch) {
        Navigator.pop(context);
        return;
      }
      final next = d.reviewProgress(widget.files, current).next;
      if (next != null) step(next - current);
    } finally {
      editing = false;
    }
  }

  Future<void> replaceDownload(Entry copy) async {
    if (replacing != null) return;
    final ticket = generation;
    setState(() => replacing = copy.id);
    try {
      await d.transfers.replaceDownload(copy);
      if (mounted && d.active && ticket == generation) await prepare();
    } catch (e) {
      d.report(e);
    } finally {
      if (mounted) setState(() => replacing = null);
    }
  }

  Widget stage() {
    final copy = item.offline ? item : local;
    if (problem != null && d.online && copy != null && copy.offline) {
      return centered(
        inset(
          replacing == copy.id
              ? busyText('Downloading again… See Transfers for progress.')
              : stackOf([
                  failed(problem!, prepare),
                  primary(
                    'Download again',
                    replacing == null ? () => replaceDownload(copy) : null,
                    secondary: true,
                  ),
                ]),
        ),
      );
    }
    if (problem != null)
      return centered(
        problem == Issue.unsaved.message
            ? Empty(
                'EmptyDirectory',
                'Save to open this file',
                problem!,
                action: 'Return to shared files',
                tap: () => Navigator.pop(context),
              )
            : failed(problem!, prepare),
      );
    if (!ready) return busyText('Opening file…');
    if (item.photo && !player && local != null) {
      final ticket = generation;
      return Image.file(
        d.localFile(local!),
        key: ValueKey(tag),
        fit: BoxFit.contain,
        cacheWidth: 2600,
        frameBuilder: (c, child, frame, sync) {
          if (frame != null &&
              !invited.contains(lessonKey) &&
              d.record[lessonKey] != true)
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && ticket == generation) invite();
            });
          return frame == null ? busyText('Opening image…') : child;
        },
        errorBuilder: (c, e, s) =>
            failed('Could not open this image.', prepare),
      );
    }
    return UiKitView(
      viewType: 'stow/media',
      key: ValueKey(tag),
      creationParamsCodec: const StandardMessageCodec(),
      creationParams: {
        'tag': tag,
        'session': d.api.session,
        'id': item.id,
        'play': player,
        if (player && index == widget.initial && widget.startAt != null)
          'startAt': widget.startAt,
        'local': local?.local,
        'url': remote,
      },
    );
  }

  Widget gesture(BuildContext c, BoxConstraints box) {
    final threshold = (box.maxHeight * .12).clamp(52.0, 88.0);
    final direction = pull == 0
        ? (index + 1 < widget.files.length ? 1 : -1)
        : pull > 0
        ? 1
        : -1;
    final destination = index + direction;
    final next = destination >= 0 && destination < widget.files.length
        ? widget.files[destination]
        : null;
    final reduce = MediaQuery.disableAnimationsOf(c);
    final voice = MediaQuery.accessibleNavigationOf(c);
    final minHintHeight = MediaQuery.textScalerOf(c).scale(16) * 2.6 + 44;
    hintFits = !voice && box.maxHeight >= minHintHeight;
    final travel = math.max(
      0.0,
      box.maxHeight - math.max(136.0, minHintHeight),
    );
    final passed = pull.abs() >= threshold;
    final progress = reduce || pull == 0
        ? 1.0
        : (pull.abs() / threshold).clamp(0.0, 1.0).toDouble();
    void drag(DragUpdateDetails details) {
      final delta = pull + details.delta.dy;
      if (delta > 0 && index + 1 >= widget.files.length ||
          delta < 0 && index == 0) {
        setState(() => pull = 0);
        return;
      }
      if (pull.abs() < threshold && delta.abs() >= threshold)
        HapticFeedback.selectionClick();
      setState(() {
        pull = delta;
        teaching = false;
      });
    }

    void release(DragEndDetails details) {
      final speed = details.primaryVelocity ?? 0;
      final flick = !reduce && pull.abs() >= 24 && speed * pull.sign > 650;
      if (pull.abs() >= threshold || flick) {
        if (ready && (!item.video || playing)) rememberLesson();
        step(pull > 0 ? 1 : -1);
      } else {
        setState(() => pull = 0);
        scheduleHide();
      }
    }

    Widget dragArea() => GestureDetector(
      behavior: HitTestBehavior.translucent,
      onVerticalDragUpdate: drag,
      onVerticalDragEnd: release,
      onVerticalDragCancel: () => setState(() => pull = 0),
    );
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) {
        lesson?.cancel();
        if (!controls || teaching)
          setState(() {
            controls = true;
            teaching = false;
          });
        if (playing) scheduleHide();
      },
      child: Stack(
        fit: StackFit.expand,
        clipBehavior: Clip.hardEdge,
        children: [
          AnimatedSlide(
            duration: pull == 0 ? ease(c) : Duration.zero,
            curve: Curves.easeOutCubic,
            offset: Offset(
              0,
              reduce
                  ? 0
                  : (pull / math.max(box.maxHeight, 1))
                        .clamp(-.13, .13)
                        .toDouble(),
            ),
            child: stage(),
          ),
          if (multiple && !voice && document)
            for (final side in [true, false])
              Positioned(
                left: side ? 0 : null,
                right: side ? null : 0,
                width: 42,
                top: 0,
                bottom: 0,
                child: dragArea(),
              ),
          if (multiple && !voice && !document)
            Positioned.fill(
              bottom: player ? math.min(104.0, box.maxHeight * .30) : 0,
              child: dragArea(),
            ),
          if (next != null && (pull != 0 || teaching) && hintFits)
            IgnorePointer(
              child: Align(
                alignment: direction > 0
                    ? Alignment.topCenter
                    : Alignment.bottomCenter,
                child: TweenAnimationBuilder<double>(
                  key: ValueKey((next.id, teaching)),
                  tween: Tween(
                    begin: teaching && !reduce ? 0.0 : 1.0,
                    end: 1.0,
                  ),
                  duration: teaching ? ease(c, 720) : Duration.zero,
                  curve: Curves.easeOutCubic,
                  builder: (context, t, child) => Transform.translate(
                    offset: Offset(
                      0,
                      reduce
                          ? 0
                          : direction.toDouble() *
                                (teaching
                                    ? t * math.min(84.0, travel)
                                    : math.min(pull.abs(), travel)),
                    ),
                    child: child,
                  ),
                  child: Container(
                    margin: const EdgeInsets.all(10),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 10,
                    ),
                    constraints: const BoxConstraints(maxWidth: 395),
                    decoration: surface(passed ? selectionTint : paper),
                    child: Row(
                      children: [
                        if (!large(c) &&
                            box.maxWidth >= 310 &&
                            box.maxHeight >= 140)
                          SizedBox(
                            width: 102,
                            height: 82,
                            child: TweenAnimationBuilder<double>(
                              tween: Tween(
                                begin: reduce ? progress : 0.0,
                                end: progress,
                              ),
                              duration: teaching ? ease(c, 680) : Duration.zero,
                              curve: Curves.easeOutCubic,
                              builder: (context, spread, _) => Stack(
                                alignment: Alignment.center,
                                children: [
                                  Transform.translate(
                                    offset: Offset(
                                      19 * spread,
                                      direction * 14 * spread,
                                    ),
                                    child: Transform.rotate(
                                      angle: reduce
                                          ? 0
                                          : direction * .12 * spread,
                                      child: Thumb(next),
                                    ),
                                  ),
                                  Transform.translate(
                                    offset: Offset(
                                      -15 * spread,
                                      -direction * 9 * spread,
                                    ),
                                    child: art('MoonFolder', width: 65),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        Expanded(
                          child: stackOf([
                            Text(
                              passed
                                  ? 'Release to open'
                                  : (direction > 0
                                            ? 'Swipe down'
                                            : 'Swipe up') +
                                        (document
                                            ? ' at the edge'
                                            : direction > 0
                                            ? ' for next'
                                            : ' for previous'),
                              style: strong.copyWith(color: accent),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            if (!large(c) && box.maxHeight >= 140)
                              Text(
                                next.name,
                                style: small,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                          ], gap: 2),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext c) {
    d = watch(c);
    final visible = controls || MediaQuery.accessibleNavigationOf(c) || !player;
    return Screen(
      Column(
        children: [
          Band(
            child: visible
                ? inset(
                    Row(
                      children: [
                        tapIcon(
                          'Close',
                          'Close preview',
                          () => Navigator.pop(c),
                        ),
                        Expanded(
                          child: stackOf([
                            Text(
                              item.name,
                              style: strong,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              (index + 1).toString() +
                                  ' / ' +
                                  widget.files.length.toString(),
                              style: small,
                            ),
                          ], gap: 1),
                        ),
                        if (item.local != null || item.node != null)
                          starButton(d, item),
                        if (ready && problem == null)
                          tapIcon('Edit', 'Review file', review),
                      ],
                    ),
                    10,
                    5,
                  )
                : const SizedBox.shrink(),
          ),
          Expanded(child: LayoutBuilder(builder: gesture)),
        ],
      ),
      max: double.infinity,
      header: false,
      footer: visible
          ? Row(
              children: [
                if (multiple)
                  tapIcon(
                    'Back',
                    'Previous',
                    index == 0 ? null : () => step(-1),
                  ),
                Expanded(
                  child: Wrap(
                    alignment: WrapAlignment.center,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 12,
                    children: [
                      if (item.node != null && d.online && (ready || problem != null))
                        link(downloadLabel(d, item), download),
                      primary(
                        d.proof(item.id)['decision'] ?? 'Review file',
                        ready && problem == null ? review : null,
                        compact: true,
                      ),
                    ],
                  ),
                ),
                if (multiple)
                  RotatedBox(
                    quarterTurns: 2,
                    child: tapIcon(
                      'Back',
                      'Next',
                      index + 1 >= widget.files.length ? null : () => step(1),
                    ),
                  ),
              ],
            )
          : null,
    );
  }
}

class ReviewEditor extends StatefulWidget {
  const ReviewEditor(
    this.desk,
    this.item,
    this.progress, {
    required this.returnToBatch,
    this.playhead,
    super.key,
  });
  final Desk desk;
  final Entry item;
  final bool returnToBatch;
  final int? playhead;
  final ({int reviewed, int total, int? next}) progress;
  @override
  State<ReviewEditor> createState() => _ReviewEditorState();
}

class _ReviewEditorState extends State<ReviewEditor> {
  late final previous = widget.desk.proof(widget.item.id);
  late String decision = previous['decision'] ?? 'Keep';
  late final notes = TextEditingController(text: previous['comment'] ?? '');
  late final changes = changesIn(previous);
  final draft = TextEditingController();
  bool timed = true, expanded = false;
  String? problem;
  bool busy = false;
  bool get canAdvance => widget.progress.next != null || widget.returnToBatch;
  @override
  void dispose() {
    notes.dispose();
    draft.dispose();
    super.dispose();
  }

  Future<void> save({bool remove = false, bool advance = false}) async {
    if (busy) return;
    setState(() => busy = true);
    final d = widget.desk, item = widget.item;
    final data = d.proofs;
    if (remove) {
      data.remove(item.id);
    } else {
      final pending = draft.text.trim();
      final updated = <ReviewChange>[
        ...changes,
        if (pending.isNotEmpty)
          (note: pending, seconds: timed ? widget.playhead : null, done: false),
      ];
      data[item.id] = {
        'title': item.name,
        'decision': decision,
        'comment': notes.text,
        if (updated.isNotEmpty) 'changes': encodeChanges(updated),
      };
    }
    try {
      await d.patch({'proof': data});
      if (mounted && ModalRoute.isCurrentOf(context) == true) {
        Navigator.pop(context, advance);
      }
    } catch (e) {
      if (mounted)
        setState(() {
          problem = explain(e);
          busy = false;
        });
    }
  }

  @override
  Widget build(BuildContext c) => stackOf([
    if (widget.progress.total > 1)
      Text(
        '${widget.progress.reviewed} of ${widget.progress.total} reviewed',
        style: accentLabel,
      ),
    Text(
      widget.item.name,
      style: small,
      maxLines: 3,
      overflow: TextOverflow.ellipsis,
    ),
    Wrap(
      spacing: 7,
      children: [
        for (final label in ['Keep', 'Revise', 'Hold'])
          option(
            label,
            decision == label,
            () => setState(() => decision = label),
          ),
      ],
    ),
    if (decision == 'Revise' || draft.text.trim().isNotEmpty)
      stackOf([
        field(draft, 'What needs to change?', lines: 4),
        if (widget.playhead != null)
          Press(
            busy ? null : () => setState(() => timed = !timed),
            Row(
              children: [
                dot(timed),
                space,
                Expanded(
                  child: Text(
                    'Attach ${timecode(widget.playhead!)}',
                    style: strong,
                  ),
                ),
              ],
            ),
            selected: timed,
          ),
        Text('Save to add this request to your change list.', style: small),
      ], gap: 6),
    field(notes, 'Review note for the CSV (optional)', lines: 5),
    if (changes.isNotEmpty)
      link(
        expanded
            ? 'Hide saved changes'
            : 'View saved changes (${changes.length})',
        () => setState(() => expanded = !expanded),
      ),
    if (expanded && changes.isNotEmpty)
      group([
        for (final (index, change) in changes.indexed)
          inset(
            stackOf([
              Text(change.note, style: body),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                alignment: WrapAlignment.spaceBetween,
                children: [
                  Text(changeLabel(change), style: small),
                  link(
                    'Remove',
                    busy ? null : () => setState(() => changes.removeAt(index)),
                    color: risk,
                  ),
                ],
              ),
            ], gap: 0),
            0,
            6,
          ),
      ]),
    if (problem != null) Text(problem!, style: small.copyWith(color: risk)),
    if (canAdvance)
      primary(
        busy
            ? 'Saving…'
            : widget.returnToBatch
            ? 'Save & view batch'
            : 'Save & review next',
        busy ? null : () => save(advance: true),
      ),
    primary(
      busy && !canAdvance ? 'Saving…' : 'Save review',
      busy ? null : () => save(),
      secondary: canAdvance,
    ),
    if (previous.isNotEmpty)
      link(
        'Delete review',
        busy
            ? null
            : () async {
                if (await confirm(
                      c,
                      'Delete review?',
                      'This removes the decision, note and all changes for this file.',
                      'Delete',
                    ) &&
                    mounted)
                  save(remove: true);
              },
        color: risk,
      ),
  ]);
}

class Reviews extends StatefulWidget {
  const Reviews({super.key});
  @override
  State<Reviews> createState() => _ReviewsState();
}

class _ReviewsState extends State<Reviews> {
  String filter = 'All';
  @override
  Widget build(BuildContext c) {
    final d = watch(c);
    final proofs = d.proofs;
    final index = {for (final e in d.all) e.id: e};
    final ids =
        proofs.keys
            .where((id) => filter == 'All' || proofs[id]['decision'] == filter)
            .toList()
          ..sort(
            (a, b) => proofs[a]['title'].toString().compareTo(
              proofs[b]['title'].toString(),
            ),
          );
    final pool = ids.map((id) => index[id]).whereType<Entry>().toList();
    if (proofs.isEmpty)
      return Screen(
        centered(
          Empty(
            'EmptyNotes',
            'No reviews yet',
            'Choose Review file in a preview, or select several files in a folder and tap Review.',
            action: 'Browse files',
            tap: () => browse(c),
            feature: true,
          ),
        ),
        leading: 'Reviews',
      );
    return Screen(
      Column(
        children: [
          Band(
            child: Wrap(
              spacing: 5,
              children: [
                for (final choice in ['All', 'Keep', 'Revise', 'Hold'])
                  option(
                    choice,
                    filter == choice,
                    () => setState(() => filter = choice),
                  ),
              ],
            ),
          ),
          Expanded(
            child: ids.isEmpty
                ? centered(
                    Empty(
                      'EmptyNotes',
                      'No matching reviews',
                      'Try a different decision.',
                      action: 'Show all reviews',
                      tap: () => setState(() => filter = 'All'),
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.all(18),
                    itemCount: ids.length,
                    itemBuilder: (ctx, i) {
                      final id = ids[i];
                      final proof = mapOf(proofs[id]), file = index[id];
                      final changes = ChangeList(proofs, ids: [id]);
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: group([
                          Press(
                            () {
                              if (file != null) {
                                preview(c, file, pool);
                              } else {
                                d.message('The original file is unavailable.');
                              }
                            },
                            inset(
                              stackOf([
                                caption(proof['decision']),
                                Text(
                                  proof['title'],
                                  style: heading.copyWith(fontSize: 20),
                                ),
                                if (text(proof['comment']) != null)
                                  Text(
                                    proof['comment'],
                                    style: body.copyWith(color: muted),
                                  ),
                              ], gap: 6),
                              0,
                              10,
                            ),
                          ),
                          if (changes.total > 0)
                            changesLine(c, changes, ids: [id]),
                        ]),
                      );
                    },
                  ),
          ),
        ],
      ),
      leading: 'Reviews',
      footer: ids.isEmpty
          ? null
          : primary(
              filter == 'All'
                  ? 'Export all reviews (.csv)'
                  : 'Export $filter · ${ids.length} (.csv)',
              () => d.run(() async {
                await d.api.call('export', {
                  if (filter != 'All') 'decision': filter,
                });
              }),
            ),
    );
  }
}
