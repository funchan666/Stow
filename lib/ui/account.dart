part of '../main.dart';

class StoragePanel extends StatefulWidget {
  const StoragePanel({this.compact = false, super.key});
  final bool compact;
  @override
  State<StoragePanel> createState() => _StoragePanelState();
}

class _StoragePanelState extends State<StoragePanel> {
  bool expanded = false, busy = false;
  @override
  Widget build(BuildContext c) {
    final d = watch(c), p = d.profile;
    final used = d.verified ? d.storage.used : null, total = d.capacity;
    final empty = d.verified && d.inventory.isEmpty;
    final summary = empty
        ? 'No files yet'
        : used == null
        ? d.opening
              ? 'Checking…'
              : 'Usage unavailable'
        : bytes(used) + (total == null ? ' used' : ' / ' + bytes(total));
    return group([
      inset(
        Row(
          children: [
            Expanded(
              child: stackOf([
                Text('Cloud storage', style: heading.copyWith(fontSize: 18)),
                Text(summary, style: small),
              ], gap: 4),
            ),
            if (!large(c)) glyph('DriveMark', 30),
          ],
        ),
        0,
        13,
      ),
      if (used != null && total != null && used > 0 && total > 0)
        inset(meter(used / total, 'Space used'), 0, 11),
      Wrap(
        alignment: WrapAlignment.spaceBetween,
        children: [
          link(
            expanded
                ? 'Hide details'
                : widget.compact
                ? 'Plan details'
                : 'Storage details',
            () => setState(() => expanded = !expanded),
            underline: true,
          ),
          link(
            busy ? 'Checking…' : 'Refresh',
            busy
                ? null
                : () async {
                    setState(() => busy = true);
                    await d.run(d.refresh);
                    if (mounted) setState(() => busy = false);
                  },
            underline: true,
          ),
        ],
      ),
      if (expanded)
        inset(
          stackOf([
            if (total != null)
              Text('Total storage  ·  ' + bytes(total), style: strong),
            if (p['base'] != null && p['base'] != total)
              Text('Included storage  ·  ' + bytes(p['base']), style: small),
            if (d.member == false)
              Text(
                'Uploads up to ' +
                    bytes(p['maxBytes']) +
                    ' per file at ' +
                    bytes(p['rate']) +
                    '/s. Up to ' +
                    p['maxLinks'].toString() +
                    ' active shares.',
                style: small,
              ),
            if (total == null)
              Text('Refresh to check your storage plan.', style: small),
          ], gap: 7),
          0,
          12,
        ),
      if (p['rewardAvailable'] == true) ...[
        link(
          'Watch an ad for ' + bytes(p['reward']) + ' until 04:00 UTC',
          () => d.run(() => d.account('reward')),
        ),
        if (widget.compact)
          link('View Plus plans', () => go(c, const PlusPage(), 'plus')),
      ],
    ]);
  }
}

class Account extends StatelessWidget {
  const Account({super.key});
  @override
  Widget build(BuildContext c) {
    final d = watch(c), p = d.profile;
    final state = app(c);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 20, 18, 24),
          children: [
            if (d.online) ...[
              Band(
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 12,
                  runSpacing: 6,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        glyph('AccountTab', 21),
                        space,
                        Flexible(
                          child: Text(switch (p['provider']) {
                            'apple' => 'Signed in with Apple',
                            'google' => 'Signed in with Google',
                            _ => 'Signed in',
                          }, style: strong.copyWith(fontSize: 15)),
                        ),
                      ],
                    ),
                    if (d.member != null)
                      Text(
                        d.member == true ? 'Plus active' : 'Free plan',
                        style: d.member == true ? accentLabel : small,
                      ),
                  ],
                ),
              ),
              gap,
              Band(child: _PlusEntry(member: d.member)),
              gap,
              const StoragePanel(),
            ] else
              Band(
                child: Row(
                  children: [
                    art('FoxRest', width: 76, height: 52),
                    const SizedBox(width: 14),
                    Expanded(
                      child: stackOf([
                        Text('Storage', style: small),
                        Text(
                          'This device',
                          style: heading.copyWith(fontSize: 24),
                        ),
                      ], gap: 2),
                    ),
                  ],
                ),
              ),
            gap,
            group([
              reviewLine(c, d),
              transferLine(c, d),
              line(
                'Settings',
                'List',
                () => go(c, const _AccountSettings(), 'settings'),
                detail: d.online
                    ? 'Privacy, playback and account options'
                    : 'Playback and app information',
              ),
            ], indent: 38),
            const SizedBox(height: 28),
            primary(d.online ? 'Sign out' : 'Back to sign in', () async {
              if (!d.online ||
                  await confirm(
                    c,
                    'Sign out?',
                    'Your files and subscription stay with your account. Active transfers will stop.',
                    'Sign out',
                    danger: false,
                  )) {
                if (d.active) await state.leave();
              }
            }, secondary: d.online),
            gap,
            Text(
              'Stow ${text(state.info['version']) ?? ''}'.trim(),
              textAlign: TextAlign.center,
              style: small.copyWith(fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }
}

class _AccountSettings extends StatelessWidget {
  const _AccountSettings();

  Widget _section(String title, List<Widget> rows, {double indent = 38}) =>
      stackOf([
        inset(Semantics(header: true, child: caption(title)), 6),
        group(rows, indent: indent),
      ], gap: 6);

  @override
  Widget build(BuildContext c) {
    final d = watch(c);
    final speed = (d.record['speed'] as num?)?.toDouble() ?? 1;
    final loop = d.record['loop'] == true;
    final hasWebsite = app(c).info['SITE_URL'] != null;
    return Screen(
      ListView(
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
        children: [
          if (d.online) ...[
            _section('Privacy & ads', [
              line(
                'Privacy & safety',
                'AccountTab',
                () => go(c, const PrivacySafety()),
                detail: 'Hidden shares and search history',
              ),
              line(
                'Report an ad',
                'Edit',
                () => adReport(c, d),
                detail: 'How ads are selected and how to report one',
              ),
              if (d.profile['privacy'] == true)
                line(
                  'Ad privacy options',
                  'SheetMark',
                  () => d.run(() => d.account('privacy')),
                ),
            ]),
            gap,
          ],
          _section('Playback', [
            line(
              'Playback speed',
              null,
              () async {
                final picked = await menu(c, 'Playback speed', [
                  for (final v in [.75, 1, 1.25, 1.5, 2])
                    Choice('$v', '$v×', null, selected: speed == v),
                ]);
                if (picked != null)
                  await d.run(() => d.patch({'speed': double.parse(picked)}));
              },
              end: Text(
                (speed == speed.toInt()
                        ? speed.toInt().toString()
                        : speed.toString()) +
                    '×',
                style: strong.copyWith(color: accent),
              ),
            ),
            line(
              'Repeat current file',
              null,
              () => d.run(() => d.patch({'loop': !loop})),
              end: Semantics(checked: loop, child: dot(loop)),
            ),
          ], indent: 0),
          gap,
          FutureBuilder<bool>(
            future: d.canRateApp,
            builder: (context, snapshot) => _section('About Stow', [
              line(
                'Contact support',
                'Edit',
                () => _contactSupport(c),
                detail: _supportEmail,
              ),
              line(
                'Terms of Use',
                'SheetMark',
                () => go(c, const Policy('TERMS_URL')),
              ),
              line(
                'Privacy Policy',
                'SheetMark',
                () => go(c, const Policy('PRIVACY_URL')),
              ),
              if (hasWebsite)
                line(
                  'Website',
                  'Links',
                  () => go(c, const Policy('SITE_URL')),
                ),
              if (snapshot.data == true)
                line(
                  'Rate Stow',
                  'StarTab',
                  () => d.run(() async {
                    await d.api.call('writeReview');
                  }),
                  detail: 'Write a review on the App Store',
                ),
            ]),
          ),
          if (d.online) ...[
            gap,
            _section('Account', [
              line(
                'Delete account',
                'AccountTab',
                () => go(c, const DeleteAccountPage(), 'deleteAccount'),
                detail: 'Review what will be deleted.',
                danger: true,
              ),
            ]),
          ],
        ],
      ),
      leading: 'Settings',
      featured: true,
      max: 620,
    );
  }
}

class DeleteAccountPage extends StatefulWidget {
  const DeleteAccountPage({super.key});

  @override
  State<DeleteAccountPage> createState() => _DeleteAccountPageState();
}

class _DeleteAccountPageState extends State<DeleteAccountPage> {
  bool deleting = false, managing = false;
  String? problem;

  Future<void> remove(Desk d) async {
    if (deleting || managing || !d.active) return;
    final confirmed = await confirm(
      context,
      'Delete your Stow account?',
      'Your account and cloud files will be deleted. Links you created will '
      'stop working. This can’t be undone. Any App Store subscription must '
      'be canceled separately.',
      'Delete account',
    );
    if (!confirmed || !mounted || !d.active || deleting ||
        ModalRoute.of(context)?.isCurrent != true) return;
    setState(() {
      deleting = true;
      problem = null;
    });
    try {
      await app(context).deleteAccount(d);
    } catch (error) {
      if (!mounted || !d.active) return;
      setState(() {
        deleting = false;
        problem = error is PlatformException && error.code == 'stow'
            ? explain(error)
            : 'Could not confirm deletion. Check your account before trying again.';
      });
    }
  }

  Future<void> manage(Desk d) async {
    if (managing || deleting) return;
    setState(() => managing = true);
    await d.run(() => d.account('manage'));
    if (mounted) setState(() => managing = false);
  }

  @override
  Widget build(BuildContext c) {
    final d = watch(c);
    final busy = deleting || managing;
    return PopScope(
      canPop: !deleting,
      child: Screen(
        ListView(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 24),
          children: [
            illustratedSummary(
              'MoonFolder',
              stackOf([
                Text('Before you delete', style: heading),
                Text(
                  'Deleting your account is permanent. Stow will stop active '
                  'transfers and sign you out.',
                  style: body,
                ),
              ], gap: 6),
            ),
            gap,
            group([
              line(
                'Cloud files',
                'DriveMark',
                busy
                    ? null
                    : () => go(c, const Browser(parent: 0, title: 'My drive')),
                detail: 'Files in My drive will be deleted. '
                    'Download anything you want to keep.',
              ),
              line(
                'Shared links',
                'Links',
                busy ? null : () => go(c, const Shares(), 'shares'),
                detail: 'Links you created will stop working. '
                    'Others may still have copies.',
              ),
              line(
                'Manage subscriptions',
                'SheetMark',
                busy ? null : () => manage(d),
                detail: 'Cancel any App Store subscription separately '
                    'to stop future charges.',
              ),
            ], indent: 38),
            gap,
            inset(
              Text(
                'Stow will clear your saved sign-in, local link history, '
                'searches, recent activity and playback positions. The current '
                'review batch will end. Files and reviews on this device will stay.',
                style: small,
              ),
              6,
            ),
          ],
        ),
        leading: 'Delete account',
        featured: true,
        max: 600,
        footer: stackOf([
          if (problem != null)
            Semantics(
              liveRegion: true,
              child: Text(problem!, style: small.copyWith(color: risk)),
            ),
          Semantics(
            liveRegion: deleting,
            child: primary(
              deleting ? 'Deleting account…' : 'Delete account…',
              busy ? null : () => remove(d),
              danger: true,
            ),
          ),
        ]),
      ),
    );
  }
}

class Policy extends StatefulWidget {
  const Policy(this.keyName, {super.key});
  final String keyName;
  @override
  State<Policy> createState() => _PolicyState();
}

class _PolicyState extends State<Policy> {
  late final StreamSubscription<Json> subscription;
  String tag = DateTime.now().microsecondsSinceEpoch.toString();
  bool failedLoad = false;
  @override
  void initState() {
    super.initState();
    subscription = mediaEvents.stream.listen((e) {
      if (e['tag'] == tag && e['state'] == 'failed' && mounted)
        setState(() => failedLoad = true);
    });
  }

  @override
  void dispose() {
    subscription.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext c) {
    final name = widget.keyName;
    final title = const {
      'PRIVACY_URL': 'Privacy Policy',
      'TERMS_URL': 'Terms of Use',
      'SITE_URL': 'Website',
    }[name];
    if (app(c).info[name] == null)
      return Screen(
        centered(
          inset(
            stackOf([
              art('EmptyNotes', height: 88),
              Text(
                'Page unavailable',
                style: heading,
                textAlign: TextAlign.center,
              ),
              Text(
                'The link for this page is missing.',
                style: body,
                textAlign: TextAlign.center,
              ),
            ]),
            24,
          ),
        ),
        leading: title,
        max: 580,
      );
    return Screen(
      failedLoad
          ? centered(
              failed(
                'Could not open this page.',
                () => setState(() {
                  tag = DateTime.now().microsecondsSinceEpoch.toString();
                  failedLoad = false;
                }),
              ),
            )
          : UiKitView(
              viewType: 'stow/media',
              key: ValueKey(tag),
              creationParams: {'policy': name, 'tag': tag},
              creationParamsCodec: const StandardMessageCodec(),
            ),
      leading: title,
    );
  }
}
