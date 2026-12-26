import 'package:flutter/material.dart';
import 'package:flutter_ai_client/flutter_ai_client.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/app_widgets.dart';
import '../application/ai_context.dart';

class AiHistorySheet extends StatefulWidget {
  const AiHistorySheet({super.key, required this.timeline, required this.chat});
  final AiContextService timeline;
  final UseChatController chat;
  @override
  State<AiHistorySheet> createState() => _AiHistorySheetState();
}

class _AiHistorySheetState extends State<AiHistorySheet> {
  String _query = '';
  int _limit = 30;
  bool _removing = false;
  late var _results = widget.timeline.store.search(limit: _limit + 1);
  void _search(String query, {bool more = false}) {
    setState(() {
      _query = query.trim();
      _limit = more ? _limit + 30 : 30;
      _results = widget.timeline.store.search(
        keyword: _query,
        limit: _limit + 1,
      );
    });
  }

  Future<void> _remove([int? seq]) async {
    if (widget.chat.status.isBusy || _removing) return;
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
    return PopScope(
      canPop: !_removing,
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: FractionallySizedBox(
          heightFactor: .85,
          child: Material(
            color: colors.surface,
            borderRadius: context.radii.sheetTop,
            clipBehavior: Clip.antiAlias,
            child: SafeArea(
              top: false,
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 8, 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '聊天记录',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w600,
                              color: colors.ink,
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: widget.chat.status.isBusy || _removing
                              ? null
                              : () => _remove(),
                          child: Text(
                            '清空记录',
                            style: TextStyle(color: colors.danger),
                          ),
                        ),
                        IconButton(
                          tooltip: '关闭',
                          onPressed: _removing
                              ? null
                              : () => Navigator.pop(context),
                          icon: const Icon(Icons.close),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: TextField(
                      onChanged: _search,
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.search),
                        hintText: '搜索聊天内容',
                        isDense: true,
                      ),
                    ),
                  ),
                  Expanded(
                    child: FutureBuilder(
                      future: _results,
                      builder: (context, snapshot) {
                        if (snapshot.hasError) {
                          return const Center(child: Text('读取失败'));
                        }
                        final rows = snapshot.data;
                        if (rows == null) {
                          return const Center(
                            child: CircularProgressIndicator(),
                          );
                        }
                        if (rows.isEmpty) {
                          return Center(
                            child: Text(
                              _query.isEmpty ? '还没有聊天记录' : '没有找到相关对话',
                            ),
                          );
                        }
                        return ListView.builder(
                          key: ValueKey(_query),
                          itemCount: rows.length,
                          itemBuilder: (context, i) {
                            if (i == _limit) {
                              return TextButton(
                                onPressed: () => _search(_query, more: true),
                                child: const Text('加载更多'),
                              );
                            }
                            final row = rows[i];
                            final question = row.read<String>('question'),
                                answer = row.read<String>('answer');
                            return ExpansionTile(
                              key: ValueKey(row.read<int>('seq')),
                              title: Text(
                                question.isEmpty ? '[图片]' : question,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 15,
                                  color: colors.ink,
                                ),
                              ),
                              subtitle: Text(
                                row.read<String>('day'),
                                style: TextStyle(
                                  color: colors.muted,
                                  fontSize: 12,
                                ),
                              ),
                              childrenPadding: const EdgeInsets.symmetric(
                                horizontal: 18,
                              ),
                              expandedCrossAxisAlignment:
                                  CrossAxisAlignment.start,
                              children: [
                                if (question.isNotEmpty)
                                  SelectableText(question),
                                if (answer.isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 8),
                                    child: SelectableText(answer),
                                  ),
                                Align(
                                  alignment: Alignment.centerRight,
                                  child: TextButton(
                                    onPressed:
                                        widget.chat.status.isBusy || _removing
                                        ? null
                                        : () => _remove(row.read<int>('seq')),
                                    child: Text(
                                      '删除这轮对话',
                                      style: TextStyle(color: colors.danger),
                                    ),
                                  ),
                                ),
                              ],
                            );
                          },
                        );
                      },
                    ),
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
