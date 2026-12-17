import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'gateway.dart';
import 'models.dart';
import 'multipart.dart';

part 'publishing.dart';
part 'reviews.dart';
part 'safety.dart';
part 'transfers.dart';

enum Guide { welcome, reminder }

class ReviewBatch {
  ReviewBatch(this.ids, this.files, Json reviews) {
    for (final id in ids) {
      final decision = reviews[id]?['decision'];
      if (decision is String) counts[decision] = (counts[decision] ?? 0) + 1;
    }
    for (final file in files) {
      final decision = reviews[file.id]?['decision'];
      if (decision == null) next ??= file;
      if (decision == 'Keep') kept.add(file);
    }
  }

  final List<String> ids;
  final List<Entry> files;
  final counts = <String, int>{'Keep': 0, 'Revise': 0, 'Hold': 0};
  final kept = <Entry>[];
  Entry? next;
  int get reviewed => counts.values.fold(0, (sum, n) => sum + n);
  int get unavailable => ids.length - files.length;

  // Never silently omit a missing or locked Keep file from a delivery.
  bool get canShare =>
      kept.isNotEmpty &&
      kept.length == counts['Keep'] &&
      kept.length <= LinkShelf.maxItems &&
      kept.first.parent != null &&
      kept.every((e) => e.node != null && e.parent == kept.first.parent);
}

class Desk extends ChangeNotifier {
  Desk(this.profile, this.message)
    : api = Gateway(profile['session'], profile['user'], profile['package']);
  final Gateway api;
  Json profile, record = {};
  final void Function(String) message;
  late final transfers = TransferQueue(this);
  late final sharing = LinkShelf(this);
  late final safety = ShareSafety(this);
  late final Future<bool> canRateApp = api
      .call('canRateApp')
      .then((value) => value == true);
  List<String> stars = [];
  List<Entry> devices = [], collections = [];
  Map<int, Entry> inventory = {};
  Storage storage = Storage({}, null);
  bool get online => profile['online'] == true;
  bool get launching => profile['launchPending'] == true;
  bool _consentDone = false;
  bool get readyForGuide => workspaceReady && (_consentDone || !opening);
  String? guideShownOn;
  bool? get member => profile['member'] as bool?;
  Guide? get guide {
    final day = text(profile['today']);
    if (!online ||
        launching ||
        profile['launchAdShown'] == true ||
        member != false ||
        day == null ||
        guideShownOn == day ||
        record['remindDay'] == day) {
      return null;
    }
    final welcomeDue =
        record['welcome'] != true &&
        (profile['newUser'] == true ||
            (profile['newUser'] == null && text(record['remindDay']) == null));
    return welcomeDue ? Guide.welcome : Guide.reminder;
  }

  VoidCallback? onGuideReady;
  int? get capacity => count(profile['capacity']);
  bool verified = false, opening = true, picking = false;
  Completer<void>? _writeDone;
  String? problem, localIssue, collectionIssue;
  int revision = 0, _generation = 0;
  int? createdFolderId;
  Future<void>? _loading;
  Timer? _timer;
  bool workspaceReady = false;
  int tab = 0;
  bool get active => api.active;
  void changed() {
    if (active) notifyListeners();
  }

  void report(Object e) {
    if (active && e != Issue.cancelled) message(explain(e));
  }

  Future<void> run(Future<void> Function() action) async {
    try {
      await action();
    } catch (e) {
      report(e);
    }
  }

  void selectTab(int value) {
    tab = value;
    changed();
  }

  @override
  void dispose() {
    api.active = false;
    _timer?.cancel();
    transfers.stop();
    super.dispose();
  }

  Future<void> start({required VoidCallback onWorkspace}) async {
    opening = true;
    _consentDone = false;
    try {
      final data = mapOf(await api.call('workspace'));
      record = mapOf(data['record']);
      stars = List<String>.from(data['stars']);
      sharing.urls = Map<String, String>.from(data['links']);
      safety.restore(data['hiddenShares']);
      transfers.restore(data['manifest']);
      workspaceReady = true;
      onWorkspace();
      api.check();
      if (online) {
        _timer?.cancel();
        _timer = Timer.periodic(
          const Duration(seconds: 30),
          (_) => run(() => account('state')),
        );
        await Future.wait([reloadLocal(), _startOnline()]);
      } else {
        await reloadLocal();
      }
    } catch (e) {
      problem = workspaceReady
          ? explain(e)
          : 'Could not read your saved workspace. Your files have not been changed.';
    } finally {
      opening = false;
      changed();
      if (active && workspaceReady && online) onGuideReady?.call();
    }
  }

  Future<void> _startOnline() async {
    await account('start');
    await Future.wait([_refreshDrive(), _prepareAds()]);
  }

  Future<void> _prepareAds() async {
    await account('consent');
    if (!active) return;
    // A skipped launch ad need not wait for the drive or its cover images.
    _consentDone = true;
    if (guide != null) onGuideReady?.call();
  }

  void update(Json value) {
    if (!active || value['session'] != api.session) return;
    final previous = capacity;
    final priorGuide = guide;
    final blocked =
        launching || profile['plusBusy'] == true || profile['adBusy'] == true;
    profile = value;
    if (capacity != previous) _storage();
    changed();
    if (guide != null && (guide != priorGuide || blocked)) onGuideReady?.call();
  }

  Future<void> account(String method, [Json args = const {}]) async {
    update(mapOf(await api.call(method, args)));
  }

  Future<void> persist(Json data) async {
    if (!workspaceReady) throw const Issue('Your workspace is still opening.');
    await api.call('save', data);
  }

  Future<void> patch(Json data) async {
    await persist({'record': data});
    record.addAll(data);
    changed();
  }

  List<String> strings(String key) => List<String>.from(record[key] ?? []);
  bool get rememberSearches => record['rememberSearches'] != false;

  // Order history writes independently of network replies, including Clear.
  Future<void> _historyWrite = Future<void>.value();

  Future<void> _updateHistory(Future<void> Function() write) {
    final next = _historyWrite.then((_) async {
      if (active) await write();
    });
    _historyWrite = next.catchError((Object _) {});
    return next;
  }

  Future<void> rememberSearch(String query) => _updateHistory(() async {
    if (!rememberSearches || query.trim().isEmpty) return;
    final history = strings('searches');
    if (history.firstOrNull == query) return;
    await patch({'searches': {query, ...history}.take(15).toList()});
  });

  Future<void> clearSearches() =>
      _updateHistory(() => patch({'searches': <String>[]}));

  Future<void> setRememberSearches(bool enabled) => _updateHistory(
    () => patch({
      'rememberSearches': enabled,
      if (!enabled) 'searches': <String>[],
    }),
  );

  Json get proofs => fields(record['proof']);
  Json proof(String id) => fields(record['proof']?[id]);

  bool canReview(Entry file) =>
      !file.folder &&
      !isLocked(file) &&
      (file.local != null ||
          (verified &&
              storage.available != null &&
              inventory.containsKey(file.node)));

  List<String> get batchIds => strings('reviewBatch');

  Future<void> setReviewBatch(Iterable<Entry> files) => patch({
    'reviewBatch': {for (final file in files) if (!file.folder) file.id}.toList(),
  });

  // Share the same per-file decisions with Reviews. Only the selection is saved.
  ReviewBatch get reviewBatch {
    final ids = batchIds;
    final entries = {for (final file in all) file.id: file};
    final files = ids
        .map((id) => entries[id])
        .whereType<Entry>()
        .where(canReview)
        .toList();
    return ReviewBatch(ids, files, proofs);
  }

  ({int reviewed, int total, int? next}) reviewProgress(
    List<Entry> files,
    int current,
  ) {
    final saved = proofs;
    final seen = <String>{};
    var reviewed = 0;
    int? next;
    for (var offset = 0; offset < files.length; offset++) {
      final i = (current + offset) % files.length;
      final file = files[i];
      if (!canReview(file)) continue;
      if (!seen.add(file.id)) continue;
      if (saved.containsKey(file.id)) {
        reviewed++;
      } else if (i != current) {
        next ??= i;
      }
    }
    return (reviewed: reviewed, total: seen.length, next: next);
  }

  bool isStar(Entry file) => stars.contains(file.starKey);
  Future<void> toggleStar(Entry file) async {
    final before = stars;
    final updated = List<String>.of(stars);
    if (!updated.remove(file.starKey)) updated.insert(0, file.starKey);
    stars = updated;
    changed();
    try {
      await persist({'stars': updated});
    } catch (e) {
      if (identical(stars, updated)) stars = before;
      changed();
      rethrow;
    }
  }

  List<Entry> get all => [
    ...devices,
    ...transfers.offline,
    ...inventory.values,
  ];
  List<Entry> get starred {
    final matches = {for (final entry in all) entry.starKey: entry};
    return stars.map((id) => matches[id]).whereType<Entry>().toList();
  }

  List<Entry> get recent {
    final pool = all.where((e) => !e.folder).toList()
      ..sort(
        (a, b) => (b.date?.millisecondsSinceEpoch ?? 0).compareTo(
          a.date?.millisecondsSinceEpoch ?? 0,
        ),
      );
    final byID = {for (final e in pool) e.id: e};
    return {
      ...strings('recents'),
      ...byID.keys,
    }.map((id) => byID[id]).whereType<Entry>().take(20).toList();
  }

  Future<void> mark(Iterable<Entry> entries, {bool opened = false}) => patch({
    if (opened) 'lastOpened': entries.single.starKey,
    'recents': {
      ...entries.map((e) => e.id),
      ...strings('recents'),
    }.take(50).toList(),
  });
  Future<void> reloadLocal() async {
    try {
      devices = rows(await api.call('local')).map(Entry.stored).toList()
        ..sort(
          (a, b) => (b.date?.millisecondsSinceEpoch ?? 0).compareTo(
            a.date?.millisecondsSinceEpoch ?? 0,
          ),
        );
      transfers._localCopies = null;
      localIssue = null;
    } catch (e) {
      localIssue = 'Could not read local files.';
    }
    changed();
  }

  File localFile(Entry e) {
    final relative = e.local;
    if (relative == null ||
        !RegExp(
          r'^(Local/[^/]+|Offline/[A-Fa-f0-9-]{36}/[^/]+)$',
        ).hasMatch(relative) ||
        relative.split('/').any((part) => part == '.' || part == '..'))
      throw Issue.invalid;
    return File(profile['root'] + '/' + relative);
  }

  Future<List<Entry>> pick({
    String source = 'files',
    Future<bool> Function(List<Entry>)? upload,
  }) async {
    if (picking) return const [];
    picking = true;
    changed();
    try {
      List<String> names;
      try {
        names = List<String>.from(await api.call('pick', {'source': source}));
      } finally {
        await reloadLocal();
      }
      if (names.isEmpty) return const [];
      final index = {for (final e in devices) e.name: e};
      final items = names.map((n) => index[n]).whereType<Entry>().toList();
      if (items.length != names.length)
        throw const Issue('Check your local files. No uploads started.');
      await mark(items);
      if (upload != null) {
        if (!await upload(items)) return const [];
      } else {
        message('Saved on this device');
      }
      return items;
    } finally {
      picking = false;
      changed();
    }
  }

  void _storage() {
    storage = Storage(inventory, verified ? capacity : null);
  }

  void _advanceDrive({int? createdFolder}) {
    _generation++;
    _loading = null;
    createdFolderId = createdFolder;
    revision++;
  }

  void invalidate() {
    verified = false;
    _advanceDrive();
    _storage();
    changed();
  }

  Future<void> reload() {
    final generation = _generation;
    return _loading ??= _fetch(generation).whenComplete(() {
      if (generation == _generation) _loading = null;
    });
  }

  // A new upload can have no short link. createFile has already verified the
  // node, parent and byte count before the queue saves either of these IDs.
  void _restoreFileSizes(Map<int, Entry> index) {
    for (final job in transfers.jobs) {
      if (!job.uploading) continue;
      final id = job.state == 'complete'
          ? job.ecloudId
          : count(job.checkpoint['ecloudId']);
      final item = index[id];
      if (item == null || item.folder || item.parent != job.target) continue;
      item.size ??= job.item.size;
    }

    // Several saves may reference the same file. Recover only unambiguous
    // byte counts and still charge each independent save to its own node.
    String? key(Entry file) {
      if (file.flowId != null && file.flowId != '0')
        return 'flow:${file.flowId}';
      return file.source == null ? null : 'link:${file.source}';
    }

    final sizes = <String, int?>{};
    final files = index.values.where((e) => !e.folder);
    for (final file in files) {
      final source = key(file);
      if (source == null || file.size == null) continue;
      sizes.update(
        source,
        (old) => old == file.size ? old : null,
        ifAbsent: () => file.size,
      );
    }
    for (final file in files) {
      file.size ??= sizes[key(file)];
    }
  }

  Future<void> _fetch(int generation) async {
    if (!online) throw Issue.refresh;
    final items = await api.tree();
    if (generation != _generation) throw Issue.cancelled;
    for (final item in items) {
      final previous = inventory[item.node];
      if (previous == null ||
          item.folder ||
          previous.folder ||
          previous.flowId != item.flowId ||
          previous.source != item.source ||
          previous.lookup != item.lookup)
        continue;
      item.size ??= previous.size;
      if (item.source != null && previous.video) item.isMovie = true;
    }
    final missing = items.where(
      (e) =>
          !e.folder &&
          ((e.video && e.cover == null) ||
              e.size == null ||
              (e.ext.isEmpty &&
                  e.mime == null &&
                  !e.video &&
                  e.source != null)),
    );
    final extra = await api.metadata(
      missing.map((e) => e.lookup).whereType<String>(),
      optional: true,
    );
    for (final e in missing) {
      final match = extra[e.lookup];
      if (match == null || match.folder) continue;
      if (e.source != null && match.video) e.isMovie = true;
      if (e.video) e.cover ??= match.cover;
      if (e.source != null && e.source == e.lookup) e.size ??= match.size;
    }
    if (generation != _generation) throw Issue.cancelled;
    for (final item in items.where((e) => e.video && e.cover == null)) {
      final old = inventory[item.node];
      if (old?.lookup == item.lookup && old?.source == item.source)
        item.cover = old?.cover;
    }
    final index = {for (final e in items) e.node!: e};
    final created = inventory[createdFolderId];
    if (created != null &&
        (created.parent == 0 || index[created.parent]?.personal == true)) {
      // The first read may still be serving the pre-create listing.
      index.putIfAbsent(created.node!, () => created);
    }
    createdFolderId = null;
    if (items.any((e) => !e.folder && e.size == null)) _restoreFileSizes(index);
    inventory = index;
    verified = true;
    problem = null;
    _storage();
    changed();
  }

  Future<void> refreshHome() async {
    await reloadLocal();
    await _refreshDrive();
  }

  Future<void> _refreshDrive() async {
    if (!online) return;
    try {
      await reload();
    } catch (e) {
      if (e != Issue.cancelled) problem = 'Could not refresh My drive.';
    }
    final raw = profile['collections'];
    final sources = (raw is List ? raw : ((text(raw) ?? '').split(',')))
        .map((v) => code(v is Map ? v['shortLink'] ?? v['externalLinks'] : v))
        .whereType<String>()
        .toSet();
    try {
      final result = await api.metadata(sources.where((s) => !safety.hidesCode(s)));
      collections = sources.map((id) => result[id]).whereType<Entry>().toList();
      collectionIssue = null;
    } catch (_) {
      collectionIssue = 'Could not load shared collections.';
    }
    changed();
  }

  Future<void> refresh() async {
    if (online) await account('refresh');
    await refreshHome();
  }

  Entry resolve(Entry e) => inventory[e.node] ?? e;

  bool canSaveToPhotos(Entry e) =>
      (e.device || (e.offline && online)) &&
      e.video &&
      !e.local!.toLowerCase().endsWith('.m3u8');

  Future<Entry> offlineSource(Entry copy) async {
    if (!online || !copy.offline) throw Issue.refresh;
    await account('refresh');
    await reload();
    final source = inventory.values
        .where((file) => 'offline:' + file.id == copy.id)
        .firstOrNull;
    if (source == null) throw const Issue('The original is no longer in My drive.');
    return granted(source);
  }

  Future<void> saveToPhotos(Entry e) async {
    if (!canSaveToPhotos(e)) throw Issue.invalid;
    if (e.offline) await offlineSource(e);
    await api.call('photos', {'local': e.local});
    message('Saved to Photos');
  }

  String? videoCover(Entry item) {
    if (!online || item.device) return null;
    final id = item.offline && item.id.startsWith('offline:cloud:')
        ? count(item.id.substring('offline:cloud:'.length))
        : item.node;
    final current = inventory[id] ?? item;
    if (!current.video || isLocked(current)) return null;
    return current.cover ?? item.cover;
  }

  bool isLocked(Entry e) => e.node != null && storage.locked.contains(e.node);
  void checkTarget(int parent, {int? moving}) {
    if (parent == 0) return;
    final item = inventory[parent];
    if (!verified ||
        item == null ||
        !item.personal ||
        isLocked(item) ||
        under(parent, moving)) {
      throw const Issue('Choose an available folder in My drive.');
    }
  }

  bool under(int node, int? ancestor) {
    if (ancestor == null) return false;
    final seen = <int>{};
    while (node != 0) {
      if (node == ancestor || !seen.add(node)) return true;
      node = inventory[node]?.parent ?? 0;
    }
    return false;
  }

  String path(int id) {
    final parts = <String>[], seen = <int>{};
    while (id > 0 && seen.add(id)) {
      final item = inventory[id];
      if (item == null) break;
      parts.add(item.name);
      id = item.parent ?? 0;
    }
    return ['My drive', ...parts.reversed].join(' / ');
  }

  Entry granted(Entry e) {
    if (e.local != null) return e;
    if (!verified) throw Issue.refresh;
    final source = e.virtual ?? e.source;
    final matches = inventory.values.where(
      (f) =>
          !f.folder &&
          !e.folder &&
          (e.node != null
              ? f.node == e.node
              : source != null && (source == f.source || source == f.virtual)),
    );
    if (matches.isEmpty) throw Issue.unsaved;
    // An unrelated file with an unknown size cannot turn a missing copy into
    // a playable one. Only existing copies need a complete lock calculation.
    if (storage.available == null) throw Issue.refresh;
    return matches.where((f) => !isLocked(f)).firstOrNull ??
        (throw Issue.locked);
  }

  Future<Entry> media(Entry entry, {bool downloading = false}) async {
    final item = granted(entry);
    final key = item.source;
    if (key != null &&
        (item.file == null || (item.video && item.stream == null))) {
      Entry? extra;
      try {
        extra = await api.detail(key);
      } catch (_) {
        api.check();
      }
      if (extra == null) {
        try {
          extra = (await api.metadata([key]))[key];
        } catch (_) {
          api.check();
        }
      }
      if (extra != null && !extra.folder && extra.aliases.contains(key)) {
        if (extra.video) item.isMovie = true;
        item.file ??= extra.file;
        item.previewFile ??= extra.previewFile;
        item.stream ??= extra.stream;
      }
    }
    granted(item);
    if (item.file == null && item.stream == null && item.previewFile == null) {
      throw downloading
          ? const Issue('No download link is available for this file yet.')
          : const Issue('This file has no preview available.');
    }
    return item;
  }

  Future<T> write<T>(Future<T> Function() action, {bool wait = false}) async {
    while (_writeDone != null) {
      if (!wait) throw const Issue('Another drive update is in progress.');
      await _writeDone!.future;
    }
    api.check();
    final done = _writeDone = Completer<void>();
    try {
      return await action();
    } finally {
      _writeDone = null;
      done.complete();
    }
  }

  Future<void> _createFolder(String name, int parent) async {
    if (name.isEmpty) throw const Issue('Enter a name.');
    if (!online) throw const Issue('Sign in to use My drive.');
    if (parent != 0 && (!verified || !inventory.containsKey(parent))) {
      await reload();
    }
    checkTarget(parent);
    if (kDebugMode) debugPrint('StowFolder POST resource/folder');
    final result = await api.post('resource/folder', {
      'parentId': parent,
      'name': name,
    });
    final row = fields(result);
    final id = count(row['id']);
    Entry? folder;
    if (id != null && id > 0 && id != parent) {
      try {
        folder = Entry.read(row, cloud: true);
      } on Issue {
        // A partial acknowledgement is safe to look up by ID. Never repeat
        // the POST or assume an existing folder with the same name is ours.
        try {
          final siblings = await api.tree(parent: parent);
          folder = siblings.where((e) => e.node == id).firstOrNull;
        } on Exception {
          api.check();
        }
      }
    }
    if (folder == null ||
        folder.node != id ||
        !folder.personal ||
        folder.parent != parent) {
      if (kDebugMode) debugPrint('StowFolder could not verify response');
      invalidate();
      throw const Issue(
        'Couldn’t confirm the new folder. Check My drive before trying again.',
      );
    }
    // A confirmed empty personal folder changes no byte totals. Supersede
    // older reads without making this write depend on a full drive refresh.
    _advanceDrive(createdFolder: folder.node);
    inventory = {...inventory, folder.node!: folder};
    if (kDebugMode) debugPrint('StowFolder creation confirmed');
    changed();
    message(parent == 0 ? 'Folder created in My drive' : 'Folder created');
  }

  Future<void> change(
    String action, {
    Entry? item,
    String title = '',
    int parent = 0,
  }) => write(() async {
    if (action == 'folder') {
      await _createFolder(title.trim(), parent);
      return;
    }
    if (action == 'delete' && item?.local != null) {
      final e = item!;
      if (transfers.jobs.any((j) => j.pending && j.item.id == e.id))
        throw const Issue('Stop the transfer before deleting the file.');
      if (!e.offline || await localFile(e).exists())
        await api.call('remove', {'local': e.local});
      if (e.offline) {
        await transfers.remove(e);
      } else {
        await reloadLocal();
      }
      await patch({
        'recents': strings('recents')..remove(e.id),
        if (record['lastOpened'] == e.starKey) 'lastOpened': null,
        'proof': proofs..remove(e.id),
        if (batchIds.contains(e.id)) 'reviewBatch': batchIds..remove(e.id),
      });
    } else {
      if (action == 'delete') {
        if (await api.request(
              'resource',
              method: 'DELETE',
              query: {'id': item!.node!.toString()},
            ) !=
            true)
          throw Issue.invalid;
      } else {
        if (action != 'rename') checkTarget(parent, moving: item?.node);
        if (action != 'move' && title.trim().isEmpty)
          throw const Issue('Enter a name.');
        final result = await api.post('resource/$action', {
          if (item != null) 'id': item.node,
          if (action != 'rename') 'parentId': parent,
          if (action != 'move') 'name': title.trim(),
        });
        if (action != 'move' || result != true) {
          final id = requiredCount(mapOf(result)['id']);
          if (id == 0 || item != null && id != item.node) throw Issue.invalid;
        }
      }
      invalidate();
      await reload();
    }
    if (action == 'delete' && item != null && isStar(item))
      await toggleStar(item);
  }, wait: action == 'folder');
}
