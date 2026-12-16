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

  @override
  Future<void> persist(Json data) async {}
}

void main() {
  late Desk desk;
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
