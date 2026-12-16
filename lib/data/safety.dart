part of 'desk.dart';

// A share can have a search code, a landing page and a separate save code.
// These identities apply to incoming content only, never to a saved copy.
class HiddenShare {
  HiddenShare(this.name, this.keys, this.date, this.reason);

  final String name;
  final Set<String> keys;
  final DateTime date;
  final String? reason;

  static Set<String> identities(Entry item) => {
    if (item.source != null) item.source!,
    ...item.aliases,
    if (item.virtual != null) item.virtual!,
    item.id,
  };

  factory HiddenShare.read(Json row) {
    final keys = row['keys'];
    if (keys is! List || keys.isEmpty) throw Issue.invalid;
    return HiddenShare(
      requiredText(row['name']),
      keys.map(requiredText).toSet(),
      DateTime.tryParse(requiredText(row['date'])) ?? (throw Issue.invalid),
      text(row['reason']),
    );
  }

  Json stored() => {
    'name': name,
    'keys': keys.toList(),
    'date': date.toIso8601String(),
    if (reason != null) 'reason': reason,
  };
}

class ShareSafety {
  ShareSafety(this.desk);
  final Desk desk;
  List<HiddenShare> _items = const [];
  Set<String> _keys = const {};
  bool _writing = false;
  bool _unavailable = false;

  bool get unavailable => _unavailable;
  List<HiddenShare> get items => _items;
  bool hidesCode(String value) =>
      unavailable || _keys.contains(value) || _keys.contains('share:$value');
  bool hides(Entry item) =>
      item.node == null &&
      item.local == null &&
      (unavailable || HiddenShare.identities(item).any(_keys.contains));

  List<Entry> visible(List<Entry> items) =>
      !unavailable && _keys.isEmpty ? items : items.where((e) => !hides(e)).toList();

  void restore(dynamic data) {
    try {
      _replace(data == null ? [] : rows(data).map(HiddenShare.read).toList());
      _unavailable = false;
    } on Issue {
      // Keep owned files usable without exposing blocked shares or replacing the file.
      _unavailable = true;
    }
  }

  void _replace(List<HiddenShare> items) {
    _items = List.unmodifiable(items);
    _keys = {for (final item in items) ...item.keys};
  }

  Future<void> hide(Entry item, {String? reason}) async {
    if (unavailable || item.node != null || item.local != null) throw Issue.invalid;
    if (hides(item)) return;
    final entry = HiddenShare(
      item.name,
      HiddenShare.identities(item),
      DateTime.now().toUtc(),
      reason,
    );
    await _save([entry, ..._items]);
  }

  Future<void> restoreItem(HiddenShare item) =>
      _save(_items.where((value) => value != item).toList());

  Future<void> _save(List<HiddenShare> next) async {
    if (unavailable) throw Issue.invalid;
    if (_writing) throw const Issue('Please wait for your changes to save.');
    _writing = true;
    try {
      await desk.persist({'hiddenShares': next.map((e) => e.stored()).toList()});
      _replace(next);
      desk.changed();
    } finally {
      _writing = false;
    }
  }
}
