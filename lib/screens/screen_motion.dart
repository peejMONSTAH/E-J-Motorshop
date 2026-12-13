import 'package:fluent_ui/fluent_ui.dart';

import 'ui.dart';

/// A cached page stays mounted as it fades out, preserving carts and filters.
/// Hidden pages cannot receive input, focus, or accessibility actions.
class ScreenReveal extends StatefulWidget {
  const ScreenReveal({super.key, required this.active, required this.child});
  final bool active;
  final Widget child;

  @override
  State<ScreenReveal> createState() => _ScreenRevealState();
}

class _ScreenRevealState extends State<ScreenReveal>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 380),
    reverseDuration: const Duration(milliseconds: 160),
  );
  late final CurvedAnimation _reveal = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInCubic,
  );
  late final Animation<Offset> _position = Tween(
    begin: const Offset(0, .035),
    end: Offset.zero,
  ).animate(_reveal);

  void _update() {
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = widget.active ? 1 : 0;
    } else if (widget.active) {
      _controller.forward();
    } else {
      _controller.reverse();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _update();
  }

  @override
  void didUpdateWidget(covariant ScreenReveal oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active) _update();
  }

  @override
  void dispose() {
    _reveal.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _controller,
    child: widget.child,
    builder: (context, child) => Offstage(
      offstage: !widget.active && _controller.isDismissed,
      child: IgnorePointer(
        ignoring: !widget.active,
        child: ExcludeFocus(
          excluding: !widget.active,
          child: ExcludeSemantics(
            excluding: !widget.active,
            child: TickerMode(
              enabled: widget.active || !_controller.isDismissed,
              child: FadeTransition(
                opacity: _reveal,
                child: SlideTransition(position: _position, child: child),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// One continuous selection capsule, rather than independently flashing tabs.
class SlidingNavigation extends StatelessWidget {
  const SlidingNavigation({
    super.key,
    required this.labels,
    required this.selected,
    required this.onSelected,
  });
  final List<String> labels;
  final int selected;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final duration = reducedMotion
        ? Duration.zero
        : const Duration(milliseconds: 340);
    const textStyle = TextStyle(fontSize: 12, fontWeight: FontWeight.w600);
    final widths = labels.map((label) {
      final painter = TextPainter(
        text: TextSpan(
          text: label,
          style: textStyle.copyWith(fontFamily: 'Geist'),
        ),
        textScaler: MediaQuery.textScalerOf(context),
        textDirection: Directionality.of(context),
      )..layout();
      final width = painter.width.ceilToDouble() + 32;
      painter.dispose();
      return width;
    }).toList();
    final hasSelection = selected >= 0 && selected < labels.length;
    final target = selected.clamp(0, labels.length - 1);
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: const Color(0xFFF8F8F6),
        border: Border.all(color: Colors.white),
        borderRadius: BorderRadius.circular(32),
      ),
      child: SizedBox(
        height: 44,
        width: widths.fold<double>(0, (sum, width) => sum + width),
        child: Stack(
          children: [
            AnimatedPositioned(
              key: const ValueKey('navigation-indicator'),
              duration: duration,
              curve: Curves.easeOutCubic,
              left: widths
                  .take(target)
                  .fold<double>(0, (sum, width) => sum + width),
              top: 0,
              bottom: 0,
              width: widths[target],
              child: AnimatedOpacity(
                duration: duration,
                opacity: hasSelection ? 1 : 0,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: kInk,
                    borderRadius: BorderRadius.circular(26),
                  ),
                ),
              ),
            ),
            Row(
              children: [
                for (var i = 0; i < labels.length; i++)
                  SizedBox(
                    width: widths[i],
                    height: 44,
                    child: Semantics(
                      selected: selected == i,
                      child: HoverButton(
                        onPressed: () => onSelected(i),
                        builder: (context, states) => AnimatedContainer(
                          duration: reducedMotion
                              ? Duration.zero
                              : const Duration(milliseconds: 140),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: selected != i && states.isHovered
                                ? const Color(0xFFE8E9E5)
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(26),
                            border: Border.all(
                              width: 2,
                              color: states.isFocused
                                  ? const Color(0xFF6B8277)
                                  : Colors.transparent,
                            ),
                          ),
                          child: AnimatedDefaultTextStyle(
                            duration: reducedMotion
                                ? Duration.zero
                                : const Duration(milliseconds: 170),
                            style: textStyle.copyWith(
                              fontFamily: 'Geist',
                              color: selected == i ? Colors.white : kInk,
                            ),
                            child: Text(labels[i]),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
