import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_widgets.dart';
import 'package:totals/_redesign/theme/app_colors.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/utils/app_date_format.dart';
import 'package:totals/utils/sms_template_builder.dart';

enum TeachWordState {
  plain,

  /// Can be the answer to the question on screen.
  lit,

  /// Is the answer to it.
  picked,

  /// The answer to another question.
  answered,
}

/// How a word of the message looks.
class TeachWordLook {
  const TeachWordLook(
    this.state, {
    this.label,
    this.begins = true,
    this.ends = true,
  });

  static const TeachWordLook plain = TeachWordLook(TeachWordState.plain);
  static const TeachWordLook lit = TeachWordLook(TeachWordState.lit);

  final TeachWordState state;

  /// The small name above it, like "Amount".
  final String? label;

  /// Whether it is the first and the last word of an answer, which can be a
  /// name of three words.
  final bool begins;
  final bool ends;
}

/// The bubble a message is shown in: who it is from, when it came and
/// [child], its text.
class TeachMessageBubble extends StatelessWidget {
  const TeachMessageBubble({
    super.key,
    required this.bank,
    required this.address,
    required this.date,
    required this.child,
    this.trailing,
    this.onTap,
  });

  final Bank bank;
  final String address;
  final DateTime? date;
  final Widget child;

  /// After the date.
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    const corners = BorderRadius.only(
      topLeft: Radius.circular(18),
      topRight: Radius.circular(18),
      bottomRight: Radius.circular(18),
      bottomLeft: Radius.circular(4),
    );
    final date = this.date;
    final trailing = this.trailing;
    return Material(
      color: AppColors.cardColor(context),
      borderRadius: corners,
      child: InkWell(
        onTap: onTap,
        borderRadius: corners,
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          decoration: BoxDecoration(
            borderRadius: corners,
            border: Border.all(color: AppColors.borderColor(context)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  TeachBankAvatar(bank: bank, label: bank.shortName, size: 22),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      address,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textSecondary(context),
                      ),
                    ),
                  ),
                  if (date != null) ...[
                    const SizedBox(width: 8),
                    Text(
                      AppDateFormat.monthDay(date, context: context),
                      style: TextStyle(
                        fontSize: 11,
                        color: AppColors.textAnswered(context),
                      ),
                    ),
                  ],
                  if (trailing != null) ...[
                    const SizedBox(width: 4),
                    trailing,
                  ],
                ],
              ),
              const SizedBox(height: 4),
              child,
            ],
          ),
        ),
      ),
    );
  }
}

/// The words of a message, spaced as in the SMS itself, each of them a button
/// when [onTap] is given.
///
/// There is always room above a word for its small name, and a word looks no
/// bolder when it's picked, so nothing moves under the finger. That room and
/// the marks beside a word belong to it as well: a 5 alone is hard to hit.
class TeachMessageWords extends StatefulWidget {
  const TeachMessageWords({
    super.key,
    required this.tokens,
    required this.lookOf,
    this.onTap,
    this.hinted = const <int>{},
    this.hintRun = 0,
    this.shaken,
    this.shakeRun = 0,
    this.inView = const <int>{},
    this.inViewRun = 0,
    this.coveredAbove = 0,
  });

  final List<SmsToken> tokens;
  final TeachWordLook Function(int index) lookOf;
  final ValueChanged<int>? onTap;

  /// The words "Show me" points at.
  final Set<int> hinted;
  final int hintRun;

  /// The word of the last tap that didn't count.
  final int? shaken;
  final int shakeRun;

  /// Words to scroll to, once per [inViewRun], when they can't be seen.
  final Set<int> inView;
  final int inViewRun;

  /// How much of the top of the scroll view is under something else.
  final double coveredAbove;

  @override
  State<TeachMessageWords> createState() => _TeachMessageWordsState();
}

class _TeachMessageWordsState extends State<TeachMessageWords> {
  static const double _fontSize = 15;

  /// The panel under the message takes 200 ms to open. Before that, a word it
  /// is going to cover still looks visible.
  static const Duration _panelOpens = Duration(milliseconds: 240);

  late final List<_Line> _lines = _Line.of(widget.tokens);
  late final List<GlobalKey> _keys = [
    for (final _ in widget.tokens) GlobalKey(),
  ];
  Timer? _scrolling;

  @override
  void initState() {
    super.initState();
    if (widget.inView.isNotEmpty) _scrollSoon();
  }

  @override
  void didUpdateWidget(TeachMessageWords oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.inViewRun != oldWidget.inViewRun && widget.inView.isNotEmpty) {
      _scrollSoon();
    }
  }

  @override
  void dispose() {
    _scrolling?.cancel();
    super.dispose();
  }

  void _scrollSoon() {
    _scrolling?.cancel();
    _scrolling = Timer(_panelOpens, _scrollToWords);
  }

  void _scrollToWords() {
    if (!mounted) return;
    final position = Scrollable.maybeOf(context)?.position;
    if (position == null) return;
    // The offsets at which the first word is at the top and the last one at
    // the bottom.
    double? atTop;
    double? atBottom;
    for (final index in widget.inView) {
      final box = _keys[index].currentContext?.findRenderObject();
      if (box is! RenderBox) continue;
      final viewport = RenderAbstractViewport.of(box);
      final top = viewport.getOffsetToReveal(box, 0).offset;
      final bottom = viewport.getOffsetToReveal(box, 1).offset;
      atTop = math.min(atTop ?? top, top);
      atBottom = math.max(atBottom ?? bottom, bottom);
    }
    if (atTop == null || atBottom == null) return;
    const room = 12.0;
    final highest = atTop - widget.coveredAbove;
    final double target;
    if (position.pixels > highest) {
      target = highest - room;
    } else if (position.pixels < atBottom) {
      target = math.min(atBottom + room, highest - room);
    } else {
      return;
    }
    position.animateTo(
      target.clamp(position.minScrollExtent, position.maxScrollExtent),
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final metrics = _Metrics(
      halfSpace: _widthOfSpace(context, scaler) / 2,
      line: StrutStyle(
        fontFamily: DefaultTextStyle.of(context).style.fontFamily,
        fontSize: _fontSize,
        height: 1.3,
        forceStrutHeight: true,
      ),
      labelRoom: scaler.scale(_Metrics.labelSize) + 0.5,
    );
    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final line in _lines) ...[
          if (line.isAfterBlank) const SizedBox(height: 10),
          Wrap(
            children: [
              for (final chunk in line.chunks) _buildChunk(chunk, metrics),
            ],
          ),
        ],
      ],
    );
    if (widget.onTap != null) return words;
    // Only to read: one text for a screen reader, not a word at a time.
    return Semantics(
      container: true,
      label: [for (final token in widget.tokens) token.text].join(),
      excludeSemantics: true,
      child: words,
    );
  }

  double _widthOfSpace(BuildContext context, TextScaler scaler) {
    double widthOf(String text) {
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: DefaultTextStyle.of(context)
              .style
              .merge(const TextStyle(fontSize: _fontSize)),
        ),
        textScaler: scaler,
        textDirection: Directionality.of(context),
      )..layout();
      final width = painter.width;
      painter.dispose();
      return width;
    }

    return widthOf('a a') - widthOf('aa');
  }

  /// Words and marks with no space between them. They stay on one line, but a
  /// link or a long number can be wider than the screen.
  Widget _buildChunk(List<int> chunk, _Metrics metrics) {
    int length(int index) => widget.tokens[index].text.length;
    final longest = chunk.reduce((a, b) => length(b) > length(a) ? b : a);
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        for (final index in chunk)
          if (index == longest)
            Flexible(child: _buildWord(index, chunk, metrics))
          else
            _buildWord(index, chunk, metrics),
      ],
    );
  }

  Widget _buildWord(int index, List<int> chunk, _Metrics metrics) {
    final text = widget.tokens[index].text;
    final look = widget.lookOf(index);
    final label = look.label;
    final isLit = look.state == TeachWordState.lit;
    final isPicked = look.state == TeachWordState.picked;
    final isHinted = widget.hinted.contains(index) && !isPicked;
    // Half of the space goes to the word before it, half to the one after.
    final left = index == chunk.first ? metrics.halfSpace : 0.0;
    final right = index == chunk.last ? metrics.halfSpace : 0.0;

    // What is behind a word reaches a little over the mark beside it, like
    // the comma in "5,", and takes no room of its own. Two words keep a gap
    // between them, unless they belong together.
    Widget behind(
      Widget child, {
      required bool begins,
      required bool ends,
      double joint = 0,
    }) {
      double edge(double room, {required bool isEnd}) =>
          !isEnd ? -joint : (room == 0 ? -1.5 : 0.5);
      return Positioned(
        left: edge(left, isEnd: begins),
        right: edge(right, isEnd: ends),
        top: metrics.labelRoom,
        bottom: 0,
        child: child,
      );
    }

    final hintBegins = !_isHintedToo(index, -1);
    final hintEnds = !_isHintedToo(index, 1);

    Widget word = Stack(
      key: _keys[index],
      clipBehavior: Clip.none,
      children: [
        behind(
          AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            decoration: BoxDecoration(
              color: switch (look.state) {
                TeachWordState.picked => AppColors.accentFill(context),
                TeachWordState.lit => AppColors.accent(context)
                    .withValues(alpha: AppColors.isDark(context) ? 0.16 : 0.09),
                _ => Colors.transparent,
              },
              borderRadius: isLit
                  ? const BorderRadius.vertical(top: Radius.circular(4))
                  : BorderRadius.horizontal(
                      left: Radius.circular(look.begins ? 5 : 0),
                      right: Radius.circular(look.ends ? 5 : 0),
                    ),
            ),
          ),
          begins: look.begins,
          ends: look.ends,
          // Over each other, or the edge between two words shows as a line.
          joint: 0.5,
        ),
        if (isHinted)
          behind(
            _HintRing(
              key: ValueKey('hint-${widget.hintRun}-$index'),
              begins: hintBegins,
              ends: hintEnds,
            ),
            begins: hintBegins,
            ends: hintEnds,
          )
        else if (isLit)
          behind(
            Align(
              alignment: Alignment.bottomCenter,
              child: Container(height: 1.5, color: _lineUnder(context)),
            ),
            begins: true,
            ends: true,
          ),
        Padding(
          padding: EdgeInsets.fromLTRB(left, metrics.labelRoom, right, 2.5),
          child: Text(
            text,
            // Every word is a text of its own. Without this, words in two
            // scripts side by side wouldn't stand on one line.
            strutStyle: metrics.line,
            style: TextStyle(
              fontSize: _fontSize,
              height: 1.3,
              color: switch (look.state) {
                TeachWordState.picked => AppColors.onAccent(context),
                TeachWordState.answered => AppColors.textAnswered(context),
                _ => AppColors.textPrimary(context),
              },
            ),
          ),
        ),
        if (label != null)
          // Free to be wider than a short number: it never pushes the words
          // beside it away.
          Positioned(
            left: left,
            top: 0,
            child: Text(
              label.toUpperCase(),
              maxLines: 1,
              softWrap: false,
              style: TextStyle(
                fontSize: _Metrics.labelSize,
                height: 1,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.4,
                color: isPicked
                    ? AppColors.accentFill(context)
                    : AppColors.textAnswered(context),
              ),
            ),
          ),
      ],
    );
    if (index == widget.shaken) {
      word = _Shake(key: ValueKey('shake-${widget.shakeRun}'), child: word);
    }

    final onTap = widget.onTap;
    if (onTap == null) return word;
    if (!SmsTokenizer.hasAlnum(text)) {
      final beside = _wordBeside(index, chunk);
      return ExcludeSemantics(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: beside == null ? null : () => onTap(beside),
          child: word,
        ),
      );
    }
    return Semantics(
      container: true,
      button: true,
      selected: isPicked,
      label: label == null ? text : '$label: $text',
      onTap: () => onTap(index),
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => onTap(index),
        child: word,
      ),
    );
  }

  /// 3:1 or more on a card, with the tint of a lit word above it too.
  static Color _lineUnder(BuildContext context) => AppColors.isDark(context)
      ? AppColors.darkAccent.withValues(alpha: 0.62)
      : AppColors.primaryLight;

  /// The word a mark stands beside: the 5 in "5,". Not one that is already
  /// the answer to another question.
  int? _wordBeside(int mark, List<int> chunk) {
    bool isWord(int index) => SmsTokenizer.hasAlnum(widget.tokens[index].text);
    final at = chunk.indexOf(mark);
    final word = chunk.sublist(0, at).where(isWord).lastOrNull ??
        chunk.sublist(at).where(isWord).firstOrNull;
    if (word == null) return null;
    return widget.lookOf(word).state == TeachWordState.answered ? null : word;
  }

  /// Whether the word before (-1) or after (1) [index] is hinted as well.
  bool _isHintedToo(int index, int direction) {
    final beside = direction < 0
        ? SmsWording.previousToken(widget.tokens, index)
        : SmsWording.nextToken(widget.tokens, index);
    return beside != null && widget.hinted.contains(beside);
  }
}

class _Metrics {
  const _Metrics({
    required this.halfSpace,
    required this.line,
    required this.labelRoom,
  });

  static const double labelSize = 10;

  final double halfSpace;
  final StrutStyle line;

  /// Above every word, whether it has a name now or not.
  final double labelRoom;
}

/// A line of the SMS, as it was sent. On the screen it can take several.
class _Line {
  _Line({required this.isAfterBlank});

  final bool isAfterBlank;

  /// The words and marks that go together, as indices of the tokens.
  final List<List<int>> chunks = <List<int>>[];

  static const int _longChunk = 20;

  static List<_Line> of(List<SmsToken> tokens) {
    final lines = <_Line>[_Line(isAfterBlank: false)];
    List<int>? chunk;
    for (var i = 0; i < tokens.length; i++) {
      final text = tokens[i].text;
      if (tokens[i].isSpace) {
        chunk = null;
        final breaks = '\n'.allMatches(text).length;
        if (breaks > 0) lines.add(_Line(isAfterBlank: breaks > 1));
        continue;
      }
      // An Ethiopic mark ends a word also where no space comes after it, and
      // a message with ፡ between all of its words has no spaces at all.
      final canBreak = chunk != null &&
          ('፡።፣፤፥፦'.contains(tokens[chunk.last].text) ||
              SmsTokenizer.hasAlnum(text) &&
                  tokens[i].start - tokens[chunk.first].start > _longChunk);
      if (chunk == null || canBreak) {
        chunk = <int>[];
        lines.last.chunks.add(chunk);
      }
      chunk.add(i);
    }
    return lines;
  }
}

/// A short side-to-side wobble for a wrong tap.
class _Shake extends StatelessWidget {
  const _Shake({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 420),
      builder: (context, t, child) => Transform.translate(
        offset: Offset(math.sin(t * math.pi * 6) * 5 * (1 - t), 0),
        child: child,
      ),
      child: child,
    );
  }
}

/// A ring around a hinted word that swells twice, then stays.
class _HintRing extends StatelessWidget {
  const _HintRing({super.key, required this.begins, required this.ends});

  /// Several words side by side share one ring.
  final bool begins;
  final bool ends;

  /// Amber doesn't show on white: 2:1. This is 5:1.
  static const Color _onLight = Color(0xFFB45309);

  @override
  Widget build(BuildContext context) {
    final color = AppColors.isDark(context) ? AppColors.amber : _onLight;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 2),
      duration: const Duration(milliseconds: 1500),
      builder: (context, t, _) {
        final dim = 0.5 - 0.5 * math.cos(2 * math.pi * t);
        final side = BorderSide(
          color: color.withValues(alpha: 1 - 0.6 * dim),
          width: 2,
        );
        return IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: AppColors.amber.withValues(alpha: 0.14),
              borderRadius: BorderRadius.horizontal(
                left: Radius.circular(begins ? 5 : 0),
                right: Radius.circular(ends ? 5 : 0),
              ),
              border: Border(
                top: side,
                bottom: side,
                left: begins ? side : BorderSide.none,
                right: ends ? side : BorderSide.none,
              ),
            ),
          ),
        );
      },
    );
  }
}
