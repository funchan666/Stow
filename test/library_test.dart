import 'package:flutter_test/flutter_test.dart';
import 'package:stow/data/desk.dart';
import 'package:stow/data/models.dart';

class _LibraryDesk extends Desk {
  _LibraryDesk()
    : super({
        'session': 'test',
        'user': 'local',
        'package': 'stow',
        'online': true,
      }, (_) {});

  Json saved = {};
  bool rejectWrite = false;

  @override
  Future<void> persist(Json data) async {
    if (rejectWrite) throw Issue.space;
    saved.addAll(data);
  }
}

void main() {
  late _LibraryDesk desk;
  late Entry device, cloud;

  Entry photo(String token) => Entry(
    id: 'device:sample.png',
    name: 'sample.png',
    local: 'Local/sample.png',
    size: 25,
    token: token,
  );

  setUp(() {
    device = photo('original');
    cloud = Entry(
      id: 'cloud:17',
      node: 17,
      parent: 0,
      size: 25,
      name: 'sample.png',
    );
    desk = _LibraryDesk()
      ..verified = true
      ..devices = [device]
      ..inventory = {17: cloud};
    desk.storage = Storage(desk.inventory, 100);
  });
  tearDown(() => desk.dispose());

  test('Hidden aliases survive reopening without hiding owned copies', () async {
    final share = Entry.read({
      'name': 'sample.png',
      'shortLink': 'hit',
      'landingPage': 'page',
      'flow_virtual_net_disk': 'save',
    }, hit: true);
    final alias = Entry(id: 'share:page', name: share.name, source: 'page');
    final copy = Entry(id: 'cloud:42', node: 42, name: share.name, source: 'save');
    var changes = 0;
    desk.addListener(() => changes++);
    final saved = await desk.safety.hide(share, reason: 'Spam or scam');
    expect(await desk.safety.hide(alias), isNull);
    expect(changes, 1);
    expect(desk.safety.visible([share, alias, device, copy]), [device, copy]);
    final reopened = _LibraryDesk();
    addTearDown(reopened.dispose);
    expect(reopened.safety.hides(share), isFalse);
    reopened.safety.restore(desk.saved['hiddenShares']);
    expect(reopened.safety.hidesCode('hit'), isTrue);
    expect(reopened.safety.hidesCode('save'), isTrue);
    final report = reopened.safety.items.single;
    expect(report.reason, 'Spam or scam');
    expect(report.reportText, saved?.reportText);
    expect(report.reportText, contains('Name: sample.png'));
    expect(report.reportText, contains('Reason: Spam or scam'));
    expect(report.reportText, endsWith('Share ID: hit'));
    expect(report.reportText, isNot(contains('save')));
    await reopened.safety.restoreItem(report);
    expect(reopened.safety.hides(alias), isFalse);
    expect(reopened.saved['hiddenShares'], isEmpty);
  });

  test('A failed block is never shown as saved', () async {
    final share = Entry(id: 'share:one', name: 'one', source: 'one');
    desk.rejectWrite = true;
    await expectLater(desk.safety.hide(share), throwsA(Issue.space));
    expect(desk.safety.visible([share]), [share]);
    desk.rejectWrite = false;
    await desk.safety.hide(share);
    expect(desk.safety.items.single.reason, isNull);
    expect(desk.safety.items.single.reportText, isNull);
  });

  test('Unreadable blocks pause incoming content without losing files', () async {
    final share = Entry(id: 'share:one', name: 'one', source: 'one');
    desk.safety.restore([{'keys': []}]);
    expect(desk.safety.visible([share, cloud, device]), [cloud, device]);
    expect(desk.safety.hidesCode('one'), isTrue);
    await expectLater(desk.safety.hide(share), throwsA(Issue.invalid));
    expect(desk.saved, isEmpty);
  });

  test('Search history defaults on and respects an explicit opt-out', () async {
    desk.record['searches'] = ['earlier'];
    expect(desk.rememberSearches, isTrue);
    await desk.rememberSearch('draft');
    expect(desk.strings('searches'), ['draft', 'earlier']);
    await desk.setRememberSearches(false);
    await desk.rememberSearch('private');
    expect(desk.strings('searches'), isEmpty);
  });

  test('History keeps submitted links intact, newest first, including long queries', () async {
    const link = '  https://share.invalid/AbC?x=a+b&y=%2F#top  ';
    final long = 'draft ' * 25;
    await Future.wait([
      desk.rememberSearch(link),
      desk.rememberSearch(long),
      desk.rememberSearch('drive.invalid/short'),
      desk.rememberSearch(link),
      desk.rememberSearch('   '),
    ]);
    final expected = [link, 'drive.invalid/short', long];
    expect(desk.strings('searches'), expected);
    expect(desk.saved['record']['searches'], expected);
    await Future.wait([desk.rememberSearch('one'), desk.clearSearches()]);
    expect(desk.strings('searches'), isEmpty);
    for (var i = 0; i < 16; i++) {
      await desk.rememberSearch('query $i');
    }
    expect(desk.strings('searches'), List.generate(15, (i) => 'query ${15 - i}'));
  });

  test('Offline media keeps its player when a cloud name has no extension', () {
    for (final file in ['index.m3u8', 'document.mov', 'document.mp4']) {
      final old = Entry.stored({
        'id': 'offline:cloud:17',
        'name': 'Renamed',
        'local': 'Offline/00000000-0000-0000-0000-000000000001/$file',
      });
      expect(old.video, isTrue);
      expect(Entry.stored(old.stored()).video, isTrue);
    }
    expect(Entry(id: 'cloud:1', name: 'Renamed').video, isFalse);
  });

  test('Photos is free for imported videos and eligible offline copies', () {
    final local = Entry(id: 'v', name: 'v.mov', local: 'Local/v.mov');
    final offline = Entry(
      id: 'offline:cloud:17',
      name: 'v.mov',
      local: 'Offline/folder/v.mov',
    );
    final playlist = Entry(
      id: 'offline:cloud:18',
      name: 'stream.mp4',
      local: 'Offline/folder/index.m3u8',
    );
    desk.profile['member'] = false;
    expect(desk.canSaveToPhotos(offline), isTrue);
    expect(desk.canSaveToPhotos(playlist), isFalse);
    expect(desk.canSaveToPhotos(device), isFalse);
    desk.profile['online'] = false;
    expect(desk.canSaveToPhotos(local), isTrue);
    expect(desk.canSaveToPhotos(offline), isFalse);
  });

  test('A review batch resumes in order and only includes its own decisions', () async {
    final folder = Entry(id: 'folder', name: 'Drafts', folder: true);
    desk.record['proof'] = {
      cloud.id: {'decision': 'Keep'},
      'outside': {'decision': 'Revise'},
    };
    await desk.setReviewBatch([folder, cloud, device, cloud]);
    expect(desk.saved['record']['reviewBatch'], [cloud.id, device.id]);
    final batch = desk.reviewBatch;
    expect(batch.files, [cloud, device]);
    expect(batch.reviewed, 1);
    expect(batch.next, device);
    expect(batch.kept, [cloud]);
    expect(batch.canShare, isTrue);
    desk.storage.locked.add(17);
    expect(desk.reviewBatch.unavailable, 1);
    expect(desk.reviewBatch.canShare, isFalse);
    await desk.setReviewBatch(const []);
    expect(desk.reviewBatch.files, isEmpty);
    expect(desk.proofs.length, 2);
  });

  test('Keep sharing never drops a local or different-folder selection', () async {
    final other = Entry(id: 'cloud:19', name: 'more', node: 19, parent: 5);
    desk.inventory[19] = other;
    desk.record['proof'] = {
      for (final e in [device, cloud, other]) e.id: {'decision': 'Keep'},
    };
    await desk.setReviewBatch([cloud, device]);
    expect(desk.reviewBatch.canShare, isFalse);
    desk.rejectWrite = true;
    await expectLater(desk.setReviewBatch([other]), throwsA(Issue.space));
    expect(desk.batchIds, [cloud.id, device.id]);
    desk.rejectWrite = false;
    await desk.setReviewBatch([cloud, other]);
    expect(desk.reviewBatch.canShare, isFalse);
  });

  test('Change handoff is scoped, ordered and excludes private review notes', () {
    desk.record['proof'] = {
      device.id: {
        'title': 'Film.mov',
        'decision': 'Revise',
        'comment': 'Internal only',
        'changes': encodeChanges([
          (note: 'Trim', seconds: 0, done: false),
          (note: 'Done already', seconds: 43, done: true),
          (note: 'Fade out', seconds: 3612, done: false),
        ]),
      },
      cloud.id: {
        'title': 'Draft.pdf',
        'decision': 'Revise',
        'changes': encodeChanges([(note: 'Fix page 2', seconds: null, done: false)]),
      },
      'legacy': {'title': 'Old', 'decision': 'Keep', 'comment': 'Old note'},
    };
    final file = ChangeList(desk.proofs, ids: [device.id]);
    expect(file.handoff, 'Film.mov\n- [00:00] Trim\n- [01:00:12] Fade out');
    final batch = ChangeList(desk.proofs, ids: [cloud.id, device.id, cloud.id]);
    expect(batch.handoff, 'Draft.pdf\n- Fix page 2\n\n${file.handoff}');
    expect(batch.done.single.change.note, 'Done already');
    expect(ChangeList(desk.proofs, ids: []).total, 0);
    expect(ChangeList(desk.proofs).total, 4);
  });

  test('Change completion is reversible and survives a failed write', () async {
    desk.record['proof'] = {
      device.id: {
        'title': 'Photo',
        'decision': 'Revise',
        'comment': 'Keep private',
        'changes': encodeChanges([(note: 'Crop', seconds: null, done: false)]),
      },
    };
    ChangeList current() => ChangeList(desk.proofs);
    final item = current().open.single;
    desk.rejectWrite = true;
    await expectLater(desk.toggleChange(item), throwsA(Issue.space));
    expect(current().open.single, item);
    desk.rejectWrite = false;
    await desk.toggleChange(item);
    expect(() => current().handoff, throwsA(isA<Issue>()));
    await expectLater(desk.toggleChange(item), throwsA(isA<Issue>()));
    await desk.toggleChange(current().done.single);
    expect(current().open.single, item);
    expect(desk.proof(device.id)['comment'], 'Keep private');
    expect(desk.proof(device.id)['decision'], 'Revise');
  });

  test('Review next wraps and skips duplicates and unsaved shares', () {
    final share = Entry(id: 'share:one', name: 'one', source: 'one');
    final files = [device, cloud, share, cloud];
    expect(desk.reviewProgress(files, 1), (reviewed: 0, total: 2, next: 0));
    desk.record['proof'] = {device.id: {'decision': 'Revise'}};
    expect(desk.reviewProgress(files, 1), (reviewed: 1, total: 2, next: null));
    desk.verified = false;
    expect(desk.reviewProgress(files, 0).total, 1);
  });

  test(
    'Welcome and daily guides are exclusive and wait for a free account',
    () {
      desk.profile.addAll({'today': 'day-a', 'newUser': true});
      expect(desk.guide, isNull);
      desk.profile['member'] = false;
      expect(desk.guide, Guide.welcome);
      desk.record.addAll({'welcome': true, 'remindDay': 'day-a'});
      expect(desk.guide, isNull);
      desk.profile['today'] = 'day-b';
      expect(desk.guide, Guide.reminder);
      desk.profile['member'] = true;
      expect(desk.guide, isNull);
      desk.profile.addAll({'member': false, 'online': false});
      expect(desk.guide, isNull);
    },
  );

  test('Returning accounts never repeat the fallback welcome', () {
    desk.profile.addAll({'today': 'day-b', 'member': false});
    expect(desk.guide, Guide.welcome);
    desk.profile['newUser'] = false;
    expect(desk.guide, Guide.reminder);
    desk.profile.remove('newUser');
    desk.record['remindDay'] = 'day-a';
    expect(desk.guide, Guide.reminder);
    desk.record['remindDay'] = 'day-b';
    expect(desk.guide, isNull);
  });

  test('Only a skipped app open can lead to a guide on the same day', () {
    desk.profile.addAll({
      'today': 'day-a',
      'member': false,
      'newUser': false,
      'launchPending': true,
    });
    expect(desk.guide, isNull);
    desk.profile.addAll({'launchPending': false, 'launchAdShown': true});
    expect(desk.guide, isNull);
    desk.profile['launchAdShown'] = false;
    expect(desk.guide, Guide.reminder);
    desk.guideShownOn = 'day-a';
    expect(desk.guide, isNull);
    desk.profile['today'] = 'day-b';
    expect(desk.guide, Guide.reminder);
  });

  test('Row-level cover hints never grant access to a nested drive file', () {
    final item = Entry.read({
      'externalLinks': 'hint',
      'netDiskInfo': {
        'id': 22,
        'parentId': 0,
        'name': 'clip.mp4',
        'isFolder': false,
      },
    }, cloud: true);
    expect(item.lookup, 'hint');
    expect(item.source, isNull);
    expect(item.virtual, isNull);
    desk.inventory = {22: item};
    expect(
      () =>
          desk.granted(Entry(id: 'share:hint', name: 'clip', virtual: 'hint')),
      throwsA(same(Issue.unsaved)),
    );
  });

  test(
    'A transfer follows its exact cloud cover and keeps a fallback after restart',
    () {
      const first = 'https://media.invalid/a?token=a%2Bb';
      const latest = 'https://media.invalid/b';
      final saved = Entry(
        id: 'offline:cloud:17',
        name: 'clip.mp4',
        local: 'Offline/c/clip.mp4',
        cover: first,
      );
      final copy = Entry.stored(saved.stored());
      expect(copy.cover, first);
      desk.inventory = {
        17: Entry(
          id: 'cloud:17',
          node: 17,
          parent: 0,
          name: 'clip.mp4',
          cover: latest,
        ),
      };
      expect(desk.videoCover(copy), latest);
      desk.profile['online'] = false;
      expect(desk.videoCover(copy), isNull);
    },
  );

  test(
    'An upload without a share code can use its unlocked local original',
    () {
      final movie = Entry(
        id: 'device:clip.mp4',
        name: 'clip.mp4',
        local: 'Local/clip.mp4',
        token: 'original-video',
        size: 25,
      );
      final uploaded = Entry(
        id: 'cloud:18',
        node: 18,
        parent: 0,
        name: 'clip.mp4',
        size: 25,
      );
      desk.devices = [movie];
      desk.inventory = {18: uploaded};
      desk.storage = Storage(desk.inventory, 25);
      desk.transfers.jobs.add(
        Transfer(movie, true, 0)
          ..ecloudId = 18
          ..state = 'complete',
      );
      expect(desk.transfers.localCopy(desk.granted(uploaded)), same(movie));
      desk.storage = Storage(desk.inventory, 24);
      expect(() => desk.granted(uploaded), throwsA(same(Issue.locked)));
      expect(desk.transfers.localCopy(uploaded), isNull);
    },
  );

  test('An upload does not replace the most recently opened file', () async {
    await desk.mark([device], opened: true);
    await desk.mark([cloud]);
    expect(desk.record['lastOpened'], device.starKey);
    expect(desk.recent, [cloud, device]);
  });

  test(
    'Only a completed upload with a matching device identity supplies a thumbnail',
    () async {
      final queue = desk.transfers;
      queue.jobs.add(
        Transfer(device, true, 0)
          ..state = 'complete'
          ..ecloudId = 17,
      );
      expect(queue.localPhoto(cloud), same(device));
      desk.storage = Storage(desk.inventory, 0);
      expect(queue.localPhoto(cloud), isNull);
      desk.storage = Storage(desk.inventory, 100);
      await queue.clear();
      expect(queue.localPhoto(cloud), isNull);
      expect(queue.localPhoto(device), same(device));
    },
  );

  test(
    'A replacement with the same name and size cannot stand in for an upload',
    () {
      desk.devices = [photo('replacement')];
      final queue = desk.transfers;
      queue.jobs.add(
        Transfer(device, true, 0)
          ..state = 'complete'
          ..ecloudId = 17,
      );
      expect(queue.localPhoto(cloud), isNull);
      expect(queue.localPhoto(device), isNull);
    },
  );

  test(
    'Offline thumbnails follow their exact node and leave with the copy',
    () async {
      final copy = Entry(
        id: 'offline:cloud:17',
        name: 'sample.png',
        local: 'Offline/00000000-0000-0000-0000-000000000000/sample.png',
        size: 25,
      );
      final queue = desk.transfers;
      queue.offline.add(copy);
      expect(queue.localPhoto(cloud), same(copy));
      desk.verified = false;
      expect(queue.localPhoto(cloud), isNull);
      desk.verified = true;
      await queue.remove(copy);
      expect(queue.localPhoto(cloud), isNull);
    },
  );
}
