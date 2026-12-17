import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stow/data/gateway.dart';
import 'package:stow/main.dart';

void main() {
  const profile = {
    'session': 'current',
    'user': 'user',
    'package': 'stow',
    'online': true,
    'member': true,
    'capacity': 100,
  };
  Map<String, Object> delivery(int id, String code) => {
    'session': 'current',
    'id': id,
    'code': code,
  };

  final requests = <String>[];
  final searches = <String>[];
  final histories = <List<String>>[];
  final drafts = <Map<String, String>>[];
  Future<Object?> Function(String)? searchReply;
  final confirmations = <int>[];
  final drive = <Map<String, Object>>[];
  final interstitials = <String>[];
  final pickedSources = <String>[];
  final downloads = <String>[];
  final localFiles = <Map<String, Object>>[];
  final createdFolders = <Map<String, Object>>[];
  int? selectedBytes;
  int bindings = 0;
  int rewardRequests = 0;
  bool rewardEarned = false;
  final workspace = {'record': {}, 'stars': [], 'links': {}};
  Future<Object?> Function(String)? detail;
  Future<void> start(
    WidgetTester tester, {
    String? initial,
    bool openedAtSignIn = false,
    List<Map<String, Object>> collections = const [],
    bool waitingForAd = false,
    Future<void>? waitForDrive,
    bool free = false,
    bool rewardAvailable = false,
    List<Map<String, Object>> plans = const [],
    void Function(String)? onPurchase,
    String? purchaseStage,
  }) async {
    final session = {
      ...profile,
      'maxBytes': 200,
      'rate': 37500,
      'rewardAvailable': rewardAvailable,
      'reward': 20,
      'plans': plans,
      if (collections.isNotEmpty)
        'collections': [for (final item in collections) item['landingPage']],
      if (free) 'member': false,
      if (waitingForAd) ...{'member': false, 'launchPending': true},
    };
    drive.clear();
    selectedBytes = null;
    bindings = 0;
    rewardRequests = 0;
    rewardEarned = false;
    interstitials.clear();
    pickedSources.clear();
    downloads.clear();
    localFiles.clear();
    createdFolders.clear();
    requests.clear();
    searches.clear();
    histories.clear();
    drafts.clear();
    searchReply = null;
    confirmations.clear();
    detail = null;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      final args = call.arguments as Map;
      switch (call.method) {
        case 'restore':
          return {
            'profile': session,
            if (initial != null)
              'link': {
                ...delivery(1, initial),
                'openedAtSignIn': openedAtSignIn,
              },
          };
        case 'workspace':
          return workspace;
        case 'composeSupportEmail':
          drafts.add(Map<String, String>.from(args));
          return false;
        case 'save':
          final history = args['record']?['searches'];
          if (history != null) histories.add(List<String>.from(history));
          return null;
        case 'local':
          return localFiles;
        case 'pick':
          pickedSources.add(args['source'] as String);
          return [for (final file in localFiles) file['name']];
        case 'download':
          downloads.add(args['file'] as String);
          return {'local': 'Offline/recording.mp4', 'size': 60};
        case 'interstitial':
          interstitials.add(args['trigger'] as String);
          return null;
        case 'reward':
          rewardRequests++;
          if (rewardEarned) {
            session['capacity'] = 120;
            session['rewardAvailable'] = false;
            session['rewardsExhausted'] = true;
          }
          return session;
        case 'purchase':
          final quote = plans.singleWhere((p) => p['id'] == args['id']);
          expect(args['price'], quote['price']);
          expect(args['period'], quote['period']);
          onPurchase?.call(args['id'] as String);
          if (purchaseStage != null) {
            return {...session, 'plusBusy': true, 'purchaseStage': purchaseStage};
          }
          session['purchaseCompletion'] = 'confirmed';
          return session;
        case 'state':
        case 'start':
        case 'prices':
        case 'refresh':
        case 'consent':
          return session;
        case 'request':
          if (args['route'] == 'search-check') {
            final query = args['query']['query'] as String;
            searches.add(query);
            return searchReply?.call(query);
          }
          if (args['route'] == 'resource/folder') {
            final body = Map<String, Object>.from(args['body']);
            createdFolders.add(body);
            return {...body, 'id': 17, 'isFolder': true, 'fileSize': null};
          }
          if (args['route'] == 'land-page/info_by_links') {
            final code = args['query']['externalLinks'] as String;
            requests.add(code);
            return detail?.call(code);
          }
          if (args['route'] == 'resource/tree/page') {
            if (waitForDrive != null) await waitForDrive;
            return {'list': drive, 'total': drive.length};
          }
          if (args['route'] == 'land-page/info_by_links_list') return collections;
          if (args['route'] == 'resource/bind/preview') {
            return {'fileCount': 1, 'selectedBytes': selectedBytes};
          }
          if (args['route'] == 'resource/bind/batch') {
            bindings++;
            final body = args['body'] as Map;
            drive.add({
              'id': 7,
              'parentId': body['parentId'] as int,
              'externalLinks': body['externalLinks'].single as String,
              'name': 'Notes.txt',
              'isFolder': false,
              'fileSize': selectedBytes!,
            });
            return drive;
          }
          return {'list': [], 'total': 0};
        case 'linkShown':
          confirmations.add(args['id'] as int);
          return true;
        case 'canRateApp':
          return false;
        default:
          return null;
      }
    });
    await tester.pumpWidget(const StowApp());
    if (waitingForAd) {
      await tester.pump();
      await tester.pump();
      return;
    }
    await tester.pumpAndSettle();
  }

  Future<void> open(WidgetTester tester, int id, String code) async {
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(MethodCall('link', delivery(id, code))),
      null,
    );
    await tester.pumpAndSettle();
  }

  const clip = {
    'name': 'Clip',
    'isFolder': false,
    'mimeType': 'video/mp4',
    'landingPage': 'clip',
    'fileSize': 100,
  };

  testWidgets('a suggested collection is identified before and after opening', (tester) async {
    await start(tester, collections: [clip]);
    expect(find.text('Shared collections'), findsOneWidget);
    expect(find.textContaining('Suggested by Stow'), findsOneWidget);
    expect(requests, isEmpty);
    detail = (_) async => clip;
    await tester.tap(find.text('Clip'));
    await tester.pumpAndSettle();
    expect(requests, ['clip']);
    expect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('From a shared collection suggested by Stow.'),
      ),
      findsOneWidget,
    );
    expect(bindings, 0);
    expect(find.byType(Preview), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('A submitted link opens the same share as a scheme and can be replayed from history', (tester) async {
    await start(tester);
    const raw = '  https://share.invalid/other?x=1+2&y=%2F#top  ';
    searchReply = (_) async => {
      'hasMore': false,
      'list': [
        {'name': 'Search hit', 'shortLink': 'clip', 'landingPage': 'other'},
      ],
    };
    detail = (_) async => clip;
    await tester.tap(find.text('Find a share'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), raw);
    await tester.pumpAndSettle();
    expect(histories, isEmpty);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(searches, [raw]);
    expect(requests, ['clip']);
    expect(find.byType(Incoming), findsOneWidget);
    expect(find.text('Save to watch'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('Found using your link or code.'),
      ),
      findsOneWidget,
    );
    expect(confirmations, isEmpty);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    Navigator.pop(tester.element(find.byType(Incoming)));
    await tester.pumpAndSettle();
    expect(histories.single, [raw]);
    expect(find.text('Recent searches'), findsOneWidget);
    await tester.tap(find.text(raw, findRichText: false).last);
    await tester.pumpAndSettle();
    expect(searches, [raw, raw]);
    expect(requests, ['clip', 'clip']);
    expect(histories, hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final (query, hits, expected) in [
    (
      '  https://share.invalid/clip/?from=app#test  ',
      [
        {'shortLink': 'other'},
        {'id': 7},
        {'shortlink': 'share.invalid/clip'},
        {'shortLink': 'clip'},
      ],
      'clip',
    ),
    (
      'share.invalid/album',
      [
        {'shortLink': 'other'},
        {
          'landingPage': 'album',
          'netDiskInfo': {'shortLink': 'clip'},
        },
      ],
      'clip',
    ),
    (
      'stow://open?link=album',
      [
        for (final child in ['a', 'b'])
          {
            'landingPage': child,
            'extraInfo': {'externalLinks': 'album'},
          },
      ],
      'album',
    ),
    (
      'renamed',
      [
        {'name': 'Missing link'},
        {'shortLink': 'clip'},
        {'shortLink': 'other'},
      ],
      'clip',
    ),
  ]) {
    testWidgets('Search opens one matching share for $query', (tester) async {
      await start(tester);
      searchReply = (_) async => {'hasMore': false, 'list': hits};
      detail = (key) async => {
        'name': 'Shared notes.txt',
        'isFolder': false,
        'landingPage': key,
      };
      await tester.tap(find.text('Find a share'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), query);
      await tester.pump();
      await tester.tap(find.text('Search'));
      await tester.pumpAndSettle();
      expect(searches, [query]);
      expect(histories.single, [query]);
      expect(requests, [expected]);
      expect(find.byType(Incoming), findsOneWidget);
      expect(find.text('Shared notes.txt'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('Saving a report hides the share before the user chooses email', (tester) async {
    await start(tester);
    detail = (_) async => {
      'name': 'Notes.txt',
      'landingPage': 'notes',
      'isFolder': false,
      'fileSize': 30,
    };
    await open(tester, 1, 'notes');
    await tester.tap(find.byWidgetPredicate(
      (w) => w is Press && w.label == 'Share safety options',
    ));
    await tester.pumpAndSettle();
    for (final label in ['Report and hide', 'Spam or scam', 'Save report and hide']) {
      await tester.ensureVisible(find.text(label));
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }
    expect(find.text('Report saved'), findsOneWidget);
    expect(find.text('Shares hidden'), findsOneWidget);
    expect(drafts, isEmpty);
    await tester.ensureVisible(find.text('Email report…'));
    await tester.tap(find.text('Email report…'));
    await tester.pumpAndSettle();
    expect(drafts.single.keys, unorderedEquals(['address', 'report']));
    expect(drafts.single['address'], 'LingTippens27@outlook.com');
    expect(drafts.single['report'], contains('Share ID: notes'));
    expect(find.textContaining('Could not open an email app.'), findsOneWidget);
    expect(find.text('Copy email address'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('A hidden search hit never opens an unrelated share', (tester) async {
    await start(tester);
    searchReply = (_) async => {
      'hasMore': false,
      'list': [
        {'shortLink': 'other'},
        {'shortLink': 'clip', 'landingPage': 'hidden'},
      ],
    };
    await tester.tap(find.text('Find a share'));
    await tester.pumpAndSettle();
    final desk = watch(tester.element(find.byType(Lookup)));
    desk.safety.restore([
      {
        'name': 'Hidden share',
        'keys': ['hidden'],
        'date': '2026-01-01T00:00:00Z',
      },
    ]);
    await tester.enterText(find.byType(TextField), 'clip');
    await tester.pump();
    await tester.tap(find.text('Search'));
    await tester.pumpAndSettle();
    expect(requests, isEmpty);
    expect(find.text('Shares hidden'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('An empty result and a late response cannot open a stale share', (tester) async {
    await start(tester);
    final waiting = Completer<Object?>();
    searchReply = (query) async => query == 'old'
        ? await waiting.future
        : {'hasMore': false, 'list': []};
    await tester.tap(find.text('Find a share'));
    await tester.pumpAndSettle();
    for (final value in ['old', 'missing']) {
      await tester.enterText(find.byType(TextField), value);
      await tester.pump();
      await tester.tap(find.text('Search'));
      await tester.pumpAndSettle();
    }
    waiting.complete({
      'hasMore': false,
      'list': [{'shortLink': 'old'}],
    });
    await tester.pumpAndSettle();
    expect(requests, isEmpty);
    expect(histories.last, ['missing', 'old']);
    expect(find.text('No matching share'), findsOneWidget);
    await tester.tap(find.text('Clear'));
    await tester.pumpAndSettle();
    expect(histories.last, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'single video prompts before preview, retries and allows exact-fit free save',
    (tester) async {
      await start(tester, free: true);
      detail = (_) async => clip;
      await open(tester, 1, 'clip');
      expect(confirmations, [1]);
      expect(find.text('Save to watch'), findsOneWidget);
      expect(find.text('See Plus plans'), findsOneWidget);
      expect(find.byType(Preview), findsNothing);
      final save = find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('Save to My drive'),
      );
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(find.text('Recheck space'), findsOneWidget);
      selectedBytes = 100;
      await tester.tap(find.text('Recheck space'));
      await tester.pumpAndSettle();
      expect(find.text('Ready to save'), findsOneWidget);
      expect(
        find.text('You can save these files without a subscription.'),
        findsOneWidget,
      );
      expect(find.text('See Plus plans'), findsOneWidget);
      expect(find.text('Continue and save'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(bindings, 0);
      expect(interstitials, isEmpty);
      expect(find.byType(Preview), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('a new scheme replaces an automatic unsaved-video prompt', (tester) async {
    await start(tester, free: true);
    detail = (_) async => clip;
    await open(tester, 1, 'clip');
    expect(find.text('Save to watch'), findsOneWidget);
    detail = (_) async => {'name': 'Next.txt', 'isFolder': false};
    await open(tester, 2, 'next');
    expect(find.text('Save to watch'), findsNothing);
    expect(find.text('Next.txt'), findsOneWidget);
    expect(confirmations, [1, 2]);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a saved share exposes Download without an upgrade prompt', (
    tester,
  ) async {
    await start(tester, free: true);
    drive.add({...clip, 'id': 3, 'parentId': 0, 'externalLinks': 'clip'});
    detail = (_) async => clip;
    await open(tester, 1, 'clip');
    expect(find.text('Download'), findsOneWidget);
    expect(find.text('Save to watch'), findsNothing);
    expect(interstitials, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'a confirmed save checks one interstitial before leaving the share',
    (tester) async {
      await start(tester, free: true);
      selectedBytes = 30;
      detail = (_) async => {
        'name': 'Notes.txt',
        'landingPage': 'notes',
        'isFolder': false,
        'fileSize': 30,
      };
      await open(tester, 1, 'notes');
      await tester.tap(find.text('Save 1 item'));
      await tester.pumpAndSettle();
      expect(bindings, 0);
      await tester.tap(find.text('Continue and save'));
      await tester.pumpAndSettle();
      expect(bindings, 1);
      expect(interstitials, ['saved']);
      expect(find.text('Download'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('tap checks play once, folder return requires playback', (
    tester,
  ) async {
    await start(tester, free: true);
    drive.add({...clip, 'id': 3, 'parentId': 0, 'externalLinks': 'clip'});
    detail = (_) async => clip;
    await open(tester, 1, 'clip');
    final context = tester.element(find.byType(Incoming));
    final node = watch(context).inventory[3]!;
    for (final played in [false, true]) {
      unawaited(preview(context, node, [node], fromFolder: true));
      await tester.pumpAndSettle();
      if (played)
        tester.widget<Preview>(find.byType(Preview)).onVideoPlayback();
      Navigator.pop(context);
      await tester.pumpAndSettle();
    }
    expect(interstitials, ['videoPlay', 'videoPlay', 'folderReturn']);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  Future<void> openDriveVideo(
    WidgetTester tester, {
    bool free = true,
    bool downloadable = false,
  }) async {
    await start(tester, free: free);
    drive.add({
      'id': 3,
      'parentId': 0,
      'name': 'Recording.mp4',
      'isFolder': false,
      'fileSize': 60,
      if (downloadable) 'fileUrl': 'https://storage.invalid/recording.mp4',
    });
    await tester.tap(find.text('Files'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('My drive'));
    await tester.pumpAndSettle();
    expect(find.byType(Browser), findsOneWidget);
  }

  testWidgets(
    'Returning from Transfers keeps the folder download button in place',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(402, 874);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final previous = layoutInfo.value;
      addTearDown(() => layoutInfo.value = previous);
      await openDriveVideo(tester, downloadable: true);
      final target = find.text('Download');
      final initial = tester.getRect(target);
      final c = tester.element(find.byType(Browser));
      unawaited(go(c, const Transfers()));
      await tester.pumpAndSettle();
      Navigator.pop(tester.element(find.byType(Transfers)));
      await tester.pump();
      layoutInfo.value = {
        'width': 402.0,
        'height': 874.0,
        'left': 0.0,
        'right': 0.0,
        'regions': [],
      };
      await tester.pump(const Duration(milliseconds: 32));
      await tester.pumpAndSettle();
      expect(tester.getRect(target), initial);
      await tester.tapAt(initial.center);
      await tester.pumpAndSettle();
      expect(downloads, hasLength(1));
      expect(interstitials, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('Download in My drive queues a local copy without a share code', (
    tester,
  ) async {
    await openDriveVideo(tester, downloadable: true);
    await tester.tap(find.text('Download'));
    await tester.pumpAndSettle();
    final desk = watch(tester.element(find.byType(Transfers)));
    expect(downloads, ['https://storage.invalid/recording.mp4']);
    expect(desk.transfers.jobs.single.state, 'complete');
    expect(desk.transfers.offline.single.name, 'Recording.mp4');
    expect(requests, isEmpty);
    expect(interstitials, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final free in [true, false]) {
    testWidgets(
      'My drive checks play and return only after playback (free=$free)',
      (tester) async {
        await openDriveVideo(tester, free: free);
        for (final played in [false, true]) {
          await tester.tap(find.text('Recording.mp4'));
          await tester.pumpAndSettle();
          final preview = find.byType(Preview);
          expect(preview, findsOneWidget);
          if (played) tester.widget<Preview>(preview).onVideoPlayback();
          Navigator.pop(tester.element(preview));
          await tester.pumpAndSettle();
        }
        expect(
          interstitials,
          free ? ['videoPlay', 'videoPlay', 'folderReturn'] : isEmpty,
        );
        expect(requests, isEmpty);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets(
    'Add shows the confirmed folder even before the list catches up',
    (tester) async {
      await start(tester);
      unawaited(addFiles(tester.element(find.byType(Library))));
      await tester.pumpAndSettle();
      await tester.tap(find.text('New folder'));
      await tester.pumpAndSettle();
      final field = find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byType(TextField),
      );
      await tester.enterText(field, '  Recordings  ');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Create folder'));
      await tester.pumpAndSettle();
      expect(createdFolders, [
        {'name': 'Recordings', 'parentId': 0},
      ]);
      expect(tester.widget<Browser>(find.byType(Browser)).parent, 0);
      expect(find.text('Recordings'), findsOneWidget);
      expect(find.text('This folder is empty'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('upload offers video pickers and cancel does not queue a job', (
    tester,
  ) async {
    await start(tester);
    final context = tester.element(find.byType(Library));
    for (final title in ['Videos from Photos', 'Videos from Files']) {
      unawaited(pickFiles(context, watch(context), target: 0));
      await tester.pumpAndSettle();
      await tester.tap(find.text(title));
      await tester.pumpAndSettle();
      expect(find.byType(Transfers), findsNothing);
    }
    expect(pickedSources, ['photos', 'videoFiles']);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'an upload keeps its selection across resize, Plus and an insufficient reward',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(375, 667);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await start(tester, free: true, rewardAvailable: true);
      final desk = watch(tester.element(find.byType(Library)));
      localFiles.add({
        'id': 'device:recording',
        'name': 'Recording.mov',
        'local': 'Local/Recording.mov',
        'size': 130,
      });
      Future<void> tap(String label) async {
        final target = find.text(label);
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await tester.tap(find.bySemanticsLabel('Add files or create folder'));
      await tester.pumpAndSettle();
      await tap('Upload videos');
      await tap('Videos from Files');
      await tap('See Plus plans');
      expect(find.byType(PlusPage), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Go back'));
      await tester.pumpAndSettle();
      expect(find.text('130 B required  ·  100 B available'), findsOneWidget);
      tester.view.physicalSize = const Size(667, 375);
      await tester.pumpAndSettle();
      rewardEarned = true;
      await tap('Watch an ad for 20 B');
      expect(find.text('130 B required  ·  120 B available'), findsOneWidget);
      expect(find.textContaining('Daily ad rewards used'), findsOneWidget);
      expect(find.text('Continue and upload'), findsNothing);
      expect(find.text('See Plus plans'), findsOneWidget);
      expect(desk.transfers.jobs, isEmpty);
      await tap('Cancel');
      expect(pickedSources, ['videoFiles']);
      expect(rewardRequests, 1);
      expect(desk.picking, isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'a single upload over the file limit never promises an ad will unlock it',
    (tester) async {
      await start(tester, free: true, rewardAvailable: true);
      final context = tester.element(find.byType(Library));
      final desk = watch(context);
      localFiles.add({
        'id': 'device:movie',
        'name': 'Movie.mov',
        'local': 'Local/Movie.mov',
        'size': 201,
      });
      unawaited(pickFiles(context, desk, target: 0));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Videos from Files'));
      await tester.pumpAndSettle();
      expect(find.text('Upload limit'), findsOneWidget);
      expect(find.text('See Plus plans'), findsOneWidget);
      expect(find.textContaining('Watch an ad'), findsNothing);
      expect(desk.transfers.jobs, isEmpty);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(desk.picking, isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('low space offers Plus and a reward without reimporting', (
    tester,
  ) async {
    await start(tester, free: true, rewardAvailable: true);
    final context = tester.element(find.byType(Library));
    final desk = watch(context);
    localFiles.add({
      'id': 'device:video',
      'name': 'ScreenRecording.mp4',
      'local': 'Local/ScreenRecording.mp4',
      'size': 120,
    });
    unawaited(pickFiles(context, desk, target: 0));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Videos from Photos'));
    await tester.pumpAndSettle();
    expect(find.text('More space needed'), findsOneWidget);
    expect(find.text('120 B required  ·  100 B available'), findsOneWidget);
    expect(find.text('See Plus plans'), findsOneWidget);
    expect(find.text('Continue and upload'), findsNothing);
    await tester.tap(find.text('Watch an ad for 20 B'));
    await tester.pumpAndSettle();
    expect(find.text('More space needed'), findsOneWidget);
    expect(desk.storage.available, 100);
    rewardEarned = true;
    await tester.tap(find.text('Watch an ad for 20 B'));
    await tester.pumpAndSettle();
    expect(rewardRequests, 2);
    expect(find.text('Ready to upload'), findsOneWidget);
    expect(find.text('Continue and upload'), findsOneWidget);
    expect(find.text('Watch an ad for 20 B'), findsNothing);
    expect(desk.transfers.jobs, isEmpty);
    expect(pickedSources, ['photos']);
    drive.add({
      'id': 9,
      'parentId': 0,
      'name': 'Note.txt',
      'fileSize': 1,
      'isFolder': false,
    });
    await tester.tap(find.text('Continue and upload'));
    await tester.pumpAndSettle();
    expect(find.text('120 B required  ·  119 B available'), findsOneWidget);
    expect(find.text('Continue and upload'), findsNothing);
    expect(desk.transfers.jobs, isEmpty);
    expect(pickedSources, ['photos']);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(desk.picking, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a reward can leave a share short of space without binding', (
    tester,
  ) async {
    await start(tester, free: true, rewardAvailable: true);
    selectedBytes = 130;
    detail = (_) async => {
      'name': 'Notes.txt',
      'landingPage': 'notes',
      'isFolder': false,
      'fileSize': 130,
    };
    await open(tester, 1, 'notes');
    await tester.tap(find.text('Save 1 item'));
    await tester.pumpAndSettle();
    rewardEarned = true;
    await tester.tap(find.text('Watch an ad for 20 B'));
    await tester.pumpAndSettle();
    expect(find.text('130 B required  ·  120 B available'), findsOneWidget);
    expect(find.text('See Plus plans'), findsOneWidget);
    expect(find.textContaining('Daily ad rewards used'), findsOneWidget);
    expect(find.text('Watch an ad for 20 B'), findsNothing);
    expect(find.text('Continue and save'), findsNothing);
    expect(bindings, 0);
    expect(interstitials, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('retrying an unknown quota reuses the imported video', (
    tester,
  ) async {
    await start(tester);
    final context = tester.element(find.byType(Library));
    final desk = watch(context);
    localFiles.add({
      'id': 'device:video',
      'name': 'ScreenRecording.mp4',
      'local': 'Local/ScreenRecording.mp4',
      'size': 10,
    });
    drive.add({'id': 7, 'parentId': 0, 'name': 'Other.mp4', 'isFolder': false});
    unawaited(pickFiles(context, desk, target: 0));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Videos from Photos'));
    await tester.pumpAndSettle();
    expect(find.text('Upload couldn’t start'), findsOneWidget);
    expect(find.text('See Plus plans'), findsNothing);
    expect(desk.transfers.jobs, isEmpty);
    drive.single['fileSize'] = 100;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('More space needed'), findsOneWidget);
    expect(find.text('See Plus plans'), findsNothing);
    expect(find.textContaining('Watch an ad'), findsNothing);
    expect(pickedSources, ['photos']);
    expect(desk.devices, hasLength(1));
    expect(desk.transfers.jobs, isEmpty);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(desk.picking, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'a ready workspace stays on Opening until the app open decision',
    (tester) async {
      await start(tester, waitingForAd: true);
      expect(find.byType(Library), findsOneWidget);
      expect(find.byType(Opening), findsOneWidget);
      expect(find.byType(Dock), findsNothing);
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(
          MethodCall('profile', {
            ...profile,
            'member': false,
            'launchPending': false,
          }),
        ),
        null,
      );
      await tester.pumpAndSettle();
      expect(find.byType(Opening), findsNothing);
      expect(find.byType(Dock), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  Future<void> finishLaunch(
    WidgetTester tester, {
    required bool newUser,
    bool shown = false,
  }) async {
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(
        MethodCall('profile', {
          ...profile,
          'today': 'day-a',
          'member': false,
          'newUser': newUser,
          'launchPending': false,
          'launchAdShown': shown,
        }),
      ),
      null,
    );
    await tester.pumpAndSettle();
  }

  for (final newUser in [true, false]) {
    testWidgets(
      'a skipped ad leads to one full-screen guide before drive refresh (new=$newUser)',
      (tester) async {
        final driveReady = Completer<void>();
        await start(tester, waitingForAd: true, waitForDrive: driveReady.future);
        await finishLaunch(tester, newUser: newUser);
        expect(find.byType(OfferPage), findsOneWidget);
        expect(find.text(newUser ? 'Explore Plus' : 'See Plus plans'), findsOneWidget);
        expect(find.byType(PlusPage), findsNothing);
        await tester.tap(find.text(newUser ? 'Continue free' : 'Maybe later'));
        driveReady.complete();
        await tester.pumpAndSettle();
        await finishLaunch(tester, newUser: newUser);
        expect(find.byType(OfferPage), findsNothing);
        expect(find.byType(Dock), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets('closing an app open ad does not stack a guide', (tester) async {
    await start(tester, waitingForAd: true);
    await finishLaunch(tester, newUser: false, shown: true);
    expect(find.byType(OfferPage), findsNothing);
    expect(find.byType(Dock), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Plus checks local prices before accepting an order', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(402, 874);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final orders = <String>[];
    final plans = <Map<String, Object>>[
      {
        'id': 'stow.plus.monthly',
        'name': 'Monthly',
        'usReferencePrice': 'USD 9.99 per month',
      },
      {
        'id': 'stow.plus.yearly',
        'name': 'Annual',
        'usReferencePrice': 'USD 99.99 per year',
      },
    ];
    await start(tester, free: true, plans: plans, onPurchase: orders.add);
    await tester.tap(find.text('Account'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('View plans'));
    await tester.pumpAndSettle();
    expect(find.text('US reference price'), findsNWidgets(2));
    expect(find.text('USD 9.99 per month'), findsOneWidget);
    expect(find.text('USD 99.99 per year'), findsOneWidget);
    expect(find.text('Local price unavailable'), findsNothing);
    expect(find.textContaining('Subscribe for'), findsNothing);
    expect(orders, isEmpty);
    plans.last.addAll({'price': '€89.99', 'period': 'Every year'});
    await tester.tap(find.text('Check local prices'));
    await tester.pumpAndSettle();
    expect(find.text('USD 99.99 per year'), findsNothing);
    expect(orders, isEmpty);
    await tester.tap(find.text('Subscribe for €89.99 every year'));
    await tester.pumpAndSettle();
    expect(orders, ['stow.plus.yearly']);
  });

  testWidgets('Plus unlocks after cancellation and ignores repeated taps', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(402, 874);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final orders = <String>[];
    const plans = [
      {
        'id': 'week',
        'held': true,
        'name': 'Weekly',
        'period': 'Every week',
        'price': '¥15.00',
      },
      {
        'id': 'month',
        'name': 'Monthly',
        'period': 'Every month',
        'price': '¥38.00',
      },
    ];
    await start(
      tester,
      plans: plans,
      onPurchase: orders.add,
      purchaseStage: 'Confirm with Apple…',
    );
    await tester.tap(find.text('Account'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Manage plan'));
    await tester.pumpAndSettle();
    final switchPlan = find.text('Switch for ¥38.00 every month');
    await tester.tap(switchPlan);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm with Apple…'));
    await tester.pumpAndSettle();
    expect(orders, ['month']);
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(const MethodCall('profile', {
        ...profile,
        'plans': plans,
        'plusBusy': false,
        'status': 'Purchase canceled.',
      })),
      null,
    );
    await tester.pumpAndSettle();
    expect(find.text('Purchase canceled.'), findsOneWidget);
    expect(find.text('Confirm with Apple…'), findsNothing);
    await tester.tap(switchPlan);
    await tester.pumpAndSettle();
    expect(orders, ['month', 'month']);
  });

  testWidgets('Plus switches only to a locally priced plan and closes once', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(402, 874);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final orders = <String>[];
    final plans = <Map<String, Object>>[
      {
        'id': 'week',
        'name': 'Weekly',
        'held': true,
        'period': 'Every 7 days',
        'price': '¥15.00',
      },
      {
        'id': 'month',
        'name': 'Monthly',
      },
    ];
    await start(tester, plans: plans, onPurchase: orders.add);
    Future<void> tap(String label) async {
      final target = find.text(label);
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tap('Account');
    await tap('Manage plan');
    expect(find.text('Current'), findsOneWidget);
    expect(find.text('Local price unavailable'), findsOneWidget);
    expect(find.text('Manage subscription'), findsOneWidget);
    await tap('Monthly');
    expect(orders, isEmpty);
    plans.last.addAll({'price': '¥38.00', 'period': 'Every month'});
    await tap('Check local prices');
    expect(find.text('Local price unavailable'), findsNothing);
    await tap('Switch for ¥38.00 every month');
    expect(orders, ['month']);
    expect(find.byType(PlusPage), findsNothing);
    plans.last['next'] = true;
    await tap('Manage plan');
    expect(find.byType(PlusPage), findsOneWidget);
    expect(find.text('Scheduled'), findsOneWidget);
    expect(find.text('Manage subscription'), findsOneWidget);
    expect(orders, ['month']);
  });

  testWidgets(
    'Back from Plus keeps the account card and dock stable during the slide',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(402, 874);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final previous = layoutInfo.value;
      addTearDown(() => layoutInfo.value = previous);
      const layout = {
        'width': 402.0,
        'height': 874.0,
        'left': 16.0,
        'right': 16.0,
        'regions': [],
      };
      layoutInfo.value = layout;
      await start(tester);
      await tester.tap(find.text('Account'));
      await tester.pumpAndSettle();
      final card = find.ancestor(
        of: find.text('Manage plan'),
        matching: find.byType(Press),
      );
      final dock = find.byType(Dock);
      final cardSize = tester.getSize(card);
      final dockSize = tester.getSize(dock);
      await tester.tap(find.text('Manage plan'));
      await tester.pumpAndSettle();
      expect(find.byType(PlusPage), findsOneWidget);
      await tester.tap(
        find.byWidgetPredicate((w) => w is Press && w.label == 'Go back'),
      );
      await tester.pump();
      layoutInfo.value = {...layout, 'left': 56.0};
      for (var frame = 0; frame < 5; frame++) {
        await tester.pump(const Duration(milliseconds: 32));
        expect(tester.getSize(card), cardSize);
        expect(tester.getSize(dock), dockSize);
        expect(find.text('Account'), findsOneWidget);
      }
      await tester.pumpAndSettle();
      expect(find.byType(PlusPage), findsNothing);
      expect(tester.getSize(card).width, lessThan(cardSize.width));
      expect(tester.getSize(dock).width, lessThan(dockSize.width));
      layoutInfo.value = layout;
      await tester.pumpAndSettle();
      expect(tester.getSize(card), cardSize);
      expect(tester.getSize(dock), dockSize);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets('Settings keeps account deletion behind a review page', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await start(tester);
    await tester.tap(find.text('Account'));
    await tester.pumpAndSettle();
    final desk = watch(tester.element(find.byType(Account)));
    expect(find.text('File transfers'), findsOneWidget);
    expect(find.text('Privacy & safety'), findsNothing);
    expect(find.text('Delete account'), findsNothing);
    await tester.ensureVisible(find.text('Settings'));
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('Privacy & safety'), findsOneWidget);
    expect(find.text('Report an ad'), findsOneWidget);
    expect(find.text('Ad privacy options'), findsNothing);
    desk.update({...desk.profile, 'privacy': true});
    await tester.pumpAndSettle();
    expect(find.text('Ad privacy options'), findsOneWidget);
    expect(find.text('Playback speed'), findsOneWidget);
    expect(find.text('Repeat current file'), findsOneWidget);
    expect(find.text('Contact support'), findsOneWidget);
    expect(find.text('LingTippens27@outlook.com'), findsOneWidget);
    expect(find.text('Terms of Use'), findsOneWidget);
    expect(find.text('Privacy Policy'), findsOneWidget);
    await tester.ensureVisible(find.text('Delete account'));
    await tester.tap(find.text('Delete account'));
    await tester.pumpAndSettle();
    expect(find.text('Before you delete'), findsOneWidget);
    final back = find.byWidgetPredicate((w) => w is Press && w.label == 'Go back');
    await tester.tap(back);
    await tester.pumpAndSettle();
    expect(find.text('Privacy & safety'), findsOneWidget);
    await tester.tap(back);
    await tester.pumpAndSettle();
    expect(find.text('Sign out'), findsOneWidget);
    expect(desk.tab, 3);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a shared link takes priority over an eligible guide', (tester) async {
    await start(tester, waitingForAd: true, initial: 'A');
    await finishLaunch(tester, newUser: true);
    expect(find.byType(Incoming), findsOneWidget);
    expect(find.byType(OfferPage), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('the same share shows the current source after sign-in', (tester) async {
    const notice = 'Stow opened this share automatically at sign-in.';
    await start(tester, initial: 'A', openedAtSignIn: true);
    expect(find.text(notice), findsOneWidget);
    await open(tester, 2, 'A');
    expect(find.text(notice), findsNothing);
    expect(find.text('Opened from a shared link.'), findsOneWidget);
    expect(find.byType(Incoming), findsOneWidget);
    expect(requests, ['A', 'A']);
    expect(confirmations, [1, 2]);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('cold open, repeated delivery and reopening after background', (
    tester,
  ) async {
    await start(tester, initial: 'A');
    expect(find.byType(Incoming), findsOneWidget);
    expect(confirmations, [1]);
    await open(tester, 1, 'A');
    expect(requests, ['A']);
    await open(tester, 2, 'A');
    expect(requests, ['A', 'A']);
    Navigator.pop(tester.element(find.byType(Incoming)));
    await tester.pumpAndSettle();
    expect(find.byType(Incoming), findsNothing);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await open(tester, 3, 'A');
    expect(confirmations, [1, 2]);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.byType(Incoming), findsOneWidget);
    expect(confirmations, [1, 2, 3]);
    Navigator.pop(tester.element(find.byType(Incoming)));
    await tester.pumpAndSettle();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.byType(Incoming), findsNothing);
    expect(requests, ['A', 'A', 'A']);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a sheet delays navigation and the last link wins', (
    tester,
  ) async {
    await start(tester);
    final context = tester.element(find.byType(Library));
    unawaited(
      showModalBottomSheet<void>(
        context: context,
        builder: (_) => const Text('Sheet'),
      ),
    );
    await tester.pumpAndSettle();
    await open(tester, 1, 'B');
    await open(tester, 2, 'A');
    expect(requests, isEmpty);
    Navigator.pop(context);
    await tester.pumpAndSettle();
    expect(requests, ['A']);
    expect(confirmations, [2]);
    expect(find.text('This share is no longer available.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a slow response cannot overwrite a later refresh', (
    tester,
  ) async {
    await start(tester);
    final slow = Completer<Object?>();
    detail = (code) async => slow.future;
    await open(tester, 1, 'A');
    detail = (code) async => {'name': 'New.txt', 'isFolder': false};
    await open(tester, 2, 'A');
    slow.complete({'name': 'Old.txt', 'isFolder': false});
    await tester.pumpAndSettle();
    expect(find.text('New.txt'), findsOneWidget);
    expect(find.text('Old.txt'), findsNothing);
    await open(tester, 3, 'B');
    expect(tester.widget<Incoming>(find.byType(Incoming)).linkCode, 'B');
    expect(confirmations, [1, 2, 3]);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
