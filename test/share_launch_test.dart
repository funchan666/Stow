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
  final confirmations = <int>[];
  final workspace = {'record': {}, 'stars': [], 'links': {}};
  Future<Object?> Function(String)? detail;
  Future<void> start(
    WidgetTester tester, {
    String? initial,
    bool waitingForAd = false,
  }) async {
    final session = {
      ...profile,
      if (waitingForAd) ...{'member': false, 'launchPending': true},
    };
    requests.clear();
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
            if (initial != null) 'link': delivery(1, initial),
          };
        case 'workspace':
          return workspace;
        case 'local':
          return [];
        case 'state':
        case 'start':
        case 'consent':
          return session;
        case 'request':
          if (args['route'] == 'land-page/info_by_links') {
            final code = args['query']['externalLinks'] as String;
            requests.add(code);
            return detail?.call(code);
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
      // Opening animates continuously until the native decision arrives.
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
