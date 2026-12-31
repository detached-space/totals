import 'package:flutter/material.dart';
import 'package:totals/_redesign/theme/app_colors.dart';

/// A question with what it is about under it. Once the question has scrolled
/// away, it stays as one short line at the top, so people always see what
/// they are answering.
class TeachQuestionScroll extends StatefulWidget {
  const TeachQuestionScroll({
    super.key,
    this.label,
    required this.title,
    this.subtitle,
    required this.child,
  });

  /// The small line above the question.
  final String? label;
  final String title;
  final String? subtitle;
  final Widget child;

  /// How much of the top the short line covers.
  static double pinnedHeight(BuildContext context) =>
      MediaQuery.textScalerOf(context).scale(_pinnedSize) * 1.3 + 14;

  static const double _pinnedSize = 15;

  @override
  State<TeachQuestionScroll> createState() => _TeachQuestionScrollState();
}

class _TeachQuestionScrollState extends State<TeachQuestionScroll> {
  static const Duration _change = Duration(milliseconds: 160);

  final ScrollController _controller = ScrollController();
  final GlobalKey _title = GlobalKey();
  bool _isPinned = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onScroll);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onScroll() {
    final title = _title.currentContext?.findRenderObject();
    final view = context.findRenderObject();
    if (title is! RenderBox || view is! RenderBox) return;
    // As soon as the edge begins to cut the letters.
    final isPinned = title.localToGlobal(Offset.zero, ancestor: view).dy < -4;
    if (isPinned != _isPinned) setState(() => _isPinned = isPinned);
  }

  @override
  Widget build(BuildContext context) {
    final label = widget.label;
    final subtitle = widget.subtitle;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(
          child: SingleChildScrollView(
            controller: _controller,
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (label != null) ...[
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.3,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.3,
                      color: AppColors.accent(context),
                    ),
                  ),
                  const SizedBox(height: 7),
                ],
                // Read out as soon as it's there.
                Semantics(
                  container: true,
                  header: true,
                  liveRegion: true,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      AnimatedOpacity(
                        key: _title,
                        opacity: _isPinned ? 0 : 1,
                        duration: _change,
                        alwaysIncludeSemantics: true,
                        child: Text(
                          widget.title,
                          style: TextStyle(
                            fontSize: 24,
                            height: 1.2,
                            fontWeight: FontWeight.w800,
                            color: AppColors.textPrimary(context),
                          ),
                        ),
                      ),
                      if (subtitle != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          subtitle,
                          style: TextStyle(
                            fontSize: 14,
                            height: 1.35,
                            color: AppColors.textSecondary(context),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                widget.child,
              ],
            ),
          ),
        ),
        // A little over the edge, or a line of what scrolls under it shows
        // where the edge isn't on a whole pixel.
        Positioned(
          top: -1,
          left: 0,
          right: 0,
          child: IgnorePointer(
            child: ExcludeSemantics(
              child: AnimatedSwitcher(
                duration: _change,
                child: _isPinned
                    ? _buildPinned(context)
                    : const SizedBox(width: double.infinity),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildPinned(BuildContext context) {
    return Container(
      width: double.infinity,
      height: TeachQuestionScroll.pinnedHeight(context) + 1,
      padding: const EdgeInsets.fromLTRB(20, 5, 20, 8),
      alignment: Alignment.centerLeft,
      decoration: BoxDecoration(
        color: AppColors.background(context),
        border: Border(
          bottom: BorderSide(color: AppColors.borderColor(context)),
        ),
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Text(
          widget.title,
          maxLines: 1,
          style: TextStyle(
            fontSize: TeachQuestionScroll._pinnedSize,
            height: 1.3,
            fontWeight: FontWeight.w700,
            color: AppColors.textPrimary(context),
          ),
        ),
      ),
    );
  }
}
