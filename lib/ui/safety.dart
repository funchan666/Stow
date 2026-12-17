part of '../main.dart';

const _supportEmail = 'LingTippens27@outlook.com';

Future<void> _contactSupport(BuildContext c) => panel<void>(
  c,
  'Contact support',
  (_) => stackOf([
    illustratedSummary(
      'DreamPost',
      stackOf([
        Text('How can we help?', style: heading),
        Text(
          'Tell us what happened. Leave out passwords and sign-in codes.',
          style: small,
        ),
      ], gap: 4),
    ),
    const _SupportEmail(),
  ]),
);

class _SupportEmail extends StatefulWidget {
  const _SupportEmail({this.report});
  final String? report;

  @override
  State<_SupportEmail> createState() => _SupportEmailState();
}

class _SupportEmailState extends State<_SupportEmail> {
  bool opening = false, unavailable = false;

  Future<void> compose() async {
    if (opening) return;
    setState(() => opening = true);
    var opened = false;
    try {
      opened = await channel.invokeMethod<bool>('composeSupportEmail', {
        'address': _supportEmail,
        if (widget.report != null) 'report': widget.report,
      }) == true;
    } on PlatformException {
      opened = false;
    } on MissingPluginException {
      opened = false;
    }
    if (!mounted) return;
    setState(() {
      opening = false;
      unavailable = !opened;
    });
  }

  Future<void> copyAddress() async {
    try {
      await Clipboard.setData(const ClipboardData(text: _supportEmail));
      if (mounted) app(context).message('Email address copied');
    } on PlatformException {
      if (mounted) app(context).message('Could not copy the email address.');
    }
  }

  @override
  Widget build(BuildContext context) => stackOf([
    group([
      line(
        _supportEmail,
        null,
        copyAddress,
        detail: 'Copy email address',
        end: glyph('Copy', 20),
      ),
    ]),
    if (unavailable)
      Semantics(
        liveRegion: true,
        child: Text(
          'Could not open an email app. Copy the address to use another mail service.',
          style: small.copyWith(color: risk),
        ),
      ),
    primary(
      widget.report == null ? 'Write an email' : 'Email report…',
      opening ? null : compose,
    ),
  ], gap: 10);
}

class PrivacySafety extends StatelessWidget {
  const PrivacySafety({super.key});

  @override
  Widget build(BuildContext c) {
    final d = watch(c);
    final state = app(c);
    final remember = d.rememberSearches;
    final history = d.strings('searches');
    final hidden = d.safety.items;
    final reports = hidden.where((item) => item.reason != null).length;
    return Screen(
      ListView(
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
        children: [
          illustratedSummary(
            'FoxRest',
            stackOf([
              Text('On this device', style: heading),
              Text(
                'Reports and review notes stay on this device unless you share them. '
                'Cloud uploads and shared files use your account.',
                style: small,
              ),
            ], gap: 6),
          ),
          gap,
          inset(
            stackOf([
              Text('Where shared files come from', style: strong),
              Text(
                'Stow can suggest shared collections in Recents and open a '
                'share automatically at sign-in. You can also open a link or '
                'search for a share by code.',
                style: small,
              ),
              Text(
                'You choose what to save to My drive. Use the menu on a '
                'share to hide it or email a report to Stow support.',
                style: small,
              ),
            ], gap: 6),
            8,
          ),
          gap,
          group([
            line(
              'Hidden shares',
              'Links',
              () => go(c, const HiddenShares()),
              detail: d.safety.unavailable
                  ? 'Could not read hidden shares'
                  : hidden.isEmpty
                  ? 'Manage blocks and local reports'
                  : '${hidden.length} hidden  ·  ${quantity(reports, 'report')}',
            ),
          ]),
          gap,
          group([
            line(
              'Remember searches',
              'Search',
              () async {
                if (remember && history.isNotEmpty &&
                    !await confirm(c, 'Turn off search history?',
                        'Saved searches will be cleared from this device.',
                        'Turn off and clear')) return;
                if (!d.active) return;
                await d.run(() => d.setRememberSearches(!remember));
              },
              detail: remember
                  ? 'Up to 15 recent searches'
                  : history.isEmpty
                  ? 'Off'
                  : 'Off · Turn on to show earlier searches',
              end: Semantics(checked: remember, child: dot(remember)),
            ),
            if (history.isNotEmpty)
              line(
                'Clear search history',
                'Close',
                () => d.run(d.clearSearches),
              ),
          ], indent: 38),
          inset(
            Text(
              'Stow sends the text you submit and your account ID to the search service. '
              'With search history on, the last 15 searches, including submitted '
              'links, are saved on this device. Pasting alone saves nothing.',
              style: small,
            ),
            8,
            12,
          ),
          group([
            line(
              'Clear activity and sign out',
              'DeviceMark',
              () async {
                if (await confirm(
                  c,
                  'Clear activity and sign out?',
                  'This clears searches, recent activity, playback positions and the current review batch '
                  'on this device. Transfers will stop. Your account, files, reviews, '
                  'hidden shares and subscription will stay in place.',
                  'Clear and sign out',
                ) && d.active) {
                  await state.leave(clearActivity: true);
                }
              },
              detail: 'Clear local history. Your account stays active.',
              danger: true,
            ),
          ]),
        ],
      ),
      leading: 'Privacy & safety',
      featured: true,
      max: 600,
    );
  }
}

Future<void> adReport(BuildContext c, Desk d) async {
  final last = fields(d.profile['lastAd']);
  final date = DateTime.tryParse(text(last['date']) ?? '')?.toLocal();
  final id = text(last['responseID']);
  final open = await panel<bool>(
    c,
    'Report an ad',
    (ctx) => stackOf([
      if (date != null)
        group([
          inset(
            stackOf([
              Text('Last ad this session', style: small),
              Text(
                '${last['format']}  ·  ${stamp(date)}  ·  ${TimeOfDay.fromDateTime(date).format(ctx)}',
                style: strong,
              ),
            ], gap: 4),
            0,
            12,
          ),
          if (id != null)
            line(
              'Copy ad response ID',
              'Copy',
              () => d.run(() async {
                await Clipboard.setData(ClipboardData(text: id));
                if (d.active) d.message('Ad response ID copied');
              }),
              detail: id,
            ),
        ]),
      Text(
        'Use the ad’s own menu when available, or open Google’s form to report '
        'an ad you saw in Stow. You choose what to send.',
        style: body,
      ),
      primary('Open Google’s report form', () => Navigator.pop(ctx, true)),
      Text(
        'Stow requests non-personalized ads for general audiences. '
        'Selection can depend on the app and approximate location inferred '
        'from your IP address. Google may use device identifiers and ad '
        'interactions to limit repeats, measure ads and prevent fraud.',
        style: small,
      ),
    ]),
  );
  if (open == true && d.active) await d.run(() => d.account('reportAd'));
}

Widget sharedLine(BuildContext c, Desk d, Entry item) => fileLine(
  c,
  item,
  () => incoming(c, item.source, origin: ShareOrigin.collection),
  more: () => shareOptions(c, d, item),
);

Widget hiddenNotice(BuildContext c, [VoidCallback? more]) => Empty(
  'MoonFolder',
  'Shares hidden',
  'Your hidden items stay out of this list on this device.',
  action: more == null ? 'Manage hidden shares' : 'Load more',
  tap: more ?? () => go(c, const HiddenShares()),
);

Future<void> shareOptions(BuildContext c, Desk d, Entry item) async {
  final choice = await menu(c, 'Shared content', const [
    Choice('hide', 'Block this share', 'Close',
        detail: 'Hide it for this account on this device.'),
    Choice('report', 'Report and hide', 'Edit',
        detail: 'Hide this share and prepare an email to support.'),
  ], file: item);
  if (!c.mounted || !d.active || choice == null) return;
  String? reason;
  if (choice == 'report') {
    String? selection;
    reason = await panel<String>(
      c,
      'Report and hide',
      (ctx) => StatefulBuilder(
        builder: (context, update) => stackOf([
          illustratedSummary(
            'DreamPost',
            stackOf([
              Text(item.name, style: strong, maxLines: 2, overflow: TextOverflow.ellipsis),
              Text('Choose the reason that fits best.', style: small),
            ], gap: 5),
          ),
          group([
            for (final label in const [
              'Spam or scam',
              'Harmful content',
              'Harassment',
              'Personal information',
              'Other',
            ])
              line(
                label,
                null,
                () => update(() => selection = label),
                end: Semantics(checked: selection == label, child: dot(selection == label)),
              ),
          ]),
          Text(
            'Stow will hide this share and save the report on this device. '
            'You can review it before emailing support.',
            style: small,
          ),
          primary('Save report and hide', selection == null
              ? null
              : () => Navigator.pop(ctx, selection)),
        ]),
      ),
    );
    if (!d.active || reason == null) return;
  }
  await d.run(() async {
    final saved = await d.safety.hide(item, reason: reason);
    if (!d.active || saved == null) return;
    if (saved.reason == null) {
      d.message('Share blocked on this device');
    } else if (c.mounted && ModalRoute.isCurrentOf(c) == true) {
      await HiddenShares.details(c, d, saved, justSaved: true);
    } else {
      d.message('Report saved in Hidden shares. Nothing sent.');
    }
  });
}

class HiddenShares extends StatelessWidget {
  const HiddenShares({super.key});

  static Future<void> details(
    BuildContext c,
    Desk d,
    HiddenShare item, {
    bool justSaved = false,
  }) async {
    final reason = item.reason;
    final report = item.reportText;
    final action = await panel<String>(
      c,
      justSaved ? 'Report saved' : reason == null ? 'Blocked share' : 'Local report',
      (ctx) => stackOf([
        Text(item.name, style: heading),
        Text(stamp(item.date), style: small),
        if (reason != null && report != null) ...[
          Text(reason, style: strong),
          if (justSaved)
            Text('Share hidden on this device. Sending is optional.', style: small),
          Text(
            'The report includes the name, reason, date and share ID. '
            'The ID may give access to the share. Review the draft before sending.',
            style: small,
          ),
          _SupportEmail(report: report),
          link('Share report…', () => Navigator.pop(ctx, 'share')),
        ],
        if (!justSaved)
          primary(
            reason == null ? 'Unblock share' : 'Unblock and delete report',
            () => Navigator.pop(ctx, 'restore'),
            secondary: true,
          ),
      ]),
    );
    if (!c.mounted || !d.active) return;
    if (action == 'share' && report != null) {
      await d.run(() async {
        await d.api.call('share', {'report': report});
      });
    } else if (action == 'restore') {
      if (reason != null && !await confirm(c, 'Delete local report?',
          'This share can appear again. Any copies you sent are unchanged.',
          'Delete and unblock')) return;
      if (!d.active) return;
      await d.run(() async {
        await d.safety.restoreItem(item);
        if (!d.active) return;
        d.message('Share unblocked');
        if (d.online) await d.refreshHome();
      });
    }
  }

  @override
  Widget build(BuildContext c) {
    final d = watch(c);
    final items = d.safety.items;
    return Screen(
      d.safety.unavailable
          ? centered(const Empty(
              'MoonFolder',
              'Hidden shares unavailable',
              'Stow paused incoming shares to keep blocked content hidden. '
              'Unlock this device and reopen Stow to try again.',
            ))
          : items.isEmpty
          ? centered(const Empty(
              'MoonFolder',
              'No hidden shares',
              'Use the more button beside a shared file to block it or report it to support.',
              feature: true,
            ))
          : ListView.builder(
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
              itemCount: items.length,
              itemBuilder: (ctx, i) {
                final item = items[i];
                return Container(
                  decoration: rowSurface(i, items.length),
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: stackOf([
                    if (i > 0) ruleLine(38),
                    line(
                      item.name,
                      item.reason == null ? 'Links' : 'SheetMark',
                      () => details(c, d, item),
                      detail: '${item.reason ?? 'Blocked'}  ·  ${stamp(item.date)}',
                    ),
                  ], gap: 0),
                );
              },
            ),
      leading: 'Hidden shares',
      featured: true,
      max: 600,
    );
  }
}
