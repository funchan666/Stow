part of '../main.dart';

String changeLabel(ReviewChange change) => [
  if (change.seconds != null) timecode(change.seconds!),
  change.done ? 'Done' : 'Open',
].join('  ·  ');

Widget changesLine(BuildContext c, ChangeList changes, {List<String>? ids}) =>
    line(
      'Change list',
      'Edit',
      () => go(c, ChangesPage(ids: ids)),
      detail: changes.open.isEmpty
          ? 'All changes resolved'
          : '${changes.open.length} open  ·  ${changes.done.length} done',
    );

class ChangesPage extends StatefulWidget {
  const ChangesPage({this.ids, super.key});
  // A fixed selection can be shared together. The account-wide view shares one file at a time.
  final List<String>? ids;

  @override
  State<ChangesPage> createState() => _ChangesPageState();
}

class _ChangesPageState extends State<ChangesPage> {
  bool showDone = false, saving = false;

  Future<void> toggle(Desk d, ReviewItem item) async {
    if (saving) return;
    setState(() => saving = true);
    try {
      await d.toggleChange(item);
    } catch (error) {
      d.report(error);
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> share(Desk d, String contents) async {
    final send = await panel<bool>(
      context,
      'Share open changes',
      (c) => stackOf([
        Text(
          'Only the text below will be shared. Files and review notes stay out.',
          style: small,
        ),
        group([inset(Text(contents, style: body), 0, 10)]),
        primary('Share text…', () => Navigator.pop(c, true)),
      ]),
    );
    if (send != true ||
        !mounted ||
        !d.active ||
        ModalRoute.isCurrentOf(context) != true)
      return;
    await d.run(() async {
      await d.api.call('share', {'report': contents});
    });
  }

  @override
  Widget build(BuildContext c) {
    final d = watch(c);
    final changes = ChangeList(d.proofs, ids: widget.ids);
    final items = showDone ? changes.done : changes.open;
    final files = {for (final file in d.all) file.id: file};
    return Screen(
      ListView.builder(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
        itemCount: 1 + math.max(1, items.length),
        itemBuilder: (context, i) {
          if (i == 0) {
            return Wrap(
              spacing: 8,
              children: [
                option(
                  'Open · ${changes.open.length}',
                  !showDone,
                  () => setState(() => showDone = false),
                ),
                option(
                  'Done · ${changes.done.length}',
                  showDone,
                  () => setState(() => showDone = true),
                ),
              ],
            );
          }
          if (items.isEmpty) {
            return Empty(
              'EmptyNotes',
              showDone ? 'No completed changes' : 'No open changes',
              showDone
                  ? 'Check off a request after reviewing the file.'
                  : 'Choose Revise in a file preview to add a request.',
            );
          }
          final item = items[i - 1];
          final file = files[item.id];
          final first = i == 1 || items[i - 2].id != item.id;
          final seconds = item.change.seconds;
          return stackOf([
            if (first) ...[
              const SizedBox(height: 22),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(item.title, style: strong),
                  if (widget.ids == null && !showDone)
                    link(
                      'Share changes…',
                      saving
                          ? null
                          : () {
                              final fileChanges = ChangeList(
                                d.proofs,
                                ids: [item.id],
                              );
                              share(d, fileChanges.handoff);
                            },
                    ),
                ],
              ),
              const SizedBox(height: 6),
            ] else
              ruleLine(44),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Press(
                  saving ? null : () => toggle(d, item),
                  dot(item.change.done),
                  label:
                      '${showDone ? 'Reopen' : 'Mark done'} · ${item.change.note}',
                  selected: item.change.done,
                ),
                Expanded(
                  child: Press(
                    file == null || saving
                        ? null
                        : () => preview(c, file, [file], startAt: seconds),
                    inset(
                      stackOf([
                        Text(item.change.note, style: body),
                        Text(
                          file == null
                              ? 'File unavailable'
                              : seconds == null
                              ? 'View file'
                              : 'Play from ${timecode(seconds)}',
                          style: small.copyWith(
                            color: file == null ? muted : accent,
                          ),
                        ),
                      ], gap: 5),
                      4,
                      10,
                    ),
                  ),
                ),
              ],
            ),
          ], gap: 0);
        },
      ),
      leading: 'Change list',
      featured: true,
      max: 660,
      footer: widget.ids == null || showDone || items.isEmpty
          ? null
          : primary(
              'Share open changes…',
              saving ? null : () => share(d, changes.handoff),
            ),
    );
  }
}
