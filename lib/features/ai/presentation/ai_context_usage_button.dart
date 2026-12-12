import 'package:flutter/material.dart';
import 'package:flutter_ai_client/flutter_ai_client.dart';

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

class _ContextUsageSheet extends StatelessWidget {
  const _ContextUsageSheet({required this.usage, required this.contextTokens});

  final AiUsage usage;
  final int? contextTokens;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final used = occupiedTokens(usage);
    final limit = contextTokens;
    final cached = usage.cachedInputTokens;
    return SafeArea(
      top: false,
      child: Material(
        color: colors.surface,
        borderRadius: context.radii.sheetTop,
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: colors.line,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 8),
            _row(
              context,
              '上下文',
              limit == null
                  ? formatTokenCount(used)
                  : '${formatTokenCount(used)} / ${formatTokenCount(limit)}',
            ),
            _row(context, '输入', formatTokenCount(usage.inputTokens ?? 0)),
            _row(context, '输出', formatTokenCount(usage.outputTokens ?? 0)),
            if (cached != null) ...[
              _row(context, '缓存命中', formatTokenCount(cached)),
              if (cacheMissTokens(usage) != null)
                _row(
                  context,
                  '缓存未命中',
                  formatTokenCount(cacheMissTokens(usage)!),
                ),
            ],
            if (usage.reasoningTokens != null)
              _row(context, '推理', formatTokenCount(usage.reasoningTokens!)),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Widget _row(BuildContext context, String label, String value) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
      child: Row(
        children: [
          Text(
            label,
            style: TextStyle(fontSize: 15, height: 1.3, color: colors.muted),
          ),
          const Spacer(),
          Text(
            value,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              height: 1.3,
              color: colors.ink,
            ),
          ),
        ],
      ),
    );
  }
}
