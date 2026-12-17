import 'package:flutter/services.dart';
import 'models.dart';

const channel = MethodChannel('stow/ios');

String explain(Object e) {
  if (e is Issue) return e.message;
  if (e is PlatformException && e.code == 'device-space')
    return 'Not enough device storage.';
  if (e is PlatformException && e.code == 'stow' && e.message != null)
    return e.message!;
  return 'Could not complete this action. Please try again.';
}

class Gateway {
  Gateway(this.session, this.user, this.package);
  final String session, user, package;
  bool active = true;
  void check() {
    if (!active) throw Issue.cancelled;
  }

  Future<dynamic> call(String method, [Json args = const {}]) async {
    check();
    final value = await channel.invokeMethod<dynamic>(method, {
      'session': session,
      ...args,
    });
    check();
    return value;
  }

  Future<dynamic> request(
    String route, {
    String method = 'GET',
    Map<String, String> query = const {},
    Object? body,
  }) => call('request', {
    'route': route,
    'method': method,
    'query': query,
    if (body != null) 'body': body,
  });

  Future<dynamic> post(String route, Object body) =>
      request(route, method: 'POST', body: body);
  Future<({List<Entry> items, String? cursor, String? feed})> search(
    String query, {
    String? cursor,
    String? feed,
  }) async {
    final data = await request(
      'search-check',
      query: {
        'userId': user,
        'packageName': package,
        'pageSize': '10',
        'query': query,
        if (cursor != null) 'cursor': cursor,
        if (feed != null) 'feedId': feed,
      },
    );
    if (data == null) return (items: <Entry>[], cursor: null, feed: null);
    final page = mapOf(data);
    final more = flag(page['hasMore']) ?? (throw Issue.invalid);
    final hits = page['list'];
    if (hits is! List) throw Issue.invalid;
    final items = <Entry>[];
    Issue? problem;
    for (final hit in hits) {
      try {
        final item = Entry.read(mapOf(hit), hit: true);
        if (item.source != null) items.add(item);
      } on Issue catch (error) {
        problem ??= error;
      }
    }
    if (hits.isNotEmpty && items.isEmpty) {
      throw problem ?? const Issue('No usable share link was returned.');
    }
    final next = more ? text(page['nextCursor']) : null;
    if (more && (items.isEmpty || next == null || next == cursor))
      throw Issue.invalid;
    return (items: items, cursor: next, feed: text(page['feedId']) ?? feed);
  }

  Future<List<Entry>> pages(
    String route,
    Map<String, String> query, {
    bool cloud = false,
  }) async {
    final unique = <String, Entry>{};
    for (var index = 1; ; index++) {
      final page = mapOf(
        await request(
          route,
          query: {
            ...query,
            'packageName': package,
            'pageNo': '$index',
            'pageSize': '100',
          },
        ),
      );
      final batch = rows(page['list']);
      final old = unique.length;
      for (final raw in batch) {
        final item = Entry.read(raw, cloud: cloud);
        unique[item.id] = item;
      }
      final total = count(page['total']);
      if (total != null) {
        if (unique.length >= total) break;
      } else if (cloud) {
        throw Issue.invalid;
      } else if (flag(page['hasMore']) == false ||
          (page['hasMore'] == null && batch.length < 100)) {
        break;
      }
      if (old == unique.length) throw Issue.invalid;
    }
    return unique.values.toList();
  }

  Future<List<Entry>> tree({int? parent, String? keyword}) =>
      pages('resource/tree/page', {
        if (parent != null) 'parentId': '$parent',
        if (keyword != null) 'keyword': keyword,
      }, cloud: true);

  Future<Entry?> detail(String link) async {
    final raw = await request(
      'land-page/info_by_links',
      query: {'packageName': package, 'externalLinks': link},
    );
    return raw == null ? null : Entry.read(mapOf(raw), fallback: link);
  }

  Future<(Entry, List<Entry>)> incoming(String link) async {
    final first = await detail(link);
    if (first == null) throw const Issue('This share is no longer available.');
    if (!first.folder) return (first, [first]);
    return (
      first,
      await pages('land-page/list_by_links_page', {
        'externalLinks': link,
        if (first.sort != null) 'sortOrder': first.sort!,
      }),
    );
  }

  Future<Map<String, Entry>> metadata(
    Iterable<String> sources, {
    bool optional = false,
  }) async {
    final keys = sources.toSet().toList(), result = <String, Entry>{};
    for (var i = 0; i < keys.length; i += 40) {
      final group = keys.skip(i).take(40).toSet();
      List<dynamic> batch;
      try {
        final data = await post('land-page/info_by_links_list', [
          for (final key in group)
            {'externalLinks': key, 'packageName': package},
        ]);
        if (data is! List) throw Issue.invalid;
        batch = data;
      } catch (_) {
        check();
        if (!optional) rethrow;
        continue;
      }
      for (final raw in batch) {
        try {
          final item = Entry.read(mapOf(raw));
          for (final alias in item.aliases.intersection(group)) {
            result[alias] = item;
          }
        } on Issue {
          continue;
        }
      }
    }
    return result;
  }
}
