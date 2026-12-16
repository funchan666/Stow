part of '../main.dart';

Future<void> chooseReview(
  BuildContext c,
  Desk d, {
  bool fromDevice = false,
}) async {
  final files = fromDevice
      ? await pickFiles(c, d)
      : await go<List<Entry>>(c, const ReviewPicker()) ?? const <Entry>[];
  if (files.isNotEmpty &&
      c.mounted &&
      d.active &&
      ModalRoute.isCurrentOf(c) == true) {
    await startReview(c, files);
  }
}

class ReviewPicker extends StatefulWidget {
  const ReviewPicker({super.key});
  @override
  State<ReviewPicker> createState() => _ReviewPickerState();
}

class _ReviewPickerState extends State<ReviewPicker> {
  final selected = <String>{};

  void toggle(Entry file) => setState(() {
    if (!selected.remove(file.id)) selected.add(file.id);
  });

  @override
  Widget build(BuildContext c) {
    final d = watch(c);
    final recent = d.recent.where(d.canReview).toList();
    final byId = {for (final file in recent) file.id: file};
    final picked = selected.map((id) => byId[id]).whereType<Entry>().toList();
    final missing = picked.length != selected.length;
    return Screen(
      FileList(
        recent,
        flat: true,
        actions: false,
        open: toggle,
        toggle: toggle,
        selected: (file) => selected.contains(file.id),
        headers: [
          Text(
            'Choose recent files in review order. For other files, use Select in a folder.',
            style: small,
          ),
          if (missing)
            failed(
              'Some selected files are no longer available. Clear the selection and try again.',
              () => setState(selected.clear),
            ),
        ],
        empty: const Empty(
          'EmptyRecent',
          'No files available',
          'Add files on this device or refresh your drive.',
        ),
      ),
      leading: 'Review files',
      max: 680,
      footer: primary(
        picked.isEmpty
            ? 'Select files'
            : 'Review ${quantity(picked.length, 'file')}',
        picked.isEmpty || missing ? null : () => Navigator.pop(c, picked),
      ),
    );
  }
}

Future<void> startReview(BuildContext c, List<Entry> files) async {
  if (files.isEmpty) return;
  if (files.length == 1) return preview(c, files.first, files);
  final d = watch(c);
  final previous = d.batchIds;
  final ids = files.map((file) => file.id).toList();
  if (!listEquals(previous, ids)) {
    if (previous.isNotEmpty &&
        !await confirm(
          c,
          'Start a new batch?',
          'This replaces the current selection. Your decisions and notes stay in Reviews.',
          'Start new batch',
          danger: false,
        )) {
      return;
    }
    if (!c.mounted || !d.active || ModalRoute.isCurrentOf(c) != true) return;
    try {
      await d.setReviewBatch(files);
    } catch (error) {
      d.report(error);
      return;
    }
  }
  if (c.mounted && d.active && ModalRoute.isCurrentOf(c) == true) {
    await go(c, const ReviewBatchPage());
  }
}

Widget batchLine(BuildContext c, Desk d) {
  final ids = d.batchIds;
  final reviews = d.proofs;
  final done = ids.where(reviews.containsKey).length;
  return line(
    done == ids.length ? 'Review complete' : 'Continue review',
    'SheetMark',
    () => go(c, const ReviewBatchPage()),
    detail: done == ids.length
        ? 'Export decisions for ${quantity(done, 'file')}.'
        : '$done of ${ids.length} reviewed',
  );
}

class ReviewBatchPage extends StatelessWidget {
  const ReviewBatchPage({super.key});

  Future<void> end(BuildContext c, Desk d) async {
    if (!await confirm(
      c,
      'End this batch?',
      'Only the selection will be cleared. Your files, decisions and notes will stay.',
      'End batch',
      danger: false,
    ))
      return;
    if (!c.mounted || !d.active) return;
    await d.run(() async {
      await d.setReviewBatch(const []);
      if (c.mounted && ModalRoute.isCurrentOf(c) == true) Navigator.pop(c);
    });
  }

  @override
  Widget build(BuildContext c) {
    final d = watch(c);
    final batch = d.reviewBatch;
    final changes = ChangeList(d.proofs, ids: batch.ids);
    final total = batch.ids.length;
    final count = batch.reviewed;
    final next = batch.next;
    final complete = total > 0 && count == total;
    Future<void> openFile(Entry file) async {
      await preview(c, file, batch.files, fromBatch: true);
      if (!c.mounted || !d.active || complete || total < 2) return;
      final updated = d.reviewBatch;
      if (updated.reviewed == total &&
          updated.unavailable == 0 &&
          listEquals(batch.ids, updated.ids)) {
        app(c).scheduleRating(c, d);
      }
    }

    void exportBatch() => d.run(() async {
      await d.api.call('export', {'batch': true});
    });

    return Screen(
      FileList(
        batch.files,
        flat: true,
        actions: false,
        refresh: d.refresh,
        open: openFile,
        headers: [
          illustratedSummary(
            'EmptyNotes',
            stackOf([
              Text('$count of $total reviewed', style: sectionTitle),
              if (total > 0) meter(count / total, 'Batch progress'),
              if (count == 0)
                Text(
                  'Open a file to mark it Keep, Revise or Hold.',
                  style: small,
                )
              else
                Wrap(
                  spacing: 14,
                  runSpacing: 4,
                  children: [
                    for (final item in batch.counts.entries)
                      Text('${item.key} ${item.value}', style: small),
                  ],
                ),
            ], gap: 10),
          ),
          if (batch.unavailable > 0)
            Text(
              '${quantity(batch.unavailable, 'file')} unavailable. Pull to refresh. '
              'Saved decisions still count toward this batch.',
              style: small,
            ),
          if (changes.total > 0 || (count > 0 && !complete) || batch.canShare)
            group([
              if (changes.total > 0) changesLine(c, changes, ids: batch.ids),
              if (count > 0 && !complete)
                line(
                  'Export ${quantity(count, 'decision')} (.csv)',
                  'SheetMark',
                  exportBatch,
                  detail: 'Only reviewed files in this batch.',
                ),
              if (batch.canShare)
                line(
                  'Share files marked Keep…',
                  'Links',
                  () => go(
                    c,
                    Publisher(batch.kept.first.parent!, selection: batch.kept),
                  ),
                  detail:
                      'Check ${quantity(batch.kept.length, 'file')} before creating a link. Notes stay private.',
                ),
            ], indent: 38),
        ],
      ),
      leading: 'Review batch',
      featured: true,
      max: 680,
      actions: [link('End batch', () => end(c, d))],
      footer: complete
          ? primary('Export batch (.csv)', exportBatch)
          : next == null
          ? null
          : primary(
              count == 0 ? 'Review first file' : 'Review next file',
              () => openFile(next),
            ),
    );
  }
}
