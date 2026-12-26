import 'package:flutter/material.dart';
import 'package:flutter_ai_client/flutter_ai_client.dart';
import 'package:forui/forui.dart';

import '../../../core/theme/app_motion.dart';
import '../../../core/theme/app_text.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/ledger_date.dart';
import '../../../shared/widgets/app_widgets.dart';
import '../application/ai_context.dart';
import '../application/ai_turn_format.dart';
import '../data/ai_timeline_store.dart';
import 'ai_history_loader.dart';
import 'zhima.dart';

class AiHistorySheet extends StatefulWidget {
  const AiHistorySheet({super.key, required this.timeline, required this.chat});
  final AiContextService timeline;
  final UseChatController chat;

  @override
  State<AiHistorySheet> createState() => _AiHistorySheetState();
}

class _AiHistorySheetState extends State<AiHistorySheet> {
  final _search = TextEditingController();
  final _rows = <HistoryEntry>[];
  String _keyword = '';
  int _generation = 0;
  bool _more = true;
  bool _removing = false;
  Future<void>? _pending;
  int? _expanded;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _filter(String input) {
    final keyword = input.trim();
    if (keyword == _keyword) return;
    setState(() {
      _generation++;
      _keyword = keyword;
      _rows.clear();
      _expanded = null;
      _more = true;
      _pending = null;
    });
  }

  Future<void> _load() {
    final generation = _generation;
    return _pending ??= _fetch(generation).whenComplete(() {
      if (_generation == generation) _pending = null;
    });
  }

  Future<void> _fetch(int generation) async {
    await widget.timeline.flushed;
    if (!mounted || generation != _generation) return;
    final page = await widget.timeline.store.historyPage(
      keyword: _keyword,
      before: _rows.lastOrNull?.seq,
    );
    if (!mounted || generation != _generation) return;
    setState(() {
      _rows.addAll(page.entries);
      _more = page.hasMore;
    });
  }

  Future<void> _remove([int? seq]) async {
    if (widget.chat.status.isBusy || _removing) return;
    FocusScope.of(context).unfocus();
    final label = seq == null ? '清空聊天记录' : '删除这轮对话';
    final confirmed = await showAppConfirmDialog(
      context,
      message: '$label？相关图片和摘要会一并删除，账单和长期记忆会保留。',
      confirmLabel: seq == null ? '清空' : '删除',
    );
    if (!mounted || !confirmed || widget.chat.status.isBusy) return;
    setState(() => _removing = true);
    try {
      await widget.timeline.remove(seq: seq);
      if (mounted) Navigator.pop(context, true);
    } on Object {
      if (mounted) showAppToast(context, message: '清理记录失败，请重试');
    } finally {
      if (mounted) setState(() => _removing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final compact = MediaQuery.sizeOf(context).height - keyboard < 220;
    return PopScope(
      canPop: !_removing,
      child: Padding(
        padding: EdgeInsets.only(bottom: keyboard),
        child: FractionallySizedBox(
          heightFactor: .88,
          child: Material(
            color: colors.surface,
            shape: context.radii.sheetTopShape,
            clipBehavior: Clip.antiAlias,
            child: SafeArea(
              top: false,
              child: ListenableBuilder(
                listenable: widget.chat,
                builder: (context, _) {
                  final canDelete = !_removing && !widget.chat.status.isBusy;
                  return Column(
                    children: [
                      const SizedBox(height: 8),
                      Container(
                        width: 36,
                        height: 4,
                        decoration: BoxDecoration(
                          color: colors.line,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                      if (!compact)
                        _heading(canDelete)
                      else
                        const SizedBox(height: 8),
                      _searchField(),
                      Expanded(child: _list(canDelete)),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _heading(bool canDelete) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 8, 12, 10),
      child: Row(
        children: [
          const ZhimaEntryIcon(avatar: ZhimaAvatar.listening, size: 32),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              '聊天记录',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w600,
                color: colors.ink,
                letterSpacing: AppText.tracking(20),
              ),
            ),
          ),
          if (_keyword.isEmpty && _rows.isNotEmpty)
            AppHeaderAction(
              icon: FLucideIcons.trash2,
              tooltip: '清空记录',
              onTap: canDelete ? () => _remove() : null,
            ),
          AppHeaderAction(
            icon: FLucideIcons.x,
            tooltip: '关闭',
            onTap: _removing ? null : () => Navigator.pop(context),
          ),
        ],
      ),
    );
  }

  Widget _searchField() {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 0, 18, 6),
      child: Material(
        shape: context.radii.blockShape(),
        color: colors.fill,
        child: TextField(
          controller: _search,
          onChanged: _filter,
          textInputAction: TextInputAction.search,
          cursorColor: colors.action,
          style: TextStyle(fontSize: 15, color: colors.ink),
          decoration: InputDecoration(
            isDense: true,
            filled: false,
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            hintText: '搜索聊天内容',
            hintStyle: TextStyle(color: colors.muted),
            contentPadding: const EdgeInsets.symmetric(vertical: 12),
            prefixIcon: Icon(
              FLucideIcons.search,
              size: 17,
              color: colors.muted,
            ),
            prefixIconConstraints: const BoxConstraints.tightFor(
              width: 42,
              height: 44,
            ),
            suffixIcon: _keyword.isEmpty
                ? null
                : IconButton(
                    tooltip: '清除搜索',
                    icon: Icon(
                      FLucideIcons.circleX,
                      size: 17,
                      color: colors.muted,
                    ),
                    onPressed: () {
                      _search.clear();
                      _filter('');
                    },
                  ),
            suffixIconConstraints: const BoxConstraints.tightFor(
              width: 42,
              height: 44,
            ),
          ),
        ),
      ),
    );
  }

  Widget _list(bool canDelete) {
    if (_rows.isEmpty && !_more) {
      return Center(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Image.asset(
                'assets/branding/zhima/reading.png',
                height: 78,
                width: 78,
              ),
              const SizedBox(height: 12),
              Text(
                _keyword.isEmpty ? '还没有聊天记录' : '没有找到相关对话',
                style: TextStyle(color: context.colors.muted, fontSize: 14),
              ),
            ],
          ),
        ),
      );
    }
    return ListView.builder(
      key: ValueKey(_generation),
      padding: const EdgeInsets.fromLTRB(10, 0, 10, 16),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      itemCount: _rows.length + (_more ? 1 : 0),
      itemBuilder: (context, i) {
        if (i == _rows.length) {
          return AiHistoryLoader(
            key: ValueKey('before-${_rows.lastOrNull?.seq}'),
            load: _load,
          );
        }
        final row = _rows[i];
        final newDay =
            i == 0 || !DateUtils.isSameDay(row.time, _rows[i - 1].time);
        return Column(
          key: ValueKey(row.seq),
          children: [
            if (newDay) _DayLabel(row.time),
            _HistoryRow(
              row: row,
              keyword: _keyword,
              open: _expanded == row.seq,
              onToggle: () {
                FocusScope.of(context).unfocus();
                setState(
                  () => _expanded = _expanded == row.seq ? null : row.seq,
                );
              },
              onDelete: canDelete ? () => _remove(row.seq) : null,
            ),
          ],
        );
      },
    );
  }
}

class _DayLabel extends StatelessWidget {
  const _DayLabel(this.time);
  final DateTime time;

  @override
  Widget build(BuildContext context) {
    final today = dateOnly(DateTime.now());
    final day = dateOnly(time);
    final label = day == today
        ? '今天'
        : day == DateTime(today.year, today.month, today.day - 1)
        ? '昨天'
        : '${day.year == today.year ? '' : '${day.year} 年 '}${day.month} 月 ${day.day} 日';
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 16, 10, 4),
      child: Row(
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: context.colors.muted,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Divider(
              height: 1,
              thickness: .7,
              color: context.colors.lineSoft,
            ),
          ),
        ],
      ),
    );
  }
}

class _HistoryRow extends StatelessWidget {
  const _HistoryRow({
    required this.row,
    required this.keyword,
    required this.open,
    required this.onToggle,
    required this.onDelete,
  });
  final HistoryEntry row;
  final String keyword;
  final bool open;
  final VoidCallback onToggle;
  final VoidCallback? onDelete;

  Widget _line(
    BuildContext context,
    String text,
    TextStyle style, {
    int? lines,
  }) {
    final visible = lines == null
        ? text
        : text.replaceAll(RegExp(r'\s+'), ' ').trim();
    final match = keyword.isEmpty
        ? null
        : RegExp(
            RegExp.escape(keyword),
            caseSensitive: false,
          ).firstMatch(visible);
    Widget selectable(Widget child) =>
        lines == null ? SelectionArea(child: child) : child;
    if (match == null) {
      return selectable(
        Text(
          visible,
          style: style,
          maxLines: lines,
          overflow: lines == null ? null : TextOverflow.ellipsis,
        ),
      );
    }
    // 如果命中位置靠后，预览从关键词前几个字开始。
    final prefix = visible.substring(0, match.start).characters;
    final before = lines != null && prefix.length > 12
        ? '…${prefix.takeLast(6)}'
        : prefix.toString();
    return selectable(
      Text.rich(
        TextSpan(
          children: [
            TextSpan(text: before),
            TextSpan(
              text: match.group(0),
              style: TextStyle(
                color: context.colors.action,
                fontWeight: FontWeight.w600,
                backgroundColor: context.colors.primarySoft,
              ),
            ),
            TextSpan(text: visible.substring(match.end)),
          ],
        ),
        style: style,
        maxLines: lines,
        overflow: lines == null ? null : TextOverflow.ellipsis,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final shape = context.radii.blockShape();
    final duration = context.motion(const Duration(milliseconds: 180));
    final question = row.question.trim().isEmpty ? '图片消息' : row.question;
    final answer =
        plainAnswerText(row.answer) ??
        (row.answer.contains('<bills>')
            ? '账单明细'
            : row.answer.contains('<chart>')
            ? '收支图表'
            : '');
    return Material(
      color: open
          ? Color.lerp(colors.surface, colors.fill, .68)
          : Colors.transparent,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: AnimatedSize(
        duration: duration,
        alignment: Alignment.topCenter,
        curve: Curves.easeOutCubic,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              onTap: onToggle,
              customBorder: shape,
              child: Padding(
                padding: EdgeInsets.fromLTRB(10, 13, 10, open ? 6 : 13),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: _line(
                            context,
                            question,
                            TextStyle(
                              color: colors.ink,
                              fontSize: 15,
                              height: 1.45,
                              fontWeight: FontWeight.w500,
                            ),
                            lines: open ? null : 1,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Text(
                          formatClock(row.time),
                          style: TextStyle(
                            color: colors.muted,
                            fontSize: 12,
                            height: 1.8,
                          ),
                        ),
                        const SizedBox(width: 6),
                        AnimatedRotation(
                          turns: open ? 0.5 : 0,
                          duration: duration,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Icon(
                              FLucideIcons.chevronDown,
                              size: 14,
                              color: colors.muted,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (!open && answer.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      _line(
                        context,
                        answer,
                        TextStyle(
                          fontSize: 13,
                          height: 1.5,
                          color: colors.muted,
                        ),
                        lines: 1,
                      ),
                    ],
                  ],
                ),
              ),
            ),
            if (open) ...[
              if (answer.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 4, 10, 4),
                  child: _line(
                    context,
                    answer,
                    TextStyle(color: colors.ink, fontSize: 14, height: 1.65),
                  ),
                ),
              Align(
                alignment: Alignment.centerRight,
                child: AppButton(
                  compact: true,
                  variant: AppButtonVariant.ghost,
                  accent: colors.danger,
                  prefix: Icon(
                    FLucideIcons.trash2,
                    size: 14,
                    color: colors.danger,
                  ),
                  onPress: onDelete,
                  child: Text(
                    '删除这轮对话',
                    style: TextStyle(color: colors.danger, fontSize: 13),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
