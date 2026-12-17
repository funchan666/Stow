part of 'desk.dart';

class Quote {
  Quote(this.items, this.target, this.total, this.sizes, this.available);
  final List<Entry> items;
  final int target, total, available;
  final Map<String, int> sizes;
  bool get fits => total <= available;
}

extension IncomingFiles on Desk {
  Entry? copyOf(Entry file, int parent) => inventory.values
      .where(
        (f) =>
            f.parent == parent &&
            file.virtual != null &&
            f.source == file.virtual &&
            file.folder == f.folder,
      )
      .firstOrNull;

  Future<Quote> plan(List<Entry> choices, int target) async {
    if (choices.isEmpty) throw const Issue('Select files to save.');
    await account('refresh');
    await reload();
    checkTarget(target);
    final items = <Entry>[], sizes = <String, int>{};
    for (final item in choices) {
      final source =
          item.virtual ??
          (throw const Issue('This file has no save link. Refresh the share.'));
      if (sizes.containsKey(source)) continue;
      final row = mapOf(
        await api.post('resource/bind/preview', {'externalLinks': source}),
      );
      requiredCount(row['fileCount']);
      sizes[source] = requiredCount(row['selectedBytes']);
      items.add(item);
    }
    final total = sumBytes(
      items.map((e) => copyOf(e, target) == null ? sizes[e.virtual] : 0),
    );
    return Quote(
      items,
      target,
      total,
      sizes,
      storage.available ?? (throw Issue.refresh),
    );
  }

  Future<bool> commit(
    Quote quote,
    void Function(String) saved, {
    Future<void> Function()? onConfirmed,
  }) => write(() async {
    final target = quote.target, key = target.toString();
    final pending = fields(record['pendingSaves']);
    final tracking = Set<String>.from(pending[key] ?? []);
    Future<void> remember() => patch({
      'pendingSaves': {...pending, key: tracking.toList()},
    });
    final remaining = List<Entry>.of(quote.items);
    var submitted = false;
    Future<void> reconcile() async {
      final confirmed = <Entry>[];
      remaining.removeWhere((item) {
        final match = copyOf(item, target);
        if (match == null) return false;
        tracking.remove(item.virtual);
        saved(item.virtual!);
        confirmed.add(match);
        return true;
      });
      if (confirmed.isNotEmpty) {
        await mark(confirmed);
        await remember();
      }
    }

    while (remaining.isNotEmpty) {
      await account('refresh');
      await reload();
      checkTarget(target);
      await reconcile();
      if (remaining.isEmpty) break;
      final available = storage.available ?? (throw Issue.refresh);
      if (sumBytes(remaining.map((e) => quote.sizes[e.virtual])) > available)
        throw Issue.space;
      final batch = remaining.take(100).toList();
      final links = batch.map((item) => item.virtual!).toList();
      tracking.addAll(links);
      await remember();
      try {
        submitted = true;
        final raw = await api.post('resource/bind/batch', {
          'externalLinks': links,
          'parentId': target,
        });
        final copies = rows(
          raw,
        ).map((r) => Entry.read(r, cloud: true)).toList();
        if (copies.length != batch.length ||
            copies.map((e) => e.id).toSet().length != batch.length)
          throw Issue.invalid;
        for (final item in batch) {
          if (!copies.any(
            (c) =>
                c.source == item.virtual &&
                c.parent == target &&
                c.folder == item.folder &&
                c.size == quote.sizes[item.virtual],
          ))
            throw Issue.invalid;
        }
        for (final link in links) {
          saved(link);
          tracking.remove(link);
        }
        remaining.removeRange(0, batch.length);
        await mark(copies);
        await remember();
      } catch (_) {
        invalidate();
        await reload();
        await reconcile();
        if (remaining.isEmpty) break;
        throw const Issue(
          'Only confirmed files were cleared. Check the remaining files before retrying.',
        );
      }
      invalidate();
    }
    // Notify once after the entire selection is confirmed, before the final
    // tree/cover refresh. An already-present selection has no new binding.
    await Future.wait<void>([
      if (submitted && onConfirmed != null) onConfirmed(),
      reload(),
    ]);
    return submitted;
  });
}

class SharedLink {
  SharedLink(
    this.id,
    this.title,
    this.short,
    this.url,
    this.status,
    this.created,
    this.expiry,
    this.clicks,
  );
  final String id, title;
  final String? short, url;
  final int status;
  final int? clicks;
  final DateTime? created, expiry;
  bool get expired => expiry != null && !expiry!.isAfter(DateTime.now());
  bool get active => status == 1 && !expired;
  String get label => expired
      ? 'Expired'
      : switch (status) {
          1 => 'Active',
          2 => 'Disabled',
          3 => 'Hidden',
          _ => 'Unavailable',
        };
}

class LinkShelf {
  LinkShelf(this.desk);
  static const maxItems = 100;
  final Desk desk;
  List<SharedLink> history = [];
  Map<String, String> urls = {};
  bool busy = false, loaded = false, uncertain = false;
  String? error;
  int get active => history.where((r) => r.active).length;

  Future<T> _work<T>(Future<T> Function() action) async {
    if (busy) throw const Issue('A share update is in progress.');
    busy = true;
    desk.changed();
    try {
      return await action();
    } finally {
      busy = false;
      desk.changed();
    }
  }

  // Section 5.1 returns an ad ID for revocation and a short code for viewing.
  // Never infer a public host from API_HOST or silently insert a slash.
  Future<void> _fetch() async {
    final records = <String, SharedLink>{};
    final seen = <String>{};
    try {
      for (var page = 1; ; page++) {
        final result = mapOf(
          await desk.api.request(
            'advertisement/page',
            query: {'type': '6', 'pageNo': '$page', 'pageSize': '100'},
          ),
        );
        final total = requiredCount(result['total']);
        final prior = seen.length;
        for (final row in rows(result['list'])) {
          final id = requiredText(row['id']);
          if (!seen.add(id) ||
              count(row['type']) != 6 ||
              count(row['sourceType']) != 5)
            continue;
          final short = code(row['externalLinks']);
          final base = text(desk.profile['shareUrl'])?.trim();
          final url = short == null
              ? null
              : https(urls[short]) ??
                    (base == null ? null : https(base + short));
          final expiry = dateOf(row['expireTime']);
          if (row['expireTime'] != null && expiry == null) throw Issue.invalid;
          records[id] = SharedLink(
            id,
            text(row['channelName']) ??
                text(row['name']) ??
                short ??
                'Shared files',
            short,
            url,
            requiredCount(row['status']),
            dateOf(row['createTime']),
            expiry,
            count(row['clickCount']),
          );
        }
        if (seen.length >= total) break;
        if (seen.length == prior) throw Issue.invalid;
      }
      history = records.values.toList();
      loaded = true;
      uncertain = false;
      error = null;
    } catch (e) {
      error = 'Could not refresh your shares.';
      rethrow;
    }
  }

  Future<void> refresh() => _work(_fetch);

  static List<int> selection(
    List<Entry> files,
    Map<int, Entry> index,
    Set<int> locked,
  ) {
    final selected = <int>{};
    if (files.isEmpty) throw const Issue('Choose files to share.');
    for (final item in files) {
      final node = item.node, current = index[item.node];
      if (node == null ||
          node <= 0 ||
          current == null ||
          current.parent != item.parent ||
          current.folder != item.folder) {
        throw const Issue('A selected file has changed. Refresh this folder.');
      }
      if (item.parent != files.first.parent)
        throw const Issue('Choose items from the same folder.');
      selected.add(node);
    }
    if (selected.length > maxItems)
      throw const Issue('Choose up to $maxItems items per share.');
    final children = <int, List<int>>{};
    for (final item in index.values) {
      (children[item.parent!] ??= []).add(item.node!);
    }
    final todo = [for (final id in selected) (id, 1)];
    final visited = <int>{};
    while (todo.isNotEmpty) {
      final (id, level) = todo.removeLast();
      if (!visited.add(id)) throw Issue.invalid;
      if (level > 64 || visited.length > 5000)
        throw const Issue('Share up to 5,000 items and 64 folder levels.');
      if (locked.contains(id))
        throw const Issue(
          'Your selection includes locked files. Choose unlocked files to share.',
        );
      for (final child in children[id] ?? const <int>[]) {
        todo.add((child, level + 1));
      }
    }
    return selected.toList();
  }

  Future<String> publish(List<Entry> items) => _work(() async {
    if (uncertain)
      throw const Issue('Check Shared by me before creating another share.');
    await desk.account('refresh');
    await _fetch();
    await desk.reload();
    if (desk.member == null || desk.storage.available == null)
      throw Issue.refresh;
    if (desk.member != true &&
        active >= requiredCount(desk.profile['maxLinks'])) {
      throw const Issue(
        'Your share limit is reached. Stop an active share or view Plus plans.',
      );
    }
    final ids = selection(items, desk.inventory, desk.storage.locked);
    final package = requiredText(desk.api.package);
    uncertain = true;
    final raw = await desk.api.post('resource/share', {
      'ecloudIds': ids,
      'packageName': package,
    });
    final url =
        https(raw) ??
        (throw const Issue(
          'Check Shared by me. No usable address was returned.',
        ));
    uncertain = false;
    final prefix = text(desk.profile['shareUrl'])?.trim();
    final key = prefix != null && url.startsWith(prefix)
        ? code(url.substring(prefix.length))
        : code(url);
    if (key != null) {
      urls[key] = url;
      await desk.run(() => desk.persist({'links': urls}));
    }
    loaded = false;
    return url;
  });

  Future<void> revoke(Set<String> ids) => _work(() async {
    for (final id in ids) {
      final row = history.where((entry) => entry.id == id).firstOrNull;
      if (row == null) throw Issue.invalid;
      final ok = await desk.api.request(
        'advertisement/delete',
        method: 'DELETE',
        query: {'id': id},
      );
      if (ok != true)
        throw const Issue('This share was not removed. Refresh and try again.');
      history.remove(row);
      urls.remove(row.short);
      desk.changed();
      await desk.persist({'links': urls});
    }
  });
}
