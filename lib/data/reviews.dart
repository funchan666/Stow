part of 'desk.dart';

String timecode(int seconds) {
  String two(int n) => n.toString().padLeft(2, '0');
  final hours = seconds ~/ 3600;
  return [
    if (hours > 0) two(hours),
    two(seconds ~/ 60 % 60),
    two(seconds % 60),
  ].join(':');
}

typedef ReviewChange = ({String note, int? seconds, bool done});
typedef ReviewItem = ({
  String id,
  String title,
  int index,
  ReviewChange change,
});

List<ReviewChange> changesIn(Json proof) => [
  for (final row in rows(proof['changes'] ?? const []))
    (
      note: requiredText(row['note']),
      seconds: count(row['seconds']),
      done: row['done'] == true,
    ),
];

List<Json> encodeChanges(Iterable<ReviewChange> changes) => [
  for (final change in changes)
    {
      'note': change.note,
      if (change.seconds != null) 'seconds': change.seconds,
      'done': change.done,
    },
];

// Only explicitly written changes are part of a handoff. General notes stay in Reviews.
class ChangeList {
  ChangeList(Json proofs, {Iterable<String>? ids}) {
    for (final id in (ids ?? proofs.keys).toSet()) {
      final proof = fields(proofs[id]);
      final changes = changesIn(proof);
      for (final (index, change) in changes.indexed) {
        final item = (
          id: id,
          title: requiredText(proof['title']),
          index: index,
          change: change,
        );
        (change.done ? done : open).add(item);
      }
    }
  }

  final open = <ReviewItem>[];
  final done = <ReviewItem>[];
  int get total => open.length + done.length;

  String get handoff {
    if (open.isEmpty) throw const Issue('No open changes to share.');
    final lines = <String>[];
    String? previous;
    for (final item in open) {
      if (previous != item.id) {
        if (lines.isNotEmpty) lines.add('');
        lines.add(item.title.replaceAll(RegExp(r'[\r\n]+'), ' '));
        previous = item.id;
      }
      final at = item.change.seconds;
      final prefix = at == null ? '' : '[${timecode(at)}] ';
      lines.add('- $prefix${item.change.note}');
    }
    return lines.join('\n');
  }
}

extension ReviewActions on Desk {
  Future<void> toggleChange(ReviewItem item) async {
    final reviews = proofs;
    final current = fields(reviews[item.id]);
    final changes = changesIn(current);
    if (item.index >= changes.length || changes[item.index] != item.change) {
      throw const Issue('This change was edited. Check the list again.');
    }
    changes[item.index] = (
      note: item.change.note,
      seconds: item.change.seconds,
      done: !item.change.done,
    );
    reviews[item.id] = {...current, 'changes': encodeChanges(changes)};
    await patch({'proof': reviews});
  }
}
