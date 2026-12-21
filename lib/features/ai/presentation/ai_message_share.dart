import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_ai_elements/flutter_ai_elements.dart';
import 'package:forui/forui.dart';

import '../../../core/branding/app_brand.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/app_widgets.dart';
import '../application/ai_message_share.dart';
import 'ai_share_cards.dart';
import 'ai_share_preview.dart';
import 'zhima.dart';

enum _Action { copy, share }

class AiUserActions extends StatelessWidget {
  const AiUserActions({
    super.key,
    required this.message,
    required this.onShare,
    required this.child,
  });

  final AiMessage message;
  final VoidCallback onShare;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (message.role != AiRole.user ||
        message.status == AiMessageStatus.streaming ||
        !userMessageIsShareable(message)) {
      return child;
    }
    return GestureDetector(onLongPress: () => _open(context), child: child);
  }

  Future<void> _open(BuildContext context) async {
    HapticFeedback.lightImpact();
    final text = userShareText(message);
    final colors = context.colors;
    final choice = await showModalBottomSheet<_Action>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheet) => SafeArea(
        top: false,
        child: Material(
          color: colors.surface,
          borderRadius: sheet.radii.sheetTop,
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 10),
              Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: colors.line,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: 8),
              if (text != null)
                ListTile(
                  leading: Icon(FLucideIcons.copy, color: colors.ink),
                  title: const Text('复制'),
                  onTap: () => Navigator.pop(sheet, _Action.copy),
                ),
              ListTile(
                leading: Icon(FLucideIcons.share, color: colors.ink),
                title: const Text('分享'),
                onTap: () => Navigator.pop(sheet, _Action.share),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
    if (!context.mounted) return;
    if (choice == _Action.share) onShare();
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
}

void showAiSharePicker(
  BuildContext context, {
  required List<AiShareMessage> messages,
  required String anchorId,
  required AiShareCards cards,
}) {
  final anchor = messages.where((item) => item.id == anchorId).firstOrNull;
  if (anchor == null) return;
  FocusScope.of(context).unfocus();
  final theme = Theme.of(context);
  Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => Theme(
        data: theme,
        child: _SharePicker(
          messages: messages,
          turnId: anchor.turnId,
          cards: cards,
        ),
      ),
    ),
  );
}

class _SharePicker extends StatefulWidget {
  const _SharePicker({
    required this.messages,
    required this.turnId,
    required this.cards,
  });
  final List<AiShareMessage> messages;
  final String turnId;
  final AiShareCards cards;

  @override
  State<_SharePicker> createState() => _SharePickerState();
}

class _SharePickerState extends State<_SharePicker> {
  late final _selected = <String>{
    for (final message in widget.messages)
      if (message.turnId == widget.turnId) message.id,
  };
  ScrollController? _scroll;

  @override
  void dispose() {
    _scroll?.dispose();
    super.dispose();
  }

  void _preview() {
    final messages = widget.messages
        .where((m) => _selected.contains(m.id))
        .toList();
    final theme = Theme.of(context);
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => Theme(
          data: theme,
          child: AiSharePreview(messages: messages, cards: widget.cards),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final messages = widget.messages;
    final extent = 50 + MediaQuery.textScalerOf(context).scale(15) * 4;
    return Scaffold(
      body: AppTopBar(
        title: '选择消息',
        backgroundColor: colors.canvasBase,
        actions: [
          TextButton(
            onPressed: () => setState(() {
              if (_selected.length == messages.length) {
                _selected.clear();
              } else {
                _selected.addAll(messages.map((m) => m.id));
              }
            }),
            child: Text(_selected.length == messages.length ? '取消全选' : '全选'),
          ),
        ],
        body: LayoutBuilder(
          builder: (context, room) {
            // 进入长会话时让刚点的那一轮出现在视口中，避免滚去找所选消息。
            final first = messages.indexWhere((m) => m.turnId == widget.turnId);
            _scroll ??= ScrollController(
              initialScrollOffset: (first * extent - room.maxHeight / 3).clamp(
                0.0,
                (messages.length * extent + 16 - room.maxHeight).clamp(
                  0.0,
                  double.infinity,
                ),
              ),
            );
            return ListView.builder(
              controller: _scroll,
              itemExtent: extent,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              itemCount: messages.length,
              itemBuilder: (context, index) {
                final item = messages[index];
                final checked = _selected.contains(item.id);
                return _ChoiceRow(
                  key: ValueKey(item.id),
                  message: item,
                  checked: checked,
                  toggle: () => setState(() {
                    if (checked) {
                      _selected.remove(item.id);
                    } else {
                      _selected.add(item.id);
                    }
                  }),
                );
              },
            );
          },
        ),
        bottom: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 16, 12),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '已选 ${_selected.length} 条消息',
                    style: TextStyle(fontSize: 14, color: colors.muted),
                  ),
                ),
                AppButton(
                  onPress: _selected.isEmpty ? null : _preview,
                  child: const Text('预览长图'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ChoiceRow extends StatelessWidget {
  const _ChoiceRow({
    super.key,
    required this.message,
    required this.checked,
    required this.toggle,
  });
  final AiShareMessage message;
  final bool checked;
  final VoidCallback toggle;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final user = message.user;
    final summary = message.summary.replaceAll(RegExp(r'\s+'), ' ');
    final attachments = message.attachments;
    final thumb = user == null ? null : messageImageBytes(user).firstOrNull;
    return Semantics(
      checked: checked,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Material(
          color: checked ? colors.primarySoft : colors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: context.radii.cardAll,
            side: BorderSide(color: checked ? colors.action : colors.lineSoft),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: toggle,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            if (user == null) ...[
                              ZhimaEntryIcon(
                                size: 21,
                                avatar: message.saved
                                    ? ZhimaAvatar.saved
                                    : ZhimaAvatar.listening,
                              ),
                              const SizedBox(width: 6),
                            ],
                            Text(
                              user == null ? kAiAssistantName : '我',
                              style: TextStyle(
                                fontSize: 14,
                                color: colors.ink,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            if (summary.isNotEmpty && attachments.isNotEmpty)
                              Flexible(
                                child: Padding(
                                  padding: const EdgeInsets.only(left: 8),
                                  child: Text(
                                    attachments,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: colors.muted,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 5),
                        Text(
                          summary.isEmpty ? attachments : summary,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15,
                            height: 1.4,
                            color: colors.ink,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (thumb != null)
                    Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: ClipRRect(
                        borderRadius: context.radii.blockAll,
                        child: Image.memory(
                          thumb,
                          width: 46,
                          height: 46,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) =>
                              Icon(FLucideIcons.imageOff, color: colors.muted),
                        ),
                      ),
                    ),
                  const SizedBox(width: 12),
                  Icon(
                    checked ? FLucideIcons.circleCheck : FLucideIcons.circle,
                    color: checked ? colors.action : colors.inactive,
                    size: 22,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
