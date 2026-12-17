import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
import 'package:xml/xml.dart';
import 'gateway.dart';
import 'models.dart';

/// Signed requests have a separate client with no Ecloud credentials or redirects.
class MultipartUpload {
  MultipartUpload(this.api, this.rate, this.progress);
  final Gateway api;
  final int Function() rate;
  final void Function(String phase, int sent) progress;
  final _client = HttpClient()..connectionTimeout = const Duration(seconds: 40);
  bool _cancelled = false;

  // Never log file names, hashes, session IDs, object keys or signed URLs.
  void _trace(String stage) {
    if (kDebugMode) debugPrint('StowUpload $stage');
  }

  void stop() {
    _cancelled = true;
    _client.close(force: true);
  }

  void check() {
    api.check();
    if (_cancelled) throw Issue.cancelled;
  }

  static int partSize(int size) {
    if (size <= 0) throw const Issue('Empty files cannot be uploaded.');
    const mib = 1024 * 1024;
    final block = math.max(8 * mib, (size - 1) ~/ 10000 + 1);
    if (block > 5120 * mib)
      throw const Issue('This file is too large for multipart upload.');
    return block;
  }

  static String completionXml(List<String> tags) {
    final builder = XmlBuilder();
    builder.element(
      'CompleteMultipartUpload',
      nest: () {
        for (var i = 0; i < tags.length; i++) {
          builder.element(
            'Part',
            nest: () {
              builder.element('PartNumber', nest: (i + 1).toString());
              builder.element('ETag', nest: tags[i]);
            },
          );
        }
      },
    );
    return builder.buildDocument().toXmlString();
  }

  static XmlElement xmlResult(String data, String expected) {
    if (data.contains('<!DOCTYPE')) throw Issue.invalid;
    final root = XmlDocument.parse(data.trim()).rootElement;
    if (root.name.local != expected ||
        root.descendants.whereType<XmlElement>().any(
          (e) => e.name.local == 'Error',
        )) {
      throw const Issue('The storage service could not finish this upload.');
    }
    return root;
  }

  static List<String> signedParts(dynamic data, int count) {
    final parts = <int, String>{};
    for (final part in rows(data)) {
      final i = requiredCount(part['partNumber']);
      if (i < 1 || i > count || parts.containsKey(i)) throw Issue.invalid;
      parts[i] = https(part['url']) ?? (throw Issue.invalid);
    }
    if (parts.length != count) throw Issue.invalid;
    return [for (var i = 1; i <= count; i++) parts[i]!];
  }

  Future<dynamic> _presign(String path, Map<String, String> query) async {
    check();
    final value = await api.request('s3/multipart/$path', query: query);
    check();
    return value;
  }

  Future<String> _send(
    String method,
    dynamic address, {
    String? xml,
    Stream<List<int>>? body,
    int length = 0,
  }) async {
    check();
    final uri = Uri.parse(https(address) ?? (throw Issue.invalid));
    if (uri.hasFragment) throw Issue.invalid;
    final request = await _client
        .openUrl(method, uri)
        .timeout(const Duration(seconds: 45));
    request.followRedirects = false;
    final payload = xml == null ? null : utf8.encode(xml);
    request.contentLength = payload?.length ?? length;
    request.headers.contentType = xml == null
        ? ContentType.binary
        : ContentType('application', 'xml');
    if (body != null) {
      await request.addStream(body);
    }
    if (payload != null) request.add(payload);
    final response = await request.close().timeout(const Duration(minutes: 3));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw const Issue(
        'Storage rejected the upload. Retry to refresh the signed URLs.',
      );
    }
    final data = <int>[];
    await for (final chunk in response.timeout(const Duration(seconds: 90))) {
      if (data.length + chunk.length > 1048576) throw Issue.invalid;
      data.addAll(chunk);
    }
    check();
    if (method == 'PUT') return requiredText(response.headers.value('etag'));
    return utf8.decode(data);
  }

  Stream<List<int>> _read(File file, int start, int end, String label) async* {
    var sent = start;
    await for (final chunk in file.openRead(start, end)) {
      var offset = 0;
      while (offset < chunk.length) {
        check();
        final limit = rate();
        final n = math.min(
          chunk.length - offset,
          limit == 0 ? 65536 : math.max(1, limit ~/ 8),
        );
        if (limit > 0)
          await Future<void>.delayed(
            Duration(microseconds: (1000000 * n / limit).ceil()),
          );
        check();
        yield chunk.sublist(offset, offset + n);
        sent += n;
        offset += n;
        progress(label, sent);
      }
    }
    if (sent != end)
      throw const Issue('The local file changed during transfer.');
  }

  Future<int> _parts(File file, int size, String key, Json info) async {
    if (info['initMethod'] != 'POST') throw Issue.invalid;
    progress('Starting upload', 0);
    _trace('S3 POST initUrl');
    final initial = xmlResult(
      await _send('POST', info['initUrl']),
      'InitiateMultipartUploadResult',
    );
    final uploadId = requiredText(
      initial.childElements
          .where((e) => e.name.local == 'UploadId')
          .firstOrNull
          ?.innerText
          .trim(),
    );
    final block = partSize(size);
    final count = (size - 1) ~/ block + 1;
    final query = {'fileKey': key, 'uploadId': uploadId};
    _trace('GET part/presign/get partCount=$count');
    final urls = signedParts(
      await _presign('part/presign/get', {...query, 'partCount': '$count'}),
      count,
    );
    final tags = <String>[];
    for (var i = 0; i < count; i++) {
      final start = i * block, end = math.min(start + block, size);
      final label = count == 1
          ? 'Uploading'
          : 'Part ' + (i + 1).toString() + ' of $count';
      progress(label, start);
      tags.add(
        await _send(
          'PUT',
          urls[i],
          body: _read(file, start, end, label),
          length: end - start,
        ),
      );
      _trace('S3 PUT ${i + 1}/$count received ETag');
    }
    progress('Joining parts', size);
    _trace('GET multipart/complete');
    final complete = mapOf(await _presign('complete', query));
    if (complete['completeMethod'] != 'POST') throw Issue.invalid;
    final xml = await _send(
      'POST',
      complete['completeUrl'],
      xml: completionXml(tags),
    );
    xmlResult(xml, 'CompleteMultipartUploadResult');
    _trace('S3 POST completeUrl succeeded');
    return tags.length;
  }

  Future<int> upload(
    Entry item,
    File file,
    int parent, {
    required Json checkpoint,
    required Future<void> Function() persist,
    required Future<void> Function() preflight,
    Future<int> Function(Future<int> Function() submit)? serialize,
  }) async {
    final size = item.size ?? (throw Issue.invalid);
    partSize(size);
    final before = await file.stat();
    if (before.type != FileSystemEntityType.file || before.size != size)
      throw const Issue('The local file has changed.');
    progress('Checking file', 0);
    final hash =
        (await md5
                .bind(
                  file.openRead().map((chunk) {
                    check();
                    return chunk;
                  }),
                )
                .single)
            .toString();
    check();
    if (checkpoint['md5'] != hash ||
        checkpoint['sessionId'] == null ||
        checkpoint['fileKey'] == null) {
      _trace('GET s3/multipart/init/presign/get');
      final init = mapOf(
        await _presign('init/presign/get', {
          'fileName': item.name,
          'md5': hash,
          'fileSize': '$size',
        }),
      );
      final instant = init['InstantUpload'];
      if (instant is! bool) {
        _trace('init missing a boolean InstantUpload, stopping');
        throw Issue.invalid;
      }
      _trace('init InstantUpload=$instant');
      final key = requiredText(init['fileKey']),
          session = requiredText(init['sessionId']);
      // Only an explicit instant hit can bypass S3, even for a small file.
      final uploadedParts = instant ? 0 : await _parts(file, size, key, init);
      if ((await file.stat()).modified != before.modified)
        throw const Issue('The local file changed during transfer.');
      checkpoint
        ..clear()
        ..addAll({
          'md5': hash,
          'sessionId': session,
          'fileKey': key,
          'uploadedParts': uploadedParts,
          'confirmed': instant,
        });
      await persist();
    } else {
      _trace(
        'Retry from saved upload session, confirmed=${checkpoint['confirmed'] == true}',
      );
    }
    final session = requiredText(checkpoint['sessionId']),
        key = requiredText(checkpoint['fileKey']);
    check();
    if (checkpoint['confirmed'] != true) {
      progress('Confirming upload', size);
      _trace('POST s3/tvm/complete');
      final confirmed = await api.post('s3/tvm/complete', {
        'sessionId': session,
        'fileKey': key,
      });
      if (confirmed != key)
        throw const Issue(
          'The object is not confirmed yet. Retry to check it again.',
        );
      checkpoint['confirmed'] = true;
      await persist();
    }
    check();
    progress('Adding to My drive', size);
    Future<int> register() async {
      check();
      await preflight();
      check();
      _trace('POST net-disk/createFile');
      final result = mapOf(
        await api.post('net-disk/createFile', {
          'parentId': parent,
          'sessionId': session,
          'url': key,
          'fileName': item.name,
          'coverFile': false,
        }),
      );
      final id = requiredCount(result['ecloudId']);
      if (id == 0 ||
          (result.containsKey('exist') && result['exist'] != true) ||
          count(result['parentId']) != parent ||
          count(result['fileSize']) != size) {
        throw const Issue('Check My drive before retrying this upload.');
      }
      return id;
    }

    return serialize == null ? register() : serialize(register);
  }
}
