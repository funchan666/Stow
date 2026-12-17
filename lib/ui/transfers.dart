part of '../main.dart';

class Transfers extends StatefulWidget {
  const Transfers({this.showOffline = false, super.key});
  final bool showOffline;
  @override
  State<Transfers> createState() => _TransfersState();
}

class _TransfersState extends State<Transfers> {
  late bool offline = widget.showOffline;
  Transfer? _observed;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final d = watch(context);
    final queue = d.transfers;
    final last = _observed;
    _observed = offline || ModalRoute.isCurrentOf(context) != true
        ? null
        : queue.current;
    // Restored history and opening an already finished queue aren't completions.
    if (!offline &&
        queue.current == null &&
        last != null &&
        last.state == 'complete' &&
        queue.jobs.contains(last) &&
        queue.jobs.every((job) => job.state == 'complete')) {
      app(context).scheduleRating(context, d);
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = watch(context), q = d.transfers;
    final empty = offline ? q.offline.isEmpty : q.jobs.isEmpty;
    final plus = d.member == false && !empty
        ? line(
            'Faster transfers with Plus',
            'Plus',
            () => go(context, const PlusPage(), 'plus'),
          )
        : null;
    return Screen(
      empty
          ? centered(
              Empty(
                offline ? 'EmptyDirectory' : 'EmptyFlight',
                offline ? 'No offline files' : 'No transfers yet',
                offline
                    ? 'Tap Download next to a file in My drive.'
                    : 'Uploads and downloads will appear here.',
                action: 'Browse files',
                tap: () => browse(context),
                feature: true,
              ),
            )
          : offline
          ? FileList(q.offline, headers: [if (plus != null) plus])
          : _queue(d, plus),
      featured: true,
      max: 670,
      leading: offline ? 'Offline files' : 'Transfers',
      actions: [
        link(
          offline ? 'Transfers' : 'Offline files',
          () => setState(() {
            offline = !offline;
            _observed = offline ? null : q.current;
          }),
        ),
      ],
    );
  }

  Widget _queue(Desk d, Widget? plus) {
    final q = d.transfers;
    final running = q.current;
    final waiting = <Transfer>[], retry = <Transfer>[], done = <Transfer>[];
    for (final job in q.jobs) {
      if (job.state == 'queued') {
        waiting.add(job);
      } else if (job.state == 'complete') {
        done.add(job);
      } else if (!job.pending) {
        retry.add(job);
      }
    }
    final folders = {
      for (final t in done)
        if (t.uploading) t.target,
    };
    return CustomScrollView(
      key: const PageStorageKey('transfer-queue'),
      slivers: [
        if (running != null && running.state == 'running')
          SliverLayoutBuilder(
            builder: (c, viewport) => SliverToBoxAdapter(
              child: inset(
                _active(
                  d,
                  running,
                  showArt: viewport.viewportMainAxisExtent >= 460,
                ),
                20,
                14,
              ),
            ),
          ),
        if (waiting.isNotEmpty) _section(d, 'Queued', waiting),
        if (retry.isNotEmpty)
          _section(d, 'Needs attention', retry, reverse: true),
        if (done.isNotEmpty)
          _section(
            d,
            'Completed',
            done,
            reverse: true,
            action: link('Clear', () => d.run(q.clear)),
          ),
        if (d.online && folders.length == 1)
          SliverToBoxAdapter(
            child: inset(
              line(
                'View in ${d.path(folders.single)}',
                'FolderMark',
                () => _viewFolder(d, folders.single),
              ),
              20,
              4,
            ),
          ),
        if (plus != null)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Align(
              alignment: Alignment.bottomCenter,
              child: inset(stackOf([ruleLine(), plus], gap: 6), 20, 16),
            ),
          )
        else
          const SliverToBoxAdapter(child: SizedBox(height: 24)),
      ],
    );
  }

  Widget _section(
    Desk d,
    String title,
    List<Transfer> tasks, {
    bool reverse = false,
    Widget? action,
  }) {
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
      sliver: SliverList.builder(
        itemCount: tasks.length + 1,
        itemBuilder: (c, index) {
          if (index == 0) {
            return ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Semantics(
                    header: true,
                    child: Text(title, style: sectionTitle),
                  ),
                  if (action != null) action,
                ],
              ),
            );
          }
          final task = tasks[reverse ? tasks.length - index : index - 1];
          return Container(
            key: ValueKey(task.id),
            decoration: rowSurface(index - 1, tasks.length),
            padding: const EdgeInsetsDirectional.only(start: 14, end: 6),
            child: stackOf([
              if (index > 1) ruleLine(large(c) ? 0 : 58),
              _task(d, task),
            ], gap: 0),
          );
        },
      ),
    );
  }

  Widget _active(Desk d, Transfer job, {required bool showArt}) {
    final total = job.total;
    final fraction = total != null && total > 0
        ? (job.done / total).clamp(0.0, 1.0).toDouble()
        : null;
    final phase = job.cancelled ? 'Stopping…' : job.phase;
    final transfer =
        !job.cancelled &&
        (phase == 'Uploading' ||
            phase == 'Downloading' ||
            phase.startsWith('Part '));
    final percentage = fraction != null && transfer && fraction < 1
        ? '${(fraction * 100).floor()}%'
        : null;
    final to = job.uploading
        ? 'Uploading to ${d.path(job.target)}'
        : 'Saving offline';
    final destination = Text(
      to,
      style: strong,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );
    final progress = Text(
      percentage ?? (transfer && fraction == 1 ? 'Finishing…' : phase),
      style: heading.copyWith(
        fontSize: percentage == null ? 18 : 24,
        color: actionInk,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
    return featureSurface(
      stackOf([
        if (showArt) moonLandscape(),
        Padding(
          padding: const EdgeInsets.fromLTRB(17, 14, 17, 4),
          child: stackOf([
            LayoutBuilder(
              builder: (c, box) {
                if (large(c) || box.maxWidth < 265 || percentage == null) {
                  return stackOf([destination, progress], gap: 5);
                }
                return Row(
                  children: [
                    Expanded(child: destination),
                    space,
                    progress,
                  ],
                );
              },
            ),
            if (fraction != null && !job.cancelled)
              meter(
                fraction,
                job.uploading ? 'Bytes uploaded' : 'Bytes downloaded',
              ),
          ], gap: 11),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 17),
          child: _task(d, job),
        ),
      ], gap: 0),
    );
  }

  Widget _task(Desk d, Transfer job) {
    final done = job.state == 'complete';
    final running = job.state == 'running';
    final saved = job.output;
    final openCopy = saved != null && done && !job.uploading
        ? () => d.run(() => _openSaved(d, job, saved))
        : null;
    final uploaded = d.inventory[job.ecloudId];
    final inFolder = done && job.uploading && d.online;
    final shareFile = inFolder && uploaded?.parent == job.target
        ? uploaded
        : null;
    final details = [
      if (done && job.uploading && job.uploadedParts != null)
        job.uploadedParts == 0
            ? 'Instant upload'
            : '${quantity(job.uploadedParts!, 'part')} uploaded',
      if (!done && !running) job.uploading ? 'Upload' : 'Download',
      if (job.state == 'failed') 'Failed',
      if (job.state == 'stopped') 'Stopped',
      if (running && job.phase.startsWith('Part ')) job.phase,
      if (running)
        job.total == null
            ? bytes(job.done)
            : '${bytes(job.done)} of ${bytes(job.total)}'
      else if ((saved?.size ?? job.total) != null)
        bytes(saved?.size ?? job.total),
      if (!running && job.uploading && d.online) d.path(job.target),
      if (done && !job.uploading) 'Offline',
    ];
    final actions = <Widget>[
      if (job.pending)
        link(
          job.cancelled ? 'Stopping…' : 'Cancel',
          job.cancelled ? null : () => d.run(() => d.transfers.cancel(job)),
        )
      else if (!done && d.online)
        link('Try again', () async {
          if (job.uploading) {
            await queueUpload(
              context,
              d,
              [job.item],
              job.target,
              retryJob: job,
            );
          } else {
            await d.run(() => d.transfers.retry(job));
          }
        })
      else if (openCopy != null)
        link('Open', openCopy)
      else if (shareFile != null) ...[
        Press(
          () => go(context, Publisher(job.target, initial: shareFile)),
          smallAction('Share'),
          label: 'Share ${job.item.name}',
        ),
        tapIcon(
          'More',
          'More actions for ${job.item.name}',
          () => _options(d, job, shareFile),
        ),
      ] else if (inFolder)
        link('View folder', () => _viewFolder(d, job.target)),
    ];
    final info = stackOf([
      Text(
        job.item.name,
        style: strong,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      if (details.isNotEmpty)
        Text(
          details.join('  ·  '),
          style: small,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
        ),
    ], gap: 4);
    return LayoutBuilder(
      builder: (c, b) {
        final below = large(c) || b.maxWidth < (shareFile != null ? 305 : 275);
        return Padding(
          padding: EdgeInsets.symmetric(vertical: running ? 15 : 11),
          child: stackOf([
            Row(
              children: [
                if (b.maxWidth >= 230) ...[
                  Thumb(shareFile ?? saved ?? job.item),
                  space,
                ],
                Expanded(
                  child: openCopy == null
                      ? info
                      : Press(openCopy, info, label: 'Open ${job.item.name}'),
                ),
                if (!below && actions.isNotEmpty) ...[space, ...actions],
              ],
            ),
            if (job.reason != null)
              Text(job.reason!, style: small.copyWith(color: risk)),
            if (below && actions.isNotEmpty)
              Wrap(
                alignment: WrapAlignment.end,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: actions,
              ),
          ], gap: 7),
        );
      },
    );
  }

  Future<void> _openSaved(Desk d, Transfer job, Entry saved) async {
    if (ModalRoute.isCurrentOf(context) != true) return;
    final exists = await d.localFile(saved).exists();
    if (!mounted || !d.active || ModalRoute.isCurrentOf(context) != true) return;
    if (!exists) {
      if (!d.online) throw const Issue('Sign in to download this file again.');
      await d.transfers.retry(job);
      return;
    }
    await preview(context, saved, d.transfers.offline);
  }

  void _viewFolder(Desk d, int id) {
    go(context, Browser(parent: id, title: d.path(id)));
  }

  Future<void> _options(Desk d, Transfer job, Entry uploaded) async {
    final choice = await menu(context, 'File options', [
      Choice('folder', 'View folder', 'FolderMark', detail: d.path(job.target)),
      const Choice('open', 'Open file', 'FilesTab'),
    ], file: uploaded);
    if (!mounted || !d.active) return;
    if (choice == 'folder') _viewFolder(d, job.target);
    if (choice == 'open') preview(context, uploaded, [uploaded]);
  }
}
