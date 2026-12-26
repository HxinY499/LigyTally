import 'package:flutter/material.dart';
import 'package:flutter_ai_client/flutter_ai_client.dart';
import 'package:forui/forui.dart';

import '../../../core/theme/app_motion.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/color_shift.dart';
import '../application/ai_context_usage.dart';

/// 输入框内的上下文用量入口。与发送按钮同高，详细数字放在点开的面板里。
class AiContextUsageButton extends StatelessWidget {
  const AiContextUsageButton({
    super.key,
    this.contextTurns,
    required this.usage,
    required this.contextTokens,
  });

  final int? contextTurns;
  final AiUsage usage;
  final int? contextTokens;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final used = occupiedTokens(usage);
    final limit = contextTokens;
    return IconButton(
      tooltip: '上下文',
      onPressed: () => _open(context),
      style: IconButton.styleFrom(
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 40, height: 40),
      icon: Semantics(
        // 进度环默认会读出四舍五入的百分比，低用量时改为读出实际用量。
        excludeSemantics: true,
        value: '已用 ${formatTokenCount(used)} tokens',
        child: limit != null && limit > 0
            ? SizedBox.square(
                dimension: 16,
                child: CircularProgressIndicator(
                  value: (used / limit).clamp(0.0, 1.0),
                  strokeWidth: 2.4,
                  strokeCap: StrokeCap.round,
                  color: colors.action,
                  backgroundColor: colors.inactive.withValues(alpha: 0.55),
                ),
              )
            : Icon(FLucideIcons.circleGauge, size: 18, color: colors.muted),
      ),
    );
  }

  Future<void> _open(BuildContext context) {
    return showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => _ContextUsageSheet(
        usage: usage,
        contextTurns: contextTurns,
        contextTokens: contextTokens,
      ),
    );
  }
}

/// 分段色从当前主色转开，深浅主题和自选强调色都跟着走。
///
/// 固定死四套色值的话，用户把主题换成橙色后，缓存命中仍是蓝的，
/// 和页面上的主色各说各话。色相间隔拉开，相邻两段不会糊成一段。
Color contextPartColor(AppColors colors, String label) {
  final shift = switch (label) {
    '缓存未命中' => 150.0,
    '推理' => 45.0,
    '输出' => 280.0,
    _ => 0.0,
  };
  return rotateHue(colors.primary, shift);
}

class _ContextUsageSheet extends StatelessWidget {
  const _ContextUsageSheet({
    this.contextTurns,
    required this.usage,
    required this.contextTokens,
  });

  final int? contextTurns;
  final AiUsage usage;
  final int? contextTokens;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final used = occupiedTokens(usage);
    final limit = contextTokens;
    final hasWindow = limit != null && limit > 0;
    final parts = contextUsageParts(usage);
    final summary = hasWindow
        ? '已用 ${formatTokenCount(used)} / ${formatTokenCount(limit)}'
        : '已用 ${formatTokenCount(used)}';
    return SafeArea(
      top: false,
      child: Material(
        color: colors.surface,
        borderRadius: context.radii.sheetTop,
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 8),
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
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
              child: Text(
                '上下文用量',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  height: 1.2,
                  color: colors.ink,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
              child: Text(
                summary,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  height: 1.2,
                  color: colors.ink,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 4),
              child: Semantics(
                label: '上下文占用',
                value: summary,
                child: _StackedUsageBar(
                  key: const ValueKey('context-occupancy-track'),
                  parts: parts,
                  occupied: used,
                  scale: hasWindow
                      ? limit
                      : parts.fold(0, (sum, part) => sum + part.tokens),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
              child: Text(
                '以上为最近一次请求的用量。${contextTurns == null ? '' : '该轮携带了 $contextTurns 轮历史。'}',
                style: TextStyle(color: colors.muted, fontSize: 12),
              ),
            ),
            for (final part in parts) _legendRow(context, part),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }

  Widget _legendRow(BuildContext context, ContextUsagePart part) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 2),
      child: Row(
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: contextPartColor(colors, part.label),
              borderRadius: BorderRadius.circular(2),
            ),
            child: const SizedBox.square(dimension: 8),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              part.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 14, height: 1.2, color: colors.muted),
            ),
          ),
          const SizedBox(width: 12),
          Text(
            formatTokenCount(part.tokens),
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              height: 1.2,
              color: colors.ink,
            ),
          ),
        ],
      ),
    );
  }
}

/// 一根轨道：左侧各段首尾相接，右侧留下的是还没用到的窗口。
///
/// 没写上下文长度时 [scale] 就是各段之和，条被占满，因为不知道还剩多少。
class _StackedUsageBar extends StatelessWidget {
  const _StackedUsageBar({
    super.key,
    required this.parts,
    required this.occupied,
    required this.scale,
  });

  final List<ContextUsagePart> parts;
  final int occupied;
  final int scale;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final partSum = parts.fold<int>(0, (sum, part) => sum + part.tokens);
    final usedRatio = scale <= 0 ? 0.0 : (occupied / scale).clamp(0.0, 1.0);
    return ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: SizedBox(
        height: 8,
        width: double.infinity,
        child: TweenAnimationBuilder<double>(
          tween: Tween<double>(begin: 0, end: usedRatio),
          duration: context.motion(const Duration(milliseconds: 260)),
          curve: context.motion.curve(Curves.easeOut),
          builder: (context, value, _) => LayoutBuilder(
            builder: (context, constraints) {
              final widths = _widths(constraints.maxWidth * value, partSum);
              final children = <Widget>[ColoredBox(color: colors.fill)];
              var cursor = 0.0;
              for (var i = 0; i < parts.length; i++) {
                children.add(
                  Positioned(
                    left: cursor,
                    top: 0,
                    bottom: 0,
                    width: widths[i],
                    child: ColoredBox(
                      key: ValueKey('context-segment-${parts[i].label}'),
                      color: contextPartColor(colors, parts[i].label),
                    ),
                  ),
                );
                cursor += widths[i];
              }
              return Stack(fit: StackFit.expand, children: children);
            },
          ),
        ),
      ),
    );
  }

  /// 最后一段吃掉余数，避免各段宽度四舍五入后中间裂开一条缝。
  List<double> _widths(double usedWidth, int partSum) {
    if (parts.isEmpty || partSum <= 0 || usedWidth <= 0) {
      return List<double>.filled(parts.length, 0);
    }
    final widths = <double>[];
    var used = 0.0;
    for (var i = 0; i < parts.length; i++) {
      final width = i == parts.length - 1
          ? usedWidth - used
          : usedWidth * parts[i].tokens / partSum;
      widths.add(width < 0 ? 0 : width);
      used += widths.last;
    }
    return widths;
  }
}
