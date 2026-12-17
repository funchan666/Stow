import 'dart:io';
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
        expect(query, {
          'fileName': 'abc.txt',
          'md5': '900150983cd24fb0d6963f7d28e17f72',
          'fileSize': '3',
        });
        return {
          'fileKey': 'objects/abc.txt',
          'sessionId': 'reuse',
          'InstantUpload': true,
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
          'fileName': 'abc.txt',
          'coverFile': false,
        });
        return {
          'ecloudId': largeId.toString(),
          'id': 'flow-id',
          'fileSize': 3,
          'parentId': 17,
          ...overrides,
        };
      default:
        fail('Unexpected route $route');
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  shareContract();
  driveContract();
  group('Upload confirmation', () {
    late UploadApi api;
    late MultipartUpload worker;
    late Directory folder;
    late File file;
    final item = Entry(id: 'device:abc.txt', name: 'abc.txt', size: 3);

    setUp(() async {
      folder = await Directory.systemTemp.createTemp('stow-upload-');
      file = await File('${folder.path}/abc.txt').writeAsString('abc');
      api = UploadApi();
      worker = MultipartUpload(api, () => 0, (_, _) {});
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
        expect(await upload({}), largeId);
        expect(api.calls, [
          's3/multipart/init/presign/get',
          'net-disk/createFile',
        ]);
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
