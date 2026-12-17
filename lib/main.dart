import 'dart:async';
import 'dart:ui' show FontFeature;
import 'dart:math' as math;
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/cupertino.dart' show CupertinoPageRoute;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'data/models.dart';
import 'data/gateway.dart';
import 'data/desk.dart';

part 'ui/style.dart';
part 'ui/shell.dart';
part 'ui/library.dart';
part 'ui/browser.dart';
part 'ui/incoming.dart';
part 'ui/sharing.dart';
part 'ui/transfers.dart';
part 'ui/account.dart';
part 'ui/safety.dart';
part 'ui/plus.dart';
part 'ui/preview.dart';
part 'ui/review_batch.dart';
part 'ui/changes.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const StowApp());
}

class StowApp extends StatefulWidget {
  const StowApp({super.key});
  @override
  State<StowApp> createState() => _AppState();
}

class _Scope extends InheritedNotifier<Desk> {
  const _Scope(Desk? desk, {required super.child}) : super(notifier: desk);
}

Desk watch(BuildContext context) =>
    context.dependOnInheritedWidgetOfExactType<_Scope>()!.notifier!;
_AppState app(BuildContext context) =>
    context.findAncestorStateOfType<_AppState>()!;
final mediaEvents = StreamController<Json>.broadcast();
final layoutInfo = ValueNotifier<Json>({});

enum _InterstitialTrigger { saved, videoPlay, folderReturn }

class _AppState extends State<StowApp> with WidgetsBindingObserver {
  Json info = {};
  Desk? desk;
  var navigation = GlobalKey<NavigatorState>();
  late _Routes routes;
  bool boot = true, busy = false;
  Desk? prompting;
  Desk? deleting;
  String? notice, toast;
  ({int id, String code})? pending;
  int _lastLink = 0;
  int? _confirmingLink;
  bool _dispatchScheduled = false;
  Timer? _linkRetry;
  Timer? timer;
  Timer? _ratingTimer;
  @override
  void initState() {
    super.initState();
    routes = _Routes(this);
    WidgetsBinding.instance.addObserver(this);
    channel.setMethodCallHandler(event);
    login('restore');
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    channel.setMethodCallHandler(null);
    timer?.cancel();
    _linkRetry?.cancel();
    _ratingTimer?.cancel();
    desk?.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _ratingTimer?.cancel();
    if (state == AppLifecycleState.resumed) dispatch();
    final d = desk;
    if (state != AppLifecycleState.resumed ||
        d == null ||
        !d.online ||
        !d.readyForGuide)
      return;
    d.run(() async {
      await d.account('state');
      if (d.active && d.guide != null) schedulePrompt();
    });
  }

  Future<void> event(MethodCall call) async {
    if (!mounted) return;
    switch (call.method) {
      case 'layout':
        layoutInfo.value = mapOf(call.arguments);
      case 'link':
        receiveLink(call.arguments);
      case 'message':
        message(call.arguments);
      case 'account':
        adopt(mapOf(call.arguments));
      case 'profile':
        desk?.update(mapOf(call.arguments));
      case 'media':
        mediaEvents.add(mapOf(call.arguments));
      case 'progress':
        final row = mapOf(call.arguments);
        if (row['session'] == desk?.api.session)
          desk?.transfers.progress(
            row['job'],
            row['done'],
            count(row['total']),
            phase: 'Downloading',
          );
    }
  }

  void message(String value) {
    if (!mounted) return;
    _ratingTimer?.cancel();
    timer?.cancel();
    setState(() => toast = value);
    timer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => toast = null);
    });
  }

  Future<void> login(String provider) async {
    if (busy) return;
    setState(() {
      busy = true;
      notice = null;
    });
    try {
      final value = await channel.invokeMethod<dynamic>(
        provider == 'restore' ? 'restore' : 'signIn',
        {'provider': provider},
      );
      if (mounted) adopt(mapOf(value));
    } catch (e) {
      notice = explain(e);
    } finally {
      if (mounted)
        setState(() {
          boot = false;
          busy = false;
        });
    }
  }

  Future<void> leave({bool clearActivity = false}) async {
    final old = desk;
    if (old == null || deleting == old) return;
    await old.run(() async {
      final value = await old.api.call('leave', {'clearActivity': clearActivity});
      if (identical(old, desk)) adopt(mapOf(value));
    });
  }

  Future<void> deleteAccount(Desk current) async {
    if (desk != current || !current.online || !current.active || deleting != null) {
      throw Issue.cancelled;
    }
    deleting = current;
    try {
      final result = mapOf(await current.api.call('deleteAccount'));
      if (!mounted || desk != current) return;
      if (result['profile'] != null || result['retry'] != false) {
        throw Issue.invalid;
      }
      final apple = current.profile['provider'] == 'apple';
      adopt(result);
      if (apple) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final c = navigation.currentState?.overlay?.context;
          if (!mounted || desk != null || c == null || !c.mounted) return;
          panel<void>(
            c,
            'Stow account deleted',
            (ctx) => stackOf([
              Text(
                'You’re signed out. To remove the Apple connection too, '
                'open Settings, tap your name, then Sign in with Apple. '
                'If Stow is listed, select it and tap Delete.',
                style: body,
              ),
              primary('Done', () => Navigator.pop(ctx)),
            ]),
          );
        });
      } else {
        message('Your Stow account was deleted.');
      }
    } finally {
      deleting = null;
      if (mounted && desk == current) dispatch();
    }
  }

  void adopt(Json value) {
    _ratingTimer?.cancel();
    info = value;
    notice = text(value['notice']);
    if (value['layout'] != null) layoutInfo.value = fields(value['layout']);
    final previous = desk;
    if (previous != null) {
      previous.dispose();
      toast = null;
    }
    _linkRetry?.cancel();
    _confirmingLink = null;
    _lastLink = 0;
    pending = null;
    final profile = value['profile'];
    final current = profile == null ? null : Desk(mapOf(profile), message);
    setState(() {
      boot = false;
      desk = current;
      if (previous != current) {
        navigation = GlobalKey<NavigatorState>();
        routes = _Routes(this);
      }
    });
    receiveLink(value['link']);
    if (current != null) {
      current.onGuideReady = schedulePrompt;
      current.addListener(dispatch);
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!current.active) return;
        await current.start(onWorkspace: dispatch);
        if (current.active) dispatch();
      });
    }
  }

  void receiveLink(dynamic value) {
    final row = fields(value);
    if (row['session'] != (desk?.api.session ?? '')) return;
    final id = count(row['id']);
    final link = code(row['code']);
    if (link == null || id == null || id <= _lastLink) return;
    _lastLink = id;
    _ratingTimer?.cancel();
    _linkRetry?.cancel();
    pending = (id: id, code: link);
    if (desk == null) setState(() {});
    dispatch();
  }

  // Lifecycle, route and workspace callbacks can occur during a navigator update.
  void dispatch() {
    if (pending == null || _dispatchScheduled || !mounted) return;
    _dispatchScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _dispatchScheduled = false;
      if (mounted) _presentLink();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _presentLink() {
    final link = pending;
    final d = desk;
    final nav = navigation.currentState;
    final top = routes.top;
    if (link == null ||
        _confirmingLink == link.id ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed ||
        d == null ||
        !d.active ||
        !d.online ||
        d == deleting ||
        !d.workspaceReady ||
        d.picking ||
        d.profile['adBusy'] == true ||
        d.profile['plusBusy'] == true ||
        nav == null ||
        nav.userGestureInProgress ||
        top == null ||
        !top.isCurrent)
      return;
    // Only an automatic prompt yields to a newly delivered share.
    // Do not close a user-initiated confirmation or purchase.
    if (top.settings == _automaticVideoPrompt) {
      nav.pop();
      return;
    }
    if (top is! PageRoute) return;
    if (top.animation?.isAnimating == true ||
        top.secondaryAnimation?.isAnimating == true) {
      dispatch();
      return;
    }
    if (top is! _IncomingRoute || top.code != link.code) {
      nav.pushAndRemoveUntil(
        _IncomingRoute(link.code, delivery: link.id),
        (r) => r.isFirst,
      );
      return;
    }
    final page = top.pageKey.currentState;
    if (page == null) {
      dispatch();
      return;
    }
    if (top.delivery != link.id) {
      if (page.busy) return;
      top.delivery = link.id;
      unawaited(page.load(reopening: true));
    }
    unawaited(_confirmLink(d, link.id));
  }

  Future<void> _confirmLink(Desk d, int id) async {
    _confirmingLink = id;
    try {
      final shown = await d.api.call('linkShown', {'id': id});
      if (!mounted || d != desk || pending?.id != id) return;
      if (shown == true) {
        pending = null;
        final top = routes.top;
        if (top is _IncomingRoute && top.delivery == id) {
          top.pageKey.currentState?.offerSingleVideo();
        }
      } else {
        // A native sheet can cover Flutter without a route or lifecycle change.
        _linkRetry?.cancel();
        _linkRetry = Timer(const Duration(milliseconds: 300), dispatch);
      }
    } catch (e) {
      d.report(e);
    } finally {
      if (desk == d && _confirmingLink == id) _confirmingLink = null;
    }
  }

  Future<void> interstitial(
    Desk d,
    ModalRoute<dynamic>? source,
    _InterstitialTrigger trigger,
  ) async {
    void skip(String reason) =>
        debugPrint('Interstitial ${trigger.name} skipped: $reason');
    if (!mounted || desk != d || !d.active || !d.online || d.member != false) {
      skip('account ineligible or not ready');
      return;
    }
    if (d.picking ||
        pending != null ||
        deleting != null ||
        d.profile['plusBusy'] == true ||
        d.profile['adBusy'] == true) {
      skip('another action is active');
      return;
    }
    // Use the route at the point of the tap/pop. The native visibility
    // notification travels separately and may describe the previous page.
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed ||
        source is! PageRoute ||
        !source.isCurrent ||
        source.isFirst ||
        navigation.currentState?.userGestureInProgress != false ||
        (source.settings.name == 'preview') !=
            (trigger == _InterstitialTrigger.videoPlay) ||
        (trigger == _InterstitialTrigger.saved && source is! _IncomingRoute)) {
      skip('source page is not active');
      return;
    }
    _ratingTimer?.cancel();
    try {
      await d.api.call('interstitial', {'trigger': trigger.name});
    } catch (error) {
      // Ad delivery is optional. Never turn a save or playback into an error.
      debugPrint(
        'Interstitial ${trigger.name}: bridge failed (${error.runtimeType})',
      );
    }
  }

  // A brief quiet period on the result screen. Never queue a request for later.
  void scheduleRating(BuildContext source, Desk d) {
    final page = ModalRoute.of(source);
    bool eligible() =>
        mounted &&
        source.mounted &&
        page?.isCurrent == true &&
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
        desk == d &&
        d.active &&
        !busy &&
        !d.opening &&
        !d.launching &&
        !d.picking &&
        d.transfers.pending == 0 &&
        !d.sharing.busy &&
        pending == null &&
        toast == null &&
        deleting == null &&
        prompting == null &&
        d.profile['adBusy'] != true &&
        d.profile['plusBusy'] != true;
    if (!eligible()) return;
    _ratingTimer?.cancel();
    _ratingTimer = Timer(const Duration(seconds: 2), () async {
      if (!eligible()) return;
      try {
        await d.api.call('requestRating');
      } catch (_) {
        // An optional StoreKit prompt must never turn a completed task into an error.
      }
    });
  }

  void schedulePrompt() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) prompt();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  bool canPrompt(Desk d) {
    final nav = navigation.currentState;
    return d.active &&
        d.readyForGuide &&
        d.tab == 0 &&
        d.guide != null &&
        pending == null &&
        prompting != d &&
        deleting != d &&
        !d.picking &&
        d.profile['plusBusy'] != true &&
        d.profile['adBusy'] != true &&
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
        nav != null &&
        !nav.canPop();
  }

  Future<void> prompt() async {
    final d = desk;
    final nav = navigation.currentState;
    if (d == null || nav == null || !canPrompt(d)) return;
    final guide = d.guide!;
    final day = text(d.profile['today'])!;
    prompting = d;
    bool canContinue() =>
        d.active && pending == null && !nav.canPop() && d.member == false;
    try {
      final page = route<bool>(OfferPage(guide), 'offer', full: true);
      final answer = nav.push<bool>(page);
      await WidgetsBinding.instance.endOfFrame;
      if (d.active && page.isCurrent && pending == null) {
        d.guideShownOn = day;
        if (guide == Guide.reminder) {
          await d.run(() => d.patch({'remindDay': day}));
        }
      }
      final plus = await answer;
      if (!d.active || plus == null || pending != null) return;
      if (guide == Guide.welcome) {
        await d.run(() => d.patch({'welcome': true, 'remindDay': day}));
      }
      if (plus && canContinue()) {
        await nav.push(route(const PlusPage(), 'plus'));
      }
    } catch (e) {
      d.report(e);
    } finally {
      if (prompting == d) prompting = null;
      d.changed();
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = desk;
    return MaterialApp(
      navigatorKey: navigation,
      navigatorObservers: [routes],
      title: 'Stow',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.light,
        scaffoldBackgroundColor: page,
        fontFamily: roundedFamily,
        fontFamilyFallback: typeFallbacks,
        colorScheme: const ColorScheme.light(
          primary: primaryBlue,
          onPrimary: paper,
          secondary: accent,
          primaryContainer: actionFill,
          onPrimaryContainer: actionInk,
          secondaryContainer: selectionTint,
          onSecondaryContainer: accent,
          surface: paper,
          onSurface: ink,
          onSurfaceVariant: muted,
          error: risk,
        ),
        textSelectionTheme: const TextSelectionThemeData(
          cursorColor: accent,
          selectionColor: actionFill,
          selectionHandleColor: accent,
        ),
        splashFactory: NoSplash.splashFactory,
      ),
      builder: (context, child) => _Scope(
        d,
        child: DefaultTextStyle(
          style: body,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Listener(
                onPointerDown: (_) => _ratingTimer?.cancel(),
                onPointerMove: (_) => _ratingTimer?.cancel(),
                onPointerSignal: (_) => _ratingTimer?.cancel(),
                child: child!,
              ),
              if (toast != null)
                Positioned(
                  top: MediaQuery.paddingOf(context).top + 10,
                  left: 18,
                  right: 18,
                  child: IgnorePointer(
                    child: Center(
                      child: Semantics(
                        liveRegion: true,
                        child: Container(
                          constraints: const BoxConstraints(maxWidth: 440),
                          decoration: surface(actionFill, 18),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: 14,
                          ),
                          child: Text(
                            toast!,
                            style: strong.copyWith(color: actionInk),
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      home: boot
          ? const Opening()
          : d == null
          ? Welcome(
              busy: busy,
              notice: notice,
              shared: pending != null,
              retry: info['retry'] == true,
            )
          : const Library(),
    );
  }
}

class _Routes extends NavigatorObserver {
  _Routes(this.owner);
  final _AppState owner;
  Route<dynamic>? top;
  @override
  void didStopUserGesture() => owner.dispatch();

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (owner.routes != this || route is! _IncomingRoute) return;
    final d = owner.desk;
    final id = route.delivery;
    if (d == null || id == null || !d.active || owner.pending?.id != id) return;
    owner.pending = null;
    owner._linkRetry?.cancel();
    unawaited(
      d.run(() async {
        await d.api.call('dismissLink', {'id': id});
      }),
    );
  }

  @override
  void didChangeTop(Route<dynamic> topRoute, Route<dynamic>? previousTopRoute) {
    if (owner.routes != this) return;
    owner._ratingTimer?.cancel();
    top = topRoute;
    owner.dispatch();
    final name = topRoute.settings.name;
    final d = owner.desk;
    if (d == null || !d.online || !d.active) return;
    final root = topRoute.isFirst;
    unawaited(
      d.run(() async {
        await d.api.call('visibility', {
          'root': root,
          'covered': name == 'preview' || name == 'offer',
        });
      }),
    );
    if (root) owner.schedulePrompt();
  }
}

CupertinoPageRoute<T> route<T>(
  Widget child,
  String name, {
  bool full = false,
}) => CupertinoPageRoute<T>(
  builder: (_) => child,
  settings: RouteSettings(name: name),
  fullscreenDialog: full,
);
Future<T?> go<T>(BuildContext context, Widget child, [String name = 'page']) =>
    Navigator.of(context).push<T>(route<T>(child, name));
void browse(BuildContext context) {
  final d = watch(context);
  d.selectTab(1);
  Navigator.of(context).popUntil((r) => r.isFirst);
}
