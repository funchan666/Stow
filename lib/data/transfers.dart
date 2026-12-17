part of 'desk.dart';

class UploadRestriction extends Issue {
  const UploadRestriction(super.message);
}

enum UploadCheck implements Issue {
  account('We couldn’t verify your account.'),
  capacity('We couldn’t check your storage limit.'),
  usage('We couldn’t confirm how much space is in use.'),
  drive('We couldn’t refresh My drive.');

  const UploadCheck(this.message);
  @override
  final String message;
}

String _uuid() {
  final random = math.Random.secure();
  final raw = List.generate(16, (_) => random.nextInt(256));
  raw[6] = (raw[6] & 15) | 64;
  raw[8] = (raw[8] & 63) | 128;
  return [
    for (var i = 0; i < 16; i++)
      (const {4, 6, 8, 10}.contains(i) ? '-' : '') +
          raw[i].toRadixString(16).padLeft(2, '0'),
  ].join().toUpperCase();
}

class Transfer {
  Transfer(this.item, this.uploading, this.target, {String? uuid})
    : id = uuid ?? _uuid(),
      total = item.size;
  final String id;
  final Entry item;
  final bool uploading;
  final int target;
  String state = 'queued', phase = '';
  int done = 0;
  int? total;
  String? reason;
  Entry? output;
  int? ecloudId;
  // Zero is an explicit instant hit. Older records have no upload path.
  int? uploadedParts;
  bool cancelled = false;
  Json checkpoint = {};
  bool get pending => state == 'queued' || state == 'running';
  factory Transfer.restore(Json row) {
    final t = Transfer(
      Entry.stored(mapOf(row['item'])),
      row['uploading'] == true,
      requiredCount(row['target']),
      uuid: requiredText(row['id']),
    );
    t.state = requiredText(row['state']);
    t.total = count(row['total']);
    t.done = count(row['transferred']) ?? 0;
    t.reason = text(row['reason']);
    t.ecloudId = count(row['ecloudId']);
    t.uploadedParts = count(row['uploadedParts']);
    t.checkpoint = fields(row['checkpoint']);
    if (row['output'] != null) t.output = Entry.stored(mapOf(row['output']));
    if (t.pending) {
      t.state = 'stopped';
      t.reason = t.uploading
          ? 'Interrupted. Check My drive before retrying.'
          : 'Download interrupted.';
    }
    return t;
  }
  Json stored() => {
    'id': id,
    'item': item.stored(),
    'uploading': uploading,
    'target': target,
    'state': state,
    'transferred': done,
    'total': total,
    'reason': reason,
    if (ecloudId != null) 'ecloudId': ecloudId,
    if (uploadedParts != null) 'uploadedParts': uploadedParts,
    'output': output?.stored(),
    'checkpoint': checkpoint,
  };
}

class TransferQueue {
  TransferQueue(this.desk);
  final Desk desk;
  List<Transfer> jobs = [];
  List<Entry> offline = [];
  int get pending => jobs.where((t) => t.pending).length;
  Transfer? current;
  MultipartUpload? worker;
  final Map<String, Completer<void>> _waiters = {};
  int _lastTick = 0;

  // Only reuse copies whose recorded identity still matches this account.
  // Never infer a cloud file from the name or start a download for a tile.
  Map<String, Entry>? _localCopies;

  Map<String, Entry> _copyIndex({bool includeOffline = true}) {
    final devices = {
      for (final e in desk.devices)
        if (e.token != null) e.token: e,
    };
    final copies = <String, Entry>{
      for (final e in devices.values) e.starKey: e,
    };
    for (final job in jobs) {
      final id = job.ecloudId, token = job.item.token;
      if (id == null ||
          token == null ||
          !job.uploading ||
          job.state != 'complete')
        continue;
      final file = devices[token];
      if (file != null &&
          file.id == job.item.id &&
          file.size == job.item.size) {
        copies['cloud:$id'] = file;
      }
    }
    if (!includeOffline) return copies;
    for (final copy in offline) {
      if (copy.offline && copy.id.startsWith('offline:cloud:')) {
        copies[copy.id.substring('offline:'.length)] = copy;
      }
    }
    return copies;
  }

  Entry? localPhoto(Entry file) => file.photo ? localCopy(file) : null;

  Entry? localCopy(Entry file) {
    if (file.device) {
      final current = (_localCopies ??= _copyIndex())[file.starKey];
      return current?.id == file.id && current?.size == file.size
          ? current
          : null;
    }
    if (file.offline) return file;
    if (!desk.verified ||
        desk.storage.available == null ||
        file.node == null ||
        !desk.inventory.containsKey(file.node) ||
        desk.isLocked(file))
      return null;
    final copy = (_localCopies ??= _copyIndex())[file.id];
    if (copy?.device == true && desk.localIssue != null) return null;
    if (copy?.device == true && (file.size == null || copy?.size != file.size))
      return null;
    return copy;
  }

  void restore(String? manifest) {
    if (manifest == null) return;
    _localCopies = null;
    final data = mapOf(jsonDecode(manifest));
    jobs = rows(data['tasks']).map(Transfer.restore).toList();
    offline = rows(data['offline']).map(Entry.stored).toList();
  }

  Future<void> persist() => desk.persist({
    'manifest': jsonEncode({
      'tasks': jobs.map((j) => j.stored()).toList(),
      'offline': offline.map((e) => e.stored()).toList(),
    }),
  });
  void progress(String job, int sent, int? total, {String? phase}) {
    final t = current;
    if (t == null || t.id != job || t.cancelled) return;
    final time = DateTime.now().millisecondsSinceEpoch;
    if (time - _lastTick < 160 && phase == t.phase && sent != total) return;
    _lastTick = time;
    t.done = sent;
    t.total = total;
    t.phase = phase ?? 'Downloading';
    desk.changed();
  }

  void stop() {
    current?.cancelled = true;
    worker?.stop();
    for (final waiter in _waiters.values) {
      if (!waiter.isCompleted) waiter.complete();
    }
  }

  Future<void> cancel(Transfer t) async {
    if (!t.pending) return;
    t.cancelled = true;
    if (current == t) {
      worker?.stop();
      if (!t.uploading) await desk.api.call('cancel', {'job': t.id});
    } else {
      t.state = 'stopped';
      _waiters.remove(t.id)?.complete();
    }
    desk.changed();
    await persist();
  }

  Future<void> clear() async {
    jobs.removeWhere((t) => t.state == 'complete');
    _localCopies = null;
    desk.changed();
    await persist();
  }

  Future<void> remove(Entry item) async {
    jobs.removeWhere((t) => !t.pending && t.output?.id == item.id);
    offline.removeWhere((e) => e.id == item.id);
    _localCopies = null;
    desk.changed();
    await persist();
  }

  UploadCheck? get _accountIssue {
    if (!desk.online || desk.member == null) return UploadCheck.account;
    if (desk.capacity == null) return UploadCheck.capacity;
    return null;
  }

  int get _available {
    final issue = _accountIssue;
    if (issue != null) throw issue;
    return desk.storage.available ?? (throw UploadCheck.usage);
  }

  // Retry only the inconclusive read, never a picker, S3 request or write.
  Future<void> refreshForUpload([Transfer? job]) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      var reading = UploadCheck.account;
      try {
        if (attempt == 0 || _accountIssue != null) {
          await desk.account('refresh');
          if (job != null) _check(job);
        }
        if (_accountIssue == null) {
          reading = UploadCheck.drive;
          await desk.reload();
          if (job != null) _check(job);
        }
      } on Exception catch (error) {
        if (!desk.active || job?.cancelled == true) rethrow;
        // A concurrent drive write invalidated the read, not this upload.
        if (reading == UploadCheck.drive &&
            error == Issue.cancelled &&
            attempt == 0) {
          continue;
        }
        if (kDebugMode) {
          debugPrint('StowUpload preflight ${reading.name} read failed');
        }
        throw reading;
      }
      final issue =
          _accountIssue ??
          (desk.storage.available == null ? UploadCheck.usage : null);
      if (issue == null) return;
      if (kDebugMode) {
        debugPrint(
          'StowUpload preflight ${issue.name} unknown, read ${attempt + 1}',
        );
      }
      if (!desk.online || attempt == 1) throw issue;
    }
  }

  int _rateFor(int size) {
    if (!desk.online || desk.member == null) throw UploadCheck.account;
    if (desk.member == true) return 0;
    final limit = requiredCount(desk.profile['maxBytes']);
    final rate = requiredCount(desk.profile['rate']);
    if (limit == 0 || rate == 0) {
      throw const UploadRestriction(
        'Uploads are unavailable on the free plan right now.',
      );
    }
    if (size > limit) {
      throw UploadRestriction(
        'Free uploads are limited to ' + bytes(limit) + ' per file.',
      );
    }
    return rate;
  }

  void _checkUploadFile(Entry e) {
    if (!e.device || e.folder)
      throw const Issue('Select a file on this device.');
    final size = e.size ?? (throw Issue.invalid);
    MultipartUpload.partSize(size);
    _rateFor(size);
  }

  // Both the capacity sheet and enqueue use the same selection and reservations.
  ({List<Entry> fresh, int total, int queuedBytes, int available}) uploadPlan(
    List<Entry> files,
    int parent,
  ) {
    if (files.isEmpty) throw const Issue('Select files to upload.');
    desk.checkTarget(parent);
    final queued = jobs.where((t) => t.pending && t.uploading).toList();
    final unique = <String>{};
    final fresh = files
        .where(
          (file) =>
              unique.add(file.id) &&
              !queued.any((t) => t.item.id == file.id && t.target == parent),
        )
        .toList();
    if (fresh.isEmpty)
      throw const Issue('These files are already in Transfers.');
    for (final file in fresh) {
      _checkUploadFile(file);
    }
    final queuedBytes = sumBytes(queued.map((t) => t.item.size));
    return (
      fresh: fresh,
      total: sumBytes([queuedBytes, ...fresh.map((e) => e.size)]),
      queuedBytes: queuedBytes,
      available: _available,
    );
  }

  Future<void> upload(List<Entry> files, int parent, {Transfer? retry}) async {
    if (files.isEmpty) throw const Issue('Select files to upload.');
    await refreshForUpload();
    final plan = uploadPlan(files, parent);
    if (plan.total > plan.available) throw Issue.space;
    for (final file in plan.fresh) {
      if (!desk.devices.any(
            (e) => e.starKey == file.starKey && e.size == file.size,
          ) ||
          !await desk.localFile(file).exists()) {
        throw const Issue('The local file has changed. Select it again.');
      }
    }
    desk.api.check();
    // The queue can advance during the file checks. Reserve only verified files.
    final current = uploadPlan(plan.fresh, parent);
    if (current.total > current.available) throw Issue.space;
    if (retry != null) {
      _reset(retry);
    } else {
      jobs.addAll(current.fresh.map((e) => Transfer(e, true, parent)));
    }
    await _schedule();
    desk.message('Added to transfers');
  }

  void _reset(Transfer job) {
    job
      ..state = 'queued'
      ..done = 0
      ..phase = ''
      ..reason = null
      ..cancelled = false;
  }

  Future<void> retry(Transfer t) async {
    if (!desk.online || t.pending) return;
    if (t.uploading) {
      if (count(t.checkpoint['ecloudId']) != null) {
        _reset(t);
        await _schedule();
        return;
      }
      final currentFile = desk.devices
          .where((e) => e.id == t.item.id)
          .firstOrNull;
      if (currentFile == null ||
          (t.item.token != null && currentFile.token != t.item.token) ||
          currentFile.size != t.item.size)
        throw const Issue('Select this file again.');
      await upload([currentFile], t.target, retry: t);
    } else {
      if (jobs.any(
        (job) => job.pending && !job.uploading && job.item.id == t.item.id,
      ))
        return;
      _reset(t);
      await _schedule();
    }
  }

  Future<Transfer> enqueue(Entry item) async {
    final saved = desk.granted(item);
    final pending = jobs
        .where((j) => j.pending && !j.uploading && j.item.id == saved.id)
        .firstOrNull;
    if (pending != null) return pending;
    final job = Transfer(saved, false, 0);
    jobs.add(job);
    await _schedule();
    return job;
  }

  Future<Entry> cached(Entry item) async {
    final copy = offline.where((e) => e.id == 'offline:' + item.id).firstOrNull;
    if (copy != null && await desk.localFile(copy).exists()) return copy;
    return _download(item);
  }

  Future<Entry> replaceDownload(Entry copy) async {
    final node = await desk.offlineSource(copy);
    if (copy.video) node.isMovie = true;
    return _download(node);
  }

  Future<Entry> _download(Entry item) async {
    final job = await enqueue(item);
    if (job.pending) await (_waiters[job.id] ??= Completer<void>()).future;
    if (job.state != 'complete' || job.output == null)
      throw Issue(job.reason ?? 'Download stopped.');
    return job.output!;
  }

  Future<void> _schedule() async {
    desk.changed();
    try {
      await persist();
    } catch (_) {
      for (final t in jobs.where((j) => j.state == 'queued')) {
        t.state = 'stopped';
        t.reason = 'Could not save transfer history.';
        _waiters.remove(t.id)?.complete();
      }
      desk.changed();
      rethrow;
    }
    unawaited(_pump());
  }

  void _check(Transfer t) {
    desk.api.check();
    if (t.cancelled) throw Issue.cancelled;
  }

  // An uploaded node may have no media URL. Keep the offline copy independent
  // so removing either file never removes the other one.
  Future<Json?> _copyOriginal(Transfer job, Entry node) async {
    if (node.file != null || node.stream != null) return null;
    Entry? sourceFile() {
      final current = desk.granted(node);
      final source = _copyIndex(includeOffline: false)[current.id];
      if (source == null || !source.device || current.size == null) return null;
      return source.size == current.size ? source : null;
    }
    if (sourceFile() == null) return null;
    await desk.reloadLocal();
    _check(job);
    final original = sourceFile();
    if (original == null || desk.localIssue != null) return null;
    final source = desk.localFile(original);
    final ext = RegExp(r'^[a-z0-9]{1,10}$').hasMatch(original.ext)
        ? original.ext
        : 'bin';
    final path = 'Offline/${_uuid()}/document.$ext';
    final target = File('${desk.profile['root']}/$path');
    progress(job.id, 0, node.size, phase: 'Saving offline');
    await target.parent.create(recursive: true);
    var saved = false;
    try {
      _check(job);
      await source.copy(target.path);
      final size = await target.length();
      _check(job);
      if (size != node.size || sourceFile()?.token != original.token) {
        throw const Issue('The original file changed. Try again.');
      }
      saved = true;
      return {'local': path, 'size': size, 'video': original.video};
    } on FileSystemException {
      throw const Issue(
        'Could not save the offline copy. Check device storage.',
      );
    } finally {
      if (!saved) await target.parent.delete(recursive: true);
    }
  }

  Future<void> _pump() async {
    if (current != null || !desk.active) return;
    final job = jobs.where((j) => j.state == 'queued').firstOrNull;
    if (job == null) return;
    current = job;
    Entry? replaced;
    job
      ..state = 'running'
      ..phase = 'Preparing';
    desk.changed();
    try {
      await persist();
      _check(job);
      if (job.uploading) {
        await _upload(job);
        job.uploadedParts = count(job.checkpoint['uploadedParts']);
      } else {
        await desk.reload();
        _check(job);
        final e = desk.granted(job.item);
        var reply = await _copyOriginal(job, e);
        if (reply == null) {
          final remote = await desk.media(e, downloading: true);
          _check(job);
          reply = mapOf(
            await desk.api.call('download', {
              'job': job.id,
              'file': remote.file ??
                  (remote.stream == null ? remote.previewFile : null),
              'stream': remote.stream,
              'video': remote.video || job.item.video,
              'ext': remote.ext.isEmpty && remote.video ? 'mp4' : remote.ext,
            }),
          );
        }
        _check(job);
        desk.granted(e);
        final result = Entry(
          id: 'offline:' + e.id,
          name: e.name,
          mime: e.mime,
          isMovie: e.video || job.item.video || reply['video'] == true,
          cover: e.cover,
          local: requiredText(reply['local']),
          size: requiredCount(reply['size']),
          date: DateTime.now(),
        );
        job.output = result;
        replaced = offline.where((e) => e.id == result.id).firstOrNull;
        jobs.removeWhere(
          (old) => old != job && !old.pending && old.output?.id == result.id,
        );
        offline.removeWhere((e) => e.id == result.id);
        offline.insert(0, result);
      }
      job
        ..state = 'complete'
        ..done = job.output?.size ?? job.total ?? 0;
      job.checkpoint.clear();
      _localCopies = null;
    } catch (e) {
      job.state = job.cancelled ? 'stopped' : 'failed';
      job.reason = job.cancelled
          ? 'Transfer stopped.'
          : e is Issue
          ? e.message
          : job.uploading
          ? 'Check My drive before retrying.'
          : explain(e);
    } finally {
      worker?.stop();
      worker = null;
      _waiters.remove(job.id)?.complete();
      if (desk.active) {
        await desk.run(() async {
          await persist();
          // Keep the old copy until its replacement has been recorded.
          final old = replaced, next = job.output;
          if (job.state != 'complete' || old == null || !old.offline ||
              next == null || !next.offline) return;
          final file = desk.localFile(old);
          if (file.parent.path != desk.localFile(next).parent.path &&
              await file.exists()) {
            await desk.api.call('remove', {'local': old.local});
          }
        });
      }
      current = null;
      desk.changed();
      if (desk.active) unawaited(_pump());
    }
  }

  Future<void> _upload(Transfer job) async {
    final e = job.item;
    final created = count(job.checkpoint['ecloudId']);
    if (created != null) {
      await desk.write(() => _reconcile(job, created), wait: true);
      return;
    }
    Future<void> preflight() async {
      await refreshForUpload(job);
      desk.checkTarget(job.target);
      _checkUploadFile(e);
      if (e.size! > _available) throw Issue.space;
    }

    await preflight();
    final uploader = MultipartUpload(desk.api, () {
      _check(job);
      return _rateFor(e.size!);
    }, (phase, sent) => progress(job.id, sent, e.size, phase: phase));
    worker = uploader;
    await uploader.upload(
      e,
      desk.localFile(e),
      job.target,
      checkpoint: job.checkpoint,
      persist: persist,
      preflight: preflight,
      serialize: (submit) => desk.write(() async {
        final id = await submit();
        job.checkpoint['ecloudId'] = id;
        await persist();
        await _reconcile(job, id);
        return id;
      }, wait: true),
    );
  }

  // Once createFile has returned an ID, retry only the inventory read.
  Future<void> _reconcile(Transfer job, int id) async {
    progress(job.id, job.item.size!, job.item.size, phase: 'Checking My drive');
    desk.invalidate();
    await desk.reload();
    _check(job);
    final saved = desk.inventory[id];
    if (saved == null ||
        saved.folder ||
        saved.parent != job.target ||
        saved.size != job.item.size) {
      throw const Issue('Upload awaiting confirmation. Check My drive.');
    }
    await desk.mark([saved]);
    job.ecloudId = id;
  }
}
