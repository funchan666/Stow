part of '../main.dart';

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
    )) return;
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
    final total = batch.ids.length;
    final count = batch.reviewed;
    final next = batch.next;
    final complete = total > 0 && count == total;
    void export() => d.run(() async {
      await d.api.call('export', {'batch': true});
    });

    return Screen(
      FileList(
        batch.files,
        flat: true,
        actions: false,
        refresh: d.refresh,
        open: (file) => preview(c, file, batch.files),
        headers: [
          illustratedSummary(
            'EmptyNotes',
            stackOf([
              Text('$count of $total reviewed', style: sectionTitle),
              if (total > 0) meter(count / total, 'Batch progress'),
              if (count == 0)
                Text('Open a file to mark it Keep, Revise or Hold.', style: small)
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
          if (count > 0 && !complete || batch.canShare)
            group([
              if (count > 0 && !complete)
                line(
                  'Export ${quantity(count, 'decision')} (.csv)',
                  'SheetMark',
                  export,
                  detail: 'Only reviewed files in this batch.',
                ),
              if (batch.canShare)
                line(
                  'Share Keep files…',
                  'Links',
                  () => go(
                    c,
                    Publisher(batch.kept.first.parent!, selection: batch.kept),
                  ),
                  detail: 'Check ${quantity(batch.kept.length, 'file')} before creating a link. Notes stay private.',
                ),
            ], indent: 38),
        ],
      ),
      leading: 'Review batch',
      featured: true,
      max: 680,
      actions: [link('End batch', () => end(c, d))],
      footer: complete
          ? primary('Export batch (.csv)', export)
          : next == null
          ? null
          : primary(
              count == 0 ? 'Review first file' : 'Review next file',
              () => preview(c, next, batch.files),
            ),
    );
  }
}
