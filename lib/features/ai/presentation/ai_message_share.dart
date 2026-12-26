import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_ai_elements/flutter_ai_elements.dart';
import 'package:forui/forui.dart';

import '../../../core/theme/app_motion.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/app_widgets.dart';
import '../application/ai_message_share.dart';

enum _Action { copy, quote, share }

class AiUserActions extends StatelessWidget {
  const AiUserActions({
    super.key,
    required this.message,
    required this.onShare,
    required this.onQuote,
    required this.child,
  });

  final AiMessage message;
  final VoidCallback onShare;
  final VoidCallback onQuote;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (message.role != AiRole.user ||
        message.status == AiMessageStatus.streaming) {
      return child;
    }
    if (!userMessageIsShareable(message) && message.text.trim().isEmpty) {
      return child;
    }
    return GestureDetector(onLongPress: () => _open(context), child: child);
  }

  Future<void> _open(BuildContext context) async {
    HapticFeedback.lightImpact();
    final text = userShareText(message);
    final colors = context.colors;
    final box = context.findRenderObject()! as RenderBox;
    final bubble = box.localToGlobal(Offset.zero) & box.size;
    final choice = await showGeneralDialog<_Action>(
      context: context,
      requestFocus: false,
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: colors.barrier.withValues(alpha: colors.isDark ? .32 : .12),
      transitionDuration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : context.motion(const Duration(milliseconds: 140)),
      pageBuilder: (menu, _, _) {
        final padding = MediaQuery.viewPaddingOf(menu);
        final insets = MediaQuery.viewInsetsOf(menu);
        return CustomSingleChildLayout(
          delegate: _MenuPosition(
            bubble,
            padding.copyWith(
              bottom: insets.bottom > 0 ? insets.bottom : padding.bottom,
            ),
          ),
          child: Material(
            color: colors.surface,
            surfaceTintColor: Colors.transparent,
            elevation: 8,
            shadowColor: colors.barrier,
            shape: menu.radii.cardShape(),
            clipBehavior: Clip.antiAlias,
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (text != null) ...[
                    _item(menu, _Action.copy, FLucideIcons.copy, '复制'),
                    Divider(
                      height: 1,
                      indent: 16,
                      endIndent: 16,
                      color: colors.lineSoft,
                    ),
                  ],
                  _item(menu, _Action.quote, FLucideIcons.quote, '引用'),
                  Divider(
                    height: 1,
                    indent: 16,
                    endIndent: 16,
                    color: colors.lineSoft,
                  ),
                  _item(menu, _Action.share, FLucideIcons.share, '分享'),
                ],
              ),
            ),
          ),
        );
      },
    );
    if (!context.mounted) return;
    if (choice == _Action.share) onShare();
    if (choice == _Action.quote) onQuote();
    if (choice == _Action.copy && text != null) {
      try {
        await Clipboard.setData(ClipboardData(text: text));
        if (context.mounted) showAppToast(context, message: '已复制');
      } on PlatformException {
        if (context.mounted) {
          showAppToast(context, message: '复制失败', level: AppToastLevel.error);
        }
      }
    }
  }

  Widget _item(
    BuildContext context,
    _Action action,
    IconData icon,
    String label,
  ) {
    final colors = context.colors;
    return InkWell(
      onTap: () => Navigator.pop(context, action),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        child: Row(
          children: [
            Icon(icon, size: 19, color: colors.ink),
            const SizedBox(width: 12),
            Text(
              label,
              style: TextStyle(fontSize: 16, height: 1.25, color: colors.ink),
            ),
          ],
        ),
      ),
    );
  }
}

/// 用户气泡靠右。按实际菜单高度选择上下方向，避开键盘和系统安全区。
class _MenuPosition extends SingleChildLayoutDelegate {
  const _MenuPosition(this.bubble, this.insets);
  final Rect bubble;
  final EdgeInsets insets;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    return constraints
        .loosen()
        .deflate(insets + const EdgeInsets.all(8))
        .enforce(const BoxConstraints(maxWidth: 184));
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final right = size.width - insets.right - 8;
    final bottom = size.height - insets.bottom - 8;
    final below = bubble.bottom + 8;
    final above = bubble.top - 8 - childSize.height;
    final y = below + childSize.height <= bottom ? below : above;
    return Offset(
      (bubble.right - childSize.width).clamp(
        insets.left + 8,
        right - childSize.width,
      ),
      y.clamp(insets.top + 8, bottom - childSize.height),
    );
  }

  @override
  bool shouldRelayout(_MenuPosition oldDelegate) =>
      bubble != oldDelegate.bubble || insets != oldDelegate.insets;
}

class AiShareHeader extends StatelessWidget {
  const AiShareHeader({super.key, required this.count, required this.onCancel});
  final int count;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return SafeArea(
      bottom: false,
      child: SizedBox(
        height: kAppHeaderHeight,
        child: Row(
          children: [
            SizedBox(
              width: 76,
              child: TextButton(
                onPressed: onCancel,
                style: TextButton.styleFrom(foregroundColor: colors.ink),
                child: const Text('取消'),
              ),
            ),
            Expanded(
              child: Text(
                '选择对话',
                textAlign: TextAlign.center,
                style: kAppHeaderTitleStyle(colors).copyWith(fontSize: 17),
              ),
            ),
            SizedBox(
              width: 76,
              child: Text(
                '已选 $count',
                semanticsLabel: '已选 $count 条消息',
                textAlign: TextAlign.center,
                maxLines: 1,
                style: TextStyle(fontSize: 13, color: colors.muted),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 保持子树位置不变，切换多选时不重建聊天中的账单查询和图片。
class AiShareRow extends StatelessWidget {
  const AiShareRow({
    super.key,
    required this.selecting,
    required this.checked,
    required this.user,
    required this.onToggle,
    required this.child,
  });

  final bool selecting;
  final bool checked;
  final bool user;
  final VoidCallback? onToggle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final enabled = selecting && onToggle != null;
    return Semantics(
      checked: enabled ? checked : null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? onToggle : null,
        child: Row(
          crossAxisAlignment: user
              ? CrossAxisAlignment.center
              : CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: selecting ? 34 : 0,
              child: enabled
                  ? Align(
                      alignment: Alignment.centerLeft,
                      child: Container(
                        margin: user
                            ? const EdgeInsets.only(bottom: 12)
                            : const EdgeInsets.only(top: 2),
                        width: 21,
                        height: 21,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: checked
                              ? null
                              : Border.all(color: colors.faint, width: 1.5),
                          color: checked ? colors.action : null,
                        ),
                        child: checked
                            ? Icon(
                                FLucideIcons.check,
                                size: 15,
                                color: colors.onAction,
                              )
                            : null,
                      ),
                    )
                  : null,
            ),
            Expanded(
              child: IgnorePointer(ignoring: selecting, child: child),
            ),
          ],
        ),
      ),
    );
  }
}
