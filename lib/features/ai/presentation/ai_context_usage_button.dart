import 'package:flutter/material.dart';
import 'package:flutter_ai_client/flutter_ai_client.dart';

import '../../../core/theme/app_motion.dart';
import '../../../core/theme/app_theme.dart';
import '../application/ai_context_usage.dart';

/// 输入框上方的上下文占用。数字来自最近一次回复里的 `usage`。
class AiContextUsageButton extends StatelessWidget {
  const AiContextUsageButton({
    super.key,
    required this.usage,
    required this.contextTokens,
  });

  final AiUsage usage;
  final int? contextTokens;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final used = occupiedTokens(usage);
    final limit = contextTokens;
    final label = limit == null
        ? formatTokenCount(used)
        : formatContextShare(used, limit);
    return Align(
      alignment: Alignment.centerRight,
      child: Tooltip(
        message: '上下文',
        child: InkWell(
          onTap: () => _open(context),
          borderRadius: context.radii.chipAll,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 7, 20, 5),
            child: DefaultTextStyle.merge(
              style: TextStyle(fontSize: 12, height: 1.2, color: colors.muted),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (limit != null && limit > 0) ...[
                    SizedBox.square(
                      dimension: 12,
                      child: CircularProgressIndicator(
                        value: (used / limit).clamp(0.0, 1.0),
                        strokeWidth: 2,
                        color: colors.action,
                        backgroundColor: colors.line,
                      ),
                    ),
                    const SizedBox(width: 6),
                  ],
                  const Text('上下文'),
                  const SizedBox(width: 4),
                  Text(label),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _open(BuildContext context) {
    return showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) =>
          _ContextUsageSheet(usage: usage, contextTokens: contextTokens),
    );
  }
}

/// 窗口快满时进度条从品牌色换成提醒色，数字跟条用同一色。
const _contextWarnAt = 0.7;
const _contextHotAt = 0.9;

Color _windowColor(AppColors colors, double ratio) {
  if (ratio >= _contextHotAt) return colors.danger;
  if (ratio >= _contextWarnAt) return colors.accent;
  return colors.action;
}

class _ContextUsageSheet extends StatelessWidget {
  const _ContextUsageSheet({required this.usage, required this.contextTokens});

  final AiUsage usage;
  final int? contextTokens;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final used = occupiedTokens(usage);
    final limit = contextTokens;
    final hasWindow = limit != null && limit > 0;
    final windowRatio = hasWindow ? used / limit : 0.0;
    final meterColor = hasWindow
        ? _windowColor(colors, windowRatio)
        : colors.ink;
    final cached = usage.cachedInputTokens;
    final miss = cacheMissTokens(usage);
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
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Text(
                        '上下文',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          height: 1.2,
                          color: colors.ink,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        hasWindow
                            ? formatContextShare(used, limit)
                            : formatTokenCount(used),
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w600,
                          height: 1.2,
                          color: meterColor,
                        ),
                      ),
                    ],
                  ),
                  if (hasWindow) ...[
                    const SizedBox(height: 4),
                    Text(
                      '${formatTokenCount(used)} / ${formatTokenCount(limit)}',
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.2,
                        color: colors.muted,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Semantics(
                      label: '上下文占用',
                      value: formatContextShare(used, limit),
                      child: _UsageTrack(
                        key: const ValueKey('context-occupancy-track'),
                        ratio: windowRatio,
                        color: meterColor,
                        height: 10,
                        // 窗口通常是一百万 token。一轮只占千分之一时，
                        // 按真实比例画出来比 0% 还细，看不出「已经用上了」。
                        // 数字仍是精确百分比，这截只保证非零占用看得见。
                        minVisible: 4,
                        fillKey: const ValueKey('context-occupancy-fill'),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 6),
              child: Text(
                '占本轮用量',
                style: TextStyle(
                  fontSize: 12,
                  height: 1.2,
                  color: colors.muted,
                ),
              ),
            ),
            _partRow(context, '输入', usage.inputTokens ?? 0, used),
            _partRow(context, '输出', usage.outputTokens ?? 0, used),
            if (cached != null) _partRow(context, '缓存命中', cached, used),
            if (miss != null) _partRow(context, '缓存未命中', miss, used),
            if (usage.reasoningTokens != null)
              _partRow(context, '推理', usage.reasoningTokens!, used),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }

  /// 明细按本轮已占用来量，不按窗口。
  ///
  /// 和上面那根窗口条不是同一把尺子：窗口条回答「还剩多少」，
  /// 这里回答「这一轮里各部分谁大」。画到窗口上时，几千 token
  /// 在一百万的窗口里挤成同一条缝，输入和输出就分不出来了。
  Widget _partRow(BuildContext context, String label, int part, int used) {
    final colors = context.colors;
    final ratio = used <= 0 ? 0.0 : part / used;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 7, 20, 7),
      child: Row(
        children: [
          SizedBox(
            width: 80,
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 14, height: 1.2, color: colors.muted),
            ),
          ),
          Expanded(
            child: _UsageTrack(
              key: ValueKey('context-part-$label'),
              ratio: ratio,
              color: colors.action,
              height: 6,
              fillKey: ValueKey('context-part-fill-$label'),
            ),
          ),
          const SizedBox(width: 12),
          SizedBox(
            width: 84,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Text(
                formatTokenCount(part),
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  height: 1.2,
                  color: colors.ink,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 圆角轨道。和更新下载条一样不用 [LinearProgressIndicator]：
/// 只要一根纯色条和一个浅色槽，颜色和圆角都走本应用的色板。
class _UsageTrack extends StatelessWidget {
  const _UsageTrack({
    super.key,
    required this.ratio,
    required this.color,
    required this.height,
    this.minVisible = 0,
    this.fillKey,
  });

  final double ratio;
  final Color color;
  final double height;

  /// 非零比例至少占这么多逻辑像素。0 表示按真实比例画，细到看不见也行。
  final double minVisible;
  final Key? fillKey;

  @override
  Widget build(BuildContext context) {
    final target = ratio.isFinite ? ratio.clamp(0.0, 1.0) : 0.0;
    return ClipRRect(
      borderRadius: BorderRadius.circular(context.radii.block),
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: TweenAnimationBuilder<double>(
          tween: Tween<double>(begin: 0, end: target),
          duration: context.motion(const Duration(milliseconds: 260)),
          curve: context.motion.curve(Curves.easeOut),
          builder: (context, value, _) => _TrackFill(
            value: value,
            color: color,
            trackColor: context.colors.fill,
            minVisible: minVisible,
            fillKey: fillKey,
          ),
        ),
      ),
    );
  }
}

class _TrackFill extends StatelessWidget {
  const _TrackFill({
    required this.value,
    required this.color,
    required this.trackColor,
    required this.minVisible,
    this.fillKey,
  });

  final double value;
  final Color color;
  final Color trackColor;
  final double minVisible;
  final Key? fillKey;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.maxWidth;
        final raw = maxWidth * value;
        final width = _fillWidth(raw, maxWidth);
        return Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(color: trackColor),
            // ColoredBox 没有子组件时收成约束的最小值。
            // 只给宽度时高度是 0，进条画不出来。
            Align(
              alignment: Alignment.centerLeft,
              child: SizedBox(
                width: width,
                height: constraints.maxHeight,
                child: ColoredBox(key: fillKey, color: color),
              ),
            ),
          ],
        );
      },
    );
  }

  double _fillWidth(double raw, double maxWidth) {
    if (value <= 0 || maxWidth <= 0) return 0;
    if (raw >= maxWidth) return maxWidth;
    final floor = minVisible <= 0
        ? 0.0
        : (minVisible < maxWidth ? minVisible : maxWidth);
    if (raw >= floor) return raw;
    return floor;
  }
}
