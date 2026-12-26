import 'package:flutter/material.dart';
import 'package:forui/forui.dart';

import '../../../core/theme/app_radius.dart';
import '../../../core/theme/app_theme.dart';

/// 输入框和已发送消息共用的单行引用条。
class AiQuotePill extends StatelessWidget {
  const AiQuotePill({
    super.key,
    required this.text,
    this.icon,
    this.onTap,
    this.onDismiss,
    this.dismissTooltip = '移除引用',
  });

  final String text;
  final IconData? icon;
  final VoidCallback? onTap;
  final VoidCallback? onDismiss;
  final String dismissTooltip;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final radius = BorderRadius.circular(AppRadius.pill);
    final padded = Padding(
      padding: EdgeInsets.fromLTRB(10, 6, onDismiss == null ? 10 : 28, 6),
      child: Row(
        children: [
          if (icon != null) ...[
            Icon(icon, size: 13, color: colors.muted),
            const SizedBox(width: 6),
          ],
          Expanded(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, height: 1.3, color: colors.muted),
            ),
          ),
        ],
      ),
    );
    // 关闭按钮叠在右侧，高度跟文字行对齐，避免 IconButton 默认 48 热区把胶囊撑高。
    final child = onDismiss == null
        ? padded
        : Stack(
            alignment: Alignment.centerRight,
            children: [
              padded,
              Padding(
                padding: const EdgeInsets.only(right: 2),
                child: IconButton(
                  tooltip: dismissTooltip,
                  onPressed: onDismiss,
                  style: IconButton.styleFrom(
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    minimumSize: const Size(24, 24),
                    padding: EdgeInsets.zero,
                    visualDensity: VisualDensity.compact,
                  ),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints.tightFor(
                    width: 24,
                    height: 24,
                  ),
                  icon: Icon(Icons.close, size: 15, color: colors.muted),
                ),
              ),
            ],
          );
    return Material(
      color: colors.fill,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(color: colors.lineSoft),
      ),
      clipBehavior: Clip.antiAlias,
      child: onTap == null
          ? child
          : InkWell(
              onTap: onTap,
              customBorder: RoundedRectangleBorder(borderRadius: radius),
              child: child,
            ),
    );
  }
}

/// 统计页带入的上下文，样式与消息引用同一档。
class AiContextPill extends StatelessWidget {
  const AiContextPill({super.key, required this.text, this.onDismiss});

  final String text;
  final VoidCallback? onDismiss;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: text,
      child: AiQuotePill(
        text: text,
        icon: FLucideIcons.link,
        onDismiss: onDismiss,
      ),
    );
  }
}
