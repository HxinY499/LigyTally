import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:forui/forui.dart';

import '../../../core/theme/app_theme.dart';
import '../application/ai_settings.dart';

/// 拖动和松手都先停在所选档位，等外部值跟上后再交回父组件。
class AiReasoningSlider extends StatefulWidget {
  const AiReasoningSlider({
    super.key,
    required this.value,
    required this.onSelect,
  });

  final AiReasoningEffort value;
  final ValueChanged<AiReasoningEffort> onSelect;

  @override
  State<AiReasoningSlider> createState() => _AiReasoningSliderState();
}

class _AiReasoningSliderState extends State<AiReasoningSlider> {
  static const _levels = AiReasoningEffort.values;
  AiReasoningEffort? _local;

  AiReasoningEffort get _current => _local ?? widget.value;

  @override
  void didUpdateWidget(covariant AiReasoningSlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_local != null && widget.value == _local) {
      _local = null;
    } else if (widget.value != oldWidget.value && widget.value != _local) {
      _local = null;
    }
  }

  void _preview(AiReasoningEffort effort) {
    if (effort == _current) return;
    HapticFeedback.selectionClick();
    setState(() => _local = effort);
  }

  void _commit(AiReasoningEffort effort) {
    if (_local != effort) {
      setState(() => _local = effort);
    }
    widget.onSelect(effort);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final current = _current;
    // 每个标签的中心与对应刻度重合，端点也留够「最高」的宽度。
    final labelWidth = (MediaQuery.textScalerOf(context).scale(14) * 2 + 12)
        .clamp(40.0, 64.0);
    const trackHeight = 16.0;
    return Column(
      children: [
        Semantics(
          label: '思考强度',
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackShape: const RoundedRectSliderTrackShape(),
              trackHeight: trackHeight,
              activeTrackColor: colors.primary,
              inactiveTrackColor: colors.lineSoft,
              activeTickMarkColor: colors.onAction.withValues(alpha: .55),
              inactiveTickMarkColor: colors.inactive,
              tickMarkShape: const RoundSliderTickMarkShape(tickMarkRadius: 2),
              thumbShape: const RoundSliderThumbShape(
                enabledThumbRadius: 12,
                elevation: 2,
                pressedElevation: 4,
              ),
              thumbColor: Colors.white,
              overlayColor: colors.ripple,
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 20),
            ),
            child: SizedBox(
              height: 44,
              child: Slider(
                padding: EdgeInsets.symmetric(
                  horizontal: (labelWidth - trackHeight) / 2,
                ),
                value: current.index.toDouble(),
                max: (_levels.length - 1).toDouble(),
                divisions: _levels.length - 1,
                semanticFormatterCallback: (v) => _levels[v.round()].label,
                onChanged: (v) => _preview(_levels[v.round()]),
                onChangeEnd: (v) => _commit(_levels[v.round()]),
              ),
            ),
          ),
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            for (final effort in _levels)
              Semantics(
                button: true,
                selected: current == effort,
                child: InkWell(
                  borderRadius: context.radii.chipAll,
                  onTap: () => _commit(effort),
                  child: Container(
                    alignment: Alignment.center,
                    width: labelWidth,
                    padding: const EdgeInsets.only(bottom: 8, top: 2),
                    child: Text(
                      effort.label,
                      style: TextStyle(
                        fontSize: 14,
                        height: 1.3,
                        fontWeight: current == effort
                            ? FontWeight.w600
                            : FontWeight.w400,
                        color: current == effort ? colors.action : colors.muted,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

Future<AiReasoningEffort?> showAiReasoningSheet(
  BuildContext context, {
  required AiReasoningEffort value,
  required bool alwaysOn,
  ValueChanged<AiReasoningEffort>? onSelect,
}) {
  final colors = context.colors;
  return showModalBottomSheet<AiReasoningEffort>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (sheet) => Material(
      color: colors.surface,
      shape: sheet.radii.sheetTopShape,
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: colors.line,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Icon(FLucideIcons.brain, size: 20, color: colors.action),
                  const SizedBox(width: 8),
                  Text(
                    '思考强度',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                      color: colors.ink,
                    ),
                  ),
                ],
              ),
              if (alwaysOn) ...[
                const SizedBox(height: 6),
                Text(
                  '当前模型选「关」时仍按「低」处理',
                  style: TextStyle(fontSize: 13, color: colors.muted),
                ),
              ],
              const SizedBox(height: 8),
              AiReasoningSlider(
                value: value,
                onSelect: (effort) {
                  onSelect?.call(effort);
                  Navigator.pop(sheet, effort);
                },
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
