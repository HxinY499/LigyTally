import 'package:flutter/material.dart';

import '../../core/theme/app_motion.dart';
import '../../core/theme/app_theme.dart';

enum AppButtonVariant { primary, secondary, outline, ghost, destructive }

/// 通栏操作与紧凑操作共用同一套颜色和按压反馈。由 FilledButton 负责
/// 键盘、焦点、点击语义和手势取消，外层只负责绘制与缩放。
class AppButton extends StatefulWidget {
  const AppButton({
    super.key,
    required this.onPress,
    required this.child,
    this.variant = AppButtonVariant.primary,
    this.prefix,
    this.suffix,
    this.loading = false,
    this.compact = false,
    this.accent,
  });

  final VoidCallback? onPress;
  final Widget child;
  final AppButtonVariant variant;
  final Widget? prefix;
  final Widget? suffix;
  final bool loading;
  final bool compact;
  final Color? accent;

  @override
  State<AppButton> createState() => _AppButtonState();
}

class _AppButtonState extends State<AppButton> {
  final _states = WidgetStatesController();
  bool _pressed = false;

  @override
  void initState() {
    super.initState();
    // FilledButton 在构建时还会同步 disabled，只有实际按压才驱动外层动画。
    _states.addListener(() {
      final pressed = _states.value.contains(WidgetState.pressed);
      if (pressed != _pressed && widget.onPress != null && !widget.loading) {
        setState(() => _pressed = pressed);
      }
    });
  }

  @override
  void didUpdateWidget(AppButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.onPress == null || widget.loading) _pressed = false;
  }

  @override
  void dispose() {
    _states.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final variant = widget.variant;
    final solid =
        variant == AppButtonVariant.primary ||
        variant == AppButtonVariant.destructive;
    final accent = variant == AppButtonVariant.destructive
        ? c.danger
        : widget.accent == null || widget.accent == c.primary
        ? c.action
        : widget.accent!;
    final disabled = widget.onPress == null && !widget.loading;
    final bg = disabled
        ? Color.lerp(c.surface, c.muted, .065)!
        : solid
        ? accent
        : variant == AppButtonVariant.secondary
        ? c.fill
        : Colors.transparent;
    final fg = disabled
        ? Color.lerp(c.muted, c.surface, .24)!
        : solid
        ? c.onAction
        : variant == AppButtonVariant.ghost
        ? c.action
        : c.ink;
    final compact = widget.compact;
    final shape = RoundedSuperellipseBorder(
      borderRadius: BorderRadius.circular(
        (compact ? 11 : 15) * context.radii.scale,
      ),
      side: !disabled && variant == AppButtonVariant.outline
          ? BorderSide(color: c.line)
          : BorderSide.none,
    );
    final duration = context.motion(const Duration(milliseconds: 160));
    final raised = solid && !disabled;
    final button = FilledButton(
      statesController: _states,
      onPressed: widget.loading ? null : widget.onPress,
      style: FilledButton.styleFrom(
        foregroundColor: fg,
        disabledForegroundColor: fg,
        backgroundColor: Colors.transparent,
        disabledBackgroundColor: Colors.transparent,
        overlayColor: fg,
        elevation: 0,
        shadowColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        minimumSize: Size(48, compact ? 38 : 50),
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 12 : 16,
          vertical: compact ? 6 : 10,
        ),
        shape: shape.copyWith(side: BorderSide.none),
        textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
          fontSize: compact ? 14 : 16,
          height: 1.25,
          letterSpacing: .15,
          fontWeight: solid ? FontWeight.w600 : FontWeight.w500,
        ),
        iconSize: compact ? 16 : 18,
        animationDuration: duration,
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          ExcludeSemantics(
            excluding: widget.loading,
            child: AnimatedOpacity(
              opacity: widget.loading ? 0 : 1,
              duration: duration,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (widget.prefix != null) ...[
                    widget.prefix!,
                    const SizedBox(width: 7),
                  ],
                  Flexible(child: widget.child),
                  if (widget.suffix != null) ...[
                    const SizedBox(width: 7),
                    widget.suffix!,
                  ],
                ],
              ),
            ),
          ),
          if (widget.loading)
            SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(
                color: fg,
                strokeWidth: 2,
                semanticsLabel: '处理中',
                value: context.motion.isOff ? .75 : null,
              ),
            ),
        ],
      ),
    );
    final down = _pressed;
    final time = down
        ? context.motion(const Duration(milliseconds: 80))
        : duration;
    return AnimatedScale(
      scale: down && !context.motion.isOff ? .97 : 1,
      duration: time,
      curve: Curves.easeOutCubic,
      child: AnimatedContainer(
        duration: time,
        curve: Curves.easeOutCubic,
        decoration: ShapeDecoration(
          shape: shape,
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: raised
                ? [
                    Color.lerp(bg, Colors.white, c.isDark ? .05 : .02)!,
                    Color.lerp(bg, Colors.black, c.isDark ? .03 : .08)!,
                  ]
                : [bg, bg],
          ),
          shadows: raised && !c.isDark && !down
              ? [
                  BoxShadow(
                    color: bg.withValues(alpha: .115),
                    offset: const Offset(0, 2),
                    blurRadius: 6,
                  ),
                  BoxShadow(
                    color: bg.withValues(alpha: .075),
                    offset: const Offset(0, 1),
                    blurRadius: 1,
                  ),
                ]
              : const [],
        ),
        child: button,
      ),
    );
  }
}

class AppIconButton extends StatelessWidget {
  const AppIconButton({
    super.key,
    required this.onPress,
    required this.icon,
    this.variant = AppButtonVariant.outline,
  });

  final VoidCallback? onPress;
  final Widget icon;
  final AppButtonVariant variant;

  @override
  Widget build(BuildContext context) =>
      AppButton(onPress: onPress, variant: variant, compact: true, child: icon);
}

/// 用 InkWell 自己的高亮状态驱动轻微下压。滚动取消手势时立即复位，
/// 保持原始点击区域和原有的长按行为。
class PressableInk extends StatefulWidget {
  const PressableInk({
    super.key,
    required this.child,
    required this.onTap,
    this.onLongPress,
    this.radius,
    this.scale = .99,
  });
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final BorderRadius? radius;
  final double scale;

  @override
  State<PressableInk> createState() => _PressableInkState();
}

class _PressableInkState extends State<PressableInk> {
  bool _down = false;
  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return InkWell(
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      onHighlightChanged: (v) {
        if (mounted) setState(() => _down = v);
      },
      borderRadius: widget.radius,
      highlightColor: colors.pressed,
      splashColor: colors.ripple,
      hoverColor: colors.ripple,
      child: AnimatedScale(
        scale: _down && !context.motion.isOff ? widget.scale : 1,
        duration: context.motion(Duration(milliseconds: _down ? 80 : 160)),
        curve: Curves.easeOutCubic,
        child: widget.child,
      ),
    );
  }
}
