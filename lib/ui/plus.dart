part of '../main.dart';

const _plusStorage = '10 TB';
const _plusStorageLabel = '$_plusStorage of cloud storage';
const _plusSummary = '$_plusStorage, faster transfers and no ads.';

Widget _plusBenefits() => illustratedSummary(
  'MoonFolder',
  Text('Plus includes $_plusSummary', style: strong),
);

List<Widget> _spaceUpgrades(BuildContext c, Desk d) {
  if (d.member != false) return const [];
  final reward = count(d.profile['reward']) ?? 0;
  return [
    _plusBenefits(),
    primary('See Plus plans', () => Navigator.pop(c, 'plus')),
    if (d.profile['rewardsExhausted'] == true)
      Text('Daily storage rewards used. Try again after 04:00 UTC.', style: small)
    else if (d.profile['rewardAvailable'] == true && reward > 0) ...[
      primary(
        'Watch an ad for ${bytes(reward)}',
        () => Navigator.pop(c, 'reward'),
        secondary: true,
      ),
      Text(
        'The extra storage expires at 04:00 UTC.',
        textAlign: TextAlign.center,
        style: small,
      ),
    ] else
      Text('Ad rewards are unavailable right now.', style: small),
  ];
}

Widget _spaceOptions(
  BuildContext c, {
  required int total,
  required int available,
  required int target,
  required VoidCallback onContinue,
  bool uploading = false,
  int queuedBytes = 0,
}) {
  final d = watch(c);
  final fits = total <= available;
  final free = d.member == false;
  final action = uploading ? 'upload' : 'save';
  return stackOf([
    Text(fits ? 'Ready to $action' : 'More space needed', style: heading),
    Text(
      '${bytes(total)} required  ·  ${bytes(available)} available',
      style: strong,
    ),
    if (queuedBytes > 0)
      Text(
        'Includes ${bytes(queuedBytes)} already in Transfers.',
        style: small,
      ),
    Text(d.path(target), style: small),
    if (d.storage.available != available || d.member == null) ...[
      const Text('Your storage changed. Check available space again.'),
      primary('Recheck space', () => Navigator.pop(c, 'retry')),
    ] else if (!fits) ...[
      ..._spaceUpgrades(c, d),
      if (!free) Text('Free up space or select fewer files.', style: small),
      link('Recheck space', () => Navigator.pop(c, 'retry')),
    ] else ...[
      if (free && !uploading)
        Text('You can save these files without a subscription.', style: small),
      primary('Continue and $action', onContinue),
      if (free && !uploading) ...[
        _plusBenefits(),
        primary(
          'See Plus plans',
          () => Navigator.pop(c, 'plus'),
          secondary: true,
        ),
      ],
    ],
    link('Cancel', () => Navigator.pop(c)),
  ], gap: 12);
}

class _PlusEntry extends StatelessWidget {
  const _PlusEntry({required this.member});
  final bool? member;

  @override
  Widget build(BuildContext context) {
    final label = member == true ? 'Manage plan' : 'View plans';
    return Press(
      () => go(context, const PlusPage(), 'plus'),
      LayoutBuilder(
        builder: (c, box) {
          final scale = MediaQuery.textScalerOf(c).scale(16) / 16;
          final stack = large(c) || box.maxWidth < 278 * scale;
          final title = Text(
            'Stow Plus',
            style: heading.copyWith(
              fontSize: box.maxWidth < 320 ? 24 : 27,
              fontWeight: FontWeight.w700,
              color: actionInk,
            ),
          );
          final details = stackOf(
            [
              title,
              Text(
                '$_plusStorage of storage',
                style: body.copyWith(fontSize: 15, color: actionInk),
              ),
              little,
              Container(
                decoration: surface(paper, 22),
                padding: const EdgeInsets.symmetric(
                  horizontal: 15,
                  vertical: 9,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        label,
                        style: strong.copyWith(fontSize: 14, color: actionInk),
                      ),
                    ),
                    const SizedBox(width: 6),
                    arrow(),
                  ],
                ),
              ),
            ],
            gap: 3,
            align: CrossAxisAlignment.start,
          );

          return Container(
            width: box.maxWidth,
            clipBehavior: Clip.antiAlias,
            decoration: surface(selectionTint),
            child: stack
                ? stackOf([
                    art('PlusSky', width: box.maxWidth),
                    inset(details, 18, 16),
                  ], gap: 0)
                : Stack(
                    alignment: AlignmentDirectional.centerStart,
                    children: [
                      Positioned.fill(child: art('PlusSky', fit: BoxFit.cover)),
                      Container(
                        width: box.maxWidth * .54,
                        constraints: BoxConstraints(
                          minHeight: math.min(196.0, box.maxWidth * 809 / 1944),
                        ),
                        alignment: AlignmentDirectional.centerStart,
                        padding: EdgeInsetsDirectional.only(
                          start: box.maxWidth < 320 ? 15 : 20,
                          top: 12,
                          bottom: 12,
                        ),
                        child: details,
                      ),
                    ],
                  ),
          );
        },
      ),
      label: 'Stow Plus, $_plusStorageLabel. $label',
    );
  }
}

const _perks = [
  (
    'PlusTransfer',
    'Faster transfers',
    'Upload and download without the free plan’s speed limit.',
  ),
  ('PlusQuiet', 'No ads', 'Browse and save without interruptions.'),
];

Widget _benefits({bool guide = false, bool separate = false}) {
  Widget benefit(String icon, String label, String detail) => Row(
    children: [
      art(icon, width: 38, height: 34),
      const SizedBox(width: 13),
      Expanded(
        child: stackOf([
          Text(label, style: strong),
          if (guide) Text(detail, style: small),
        ], gap: 2),
      ),
    ],
  );

  return stackOf([
    for (final (icon, label, detail) in [
      if (guide)
        (
          'PineFolder',
          _plusStorageLabel,
          'Keep more of your videos and files online.',
        ),
      ..._perks,
    ])
      if (separate)
        Container(
          decoration: surface(paper, 18),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: benefit(icon, label, detail),
        )
      else
        benefit(icon, label, detail),
  ], gap: separate ? 10 : 14);
}

Widget _perkStrip() => LayoutBuilder(
  builder: (c, box) {
    if (large(c) || box.maxWidth < 282) return _benefits();
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (icon, label, detail) in _perks)
          Expanded(
            child: Semantics(
              label: '$label. $detail',
              excludeSemantics: true,
              child: stackOf(
                [
                  art(icon, width: 48, height: 40),
                  Text(
                    label,
                    textAlign: TextAlign.center,
                    style: strong.copyWith(fontSize: 13.5),
                  ),
                ],
                gap: 8,
                align: CrossAxisAlignment.center,
              ),
            ),
          ),
      ],
    );
  },
);

class OfferPage extends StatelessWidget {
  const OfferPage(this.guide, {super.key});
  final Guide guide;

  Widget introduction(Desk d, bool compact) {
    final base = count(d.profile['base']);
    return stackOf([
      stackOf([
        if (!compact) art('PlusCloud', height: 98),
        Text(
          'Your files, everywhere.',
          textAlign: TextAlign.center,
          style: heading.copyWith(fontSize: 26, fontWeight: FontWeight.w700),
        ),
        Text(
          'Keep your videos and documents together.',
          textAlign: TextAlign.center,
          style: body.copyWith(color: muted, fontSize: 15),
        ),
      ], gap: 6),
      Container(
        decoration: surface(paper).copyWith(border: Border.all(color: indicator)),
        clipBehavior: Clip.antiAlias,
        child: stackOf([
          ColoredBox(
            color: selectionTint,
            child: inset(
              Text('Stow Plus', style: sectionTitle.copyWith(color: actionInk)),
              18,
              12,
            ),
          ),
          inset(_benefits(guide: true), 16, 16),
        ], gap: 0),
      ),
      Container(
        decoration: surface(well, 20),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 15),
        child: Wrap(
          spacing: 12,
          runSpacing: 6,
          alignment: WrapAlignment.spaceBetween,
          children: [
            Text('Free', style: strong),
            Text(
              base == null
                  ? 'Standard storage'
                  : '${bytes(base)} of cloud storage',
              style: body.copyWith(color: muted),
            ),
          ],
        ),
      ),
    ], gap: 16);
  }

  Widget reminder(bool compact) => stackOf([
    LayoutBuilder(
      builder: (c, bounds) {
        final title = Text(
          'More room for your files.',
          style: heading.copyWith(
            color: actionInk,
            fontWeight: FontWeight.w700,
            fontSize: bounds.maxWidth < 330 ? 21 : 24,
          ),
        );
        return Container(
          decoration: surface(selectionTint),
          clipBehavior: Clip.antiAlias,
          child: compact || bounds.maxWidth < 290
              ? inset(title, 18, 16)
              : Stack(
                  alignment: AlignmentDirectional.centerStart,
                  children: [
                    Positioned.fill(child: art('PlusSky', fit: BoxFit.cover)),
                    Container(
                      width: bounds.maxWidth * .52,
                      constraints: BoxConstraints(
                        minHeight: bounds.maxWidth * 809 / 1944,
                      ),
                      alignment: AlignmentDirectional.centerStart,
                      padding: const EdgeInsetsDirectional.fromSTEB(18, 18, 4, 18),
                      child: title,
                    ),
                  ],
                ),
        );
      },
    ),
    stackOf([
      Text('Included with Plus', style: sectionTitle),
      _benefits(guide: true, separate: true),
    ], gap: 12),
  ], gap: 24);

  @override
  Widget build(BuildContext c) {
    final d = watch(c), welcome = guide == Guide.welcome;
    if (d.member != false || d.profile['launchAdShown'] == true) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (c.mounted &&
            ModalRoute.isCurrentOf(c) == true &&
            (d.member != false || d.profile['launchAdShown'] == true)) {
          Navigator.pop(c);
        }
      });
    }
    return Screen(
      LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxHeight < 410 || large(context);
          return ListView(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
            children: [
              Band(
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        welcome ? 'Stow' : 'Stow Plus',
                        style: sectionTitle.copyWith(
                          color: actionInk,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    Flexible(
                      child: Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: link(
                          welcome ? 'Skip' : 'Later',
                          () => Navigator.pop(c, false),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              if (welcome) introduction(d, compact) else reminder(compact),
            ],
          );
        },
      ),
      max: 540,
      header: false,
      footer: inset(
        stackOf([
          primary(
            welcome ? 'Explore Plus' : 'See Plus plans',
            () => Navigator.pop(c, true),
          ),
          link(
            welcome ? 'Continue free' : 'Maybe later',
            () => Navigator.pop(c, false),
          ),
          Text(
            'Review prices before subscribing.',
            style: small,
            textAlign: TextAlign.center,
          ),
        ], gap: 2),
        10,
      ),
    );
  }
}

Widget _plusHero({bool compact = false}) => Semantics(
  header: true,
  child: stackOf([
    if (!compact) art('PlusCloud', height: 114),
    Text(
      _plusStorageLabel,
      textAlign: TextAlign.center,
      style: heading.copyWith(
        color: actionInk,
        fontWeight: FontWeight.w700,
        fontSize: compact ? 22 : 25,
      ),
    ),
  ], gap: 10),
);

class PlusPage extends StatefulWidget {
  const PlusPage({super.key});
  @override
  State<PlusPage> createState() => _PlusPageState();
}

typedef _Plan = ({
  String id,
  String name,
  String price,
  String period,
  String? state,
});

_Plan? _pricedPlan(Json item) {
  final id = text(item['id']);
  final price = text(item['price']);
  final period = text(item['period']);
  if (id == null ||
      price == null ||
      period == null ||
      period == 'Unavailable') {
    return null;
  }
  return (
    id: id,
    name: text(item['name']) ?? 'Stow Plus',
    price: price,
    period: period,
    state: item['held'] == true
        ? 'Current'
        : item['next'] == true
        ? 'Scheduled'
        : null,
  );
}

class _PlusPageState extends State<PlusPage> {
  late Desk d;
  String? selectedID;
  String? pending;
  bool requested = false;
  bool awaitingPayment = false;
  String? lastCompletion;

  _Plan? selection(List<Json> plans) {
    final available = plans
        .map(_pricedPlan)
        .whereType<_Plan>()
        .where((plan) => plan.state == null)
        .toList();
    final hasPlan = plans.any((p) => p['held'] == true || p['next'] == true);
    return available.where((p) => p.id == selectedID).firstOrNull ??
        (hasPlan && available.length > 1 ? null : available.firstOrNull);
  }

  void checkCompletion(String? completion) {
    if (!awaitingPayment || completion == null || completion == lastCompletion) {
      return;
    }
    awaitingPayment = false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && d.active && ModalRoute.isCurrentOf(context) == true) {
        Navigator.of(context).maybePop();
      }
    });
  }

  Future<void> perform(String method, {_Plan? quote}) async {
    if (pending != null || d.profile['plusBusy'] == true) return;
    if (method == 'purchase') {
      if (quote == null ||
          d.profile['pricingBusy'] == true ||
          quote != selection(rows(d.profile['plans']))) {
        return;
      }
      lastCompletion = text(d.profile['purchaseCompletion']);
      awaitingPayment = true;
    }
    setState(() {
      requested = true;
      pending = method;
    });
    await d.run(
      () => d.account(method, {
        if (quote != null) ...{
          'id': quote.id,
          'price': quote.price,
          'period': quote.period,
        },
      }),
    );
    if (mounted) setState(() => pending = null);
  }

  @override
  Widget build(BuildContext c) {
    d = watch(c);
    final p = d.profile;
    checkCompletion(text(p['purchaseCompletion']));
    if (!requested && p['plusBusy'] != true) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && d.active && !requested) perform('prices');
      });
    }
    final checking =
        !requested || pending == 'prices' || p['pricingBusy'] == true;
    final processing = pending != null || p['plusBusy'] == true;
    final busy = checking || processing;
    final plans = rows(p['plans']);
    final priced = plans.map(_pricedPlan).whereType<_Plan>().toList();
    final subscribed = plans.any((p) => p['held'] == true || p['next'] == true);
    final hasPlan = d.member == true || subscribed;
    final chosen = selection(plans);
    final manage = chosen == null && hasPlan;
    final needsPrice = !manage && chosen == null && priced.isEmpty;
    final VoidCallback? submit = switch (chosen) {
      _ when busy => null,
      _ when manage => () => perform('manage'),
      _ when needsPrice => () => perform('prices'),
      null => null,
      final plan => () => perform('purchase', quote: plan),
    };
    final issue = checking
        ? null
        : text(p['pricing']) ??
              (priced.isEmpty
                  ? 'Could not load App Store prices.'
                  : priced.length < plans.length
                  ? 'Only plans with a local App Store price are available.'
                  : null);
    final status = text(p['status']);
    final submitLabel = switch (pending) {
      'recover' => 'Restoring purchases…',
      _ when p['restoringPurchases'] == true => 'Restoring purchases…',
      _ when p['plusBusy'] == true || pending == 'purchase' =>
        text(p['purchaseStage']) ?? 'Checking your plan…',
      'manage' => 'Opening subscriptions…',
      _ when checking => 'Checking prices…',
      _ when manage => 'Manage subscription',
      _ when needsPrice => 'Check local prices',
      _ when chosen != null && subscribed =>
        'Switch for ${chosen.price} ${chosen.period.toLowerCase()}',
      _ when chosen != null =>
        'Subscribe for ${chosen.price} ${chosen.period.toLowerCase()}',
      _ => 'Subscribe',
    };

    return Screen(
      LayoutBuilder(
        builder: (context, box) {
          final compact = box.maxHeight < 450 || large(context);
          return ListView(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 18),
            children: [
              _plusHero(compact: compact),
              const SizedBox(height: 20),
              _perkStrip(),
              const SizedBox(height: 26),
              Semantics(
                header: true,
                child: Text(
                  hasPlan ? 'Subscription plans' : 'Choose a plan',
                  style: sectionTitle,
                ),
              ),
              const SizedBox(height: 12),
              for (final plan in plans)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: planRow(plan, chosen, busy, checking: checking),
                ),
              if (checking) busyText('Checking App Store prices…'),
              if (issue != null) ...[
                Text(issue, style: small, textAlign: TextAlign.center),
                if (!needsPrice)
                  link('Check local prices', busy ? null : () => perform('prices')),
              ],
              if (!manage)
                link(
                  'Manage subscriptions',
                  processing ? null : () => perform('manage'),
                ),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 14,
                children: [
                  link(
                    'Terms of Use',
                    () => go(c, const Policy('TERMS_URL')),
                    underline: true,
                  ),
                  link(
                    'Privacy Policy',
                    () => go(c, const Policy('PRIVACY_URL')),
                    underline: true,
                  ),
                ],
              ),
            ],
          );
        },
      ),
      leading: 'Stow Plus',
      actions: [
        link('Restore purchases', processing ? null : () => perform('recover')),
      ],
      max: 560,
      featured: true,
      footer: stackOf([
        if (status != null)
          Semantics(
            liveRegion: true,
            child: Text(status, style: strong, textAlign: TextAlign.center),
          ),
        primary(submitLabel, submit),
        Text(
          'Subscriptions renew automatically until canceled. Manage or cancel in your Apple Account before renewal.',
          style: small,
          textAlign: TextAlign.center,
        ),
      ], gap: 10),
    );
  }

  Widget planRow(Json row, _Plan? chosen, bool busy, {required bool checking}) {
    final plan = _pricedPlan(row);
    if (plan != null) {
      return _PlanOption(
        plan: plan,
        selected: plan == chosen,
        onTap: busy || plan.state != null
            ? null
            : () => setState(() => selectedID = plan.id),
      );
    }
    final reference = text(row['usReferencePrice']);
    return Semantics(
      container: true,
      enabled: false,
      child: Container(
        decoration: surface(paper, 20),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 15),
        child: stackOf(
          [
            if (row['held'] == true) Text('Current', style: accentLabel)
            else if (row['next'] == true) Text('Scheduled', style: accentLabel),
            Text(text(row['name']) ?? 'Stow Plus', style: strong),
            if (reference != null) ...[
              Text('US reference price', style: small),
              Text(
                reference,
                style: strong.copyWith(
                  color: actionInk,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ] else if (!checking)
              Text('Local price unavailable', style: small),
          ],
          gap: 3,
          align: CrossAxisAlignment.start,
        ),
      ),
    );
  }
}

class _PlanOption extends StatelessWidget {
  const _PlanOption({
    required this.plan,
    required this.selected,
    required this.onTap,
  });
  final _Plan plan;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final state = plan.state;
    final title = plan.name;
    final price = Text(
      plan.price,
      style: heading.copyWith(
        fontSize: 20,
        color: selected ? actionInk : ink,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
    return Press(
      onTap,
      AnimatedContainer(
        duration: ease(context, 160),
        decoration: surface(selected ? selectionTint : paper, 20).copyWith(
          border: Border.all(
            width: 1.5,
            color: selected ? indicator : Colors.transparent,
          ),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
        child: LayoutBuilder(
          builder: (c, box) {
            final below =
                large(c) || box.maxWidth < 265 || plan.price.length > 10;
            return Row(
              children: [
                if (state == null) ...[
                  dot(selected),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: stackOf(
                    [
                      if (state != null) Text(state, style: accentLabel),
                      Text(title, style: strong),
                      Text(plan.period, style: small),
                      if (below) price,
                    ],
                    gap: 3,
                    align: CrossAxisAlignment.start,
                  ),
                ),
                if (!below) ...[
                  space,
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: box.maxWidth * .45),
                    child: price,
                  ),
                ],
              ],
            );
          },
        ),
      ),
      selected: selected,
      label: [
        title,
        plan.price,
        plan.period,
        if (state != null) state,
      ].join(', '),
    );
  }
}
