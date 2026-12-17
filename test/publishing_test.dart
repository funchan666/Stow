import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:xml/xml.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stow/data/desk.dart';
import 'package:stow/data/gateway.dart';
import 'package:stow/data/models.dart';
import 'package:stow/data/multipart.dart';

const largeId = 9007199254740993;

Entry node(int id, {int parent = 0, bool folder = false}) => Entry.read({
  'id': id.toString(),
  'parentId': parent.toString(),
  'name': 'item-$id',
  'isFolder': folder,
  'fileSize': '3',
}, cloud: true);

class UploadApi extends Gateway {
  UploadApi() : super('test', 'user', 'package');
  final calls = <String>[];
  dynamic confirm;
  Json overrides = {};
  Json init = {'InstantUpload': true};
  String fileName = 'abc.txt';
  int size = 3;
  String hash = '900150983cd24fb0d6963f7d28e17f72';
  int parts = 1;

  @override
  Future<dynamic> request(
    String route, {
    String method = 'GET',
    Map<String, String> query = const {},
    Object? body,
  }) async {
    calls.add(route);
    switch (route) {
      case 's3/multipart/init/presign/get':
        expect(method, 'GET');
        expect(query, {'fileName': fileName, 'md5': hash, 'fileSize': '$size'});
        return {
          'fileKey': 'objects/abc.txt',
          'sessionId': 'reuse',
          'initUrl': 'https://storage.invalid/init',
          'initMethod': 'POST',
          ...init,
        };
      case 's3/multipart/part/presign/get':
        expect(method, 'GET');
        expect(query, {
          'fileKey': 'objects/abc.txt',
          'uploadId': 's3-id',
          'partCount': '$parts',
        });
        return [
          for (var n = parts; n > 0; n--)
            {'partNumber': '$n', 'url': 'https://storage.invalid/$n'},
        ];
      case 's3/multipart/complete':
        expect(method, 'GET');
        expect(query, {'fileKey': 'objects/abc.txt', 'uploadId': 's3-id'});
        return {
          'completeMethod': 'POST',
          'completeUrl': 'https://storage.invalid/merge',
        };
      case 's3/tvm/complete':
        expect(method, 'POST');
        expect(body, {'sessionId': 'reuse', 'fileKey': 'objects/abc.txt'});
        return confirm;
      case 'net-disk/createFile':
        expect(method, 'POST');
        expect(body, {
          'parentId': 17,
          'sessionId': 'reuse',
          'url': 'objects/abc.txt',
          'fileName': fileName,
          'coverFile': false,
        });
        return {
          'ecloudId': largeId.toString(),
          'id': 'flow-id',
          'fileSize': size,
          'parentId': 17,
          ...overrides,
        };
      default:
        fail('Unexpected route $route');
    }
  }
}

// Exercise the actual signed-request code without contacting an S3 bucket.
class _Storage extends Fake implements HttpClient {
  _Storage(this.api);
  final UploadApi api;
  final lengths = <int>[];
  final uploaded = BytesBuilder(copy: false);
  bool failMerge = false;
  @override
  Duration? connectionTimeout;
  @override
  void close({bool force = false}) {}
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    expect(url.host, 'storage.invalid');
    api.calls.add('$method ${url.path}');
    return _Request(this, url.path);
  }
}

class _Headers extends Fake implements HttpHeaders {
  _Headers([this.etag]);
  final String? etag;
  @override
  ContentType? contentType;
  @override
  String? value(String name) => name == 'etag' ? etag : null;
}

class _Response extends Fake implements HttpClientResponse {
  _Response(this.xml, [String? tag]) : headers = _Headers(tag);
  final String xml;
  @override
  final _Headers headers;
  @override
  int get statusCode => 200;
  @override
  Stream<List<int>> timeout(
    Duration timeLimit, {
    void Function(EventSink<List<int>>)? onTimeout,
  }) => Stream.value(utf8.encode(xml));
}

class _Request extends Fake implements HttpClientRequest {
  _Request(this.storage, this.path);
  final _Storage storage;
  final String path;
  final body = BytesBuilder(copy: false);
  @override
  final headers = _Headers();
  @override
  bool followRedirects = true;
  @override
  int contentLength = -1;
  @override
  void add(List<int> bytes) => body.add(bytes);
  @override
  Future<void> addStream(Stream<List<int>> stream) => stream.forEach(add);
  @override
  Future<HttpClientResponse> close() async {
    expect(followRedirects, isFalse);
    expect(body.length, contentLength);
    if (path == '/init') {
      expect(headers.contentType?.mimeType, 'application/octet-stream');
      return _Response(
        '<InitiateMultipartUploadResult><UploadId>s3-id</UploadId></InitiateMultipartUploadResult>',
      );
    }
    if (path == '/merge') {
      final xml = XmlDocument.parse(utf8.decode(body.takeBytes()));
      expect(xml.findAllElements('ETag').map((e) => e.innerText), [
        for (var n = 1; n <= storage.api.parts; n++) '"tag-$n"',
      ]);
      return _Response(
        storage.failMerge ? '<Error/>' : '<CompleteMultipartUploadResult/>',
      );
    }
    storage.lengths.add(contentLength);
    storage.uploaded.add(body.takeBytes());
    return _Response('', '"tag-${path.substring(1)}"');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  shareContract();
  driveContract();
  group('Upload confirmation', () {
    late UploadApi api;
    late MultipartUpload worker;
    late _Storage storage;
    late Directory folder;
    late File file;
    late Entry item;

    setUp(() async {
      folder = await Directory.systemTemp.createTemp('stow-upload-');
      file = await File('${folder.path}/abc.txt').writeAsString('abc');
      api = UploadApi();
      item = Entry(id: 'device:abc.txt', name: 'abc.txt', size: 3);
      storage = _Storage(api);
      worker = HttpOverrides.runZoned(
        () => MultipartUpload(api, () => 0, (_, _) {}),
        createHttpClient: (_) => storage,
      );
    });
    tearDown(() async {
      worker.stop();
      await folder.delete(recursive: true);
    });
    Future<int> upload(Json checkpoint) => worker.upload(
      item,
      file,
      17,
      checkpoint: checkpoint,
      persist: () async {},
      preflight: () async {},
    );

    test(
      'InstantUpload goes directly to createFile and uses the full Ecloud ID',
      () async {
        final checkpoint = <String, dynamic>{};
        expect(await upload(checkpoint), largeId);
        expect(checkpoint['uploadedParts'], 0);
        expect(api.calls, [
          's3/multipart/init/presign/get',
          'net-disk/createFile',
        ]);
      },
    );
    for (final parts in [1, 2]) {
      test(
        'InstantUpload=false sends $parts part(s) and confirms before createFile',
        () async {
          const block = 8 * 1024 * 1024;
          api.init = {'InstantUpload': false};
          api.confirm = 'objects/abc.txt';
          api.parts = parts;
          if (parts == 2) {
            final data = Uint8List(block + 3)..last = 1;
            await file.writeAsBytes(data);
            api.size = data.length;
            item.size = data.length;
            api.hash = md5.convert(data).toString();
          }
          final checkpoint = <String, dynamic>{};
          expect(await upload(checkpoint), largeId);
          expect(storage.lengths, [if (parts == 2) block, 3]);
          expect(checkpoint['uploadedParts'], parts);
          expect(api.calls, [
            's3/multipart/init/presign/get',
            'POST /init',
            's3/multipart/part/presign/get',
            'PUT /1',
            if (parts == 2) 'PUT /2',
            's3/multipart/complete',
            'POST /merge',
            's3/tvm/complete',
            'net-disk/createFile',
          ]);
        },
      );
    }
    test(
      'Missing or malformed InstantUpload cannot authorize createFile',
      () async {
        for (final init in <Json>[
          {},
          {'InstantUpload': 'true'},
          {'InstantUpload': 1},
        ]) {
          api.init = init;
          await expectLater(upload({}), throwsA(isA<Issue>()));
        }
        expect(api.calls, everyElement('s3/multipart/init/presign/get'));
      },
    );
    test('Failed S3 merge blocks confirmation and createFile', () async {
      api.init = {'InstantUpload': false};
      storage.failMerge = true;
      final checkpoint = <String, dynamic>{};
      await expectLater(upload(checkpoint), throwsA(isA<Issue>()));
      expect(checkpoint, isEmpty);
      expect(api.calls.last, 'POST /merge');
      expect(api.calls, isNot(contains('net-disk/createFile')));
    });
    test(
      'A merged upload retries confirmation without another init or PUT',
      () async {
        api.init = {'InstantUpload': false};
        final checkpoint = <String, dynamic>{};
        await expectLater(upload(checkpoint), throwsA(isA<Issue>()));
        expect(api.calls.last, 's3/tvm/complete');
        expect(checkpoint['confirmed'], false);
        api.calls.clear();
        api.confirm = 'objects/abc.txt';
        expect(await upload(checkpoint), largeId);
        expect(api.calls, ['s3/tvm/complete', 'net-disk/createFile']);
        expect(checkpoint['uploadedParts'], 1);
      },
    );
    test(
      'Completed transfers preserve the upload method, including unknown history',
      () {
        for (final parts in <int?>[null, 0, 1, 2]) {
          final job = Transfer(item, true, 17)
            ..state = 'complete'
            ..uploadedParts = parts;
          final saved = job.stored();
          if (parts == null)
            expect(saved.containsKey('uploadedParts'), isFalse);
          expect(Transfer.restore(saved).uploadedParts, parts);
        }
      },
    );
    test(
      'A merged object needs a matching confirmation before it can be filed',
      () async {
        final checkpoint = <String, dynamic>{
          'md5': '900150983cd24fb0d6963f7d28e17f72',
          'sessionId': 'reuse',
          'fileKey': 'objects/abc.txt',
          'confirmed': false,
        };
        for (final result in [null, '', 'objects/wrong']) {
          api.confirm = result;
          await expectLater(upload(checkpoint), throwsA(isA<Issue>()));
          expect(checkpoint['confirmed'], false);
          expect(api.calls, isNot(contains('net-disk/createFile')));
        }
        api.confirm = 'objects/abc.txt';
        expect(await upload(checkpoint), largeId);
        expect(checkpoint['confirmed'], true);
        expect(api.calls.last, 'net-disk/createFile');
      },
    );
    test(
      'A session cannot be published as a file without a valid matching node',
      () async {
        for (final fields in <Json>[
          {'exist': false},
          {'ecloudId': null},
          {'ecloudId': 0},
          {'parentId': 2},
          {'fileSize': 4},
        ]) {
          api.overrides = fields;
          await expectLater(upload({}), throwsA(isA<Issue>()));
        }
      },
    );
    test(
      'A canceled upload waiting to register does not send createFile',
      () async {
        await expectLater(
          worker.upload(
            item,
            file,
            17,
            checkpoint: {},
            persist: () async {},
            preflight: () async {},
            serialize: (submit) {
              worker.stop();
              return submit();
            },
          ),
          throwsA(same(Issue.cancelled)),
        );
        expect(api.calls, ['s3/multipart/init/presign/get']);
      },
    );
  });
  test(
    'Signed parts must be complete, unique, secure and sorted numerically',
    () {
      final raw = [
        for (var n = 12; n > 0; n--)
          {'partNumber': '$n', 'url': 'https://storage.invalid/$n'},
      ];
      expect(
        MultipartUpload.signedParts(raw, 12),
        raw.reversed.map((part) => part['url']),
      );
      for (final list in [
        raw.skip(1).toList(),
        [...raw, raw.first],
        [
          {'partNumber': '1', 'url': 'http://storage.invalid/1'},
        ],
      ]) {
        expect(
          () => MultipartUpload.signedParts(list, list.length == 1 ? 1 : 12),
          throwsA(isA<Issue>()),
        );
      }
      expect(() => MultipartUpload.partSize(0), throwsA(isA<Issue>()));
    },
  );
  test('ETags survive XML encoding and a 200 Error document is rejected', () {
    const tags = ['"abc&d"', '"ef"'];
    final root = MultipartUpload.xmlResult(
      MultipartUpload.completionXml(tags),
      'CompleteMultipartUpload',
    );
    expect(root.findAllElements('PartNumber').map((e) => e.innerText), [
      '1',
      '2',
    ]);
    expect(root.findAllElements('ETag').map((e) => e.innerText), tags);
    expect(
      () => MultipartUpload.xmlResult(
        '<Error/>',
        'CompleteMultipartUploadResult',
      ),
      throwsA(isA<Issue>()),
    );
  });
  test(
    'Shares preserve first selection, same folder, tree locks and limits',
    () {
      final first = node(largeId),
          second = node(5, folder: true),
          child = node(6, parent: 5);
      final tree = {largeId: first, 5: second, 6: child};
      expect(LinkShelf.selection([second, first, second], tree, {}), [
        5,
        largeId,
      ]);
      expect(
        () => LinkShelf.selection([first, child], tree, {}),
        throwsA(isA<Issue>()),
      );
      expect(
        () => LinkShelf.selection([second], tree, {6}),
        throwsA(isA<Issue>()),
      );
      final deep = {
        for (var i = 1; i <= 65; i++) i: node(i, parent: i - 1, folder: true),
      };
      expect(
        () => LinkShelf.selection([deep[1]!], deep, {}),
        throwsA(isA<Issue>()),
      );
      final wide = {for (var i = 1; i <= 101; i++) i: node(i)};
      expect(
        () => LinkShelf.selection(wide.values.toList(), wide, {}),
        throwsA(isA<Issue>()),
      );
    },
  );
  test('Nested share navigation and save use their respective codes', () {
    final entry = Entry.read({
      'name': 'Subfolder',
      'isFolder': true,
      'landingPage': 'open-here',
      'flow_virtual_net_disk': 'save-here',
      'shortLink': 'channel',
    });
    expect(entry.source, 'open-here');
    expect(entry.virtual, 'save-here');
  });
  test(
    'Legacy transfer manifest keeps the original timestamp but never restarts silently',
    () {
      final job = Transfer.restore({
        'id': 'legacy',
        'item': {
          'name': 'file',
          'id': 'device:file',
          'local': 'Local/file',
          'date': 0,
          'size': 10,
        },
        'uploading': true,
        'target': 0,
        'state': 'running',
        'transferred': 4,
      });
      expect(job.item.date!.toUtc(), DateTime.utc(2001));
      expect(job.state, 'stopped');
      expect(Transfer.restore(job.stored()).done, 4);
    },
  );
}

// The fixture terminates at Flutter's channel boundary and never contacts Ecloud.
void shareContract() {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  test(
    'Owner history, creation and partial revocation use separate identifiers',
    () async {
      final profile = <String, dynamic>{
        'session': 'login',
        'user': 'u',
        'package': 'test.package',
        'member': false,
        'online': true,
        'capacity': 50,
        'maxLinks': 3,
      };
      final desk = Desk(profile, (_) {})..workspaceReady = true;
      final deleted = <String>[];
      final pages = <String>[];
      final first = node(largeId), second = node(2);
      addTearDown(() {
        messenger.setMockMethodCallHandler(channel, null);
        desk.dispose();
      });
      messenger.setMockMethodCallHandler(channel, (call) async {
        final args = mapOf(call.arguments);
        if (call.method == 'refresh') return profile;
        if (call.method == 'save') return null;
        expect(call.method, 'request');
        final query = mapOf(args['query']);
        switch (args['route']) {
          case 'advertisement/page':
            expect(args['method'], 'GET');
            expect(query['type'], '6');
            expect(query.containsKey('userId'), false);
            pages.add(query['pageNo']);
            return {
              'list': query['pageNo'] == '1'
                  ? [
                      {
                        'id': '3149',
                        'type': 6,
                        'sourceType': 5,
                        'status': 1,
                        'externalLinks': 'one',
                      },
                      {
                        'id': 'ignored',
                        'type': 6,
                        'sourceType': 4,
                        'status': 1,
                      },
                    ]
                  : [
                      {
                        'id': '3150',
                        'type': 6,
                        'sourceType': 5,
                        'status': 1,
                        'expireTime': 1000,
                        'externalLinks': 'two',
                      },
                    ],
              'total': '3',
            };
          case 'resource/tree/page':
            return {
              'list': [
                for (final item in [first, second])
                  {
                    'id': item.node.toString(),
                    'parentId': 0,
                    'fileSize': 3,
                    'isFolder': false,
                    'name': item.name,
                  },
              ],
              'total': 2,
            };
          case 'resource/share':
            expect(args['method'], 'POST');
            expect(args['body'], {
              'ecloudIds': [2, largeId],
              'packageName': 'test.package',
            });
            return 'https://share.invalid/s/new';
          case 'advertisement/delete':
            expect(args['method'], 'DELETE');
            deleted.add(query['id']);
            return query['id'] == '3149';
          default:
            fail('Unexpected request');
        }
      });
      final shelf = desk.sharing;
      expect(
        await shelf.publish([second, first, second]),
        'https://share.invalid/s/new',
      );
      expect(pages, ['1', '2']);
      expect(shelf.history.length, 2);
      expect(shelf.active, 1);
      expect(shelf.history.first.url, isNull);
      expect(shelf.urls['new'], 'https://share.invalid/s/new');
      profile['maxLinks'] = 1;
      await expectLater(shelf.publish([first]), throwsA(isA<Issue>()));
      expect(shelf.uncertain, isFalse);
      await expectLater(shelf.revoke({'3149', '3150'}), throwsA(isA<Issue>()));
      expect(deleted, ['3149', '3150']);
      expect(shelf.history.single.id, '3150');
    },
  );
}

void driveContract() {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Desk desk;
  void setUpDrive() {
    desk = Desk({
      'session': 'current',
      'user': 'u',
      'package': 'stow.test',
      'member': false,
      'online': true,
      'capacity': 12,
    }, (_) {})..workspaceReady = true;
    addTearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      desk.dispose();
    });
  }

  test('Download resolves a real original before using a preview URL', () async {
    setUpDrive();
    final video = Entry.read({
      'id': 8,
      'parentId': 0,
      'name': 'Clip',
      'fileSize': 3,
      'isFolder': false,
      'externalLinks': 'clip',
      'previewUrl': 'https://storage.invalid/preview',
      'm3u8Url': 'https://storage.invalid/stream',
    }, cloud: true);
    desk.inventory = {8: video};
    desk.storage = Storage(desk.inventory, 12);
    desk.verified = true;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.arguments['route'], 'land-page/info_by_links');
      return {
        'name': 'Clip',
        'isFolder': false,
        'landingPage': 'clip',
        'originUrl': 'https://storage.invalid/original',
      };
    });
    final result = await desk.media(video, downloading: true);
    expect(result.file, 'https://storage.invalid/original');
    expect(result.stream, 'https://storage.invalid/stream');
  });

  for (final valid in [true, false]) {
    test('Only a successful retry replaces an offline video (success=$valid)', () async {
      setUpDrive();
      final root = await Directory.systemTemp.createTemp('stow-retry-');
      addTearDown(() => root.delete(recursive: true));
      desk.profile['root'] = root.path;
      final old = Entry(
        id: 'offline:cloud:8',
        name: 'Renamed',
        local: 'Offline/00000000-0000-0000-0000-000000000001/document.mp4',
      );
      desk.transfers.offline.add(old);
      final previous = desk.localFile(old);
      await previous.parent.create(recursive: true);
      await previous.writeAsString('old');
      var persistedNew = false;
      final removed = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        final args = mapOf(call.arguments);
        switch (call.method) {
          case 'refresh':
            return desk.profile;
          case 'request':
            if (args['route'] == 'land-page/info_by_links_list') return [];
            expect(args['route'], 'resource/tree/page');
            return {
              'total': 1,
              'list': [
                {
                  'id': 8, 'parentId': 0, 'isFolder': false, 'fileSize': 3,
                  'name': 'Renamed', 'fileUrl': 'https://storage.invalid/original',
                },
              ],
            };
          case 'save':
            if (args['manifest'] != null) {
              final entries = jsonDecode(args['manifest'])['offline'] as List;
              persistedNew = entries.single['local'] != old.local;
            }
            return null;
          case 'download':
            expect(args['video'], isTrue);
            if (!valid) throw const Issue('Unavailable');
            return {'local': 'Offline/${args['job']}/document.mp4', 'size': 3};
          case 'remove':
            expect(persistedNew, isTrue);
            removed.add(args['local'] as String);
            return null;
          default:
            fail('Unexpected request: ${call.method}');
        }
      });
      final finished = Completer<void>();
      desk.addListener(() {
        if (desk.transfers.current == null &&
            desk.transfers.jobs.isNotEmpty &&
            desk.transfers.pending == 0 &&
            !finished.isCompleted) {
          finished.complete();
        }
      });
      final retry = desk.transfers.replaceDownload(old);
      if (valid) {
        expect((await retry).id, old.id);
      } else {
        await expectLater(retry, throwsA(isA<Issue>()));
      }
      await finished.future;
      expect(removed, valid ? [old.local] : isEmpty);
      expect(desk.transfers.offline.single.local == old.local, !valid);
    });
  }

  for (final replaced in [false, true]) {
    test(
      'Offline copy checks the uploaded original again (replaced=$replaced)',
      () async {
        setUpDrive();
        final root = await Directory.systemTemp.createTemp('stow-offline-');
        addTearDown(() => root.delete(recursive: true));
        desk.profile['root'] = root.path;
        final original = Entry(
          id: 'device:clip.mp4',
          name: 'clip.mp4',
          local: 'Local/clip.mp4',
          size: 3,
          token: 'original',
        );
        final source = desk.localFile(original);
        await source.parent.create();
        await source.writeAsString(replaced ? 'xyz' : 'abc');
        desk.devices = [original];
        desk.transfers.jobs.add(
          Transfer(original, true, 0)
            ..state = 'complete'
            ..ecloudId = 8,
        );
        messenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'save') return null;
          if (call.method == 'local') {
            return [
              {...original.stored(), if (replaced) 'token': 'replacement'},
            ];
          }
          expect(call.method, 'request');
          expect(call.arguments['route'], 'resource/tree/page');
          return {
            'total': 1,
            'list': [
              {'id': 8, 'parentId': 0, 'name': 'clip.mp4', 'isFolder': false},
            ],
          };
        });
        await desk.reload();
        final result = desk.transfers.cached(desk.inventory[8]!);
        if (replaced) {
          await expectLater(result, throwsA(isA<Issue>()));
          expect(desk.transfers.offline, isEmpty);
        } else {
          final copy = await result;
          expect(copy.offline, isTrue);
          expect(copy.size, 3);
          await source.delete();
          expect(await desk.localFile(copy).readAsString(), 'abc');
        }
      },
    );
  }

  test(
    'New personal folders use the actual parent and survive a stale read',
    () async {
      setUpDrive();
      final posts = <Json>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        final args = mapOf(call.arguments);
        if (args['route'] == 'resource/tree/page') {
          return {'list': [], 'total': 0};
        }
        expect(args['route'], 'resource/folder');
        expect(args['method'], 'POST');
        final body = mapOf(args['body']);
        posts.add(body);
        return {
          ...body,
          'id': posts.length == 1 ? '$largeId' : 22,
          'isFolder': true,
          'flowNetDiskId': null,
          'externalLinks': null,
          'fileSize': null,
          'customName': null,
          'childrenSyncStatus': 2,
        };
      });
      await desk.reload();
      await desk.change('folder', title: '  ROOT  ');
      expect(desk.inventory[largeId]!.name, 'ROOT');
      await desk.reload();
      expect(desk.inventory[largeId]!.personal, isTrue);
      await desk.change('folder', title: '录屏', parent: largeId);
      expect(posts, [
        {'name': 'ROOT', 'parentId': 0},
        {'name': '录屏', 'parentId': largeId},
      ]);
      expect(desk.path(22), 'My drive / ROOT / 录屏');
      expect(desk.storage.available, 12);
      expect(desk.verified, isTrue);
    },
  );

  test(
    'An incomplete folder reply is checked by ID without a second write',
    () async {
      setUpDrive();
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        final args = mapOf(call.arguments);
        calls.add(requiredText(args['route']));
        if (args['route'] == 'resource/folder') return {'id': '52'};
        expect(args['query']['parentId'], '0');
        return {
          'list': [
            for (final id in [51, 52])
              {'id': id, 'name': 'Videos', 'parentId': 0, 'isFolder': true},
          ],
          'total': 2,
        };
      });
      await desk.change('folder', title: 'Videos');
      expect(calls, ['resource/folder', 'resource/tree/page']);
      expect(desk.inventory.keys, [52]);
    },
  );

  test('A file or a different parent cannot confirm folder creation', () async {
    setUpDrive();
    for (final bad in [
      {'isFolder': false, 'parentId': 0},
      {'isFolder': true, 'parentId': 99},
    ]) {
      messenger.setMockMethodCallHandler(channel, (call) async {
        return {'id': 7, 'name': 'Videos', ...bad};
      });
      await expectLater(
        desk.change('folder', title: 'Videos'),
        throwsA(isA<Issue>()),
      );
      expect(desk.inventory, isEmpty);
    }
  });

  test(
    'A batch reserves queued uploads once and respects the per-file cap',
    () {
      setUpDrive();
      desk.profile.addAll({'maxBytes': 10, 'rate': 37500});
      desk.storage = Storage({}, 12);
      Entry video(String name, int size) => Entry(
        id: 'device:$name',
        name: name,
        local: 'Local/$name',
        size: size,
      );
      final queued = video('first.mp4', 7);
      final next = video('second.mp4', 6);
      desk.transfers.jobs.add(Transfer(queued, true, 0));
      final plan = desk.transfers.uploadPlan([queued, next, next], 0);
      expect(plan.fresh, [next]);
      expect(plan.queuedBytes, 7);
      expect(plan.total, 13);
      expect(plan.available, 12);
      expect(
        () => desk.transfers.uploadPlan([video('large.mp4', 11)], 0),
        throwsA(isA<UploadRestriction>()),
      );
    },
  );

  test(
    'A fresh recording reaches S3 after a reward and a prior instant upload with no tree size',
    () async {
      setUpDrive();
      final root = await Directory.systemTemp.createTemp('stow-recording-');
      addTearDown(() => root.delete(recursive: true));
      const block = 8 * 1024 * 1024;
      final data = Uint8List(11600000)
        ..[block - 1] = 42
        ..[block] = 73
        ..last = 1;
      final api = UploadApi()
        ..fileName = 'ScreenRecording.mp4'
        ..size = data.length
        ..hash = md5.convert(data).toString()
        ..parts = 2
        ..init = {'InstantUpload': false}
        ..confirm = 'objects/abc.txt';
      final storage = _Storage(api);
      final recording = Entry(
        id: 'device:video',
        name: api.fileName,
        local: 'Local/${api.fileName}',
        size: api.size,
      );
      desk.profile.addAll({
        'root': root.path,
        'maxBytes': api.size,
        'rate': 100000000,
      });
      final file = desk.localFile(recording);
      await file.parent.create();
      await file.writeAsBytes(data);
      desk.devices = [recording];
      desk.transfers.jobs.add(
        Transfer(Entry(id: 'device:old', name: 'old.mp4', size: 9), true, 0)
          ..ecloudId = 1
          ..uploadedParts = 0
          ..state = 'complete',
      );
      final inventory = <Json>[
        {'id': 1, 'parentId': 0, 'name': 'old.mp4', 'isFolder': false},
        {'id': 17, 'parentId': 0, 'name': 'Recordings', 'isFolder': true},
      ];
      var refreshes = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'save') return null;
        if (call.method == 'reward') {
          return {...desk.profile, 'capacity': api.size + 9};
        }
        if (call.method == 'refresh') {
          return {...desk.profile, 'member': ++refreshes == 1 ? null : false};
        }
        final args = mapOf(call.arguments);
        final route = requiredText(args['route']);
        if (route == 'resource/tree/page') {
          return {'list': inventory, 'total': inventory.length};
        }
        final result = await api.request(
          route,
          method: args['method'],
          query: Map<String, String>.from(args['query']),
          body: args['body'],
        );
        if (route == 'net-disk/createFile') {
          inventory.add({
            'id': largeId.toString(),
            'parentId': 17,
            'name': api.fileName,
            'isFolder': false,
          });
        }
        return result;
      });
      final finished = Completer<void>();
      desk.addListener(() {
        final queue = desk.transfers;
        if (!finished.isCompleted &&
            queue.jobs.length == 2 &&
            queue.current == null &&
            !queue.jobs.last.pending) {
          finished.complete();
        }
      });
      await HttpOverrides.runZoned(() async {
        await expectLater(
          desk.transfers.upload([recording], 17),
          throwsA(Issue.space),
        );
        expect(refreshes, 2);
        expect(api.calls, isEmpty);
        expect(desk.transfers.jobs, hasLength(1));
        await desk.account('reward');
        await desk.transfers.upload([recording], 17);
        await finished.future.timeout(const Duration(seconds: 10));
      }, createHttpClient: (_) => storage);
      final job = desk.transfers.jobs.last;
      expect(job.state, 'complete', reason: job.reason);
      expect(job.target, 17);
      expect(job.uploadedParts, 2);
      expect(storage.lengths, [block, api.size - block]);
      expect(md5.convert(storage.uploaded.takeBytes()).toString(), api.hash);
      expect(
        api.calls.where((s) => s.endsWith('init/presign/get')),
        hasLength(1),
      );
      expect(api.calls.where((s) => s == 'net-disk/createFile'), hasLength(1));
      expect(desk.storage.available, 0);
    },
  );

  for (final missing in ['member', 'capacity']) {
    test('Unknown $missing stops before init after one extra read', () async {
      setUpDrive();
      var reads = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'refresh');
        reads++;
        return {...desk.profile, missing: null};
      });
      final file = Entry(
        id: 'device:clip.mp4',
        name: 'clip.mp4',
        local: 'Local/clip.mp4',
        size: 3,
      );
      await expectLater(
        desk.transfers.upload([file], 0),
        throwsA(
          missing == 'member' ? UploadCheck.account : UploadCheck.capacity,
        ),
      );
      expect(reads, 2);
      expect(desk.transfers.jobs, isEmpty);
    });
  }

  test(
    'Repeated saves count separately and conflicting sizes stay unknown',
    () async {
      setUpDrive();
      Json item(int id, int? size) => {
        'id': id,
        'parentId': 0,
        'name': 'video.mp4',
        'isFolder': false,
        'flowNetDiskId': '42',
        'fileSize': size,
      };
      final inventory = [item(1, 4), item(2, null)];
      messenger.setMockMethodCallHandler(channel, (call) async {
        return {'total': inventory.length, 'list': inventory};
      });
      await desk.reload();
      expect(desk.storage.used, 8);
      inventory.addAll([item(3, 2), item(4, null)]);
      await desk.reload();
      expect(desk.inventory[4]!.size, isNull);
      expect(desk.storage.available, isNull);
    },
  );

  test('Search and pagination preserve the entire pasted text', () async {
    setUpDrive();
    const pasted = '  https://share.invalid/AbC?x=a+b&y=%2F#top  ';
    final queries = <Json>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      final args = mapOf(call.arguments);
      expect(args['route'], 'search-check');
      queries.add(mapOf(args['query']));
      return {
        'list': [
          {'name': 'Clip', 'shortLink': 'clip', 'videoType': 1},
        ],
        'hasMore': queries.length == 1,
        'nextCursor': 'page2',
        'feedId': 'feed',
      };
    });
    final page = await desk.api.search(pasted);
    await desk.api.search(pasted, cursor: page.cursor, feed: page.feed);
    expect(queries.map((row) => row['query']), [pasted, pasted]);
    expect(queries.last['cursor'], 'page2');
    expect(queries.last['feedId'], 'feed');
    expect(queries.any((row) => row.containsKey('input')), false);
  });
  test(
    'Root cover lookup uses aliases and ignores expired or unrelated rows',
    () async {
      setUpDrive();
      const cover = 'https://media.invalid/clip?token=one%2Btwo';
      messenger.setMockMethodCallHandler(channel, (call) async {
        final args = mapOf(call.arguments);
        if (args['route'] == 'resource/tree/page') {
          return {
            'total': 1,
            'list': [
              {
                'externalLinks': 'clip',
                'netDiskInfo': {
                  'id': '14',
                  'parentId': 0,
                  'name': 'clip.mp4',
                  'fileSize': 5,
                  'isFolder': false,
                },
              },
            ],
          };
        }
        expect(args['route'], 'land-page/info_by_links_list');
        expect(args['body'], [
          {'externalLinks': 'clip', 'packageName': 'stow.test'},
        ]);
        return [
          null,
          {
            'netDiskInfo': {
              'name': 'clip.mp4',
              'isFolder': false,
              'landingPage': 'clip',
              'coverImage': cover,
            },
          },
          {
            'externalLinks': 'other',
            'isFolder': false,
            'name': 'clip.mp4',
            'coverImage': 'https://media.invalid/wrong',
          },
          {
            'externalLinks': 'clip',
            'isFolder': false,
            'name': 'clip.mp4',
            'advertisementInfo': {'expireTime': 1},
            'coverImage': 'https://media.invalid/expired',
          },
        ];
      });
      await desk.reload();
      expect(desk.videoCover(desk.recent.single), cover);
      expect(desk.recent.single.source, isNull);
    },
  );
  test(
    'A missing detail for A cannot block a separate exact-fit save of B',
    () async {
      setUpDrive();
      final inventory = <Json>[
        {
          'id': 1,
          'parentId': 0,
          'name': 'a.pdf',
          'fileSize': 5,
          'isFolder': false,
          'externalLinks': 'a',
        },
      ];
      final b = Entry.read({
        'name': 'b.pdf',
        'landingPage': 'b',
        'isFolder': false,
      });
      final saved = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'save') return null;
        if (call.method == 'refresh') return desk.profile;
        final args = mapOf(call.arguments);
        switch (args['route']) {
          case 'resource/tree/page':
            return {'total': inventory.length, 'list': inventory};
          case 'land-page/info_by_links':
            return null;
          case 'land-page/info_by_links_list':
            return [];
          case 'resource/bind/preview':
            expect(args['body'], {'externalLinks': 'b'});
            return {'fileCount': 1, 'selectedBytes': 7};
          case 'resource/bind/batch':
            expect(args['body'], {
              'externalLinks': ['b'],
              'parentId': 0,
            });
            inventory.add({
              'id': 2,
              'parentId': 0,
              'name': 'b.pdf',
              'externalLinks': 'b',
              'fileSize': 7,
              'isFolder': false,
            });
            return [inventory.last];
          default:
            fail('Unexpected request');
        }
      });
      await desk.reload();
      await expectLater(desk.media(desk.inventory[1]!), throwsA(isA<Issue>()));
      final quote = await desk.plan([b, b], 0);
      expect(quote.total, 7);
      expect(quote.fits, true);
      var confirmed = 0;
      Future<void> onConfirmed() async {
        confirmed++;
      }

      expect(
        await desk.commit(quote, saved.add, onConfirmed: onConfirmed),
        isTrue,
      );
      expect(confirmed, 1);
      expect(saved, ['b']);
      expect(desk.granted(b).node, 2);
      expect(desk.storage.available, 0);
      // A repeated, already-reconciled selection is not another ad trigger.
      expect(
        await desk.commit(quote, saved.add, onConfirmed: onConfirmed),
        isFalse,
      );
      expect(confirmed, 1);
    },
  );
}
