import 'package:flutter/material.dart';

/// The film's paper, ink and lettering, independent of the surrounding app.
abstract final class Paper {
  static const cream = Color(0xfff6eedb);
  static const green = Color(0xff1f6b4f);
  static const ink = Color(0xff1e2320);
  static final _ethiopic = RegExp(r'[\u1200-\u139F]');

  static TextStyle type(BuildContext context, String text, double size,
      {Color color = ink, bool hand = false, bool bold = false}) {
    final am = _ethiopic.hasMatch(text);
    final fallback = Theme.of(context).textTheme.bodyMedium?.fontFamily;
    return TextStyle(
      color: color,
      fontFamily: hand ? 'WrappedCaveat' : 'WrappedFell',
      fontFamilyFallback: [
        if (fallback != null) fallback,
        'Noto Sans Ethiopic'
      ],
      fontSize: am ? size * .8 : size,
      height: am ? 1.4 : 1.14,
      leadingDistribution: TextLeadingDistribution.even,
      letterSpacing: am || hand ? 0 : -size * .012,
      fontWeight: bold && hand
          ? FontWeight.w700
          : am && !hand
              ? FontWeight.w600
              : FontWeight.w400,
    );
  }

  static bool still(BuildContext context) =>
      MediaQuery.disableAnimationsOf(context) ||
      MediaQuery.accessibleNavigationOf(context);

  static ButtonStyle iconStyle(Color color) => ButtonStyle(
      splashFactory: NoSplash.splashFactory,
      overlayColor: WidgetStatePropertyAll(color.withValues(alpha: .09)),
      side: WidgetStateProperty.resolveWith((states) =>
          states.contains(WidgetState.focused)
              ? BorderSide(color: color, width: 2)
              : BorderSide.none));
}

/// The same shallow, uneven cut on every piece, with a deeper edge on a page.
class PaperCut extends OutlinedBorder {
  const PaperCut({this.page = false, super.side});
  final bool page;

  @override
  PaperCut copyWith({BorderSide? side}) =>
      PaperCut(page: page, side: side ?? this.side);

  @override
  PaperCut scale(double t) => copyWith(side: side.scale(t));

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) {
    final w = rect.width, h = rect.height;
    final depth = page ? 10.0 : 2.6;
    final path = Path()
      ..moveTo(page ? 0 : 3, depth * .65)
      ..cubicTo(.14 * w, depth, .23 * w, 0, .39 * w, depth * .28)
      ..cubicTo(
          .54 * w, depth * .48, .61 * w, depth * .97, .73 * w, depth * .62)
      ..quadraticBezierTo(.88 * w, depth * .14, page ? w : w - 3, depth * .3);
    if (page) {
      path
        ..lineTo(w, h)
        ..lineTo(0, h);
    } else {
      path
        ..quadraticBezierTo(w - .4, 1, w - .8, 4)
        ..quadraticBezierTo(w - 2, h * .54, w - .5, h - 5)
        ..quadraticBezierTo(w, h - 1, w - 4, h - 1.3)
        ..cubicTo(w * .73, h - 2.8, w * .55, h + .6, w * .34, h - 1)
        ..quadraticBezierTo(w * .19, h - 2.2, 4, h - 1.4)
        ..quadraticBezierTo(.4, h - 1, .8, h - 5)
        ..quadraticBezierTo(2, h * .38, .5, 5)
        ..quadraticBezierTo(.3, 2, 3, depth * .65);
    }
    return (path..close()).shift(rect.topLeft);
  }

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      getOuterPath(rect.deflate(side.width));

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    if (side.style == BorderStyle.solid) {
      canvas.drawPath(getOuterPath(rect.deflate(side.width)), side.toPaint());
    }
  }
}

/// A flat piece of paper, or just the lettering for secondary actions.
class PaperButton extends StatelessWidget {
  const PaperButton(this.label,
      {super.key,
      required this.press,
      this.icon,
      this.fill = Paper.green,
      this.color = Paper.cream,
      this.size = 22,
      this.height = 52,
      this.busy = false,
      this.padding = 14});

  final String label;
  final VoidCallback? press;
  final IconData? icon;
  final Color fill, color;
  final double size, height, padding;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final plain = fill == Colors.transparent;
    final foreground = press == null ? Paper.cream : color;
    final style = Paper.type(context, label, size, color: foreground);
    return TextButton(
      onPressed: press,
      style: ButtonStyle(
        minimumSize: WidgetStatePropertyAll(Size(0, height)),
        padding: WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: padding, vertical: 9)),
        textStyle: WidgetStatePropertyAll(style),
        foregroundColor: WidgetStatePropertyAll(foreground),
        backgroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) return Paper.ink;
          if (states.contains(WidgetState.pressed)) {
            if (plain) return color.withValues(alpha: .08);
            return fill == Paper.cream
                ? Color.lerp(Paper.cream, Paper.green, .07)
                : Paper.ink;
          }
          return fill;
        }),
        side: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.focused)
                ? BorderSide(color: color, width: 2)
                : BorderSide.none),
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        splashFactory: NoSplash.splashFactory,
        animationDuration: Duration.zero,
        shape: const WidgetStatePropertyAll(PaperCut()),
      ),
      child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (busy)
              SizedBox.square(
                  dimension: 17,
                  child: CircularProgressIndicator(
                      value: Paper.still(context) ? .7 : null,
                      color: foreground,
                      strokeWidth: 1.8))
            else if (icon != null)
              Icon(icon, size: 18, color: color),
            if (busy || icon != null) const SizedBox(width: 9),
            Flexible(child: Text(label, textAlign: TextAlign.center)),
          ]),
    );
  }
}

/// A labelled switch whose full row is one target for touch and TalkBack.
class PaperSwitch extends StatelessWidget {
  const PaperSwitch(
      {super.key,
      required this.label,
      required this.value,
      required this.toggle});
  final String label;
  final bool value;
  final ValueChanged<bool> toggle;

  @override
  Widget build(BuildContext context) => MergeSemantics(
          child: InkWell(
        onTap: () => toggle(!value),
        splashFactory: NoSplash.splashFactory,
        overlayColor:
            WidgetStatePropertyAll(Paper.green.withValues(alpha: .12)),
        customBorder: const PaperCut(),
        child: Row(children: [
          Expanded(child: Text(label, style: Paper.type(context, label, 21))),
          Switch(
            value: value,
            onChanged: toggle,
            activeTrackColor: Paper.green,
            activeThumbColor: Paper.cream,
            inactiveTrackColor: Paper.cream,
            inactiveThumbColor: Paper.ink,
            trackOutlineColor:
                WidgetStatePropertyAll(value ? Paper.green : Paper.ink),
            overlayColor:
                WidgetStatePropertyAll(Paper.green.withValues(alpha: .15)),
          ),
        ]),
      ));
}
