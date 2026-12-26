import 'package:flutter/material.dart';

import '../../../core/theme/app_motion.dart';

/// Only the locally submitted turn can claim an entrance. The pane owns
/// the set so recycling a list item cannot replay it.
class AiArrivalScope extends InheritedWidget {
  const AiArrivalScope({super.key, required this.seen, required super.child});
  final Set<String>? seen;

  @override
  bool updateShouldNotify(AiArrivalScope oldWidget) => seen != oldWidget.seen;
}

class AiArrival extends StatefulWidget {
  const AiArrival({
    super.key,
    required this.id,
    required this.child,
    this.bubble = false,
  });
  final String id;
  final Widget child;
  final bool bubble;

  @override
  State<AiArrival> createState() => _AiArrivalState();
}

class _AiArrivalState extends State<AiArrival> {
  bool? _animate;

  bool _motionOff(BuildContext context) =>
      MediaQuery.disableAnimationsOf(context) ||
      MediaQuery.accessibleNavigationOf(context) ||
      context.motion.isOff;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = context.dependOnInheritedWidgetOfExactType<AiArrivalScope>();
    _animate ??= scope?.seen?.add(widget.id) ?? false;
    if (_motionOff(context)) {
      _animate = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_animate != true) return widget.child;
    if (!widget.bubble) {
      return TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: context.motion(const Duration(milliseconds: 150)),
        curve: Curves.easeOutCubic,
        builder: (context, value, child) => Transform.translate(
          offset: Offset(0, 3 * (1 - value)),
          child: Opacity(opacity: .72 + .28 * value, child: child),
        ),
        child: widget.child,
      );
    }
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: context.motion(const Duration(milliseconds: 260)),
      curve: context.motion.curve(const Cubic(0.22, 1.0, 0.36, 1.0)),
      builder: (context, value, child) => Transform.translate(
        offset: Offset(0, 20 * (1 - value)),
        child: Transform.scale(
          scale: 0.97 + 0.03 * value,
          alignment: Alignment.bottomRight,
          child: Opacity(opacity: value, child: child),
        ),
      ),
      child: widget.child,
    );
  }
}
