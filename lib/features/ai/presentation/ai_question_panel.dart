import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:forui/forui.dart';

import '../../../core/theme/app_motion.dart';
import '../../../core/theme/app_theme.dart';
import '../application/ai_questions.dart';

/// 在输入区逐题作答，返回上一题时保留选项和自填内容。
class AiQuestionPanel extends StatefulWidget {
  const AiQuestionPanel({super.key, required this.request});
  final AiQuestionRequest request;

  @override
  State<AiQuestionPanel> createState() => _AiQuestionPanelState();
}

class _AiQuestionPanelState extends State<AiQuestionPanel> {
  int _index = 0;
  List<AiQuestionSpec> get _items => widget.request.questions;
  late final _selected = _items.map((_) => <String>{}).toList();
  late final _custom = _items.map((_) => TextEditingController()).toList();
  late final _focus = FocusNode()..addListener(_onFocus);

  @override
  void dispose() {
    _focus
      ..removeListener(_onFocus)
      ..dispose();
    for (final controller in _custom) {
      controller.dispose();
    }
    super.dispose();
  }

  void _onFocus() {
    if (mounted) setState(() {});
  }

  List<String> _answer(int i) {
    final text = _custom[i].text.trim();
    return {..._selected[i], if (text.isNotEmpty) text}.toList();
  }

  void _move(int delta) {
    FocusScope.of(context).unfocus();
    setState(() => _index += delta);
  }

  void _next() {
    if (_answer(_index).isEmpty) return;
    if (_index + 1 < _items.length) {
      _move(1);
    } else {
      FocusScope.of(context).unfocus();
      widget.request.submit(List.generate(_items.length, _answer));
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final item = _items[_index];
    final choices = _selected[_index];
    final field = _custom[_index];
    final last = _index == _items.length - 1;
    final ready = _answer(_index).isNotEmpty;
    final type = item.options.isEmpty
        ? '填写'
        : item.multiSelect
        ? '多选'
        : '单选';
    final typeIcon = item.options.isEmpty
        ? FLucideIcons.pencilLine
        : item.multiSelect
        ? FLucideIcons.listChecks
        : FLucideIcons.circleDot;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      child: _QuestionFrame(
        child: Material(
          type: MaterialType.transparency,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: SingleChildScrollView(
                  key: ValueKey(_index),
                  primary: false,
                  padding: const EdgeInsets.fromLTRB(14, 10, 10, 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          _TypeChip(icon: typeIcon, label: type),
                          if (_items.length > 1) ...[
                            const SizedBox(width: 8),
                            Text(
                              '${_index + 1} / ${_items.length}',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                                color: colors.muted,
                              ),
                            ),
                          ],
                          const Spacer(),
                          _CloseButton(onPressed: widget.request.cancel),
                        ],
                      ),
                      if (_items.length > 1) ...[
                        const SizedBox(height: 8),
                        _QuestionProgress(count: _items.length, index: _index),
                      ],
                      const SizedBox(height: 10),
                      Semantics(
                        liveRegion: true,
                        header: true,
                        child: Text(
                          item.text,
                          style: TextStyle(
                            fontSize: 15,
                            height: 1.45,
                            fontWeight: FontWeight.w600,
                            color: colors.ink,
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      for (final option in item.options)
                        _option(item, option, choices, field),
                      _AnswerField(
                        field: field,
                        focus: _focus,
                        hint: item.options.isEmpty
                            ? '输入你的回答'
                            : item.multiSelect
                            ? '补充其他答案'
                            : '或自己输入答案',
                        last: last,
                        onChanged: (value) => setState(() {
                          if (!item.multiSelect && value.trim().isNotEmpty) {
                            choices.clear();
                          }
                        }),
                        onSubmitted: _next,
                      ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
                child: Row(
                  children: [
                    if (_index > 0)
                      _PrevButton(onPressed: () => _move(-1))
                    else
                      const SizedBox.shrink(),
                    const Spacer(),
                    _NextButton(
                      label: last ? '提交回答' : '下一题',
                      enabled: ready,
                      onPressed: _next,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _option(
    AiQuestionSpec item,
    String option,
    Set<String> choices,
    TextEditingController field,
  ) {
    final colors = context.colors;
    final active = choices.contains(option);
    final radius = context.radii.chipAll;
    return Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: Semantics(
        button: true,
        checked: active,
        inMutuallyExclusiveGroup: !item.multiSelect,
        child: AnimatedContainer(
          duration: context.motion(const Duration(milliseconds: 150)),
          curve: Curves.easeOutCubic,
          decoration: BoxDecoration(
            borderRadius: radius,
            color: active ? colors.primarySoft : colors.surface,
            border: Border.all(
              color: active ? colors.action : colors.lineSoft,
              width: active ? 1.2 : 1,
            ),
          ),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              borderRadius: radius,
              onTap: () {
                FocusScope.of(context).unfocus();
                setState(() {
                  if (!item.multiSelect) {
                    choices.clear();
                    field.clear();
                  }
                  if (active) {
                    choices.remove(option);
                  } else {
                    choices.add(option);
                  }
                });
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                child: Row(
                  children: [
                    _ChoiceMark(multi: item.multiSelect, active: active),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        option,
                        style: TextStyle(
                          fontSize: 14,
                          height: 1.4,
                          fontWeight: active
                              ? FontWeight.w500
                              : FontWeight.w400,
                          color: colors.ink,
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
    );
  }
}

class _QuestionFrame extends StatefulWidget {
  const _QuestionFrame({required this.child});

  final Widget child;

  @override
  State<_QuestionFrame> createState() => _QuestionFrameState();
}

class _QuestionFrameState extends State<_QuestionFrame>
    with SingleTickerProviderStateMixin {
  late final AnimationController _flow = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 3500),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncFlow();
  }

  void _syncFlow() {
    final reduce =
        MediaQuery.disableAnimationsOf(context) || context.motion.isOff;
    if (reduce) {
      if (_flow.isAnimating) _flow.stop();
    } else if (!_flow.isAnimating) {
      _flow.repeat();
    }
  }

  @override
  void dispose() {
    _flow.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final radius = context.radii.blockAll;
    final reduce =
        MediaQuery.disableAnimationsOf(context) || context.motion.isOff;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: [
          ...colors.shadowCard,
          BoxShadow(
            color: colors.primary.withValues(
              alpha: colors.isDark ? 0.18 : 0.11,
            ),
            blurRadius: 18,
            spreadRadius: 0.4,
          ),
        ],
      ),
      child: AnimatedBuilder(
        animation: _flow,
        builder: (context, child) {
          return CustomPaint(
            foregroundPainter: _FlowBorderPainter(
              progress: reduce ? 0 : _flow.value,
              radius: context.radii.block,
              action: colors.action,
              primary: colors.primary,
              highlight: Color.lerp(
                colors.action,
                colors.isDark ? colors.ink : Colors.white,
                colors.isDark ? 0.55 : 0.62,
              )!,
              dark: colors.isDark,
              flowing: !reduce,
            ),
            child: child,
          );
        },
        child: ClipRRect(
          borderRadius: radius,
          child: ColoredBox(color: colors.surface, child: widget.child),
        ),
      ),
    );
  }
}

class _FlowBorderPainter extends CustomPainter {
  const _FlowBorderPainter({
    required this.progress,
    required this.radius,
    required this.action,
    required this.primary,
    required this.highlight,
    required this.dark,
    required this.flowing,
  });

  final double progress;
  final double radius;
  final Color action;
  final Color primary;
  final Color highlight;
  final bool dark;
  final bool flowing;

  static const _stroke = 1.5;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final inset = rect.deflate(_stroke / 2);
    final corner = math.max(0.0, radius - _stroke / 2);
    final rrect = RRect.fromRectAndRadius(inset, Radius.circular(corner));
    final trail = action.withValues(alpha: dark ? 0.2 : 0.14);
    final mid = Color.lerp(trail, action, 0.72)!;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = _stroke
      ..isAntiAlias = true;
    paint
      ..shader = null
      ..color = action.withValues(alpha: dark ? 0.28 : 0.2);
    canvas.drawRRect(rrect, paint);
    if (flowing) {
      paint.shader = SweepGradient(
        colors: [
          trail.withValues(alpha: 0),
          mid,
          highlight,
          action,
          trail.withValues(alpha: 0),
        ],
        stops: const [0.0, 0.42, 0.5, 0.58, 1.0],
        transform: GradientRotation(progress * math.pi * 2),
      ).createShader(rect);
    } else {
      paint.shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          action.withValues(alpha: dark ? 0.5 : 0.38),
          highlight.withValues(alpha: dark ? 0.88 : 0.8),
          primary.withValues(alpha: dark ? 0.36 : 0.26),
        ],
      ).createShader(rect);
    }
    canvas.drawRRect(rrect, paint);
  }

  @override
  bool shouldRepaint(_FlowBorderPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.radius != radius ||
        oldDelegate.action != action ||
        oldDelegate.primary != primary ||
        oldDelegate.highlight != highlight ||
        oldDelegate.dark != dark ||
        oldDelegate.flowing != flowing;
  }
}

class _TypeChip extends StatelessWidget {
  const _TypeChip({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.primarySoft,
        borderRadius: BorderRadius.circular(context.radii.chip),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(7, 3, 8, 3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 12, color: colors.action),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: colors.action,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CloseButton extends StatelessWidget {
  const _CloseButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Tooltip(
      message: '取消回答',
      child: Semantics(
        button: true,
        label: '取消回答',
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onPressed,
          child: SizedBox(
            width: 28,
            height: 28,
            child: Center(
              child: Icon(FLucideIcons.x, size: 16, color: colors.muted),
            ),
          ),
        ),
      ),
    );
  }
}

class _QuestionProgress extends StatelessWidget {
  const _QuestionProgress({required this.count, required this.index});

  final int count;
  final int index;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Row(
      children: [
        for (var i = 0; i < count; i++) ...[
          if (i > 0) const SizedBox(width: 4),
          Expanded(
            child: AnimatedContainer(
              duration: context.motion(const Duration(milliseconds: 180)),
              curve: Curves.easeOutCubic,
              height: 2.5,
              decoration: BoxDecoration(
                color: i <= index ? colors.action : colors.lineSoft,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _ChoiceMark extends StatelessWidget {
  const _ChoiceMark({required this.multi, required this.active});

  final bool multi;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    if (multi) {
      return AnimatedContainer(
        duration: context.motion(const Duration(milliseconds: 150)),
        width: 18,
        height: 18,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: active ? colors.action : Colors.transparent,
          borderRadius: BorderRadius.circular(5),
          border: Border.all(
            color: active ? colors.action : colors.inactive,
            width: 1.5,
          ),
        ),
        child: active
            ? Icon(FLucideIcons.check, size: 12, color: colors.onAction)
            : null,
      );
    }
    return AnimatedContainer(
      duration: context.motion(const Duration(milliseconds: 150)),
      width: 18,
      height: 18,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: active ? colors.action : Colors.transparent,
        shape: BoxShape.circle,
        border: Border.all(
          color: active ? colors.action : colors.inactive,
          width: 1.5,
        ),
      ),
      child: active
          ? Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                color: colors.onAction,
                shape: BoxShape.circle,
              ),
            )
          : null,
    );
  }
}

class _AnswerField extends StatelessWidget {
  const _AnswerField({
    required this.field,
    required this.focus,
    required this.hint,
    required this.last,
    required this.onChanged,
    required this.onSubmitted,
  });

  final TextEditingController field;
  final FocusNode focus;
  final String hint;
  final bool last;
  final ValueChanged<String> onChanged;
  final VoidCallback onSubmitted;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final radius = context.radii.chipAll;
    final focused = focus.hasFocus;
    return AnimatedContainer(
      duration: context.motion(const Duration(milliseconds: 150)),
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(
        color: colors.fill,
        borderRadius: radius,
        border: Border.all(
          color: focused ? colors.action : colors.lineSoft,
          width: focused ? 1.2 : 1,
        ),
      ),
      child: TextField(
        key: ValueKey(field),
        controller: field,
        focusNode: focus,
        minLines: 1,
        maxLines: 3,
        maxLength: 500,
        textInputAction: last ? TextInputAction.send : TextInputAction.next,
        onChanged: onChanged,
        onSubmitted: (_) => onSubmitted(),
        style: TextStyle(fontSize: 14, height: 1.4, color: colors.ink),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: TextStyle(fontSize: 14, height: 1.4, color: colors.muted),
          filled: false,
          counterText: '',
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 10,
          ),
        ),
      ),
    );
  }
}

class _PrevButton extends StatelessWidget {
  const _PrevButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Semantics(
      button: true,
      child: InkWell(
        onTap: onPressed,
        borderRadius: context.radii.chipAll,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Text(
            '上一题',
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: colors.muted,
            ),
          ),
        ),
      ),
    );
  }
}

class _NextButton extends StatelessWidget {
  const _NextButton({
    required this.label,
    required this.enabled,
    required this.onPressed,
  });

  final String label;
  final bool enabled;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Semantics(
      button: true,
      enabled: enabled,
      child: AnimatedContainer(
        duration: context.motion(const Duration(milliseconds: 150)),
        curve: Curves.easeOutCubic,
        height: 36,
        decoration: BoxDecoration(
          color: enabled ? colors.action : colors.fill,
          borderRadius: context.radii.chipAll,
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: enabled ? onPressed : null,
            borderRadius: context.radii.chipAll,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Center(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: enabled ? colors.onAction : colors.muted,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
