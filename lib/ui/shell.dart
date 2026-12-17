part of '../main.dart';

class Opening extends StatefulWidget {
  const Opening({super.key});

  @override
  State<Opening> createState() => _OpeningState();
}

class _OpeningState extends State<Opening> with SingleTickerProviderStateMixin {
  late final _motion = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _motion.reset();
    } else if (!_motion.isAnimating) {
      _motion.repeat();
    }
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  Widget _progress() {
    const width = 112.0, segment = 42.0;
    return Container(
      width: width,
      height: 5,
      clipBehavior: Clip.antiAlias,
      decoration: surface(actionFill, 3),
      alignment: Alignment.centerLeft,
      child: AnimatedBuilder(
        animation: _motion,
        child: Container(
          width: segment,
          height: 5,
          decoration: surface(primaryBlue, 3),
        ),
        builder: (_, child) => Transform.translate(
          offset: Offset((width + segment) * _motion.value - segment, 0),
          child: child,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    return Screen(
      centered(
        Band(
          child: Semantics(
            label: 'Opening Stow',
            excludeSemantics: true,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedBuilder(
                  animation: _motion,
                  child: art('FoxRest', width: 156, height: 106),
                  builder: (_, child) => Transform.translate(
                    offset: Offset(
                      0,
                      2 * (math.cos(_motion.value * 2 * math.pi) - 1),
                    ),
                    child: child,
                  ),
                ),
                little,
                Text('Stow', style: brand),
                const SizedBox(height: 22),
                if (reduce) Text('Opening…', style: small) else _progress(),
              ],
            ),
          ),
        ),
      ),
      header: false,
    );
  }
}

class Welcome extends StatefulWidget {
  const Welcome({
    required this.busy,
    required this.notice,
    required this.shared,
    required this.retry,
    super.key,
  });
  final bool busy, retry, shared;
  final String? notice;
  @override
  State<Welcome> createState() => _WelcomeState();
}

class _WelcomeState extends State<Welcome> {
  bool agree = false;
  bool showAgreementHint = false;
  final _status = GlobalKey();

  void _signIn(String provider) {
    // Recheck consent here, including for a delayed platform-view callback.
    if (widget.busy) return;
    if (agree) {
      app(context).login(provider);
      return;
    }
    setState(() => showAgreementHint = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = _status.currentContext;
      if (target == null || !showAgreementHint) return;
      Scrollable.ensureVisible(
        target,
        duration: ease(target),
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
    });
  }

  Widget _intro({required bool compact, required bool showArt}) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Text('Stow', style: compact ? brand.copyWith(fontSize: 40) : brand),
      const SizedBox(height: 4),
      Text(
        'A home for your files.',
        style: body.copyWith(fontSize: 18, color: muted),
        textAlign: TextAlign.center,
      ),
      if (showArt) ...[
        SizedBox(height: compact ? 16 : 28),
        ClipRRect(
          borderRadius: BorderRadius.circular(panelRadius),
          child: moonLandscape(),
        ),
      ],
    ],
  );

  Widget _agreement() {
    final style = small.copyWith(fontSize: 14, letterSpacing: -.15);
    void toggle() => setState(() {
      agree = !agree;
      showAgreementHint = false;
    });

    Widget policy(String title, String key) => Press(
      () => go(context, Policy(key)),
      Text(
        title,
        textAlign: TextAlign.center,
        style: style.copyWith(
          color: accent,
          fontWeight: FontWeight.w600,
          decoration: TextDecoration.underline,
          decorationColor: accent,
        ),
      ),
    );

    return Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 4,
      children: [
        Semantics(
          checked: agree,
          enabled: !widget.busy,
          label: 'I agree to the Terms of Use and Privacy Policy.',
          onTap: widget.busy ? null : toggle,
          excludeSemantics: true,
          child: Press(
            widget.busy ? null : toggle,
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                dot(agree),
                const SizedBox(width: 8),
                Flexible(child: Text('I agree to the', style: style)),
              ],
            ),
          ),
        ),
        // Keep the two links together if the sentence needs a second line.
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(child: policy('Terms of Use', 'TERMS_URL')),
            ExcludeSemantics(child: Text(' and ', style: style)),
            Flexible(child: policy('Privacy Policy', 'PRIVACY_URL')),
          ],
        ),
      ],
    );
  }

  Widget _controls() {
    final status = widget.busy
        ? 'Signing in…'
        : showAgreementHint
        ? 'Please check the box to sign in.'
        : widget.notice ?? '';
    return Band(
      child: stackOf([
        if (widget.shared)
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: Text(
              'Sign in to open the shared files.',
              style: strong,
              textAlign: TextAlign.center,
            ),
          ),
        _SignInButtons(onSelect: widget.busy ? null : _signIn),
        const SizedBox(height: 14),
        _agreement(),
        // Reserve one line so the centered buttons stay put during sign-in.
        Semantics(
          key: _status,
          liveRegion: true,
          child: Text(
            status,
            style: small.copyWith(
              fontSize: 14,
              color: widget.busy ? muted : risk,
            ),
            textAlign: TextAlign.center,
          ),
        ),
        if (widget.retry)
          link(
            'Try signing in again',
            widget.busy ? null : () => _signIn('restore'),
          ),
      ], gap: 0),
    );
  }

  @override
  Widget build(BuildContext context) => Screen(
    LayoutBuilder(
      builder: (c, box) {
        final split = box.maxWidth >= 700 && !large(c);
        final compact = !split && (box.maxHeight < 660 || large(c));
        final intro = _intro(
          compact: compact,
          showArt: split || box.maxHeight >= 540,
        );
        final controls = _controls();
        return centered(
          inset(
            split
                ? Row(
                    children: [
                      Expanded(child: intro),
                      const SizedBox(width: 32),
                      Expanded(child: controls),
                    ],
                  )
                : ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: compact ? 340 : 380),
                    child: stackOf([intro, controls], gap: compact ? 22 : 36),
                  ),
            box.maxWidth < 370 ? 16 : 24,
            compact ? 12 : 20,
          ),
        );
      },
    ),
    max: 940,
    header: false,
  );
}

// Each UIKit instance has its own channel. Resizing can replace the view
// while Welcome continues to own the user's consent.
class _SignInButtons extends StatefulWidget {
  const _SignInButtons({required this.onSelect});

  final ValueChanged<String>? onSelect;

  @override
  State<_SignInButtons> createState() => _SignInButtonsState();
}

class _SignInButtonsState extends State<_SignInButtons> {
  static const viewType = 'stow/sign-in';
  MethodChannel? _buttons;

  void _created(int id) {
    if (!mounted) return;
    _buttons?.setMethodCallHandler(null);
    final buttons = MethodChannel('$viewType/$id');
    _buttons = buttons;
    buttons.setMethodCallHandler((call) async {
      if (!mounted ||
          _buttons != buttons ||
          ModalRoute.isCurrentOf(context) != true) {
        return;
      }
      final provider = call.arguments;
      if (call.method == 'select' &&
          provider is String &&
          (provider == 'apple' || provider == 'google')) {
        widget.onSelect?.call(provider);
      }
    });
    _syncEnabled();
  }

  void _syncEnabled() {
    unawaited(
      _buttons?.invokeMethod<void>('setEnabled', widget.onSelect != null),
    );
  }

  @override
  void didUpdateWidget(_SignInButtons oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((oldWidget.onSelect == null) != (widget.onSelect == null)) {
      _syncEnabled();
    }
  }

  @override
  void dispose() {
    _buttons?.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final buttons = SizedBox(
        // Two full-width 52 pt controls separated by 12 pt.
        height: 116,
        child: UiKitView(viewType: viewType, onPlatformViewCreated: _created),
      );
      // Leave room for Google's short title in very narrow windows.
      const minimumWidth = 164.0;
      if (box.maxWidth >= minimumWidth) return buttons;
      return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SizedBox(width: minimumWidth, child: buttons),
      );
    },
  );
}

class Library extends StatelessWidget {
  const Library({super.key});
  @override
  Widget build(BuildContext c) {
    final d = watch(c);
    if (!d.workspaceReady) {
      if (d.problem == null) return const Opening();
      return Screen(
        centered(
          stackOf([
            failed(d.problem!, () => d.start(onWorkspace: app(c).dispatch)),
            link('Back to sign in', app(c).leave),
          ]),
        ),
        header: false,
      );
    }
    if (d.launching) return const Opening();
    // Keep the launch surface visible until the full-screen guide takes over.
    final owner = app(c);
    if (owner.canPrompt(d)) {
      owner.schedulePrompt();
      return const Opening();
    }
    return Screen(
      IndexedStack(
        index: d.tab,
        children: const [Recents(), Locations(), Starred(), Account()],
      ),
      max: 880,
      header: false,
      footer: MediaQuery.viewInsetsOf(c).bottom > 0 ? null : const Dock(),
    );
  }
}

class Dock extends StatelessWidget {
  const Dock({super.key});
  static const names = ['Recents', 'Files', 'Add files', 'Starred', 'Account'];
  static const icons = ['Recent', 'Files', 'Plus', 'Star', 'Account'];
  @override
  Widget build(BuildContext context) {
    final d = watch(context);
    final active = d.tab > 1 ? d.tab + 1 : d.tab;
    return Center(
      child: Container(
        constraints: const BoxConstraints(maxWidth: 548),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
        decoration: surface(paper, 36),
        child: LayoutBuilder(
          builder: (c, b) {
            final hide = large(c) || b.maxWidth < 298;
            final height = hide ? 48.0 : 58.0;
            final width = math.max(220.0, b.maxWidth);
            final bar = SizedBox(
              width: width,
              height: height,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < 5; i++)
                    Expanded(
                      child: i == 2
                          ? Press(
                              d.picking ? null : () => addFiles(c),
                              Container(
                                width: 46,
                                height: 46,
                                alignment: Alignment.center,
                                decoration: surface(
                                  d.picking ? well : primaryBlue,
                                  23,
                                ),
                                child: glyph(
                                  'Plus',
                                  21,
                                  d.picking ? muted : paper,
                                ),
                              ),
                              label: d.online
                                  ? 'Add files or create folder'
                                  : 'Import files',
                            )
                          : Press(
                              () {
                                HapticFeedback.selectionClick();
                                FocusScope.of(context).unfocus();
                                d.selectTab(i < 2 ? i : i - 1);
                                if (i == 0) app(context).schedulePrompt();
                              },
                              Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  glyph(
                                    icons[i] + (active == i ? 'Active' : 'Tab'),
                                    22,
                                    active == i ? accent : muted,
                                  ),
                                  if (!hide) ...[
                                    const SizedBox(height: 4),
                                    Text(
                                      names[i],
                                      style: body.copyWith(
                                        fontSize: 11.5,
                                        fontWeight: i == active
                                            ? FontWeight.w700
                                            : FontWeight.w500,
                                        color: i == active ? accent : muted,
                                      ),
                                      maxLines: 1,
                                    ),
                                  ],
                                ],
                              ),
                              selected: i == active,
                              label: names[i],
                            ),
                    ),
                ],
              ),
            );
            return b.maxWidth < 220
                ? SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: bar,
                  )
                : bar;
          },
        ),
      ),
    );
  }
}

Future<void> addFiles(BuildContext context) async {
  final d = watch(context);
  final choose = d.online
      ? await menu(context, 'Add to Stow', const [
          Choice(
            'upload',
            'Upload videos',
            'DriveMark',
            detail: 'Choose videos from Photos or Files.',
          ),
          Choice(
            'import',
            'Import to this device',
            'DeviceMark',
            detail: 'Keep files on this device only.',
          ),
          Choice(
            'folder',
            'New folder',
            'FolderMark',
            detail: 'Create a folder in My drive.',
          ),
        ])
      : 'import';
  if (!context.mounted || choose == null || !d.active) return;
  if (choose == 'folder') {
    final created = await editName(context, d, parent: 0);
    if (created &&
        context.mounted &&
        d.active &&
        ModalRoute.isCurrentOf(context) == true) {
      await go(context, const Browser(parent: 0, title: 'My drive'));
    }
    return;
  }
  await pickFiles(context, d, target: choose == 'upload' ? 0 : null);
}

Widget searchEntry(BuildContext c, {bool plus = false}) {
  void search() => go(c, const Lookup());
  Future<void> paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (c.mounted) go(c, Lookup(initial: data?.text ?? ''));
  }

  void plans() => go(c, const PlusPage(), 'plus');
  return Band(
    child: LayoutBuilder(
      builder: (context, box) {
        if (large(c) || box.maxWidth < (plus ? 286 : 208)) {
          return Container(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            decoration: surface(paper),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                tapIcon('Search', 'Search shared files', search),
                link('Paste', paste),
                if (plus) link('Plus', plans),
              ],
            ),
          );
        }
        return Row(
          children: [
            Expanded(
              child: Container(
                decoration: surface(paper),
                constraints: const BoxConstraints(minHeight: 47),
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Row(
                  children: [
                    Expanded(
                      child: Press(
                        search,
                        Row(
                          children: [
                            glyph('Search', 18, muted),
                            space,
                            Expanded(
                              child: Text(
                                'Search files',
                                style: body.copyWith(color: muted),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                        label: 'Search shared files',
                      ),
                    ),
                    Container(height: 18, width: 1, color: rule),
                    space,
                    link('Paste', paste),
                  ],
                ),
              ),
            ),
            if (plus) ...[
              space,
              Press(
                plans,
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 13,
                  ),
                  decoration: surface(selectionTint),
                  child: Text('Plus', style: strong.copyWith(color: accent)),
                ),
                label: 'Stow Plus',
              ),
            ],
          ],
        );
      },
    ),
  );
}

Widget transferLine(BuildContext c, Desk d) => line(
  'Transfers',
  'Transfer',
  () => go(c, const Transfers()),
  detail: d.transfers.pending == 0
      ? null
      : d.transfers.pending.toString() + ' in progress',
);
Widget reviewLine(BuildContext c, Desk d) => line(
  'Reviews',
  'Edit',
  () => go(c, const Reviews()),
  detail: d.proofs.isEmpty
      ? 'Select files to review them together.'
      : 'Follow up on changes or export notes.',
);

class Locations extends StatelessWidget {
  const Locations({super.key});
  @override
  Widget build(BuildContext c) {
    final d = watch(c);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 670),
        child: ListView(
          key: const PageStorageKey('locations'),
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 30),
          children: [
            if (d.online) ...[searchEntry(c), const SizedBox(height: 28)],
            Band(
              child: LayoutBuilder(
                builder: (context, b) {
                  final pair = d.online && !large(c) && b.maxWidth >= 303;
                  Widget place(bool drive) {
                    final label = drive ? 'My drive' : 'On this device';
                    final detail = drive
                        ? (d.verified && d.inventory.isEmpty
                              ? 'Empty'
                              : d.storage.available == null
                              ? 'Cloud storage'
                              : bytes(d.storage.available) + ' free')
                        : d.localIssue != null
                        ? 'Unavailable'
                        : d.devices.isEmpty
                        ? 'Empty'
                        : quantity(d.devices.length, 'file');
                    final width = pair
                        ? math.min(196.0, (b.maxWidth - 20) / 2)
                        : math.min(94.0, b.maxWidth * .32);
                    final picture = art(
                      drive ? 'PineFolder' : 'MoonFolder',
                      width: width,
                      height: width * 424 / 557,
                    );
                    final words = stackOf(
                      [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: Text(
                                label,
                                style: heading.copyWith(fontSize: 17),
                              ),
                            ),
                            if (pair) ...[const SizedBox(width: 4), arrow()],
                          ],
                        ),
                        Text(detail, style: small),
                      ],
                      gap: 3,
                      align: CrossAxisAlignment.start,
                    );
                    return Press(
                      () => go(
                        context,
                        Browser(parent: drive ? 0 : null, title: label),
                      ),
                      pair
                          ? SizedBox(
                              width: width,
                              child: stackOf([
                                picture,
                                inset(words, 3),
                              ], gap: 12),
                            )
                          : Row(
                              children: [
                                picture,
                                space,
                                Expanded(child: words),
                                arrow(),
                              ],
                            ),
                    );
                  }

                  if (pair)
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: place(true)),
                        const SizedBox(width: 20),
                        Expanded(child: place(false)),
                      ],
                    );
                  return stackOf([if (d.online) place(true), place(false)]);
                },
              ),
            ),
            const SizedBox(height: 26),
            group([
              if (d.batchIds.isNotEmpty) batchLine(c, d),
              transferLine(c, d),
              reviewLine(c, d),
              if (d.online)
                line(
                  'Shared by me',
                  'Links',
                  () => go(c, const Shares(), 'shares'),
                ),
            ], indent: 38),
            if (d.online) ...[gap, const StoragePanel(compact: true)],
            if (d.localIssue != null) failed(d.localIssue!, d.reloadLocal),
          ],
        ),
      ),
    );
  }
}
