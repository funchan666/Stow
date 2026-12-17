part of '../main.dart';

const page = Color(0xfff4f9ff),
    paper = Color(0xffffffff),
    ink = Color(0xff192f49),
    muted = Color(0xff506780),
    accent = Color(0xff145da6),
    primaryBlue = Color(0xff216abc),
    actionFill = Color(0xffbedfff),
    actionInk = Color(0xff103f70),
    selectionTint = Color(0xffe0efff),
    well = Color(0xffeaf2fa),
    indicator = Color(0xff397bc1),
    dangerTint = Color(0xffffe8e9),
    risk = Color(0xffa22940),
    rule = Color(0xffdce8f4);
const panelRadius = 24.0;
const landscapeRatio = 1808 / 870;
const roundedFamily = 'SF Pro Rounded';
const typeFallbacks = ['Avenir Next', '.SF Pro Text'];
const body = TextStyle(
  fontFamily: roundedFamily,
  fontFamilyFallback: typeFallbacks,
  fontSize: 16,
  height: 1.3,
  letterSpacing: -.16,
  color: ink,
  decoration: TextDecoration.none,
);
final strong = body.copyWith(fontWeight: FontWeight.w600);
final small = body.copyWith(
  fontSize: 13,
  color: muted,
  height: 1.36,
  letterSpacing: 0,
  fontFeatures: const [FontFeature.tabularFigures()],
);
final heading = body.copyWith(
  fontSize: 22,
  height: 1.2,
  fontWeight: FontWeight.w600,
  letterSpacing: -.5,
);
final accentLabel = small.copyWith(fontWeight: FontWeight.w600, color: accent);
final sectionTitle = heading.copyWith(fontSize: 20);
final brand = heading.copyWith(
  fontSize: 48,
  fontWeight: FontWeight.w700,
  letterSpacing: -1.7,
  color: actionInk,
);
const gap = SizedBox(height: 16),
    little = SizedBox(height: 8),
    space = SizedBox(width: 10);
bool large(BuildContext c) => MediaQuery.textScalerOf(c).scale(16) > 20;
Duration ease(BuildContext c, [int ms = 190]) =>
    Duration(milliseconds: MediaQuery.disableAnimationsOf(c) ? 0 : ms);
BoxDecoration surface(Color color, [double radius = panelRadius]) =>
    BoxDecoration(color: color, borderRadius: BorderRadius.circular(radius));

BoxDecoration rowSurface(int index, int count) => BoxDecoration(
  color: paper,
  borderRadius: BorderRadius.vertical(
    top: index == 0 ? const Radius.circular(panelRadius) : Radius.zero,
    bottom: index == count - 1
        ? const Radius.circular(panelRadius)
        : Radius.zero,
  ),
);
Widget art(
  String name, {
  double? width,
  double? height,
  BoxFit fit = BoxFit.contain,
}) => Image.asset(
  'assets/prints/$name.png',
  width: width,
  height: height,
  fit: fit,
  excludeFromSemantics: true,
);
Widget glyph(String name, [double size = 21, Color color = accent]) =>
    Image.asset(
      'assets/prints/$name.png',
      width: size,
      height: size,
      color: color,
      matchTextDirection: name == 'Back',
      excludeFromSemantics: true,
    );
Widget arrow() => RotatedBox(quarterTurns: 2, child: glyph('Back', 13, muted));
Widget ruleLine([double indent = 0]) => Container(
  height: .7,
  margin: EdgeInsetsDirectional.only(start: indent),
  color: rule,
);
Widget caption(String label) => Text(label, style: accentLabel);
Widget inset(Widget child, [double x = 18, double y = 0]) => Padding(
  padding: EdgeInsets.symmetric(horizontal: x, vertical: y),
  child: child,
);
Widget group(List<Widget> children, {double indent = 0}) => Container(
  decoration: surface(paper),
  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 5),
  child: Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (var i = 0; i < children.length; i++) ...[
        if (i != 0) ruleLine(indent),
        children[i],
      ],
    ],
  ),
);
Widget stackOf(
  List<Widget> children, {
  double gap = 14,
  CrossAxisAlignment align = CrossAxisAlignment.stretch,
}) => Column(
  mainAxisSize: MainAxisSize.min,
  crossAxisAlignment: align,
  spacing: gap,
  children: children,
);

class Press extends StatefulWidget {
  const Press(this.onTap, this.child, {this.label, this.selected, super.key});
  final VoidCallback? onTap;
  final Widget child;
  final String? label;
  final bool? selected;
  @override
  State<Press> createState() => _PressState();
}

class _PressState extends State<Press> {
  bool down = false, focus = false;
  void press(bool value) {
    if (mounted && value != down) setState(() => down = value);
  }

  @override
  Widget build(BuildContext context) {
    final tap = widget.onTap;
    return Semantics(
      button: true,
      label: widget.label,
      selected: widget.selected,
      enabled: tap != null,
      excludeSemantics: widget.label != null,
      onTap: tap,
      child: FocusableActionDetector(
        enabled: tap != null,
        onShowFocusHighlight: (value) => setState(() => focus = value),
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              tap?.call();
              return null;
            },
          ),
        },
        mouseCursor: tap == null
            ? SystemMouseCursors.basic
            : SystemMouseCursors.click,
        child: GestureDetector(
          excludeFromSemantics: true,
          behavior: HitTestBehavior.opaque,
          onTap: tap,
          onTapDown: tap == null ? null : (_) => press(true),
          onTapUp: tap == null ? null : (_) => press(false),
          onTapCancel: tap == null ? null : () => press(false),
          child: AnimatedScale(
            scale: down && !MediaQuery.disableAnimationsOf(context) ? .98 : 1,
            duration: ease(context, 110),
            curve: Curves.easeOut,
            child: AnimatedOpacity(
              duration: ease(context, 100),
              opacity: down ? .76 : 1,
              child: Container(
                constraints: const BoxConstraints(minHeight: 44, minWidth: 44),
                foregroundDecoration: focus
                    ? BoxDecoration(
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: accent, width: 2),
                      )
                    : null,
                child: Align(
                  widthFactor: 1,
                  heightFactor: 1,
                  child: widget.child,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Widget tapIcon(
  String name,
  String label,
  VoidCallback? tap, {
  Color color = accent,
  bool? selected,
}) => Press(
  tap,
  glyph(name, 20, tap == null ? muted : color),
  label: label,
  selected: selected,
);
Widget link(
  String title,
  VoidCallback? tap, {
  Color color = accent,
  bool underline = false,
}) => Press(
  tap,
  Padding(
    padding: const EdgeInsets.symmetric(horizontal: 4),
    child: Text(
      title,
      textAlign: TextAlign.center,
      style: strong.copyWith(
        fontSize: 15,
        color: tap == null ? muted : color,
        decoration: underline ? TextDecoration.underline : TextDecoration.none,
      ),
    ),
  ),
);
Widget primary(
  String label,
  VoidCallback? tap, {
  bool secondary = false,
  bool danger = false,
  bool compact = false,
  String? icon,
}) {
  final fill = tap == null
      ? well
      : danger
      ? dangerTint
      : secondary
      ? selectionTint
      : primaryBlue;
  final color = tap == null
      ? muted
      : danger
      ? risk
      : secondary
      ? accent
      : paper;
  final title = Text(
    label,
    textAlign: TextAlign.center,
    style: strong.copyWith(color: color),
  );
  return Press(
    tap,
    Container(
      width: compact ? null : double.infinity,
      alignment: compact ? null : Alignment.center,
      decoration: surface(fill, 26),
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 22 : 16,
        vertical: compact ? 12 : 14,
      ),
      child: icon == null
          ? title
          : Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                glyph(icon, 20, color),
                space,
                Flexible(child: title),
              ],
            ),
    ),
  );
}

Widget actionPair(
  Widget first,
  Widget second, {
  bool emphasizeSecond = false,
}) => LayoutBuilder(
  builder: (c, box) {
    if (large(c) || box.maxWidth < (emphasizeSecond ? 305 : 280)) {
      return stackOf([first, second], gap: 10);
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(flex: 3, child: first),
        space,
        Expanded(flex: emphasizeSecond ? 5 : 3, child: second),
      ],
    );
  },
);

Widget fileFilters(
  List<String> labels,
  String current,
  ValueChanged<String> select, {
  bool expand = false,
}) => LayoutBuilder(
  builder: (c, box) {
    final textSize = MediaQuery.textScalerOf(c).scale(14);
    final segmentWidth = expand
        ? 76.0
        : labels.length == 2
        ? 92.0
        : 62.0;
    final width = segmentWidth * labels.length * math.max(1.0, textSize / 14);
    if (large(c) || box.maxWidth < width) {
      return Wrap(
        spacing: 6,
        children: [
          for (final title in labels)
            option(title, title == current, () => select(title)),
        ],
      );
    }
    final duration = ease(c, 155);
    return SizedBox(
      width: expand ? box.maxWidth : width,
      height: 44,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Container(
            margin: const EdgeInsets.symmetric(vertical: 3),
            padding: const EdgeInsets.all(3),
            decoration: surface(well),
            child: AnimatedAlign(
              duration: duration,
              curve: Curves.easeOutCubic,
              alignment: AlignmentDirectional(
                2 * labels.indexOf(current) / (labels.length - 1) - 1,
                0,
              ),
              child: FractionallySizedBox(
                widthFactor: 1 / labels.length,
                heightFactor: 1,
                child: DecoratedBox(decoration: surface(actionFill)),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final title in labels)
                  Expanded(
                    child: Press(
                      () => select(title),
                      AnimatedDefaultTextStyle(
                        duration: duration,
                        style: strong.copyWith(
                          fontSize: 14,
                          color: title == current ? actionInk : muted,
                          fontWeight: title == current
                              ? FontWeight.w700
                              : FontWeight.w500,
                        ),
                        child: Text(title),
                      ),
                      selected: title == current,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  },
);

Widget featureSurface(Widget child) => Container(
  clipBehavior: Clip.antiAlias,
  decoration: surface(paper),
  child: child,
);

Widget moonLandscape() => AspectRatio(
  aspectRatio: landscapeRatio,
  child: art('MoonFox', fit: BoxFit.cover),
);

Widget smallAction(String title, {bool filled = false}) => Container(
  decoration: surface(filled ? actionFill : selectionTint, 24),
  padding: EdgeInsets.symmetric(
    horizontal: filled ? 20 : 11,
    vertical: filled ? 11 : 8,
  ),
  child: Text(
    title,
    textAlign: TextAlign.center,
    style: strong.copyWith(
      fontSize: filled ? 15 : 14,
      color: filled ? actionInk : accent,
    ),
  ),
);

Widget option(String title, bool selected, VoidCallback tap) => Press(
  tap,
  Container(
    decoration: surface(selected ? actionFill : well, 22),
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
    child: Text(
      title,
      style: body.copyWith(
        fontSize: 14,
        fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
        color: selected ? actionInk : muted,
      ),
    ),
  ),
  selected: selected,
);
Widget dot(bool selected) => Container(
  width: 24,
  height: 24,
  alignment: Alignment.center,
  decoration: BoxDecoration(
    shape: BoxShape.circle,
    color: selected ? accent : paper,
    border: Border.all(color: selected ? accent : muted, width: 1.3),
  ),
  child: selected ? glyph('Check', 15, paper) : null,
);
Widget line(
  String title,
  String? icon,
  VoidCallback? tap, {
  String? detail,
  Widget? end,
  bool danger = false,
  int? maxLines,
}) => Press(
  tap,
  Container(
    constraints: const BoxConstraints(minHeight: 58),
    padding: const EdgeInsets.symmetric(vertical: 7),
    child: Row(
      children: [
        if (icon != null) ...[
          SizedBox(
            width: 27,
            child: icon.startsWith('Paper')
                ? art(icon, height: 24)
                : glyph(icon, 20, danger ? risk : accent),
          ),
          space,
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                maxLines: maxLines,
                overflow: maxLines == null ? null : TextOverflow.ellipsis,
                style: body.copyWith(
                  fontWeight: FontWeight.w500,
                  color: danger ? risk : ink,
                ),
              ),
              if (detail != null) ...[
                const SizedBox(height: 2),
                Text(detail, style: small),
              ],
            ],
          ),
        ),
        space,
        end ?? arrow(),
      ],
    ),
  ),
);
Widget busyText([String title = 'Loading…']) => Center(
  child: Padding(
    padding: const EdgeInsets.all(22),
    child: Semantics(liveRegion: true, child: Text(title, style: small)),
  ),
);
Widget failed(String issue, VoidCallback retry) => inset(
  stackOf([
    Text(
      issue,
      textAlign: TextAlign.center,
      style: body.copyWith(color: risk),
    ),
    link('Try again', retry),
  ], gap: 4),
  12,
  16,
);
Widget meter(double fraction, String label) => Semantics(
  label: label,
  value: '${(fraction * 100).round()}%',
  child: ClipRRect(
    borderRadius: BorderRadius.circular(8),
    child: LinearProgressIndicator(
      minHeight: 6,
      value: fraction.clamp(0, 1).toDouble(),
      color: indicator,
      backgroundColor: well,
    ),
  ),
);

class Empty extends StatelessWidget {
  const Empty(
    this.printName,
    this.title,
    this.detail, {
    this.action,
    this.tap,
    this.feature = false,
    super.key,
  });
  final String printName, title, detail;
  final String? action;
  final VoidCallback? tap;
  final bool feature;
  @override
  Widget build(BuildContext context) => inset(
    Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 350),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            art(
              printName,
              width: feature ? 192 : 134,
              height: feature ? (printName == 'EmptyStar' ? 194 : 154) : 104,
            ),
            SizedBox(height: feature ? 26 : 18),
            Semantics(
              header: true,
              child: Text(
                title,
                textAlign: TextAlign.center,
                style: heading.copyWith(fontSize: feature ? 25 : 21),
              ),
            ),
            little,
            Text(
              detail,
              textAlign: TextAlign.center,
              style: body.copyWith(color: muted),
            ),
            if (action != null) ...[
              const SizedBox(height: 24),
              primary(action!, tap, compact: true),
            ],
          ],
        ),
      ),
    ),
    18,
    24,
  );
}

Widget centered(Widget content) => LayoutBuilder(
  builder: (c, b) => SingleChildScrollView(
    child: ConstrainedBox(
      constraints: BoxConstraints(minHeight: b.maxHeight),
      child: Center(child: content),
    ),
  ),
);
Widget illustratedSummary(String image, Widget child) => Container(
  decoration: surface(well),
  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
  child: LayoutBuilder(
    builder: (c, box) => Row(
      children: [
        Expanded(child: child),
        if (!large(c) && box.maxWidth >= 255) ...[
          space,
          art(image, width: 108, height: 82),
        ],
      ],
    ),
  ),
);

Widget field(
  TextEditingController controller,
  String hint, {
  ValueChanged<String>? onChanged,
  ValueChanged<String>? submit,
  bool search = false,
  bool focus = false,
  int lines = 1,
}) => Container(
  decoration: surface(search ? paper : well, search ? 32 : 18),
  padding: const EdgeInsetsDirectional.only(start: 14, end: 6),
  child: Row(
    children: [
      if (search) ...[glyph('Search', 18, muted), space],
      Expanded(
        child: TextField(
          controller: controller,
          autofocus: focus,
          style: body,
          autocorrect: !search,
          minLines: 1,
          maxLines: lines,
          keyboardType: lines > 1
              ? TextInputType.multiline
              : TextInputType.text,
          textInputAction: submit != null && search
              ? TextInputAction.search
              : lines > 1
              ? TextInputAction.newline
              : TextInputAction.done,
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: body.copyWith(color: muted),
            border: InputBorder.none,
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(vertical: 14),
          ),
          onChanged: onChanged,
          onSubmitted: submit,
        ),
      ),
      ValueListenableBuilder(
        valueListenable: controller,
        builder: (c, v, _) => v.text.isEmpty
            ? const SizedBox.shrink()
            : tapIcon('Close', 'Clear text', () {
                controller.clear();
                onChanged?.call('');
              }),
      ),
    ],
  ),
);

class Choice {
  const Choice(
    this.value,
    this.title,
    this.icon, {
    this.detail,
    this.danger = false,
    this.selected = false,
  });
  final String value, title;
  final String? icon, detail;
  final bool danger, selected;
}

Future<T?> panel<T>(
  BuildContext context,
  String title,
  WidgetBuilder content, {
  bool dismiss = true,
  RouteSettings? settings,
}) => showModalBottomSheet<T>(
  context: context,
  routeSettings: settings,
  isScrollControlled: true,
  useSafeArea: true,
  isDismissible: dismiss,
  enableDrag: dismiss,
  backgroundColor: page,
  barrierColor: ink.withValues(alpha: .20),
  elevation: 0,
  constraints: const BoxConstraints(maxWidth: 580),
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
  ),
  builder: (c) => SafeArea(
    top: false,
    child: Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(c).bottom),
      child: Band(
        bottom: true,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 22),
          child: DefaultTextStyle(
            style: body,
            child: stackOf([
              Row(
                children: [
                  Expanded(child: Text(title, style: heading)),
                  if (dismiss)
                    tapIcon('Close', 'Close', () => Navigator.pop(c)),
                ],
              ),
              content(c),
            ]),
          ),
        ),
      ),
    ),
  ),
);
Future<String?> menu(
  BuildContext c,
  String title,
  List<Choice> choices, {
  Entry? file,
}) => panel<String>(
  c,
  title,
  (ctx) => stackOf([
    if (file != null) fileSummary(ctx, file),
    group([
      for (final choice in choices)
        line(
          choice.title,
          choice.icon,
          () => Navigator.pop(ctx, choice.value),
          detail: choice.detail,
          danger: choice.danger,
          end: choice.selected ? glyph('Check', 18) : null,
        ),
    ]),
  ]),
);
Future<bool> confirm(
  BuildContext c,
  String title,
  String detail,
  String action, {
  bool danger = true,
}) async =>
    await panel<bool>(
      c,
      title,
      (ctx) => stackOf([
        Text(detail, style: body.copyWith(color: muted)),
        primary(action, () => Navigator.pop(ctx, true), danger: danger),
        link('Cancel', () => Navigator.pop(ctx, false)),
      ]),
    ) ==
    true;

class Screen extends StatelessWidget {
  const Screen(
    this.child, {
    this.leading,
    this.actions = const [],
    this.footer,
    this.max = 800,
    this.header = true,
    this.featured = false,
    this.footerOnCanvas = false,
    super.key,
  });
  final Widget child;
  final String? leading;
  final List<Widget> actions;
  final Widget? footer;
  final double max;
  final bool header, featured, footerOnCanvas;

  Widget _heading(BuildContext context, BoxConstraints box) {
    final stacked =
        actions.isNotEmpty && (large(context) || box.maxWidth < 270);
    final tools = Wrap(
      alignment: WrapAlignment.end,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: actions,
    );
    final row = Row(
      children: [
        tapIcon('Back', 'Go back', () => Navigator.maybePop(context)),
        Expanded(
          child: leading == null
              ? const SizedBox()
              : Semantics(
                  header: true,
                  child: Text(
                    leading!,
                    style: featured && !large(context) && box.maxWidth >= 320
                        ? heading
                        : strong,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
        ),
        if (!stacked && actions.isNotEmpty)
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: box.maxWidth * .55),
            child: tools,
          ),
      ],
    );
    return stacked ? stackOf([row, tools], gap: 0) : row;
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: max),
          child: DefaultTextStyle(
            style: body,
            child: LayoutBuilder(
              builder: (c, available) {
                Widget bounded(Widget item, double fraction) => ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: available.maxHeight * fraction,
                  ),
                  child: SingleChildScrollView(primary: false, child: item),
                );
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (header)
                      bounded(
                        Band(
                          child: inset(LayoutBuilder(builder: _heading), 10, 5),
                        ),
                        .32,
                      ),
                    Expanded(child: child),
                    if (footer != null)
                      bounded(
                        DecoratedBox(
                          decoration: featured && !footerOnCanvas
                              ? const BoxDecoration(color: paper)
                              : const BoxDecoration(),
                          child: Band(
                            bottom: true,
                            child: inset(
                              footer!,
                              featured
                                  ? 20
                                  : header
                                  ? 18
                                  : 12,
                              featured ? 14 : 8,
                            ),
                          ),
                        ),
                        .44,
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    ),
  );
}

class Band extends StatefulWidget {
  const Band({required this.child, this.bottom = false, super.key});
  final Widget child;
  final bool bottom;
  @override
  State<Band> createState() => _BandState();
}

class _BandState extends State<Band> {
  EdgeInsets pad = EdgeInsets.zero;
  Animation<double>? _cover;

  void _resumeMeasure(AnimationStatus status) {
    if (status != AnimationStatus.dismissed) return;
    _cover?.removeStatusListener(_resumeMeasure);
    setState(() => _cover = null);
  }

  @override
  void dispose() {
    _cover?.removeStatusListener(_resumeMeasure);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final route = ModalRoute.of(context);
    return ValueListenableBuilder(
      valueListenable: layoutInfo,
      builder: (c, info, _) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !identical(info, layoutInfo.value)) return;
          final cover = route is PageRoute ? route.secondaryAnimation : null;
          if (cover != null && !cover.isDismissed) {
            if (_cover != cover) {
              _cover?.removeStatusListener(_resumeMeasure);
              _cover = cover..addStatusListener(_resumeMeasure);
            }
            return;
          }
          final box = context.findRenderObject();
          if (box is! RenderBox || !box.attached || !box.hasSize) return;
          final page = Scaffold.maybeOf(context)?.context.findRenderObject();
          if (route is PageRoute && (page == null || !page.attached)) return;
          final frame =
              box.localToGlobal(Offset.zero, ancestor: page) & box.size;
          final band = Rect.fromLTRB(
            frame.left,
            frame.top + (widget.bottom ? pad.bottom : 0),
            frame.right,
            frame.bottom - (widget.bottom ? 0 : pad.top),
          );
          var left = 0.0, right = 0.0, top = 0.0, bottom = 0.0;
          if ((size.width - (info['width'] ?? 0)).abs() < 1 &&
              (size.height - (info['height'] ?? 0)).abs() < 1) {
            left = math.max(
              0.0,
              (info['left'] as num).toDouble() - frame.left - 10,
            );
            right = math.max(
              0.0,
              (info['right'] as num).toDouble() -
                  (size.width - frame.right) -
                  10,
            );
            for (final region in info['regions'] as List) {
              final rect = Rect.fromLTRB(
                region[0],
                region[1],
                region[2],
                region[3],
              );
              if (!band.overlaps(rect)) continue;
              final a = rect.left - band.left, b = band.right - rect.right;
              if (math.max(a, b) >= math.min(280, band.width * .75)) {
                if (a > b || (a == b && info['edge'] == 'leading')) {
                  right = math.max(right, band.right - rect.left);
                } else {
                  left = math.max(left, rect.right - band.left);
                }
              } else if (widget.bottom) {
                bottom = math.max(bottom, band.bottom - rect.top);
              } else {
                top = math.max(top, rect.bottom - band.top);
              }
            }
          }
          final next = EdgeInsets.fromLTRB(
            left,
            math.min(top, size.height * .3),
            right,
            math.min(bottom, size.height * .3),
          );
          if (pad != next) setState(() => pad = next);
        });
        return Padding(padding: pad, child: widget.child);
      },
    );
  }
}

class PullToRefresh extends StatefulWidget {
  const PullToRefresh({
    required this.onRefresh,
    required this.child,
    super.key,
  });
  final Future<void> Function() onRefresh;
  final Widget child;
  @override
  State<PullToRefresh> createState() => _PullToRefreshState();
}

class _PullToRefreshState extends State<PullToRefresh> {
  RefreshIndicatorStatus? status;
  @override
  Widget build(BuildContext context) {
    final label = switch (status) {
      RefreshIndicatorStatus.armed => 'Release to refresh',
      RefreshIndicatorStatus.refresh ||
      RefreshIndicatorStatus.snap => 'Refreshing…',
      _ => null,
    };
    return Stack(
      fit: StackFit.expand,
      children: [
        RefreshIndicator.noSpinner(
          onRefresh: widget.onRefresh,
          onStatusChange: (s) {
            if (mounted) setState(() => status = s);
          },
          child: widget.child,
        ),
        IgnorePointer(
          child: Align(
            alignment: Alignment.topCenter,
            child: AnimatedSwitcher(
              duration: ease(context, 140),
              child: label == null
                  ? const SizedBox.shrink()
                  : Semantics(
                      liveRegion: true,
                      child: Container(
                        margin: const EdgeInsets.symmetric(
                          vertical: 6,
                          horizontal: 14,
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 6,
                        ),
                        decoration: surface(selectionTint, 24),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            art('FoxRest', width: 30, height: 30),
                            space,
                            Flexible(
                              child: Text(
                                label,
                                style: strong.copyWith(
                                  fontSize: 14,
                                  color: accent,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
            ),
          ),
        ),
      ],
    );
  }
}
