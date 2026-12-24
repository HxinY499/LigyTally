import 'package:flutter/material.dart';
import 'package:flutter_ai_client/flutter_ai_client.dart';
import 'package:forui/forui.dart';

import '../../../core/theme/app_theme.dart';
import '../application/ai_questions.dart';
import '../application/ai_turn_format.dart';
import 'ai_downward_reveal.dart';

/// 一段深度思考：和工具行同一套折叠样式。点开才看完整思考内容。
class AiReasoningRow extends StatefulWidget {
  const AiReasoningRow({super.key, required this.text, this.live = false});

  final String text;
  final bool live;

  @override
  State<AiReasoningRow> createState() => _AiReasoningRowState();
}

class _AiReasoningRowState extends State<AiReasoningRow> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final live = widget.live;
    final label = live ? '思考中' : '已思考';
    final color = live ? colors.primary : colors.muted;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          button: true,
          expanded: _open,
          label: label,
          child: InkWell(
            onTap: () => setState(() => _open = !_open),
            borderRadius: context.radii.chipAll,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
              child: Row(
                children: [
                  Icon(FLucideIcons.brain, size: 15, color: color),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        height: 1.35,
                        color: colors.ink.withValues(alpha: 0.82),
                      ),
                    ),
                  ),
                  if (live) ...[
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 12,
                      height: 12,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.6,
                        color: colors.primary,
                      ),
                    ),
                  ],
                  const SizedBox(width: 8),
                  Icon(
                    _open ? FLucideIcons.chevronUp : FLucideIcons.chevronDown,
                    size: 15,
                    color: colors.muted,
                  ),
                ],
              ),
            ),
          ),
        ),
        AiDownwardReveal(
          open: _open,
          child: Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 6),
            child: AiDetailFrame(
              maxHeight: 180,
              reverse: live,
              child: Text(
                widget.text.trim(),
                style: TextStyle(
                  fontSize: 13.5,
                  height: 1.45,
                  color: colors.ink.withValues(alpha: 0.72),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 一次工具调用：分类图标 + 一句说明。点开才看参数和结果，外面不套方框。
class AiToolRow extends StatefulWidget {
  const AiToolRow({
    super.key,
    required this.call,
    this.working = true,
    this.result,
  });

  final bool working;
  final ToolCallPart call;
  final ToolResultPart? result;

  @override
  State<AiToolRow> createState() => _AiToolRowState();
}

class _AiToolRowState extends State<AiToolRow> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final failed =
        (widget.result?.isError ?? false) ||
        widget.call.state == ToolCallState.error;
    final running = widget.working && widget.result == null && !failed;
    final color = failed
        ? colors.danger
        : running
        ? colors.primary
        : colors.muted;
    final asking = widget.call.toolName == askUserQuestion;
    final desc = asking && running ? '等待你回答' : toolCallDesc(widget.call.args);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          button: true,
          expanded: _open,
          label: desc,
          child: InkWell(
            onTap: () => setState(() => _open = !_open),
            borderRadius: context.radii.chipAll,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
              child: Row(
                children: [
                  Icon(_icon(widget.call.toolName), size: 15, color: color),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      desc,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        height: 1.35,
                        color: colors.ink.withValues(alpha: 0.82),
                      ),
                    ),
                  ),
                  if (running && !asking) ...[
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 12,
                      height: 12,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.6,
                        color: colors.primary,
                      ),
                    ),
                  ] else
                    Icon(
                      _open ? FLucideIcons.chevronUp : FLucideIcons.chevronDown,
                      size: 15,
                      color: colors.muted,
                    ),
                ],
              ),
            ),
          ),
        ),
        AiDownwardReveal(
          open: _open,
          child: Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 6),
            child: AiDetailFrame(
              child: _ToolDetails(call: widget.call, result: widget.result),
            ),
          ),
        ),
      ],
    );
  }

  static IconData _icon(String toolName) {
    if (toolName == askUserQuestion) return FLucideIcons.messageCircle;
    if (toolName == 'update_memory') return FLucideIcons.brain;
    return switch (toolCategory(toolName)) {
      AiToolCategory.stats => FLucideIcons.chartColumn,
      AiToolCategory.search => FLucideIcons.search,
      AiToolCategory.write => FLucideIcons.receipt,
      AiToolCategory.edit => FLucideIcons.pencil,
      AiToolCategory.remove => FLucideIcons.trash2,
      AiToolCategory.category => FLucideIcons.layoutGrid,
      AiToolCategory.other => FLucideIcons.sparkles,
    };
  }
}

class _ToolDetails extends StatelessWidget {
  const _ToolDetails({required this.call, required this.result});

  final ToolCallPart call;
  final ToolResultPart? result;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    if (call.toolName == askUserQuestion && !(result?.isError ?? false)) {
      final data = result?.result;
      if (data case {'answers': final List rows}) {
        return _AnsweredQuestions(call: call, rows: rows);
      }
      final waiting = data == null;
      return _QuestionStatus(
        icon: waiting ? FLucideIcons.messageCircle : FLucideIcons.circleX,
        label: waiting ? '请在下方回答' : '已取消回答',
        color: waiting ? colors.primary : colors.muted,
      );
    }
    final label = TextStyle(
      fontSize: 11,
      fontWeight: FontWeight.w600,
      color: colors.muted,
      height: 1.4,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(call.toolName, style: label),
        const SizedBox(height: 8),
        Text('参数', style: label),
        const SizedBox(height: 4),
        StructuredValue(value: _withoutDesc(call.args)),
        if (result != null) ...[
          const SizedBox(height: 10),
          Text(result!.isError ? '错误' : '结果', style: label),
          const SizedBox(height: 4),
          StructuredValue(value: result!.result),
        ],
      ],
    );
  }

  static Map<String, Object?> _withoutDesc(Map<String, Object?> args) {
    if (!args.containsKey('desc')) return args;
    return {
      for (final entry in args.entries)
        if (entry.key != 'desc') entry.key: entry.value,
    };
  }
}

class _QuestionStatus extends StatelessWidget {
  const _QuestionStatus({
    required this.icon,
    required this.label,
    required this.color,
  });

  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 14, color: color),
        const SizedBox(width: 6),
        Text(label, style: TextStyle(fontSize: 13, height: 1.4, color: color)),
      ],
    );
  }
}

class _AnsweredQuestions extends StatelessWidget {
  const _AnsweredQuestions({required this.call, required this.rows});

  final ToolCallPart call;
  final List<dynamic> rows;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final items = <({String question, List<String> answers})>[
      for (final row in rows)
        if (row case {
          'question': final String question,
          'answers': final List answers,
        })
          (
            question: question,
            answers: [
              for (final answer in answers)
                if (answer is String && answer.trim().isNotEmpty) answer,
            ],
          ),
    ];
    if (items.isEmpty) return const SizedBox.shrink();
    final numbered = items.length > 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < items.length; i++) ...[
          if (i > 0) ...[
            const SizedBox(height: 10),
            Divider(height: 1, thickness: 1, color: colors.lineSoft),
            const SizedBox(height: 10),
          ],
          Text(
            numbered ? '${i + 1}. ${items[i].question}' : items[i].question,
            style: TextStyle(fontSize: 12.5, height: 1.4, color: colors.muted),
          ),
          const SizedBox(height: 6),
          _AnswerValues(
            answers: items[i].answers,
            chips:
                items[i].answers.length > 1 ||
                _hasOptions(call, items[i].question),
          ),
        ],
      ],
    );
  }

  static bool _hasOptions(ToolCallPart call, String question) {
    final raw = call.args['questions'];
    if (raw is! List) return false;
    for (final item in raw) {
      if (item is Map && item['question'] == question) {
        final options = item['options'];
        return options is List && options.isNotEmpty;
      }
    }
    return false;
  }
}

class _AnswerValues extends StatelessWidget {
  const _AnswerValues({required this.answers, required this.chips});

  final List<String> answers;
  final bool chips;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final style = TextStyle(
      fontSize: 13.5,
      fontWeight: FontWeight.w500,
      height: 1.4,
      color: colors.ink,
    );
    if (answers.isEmpty) return const SizedBox.shrink();
    if (!chips) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(FLucideIcons.check, size: 13, color: colors.action),
          ),
          const SizedBox(width: 6),
          Expanded(child: Text(answers.first, style: style)),
        ],
      );
    }
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final answer in answers)
          DecoratedBox(
            decoration: BoxDecoration(
              color: colors.primarySoft,
              borderRadius: BorderRadius.circular(context.radii.chip),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Text(answer, style: style),
            ),
          ),
      ],
    );
  }
}

/// 思考和工具详情共用的圆角框。内容超出后在框里滚动。
class AiDetailFrame extends StatelessWidget {
  const AiDetailFrame({
    super.key,
    required this.child,
    this.maxHeight = 220,
    this.reverse = false,
  });

  final Widget child;
  final double maxHeight;
  final bool reverse;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: context.radii.blockAll,
        border: Border.all(color: colors.lineSoft),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: SingleChildScrollView(
          reverse: reverse,
          physics: const ClampingScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          child: child,
        ),
      ),
    );
  }
}

/// 把工具参数和结果按层级排开。字段本身不另做解释，只把对象和列表拆清楚。
class StructuredValue extends StatelessWidget {
  const StructuredValue({super.key, required this.value, this.depth = 0});

  final Object? value;
  final int depth;

  static const _maxDepth = 5;

  @override
  Widget build(BuildContext context) {
    if (depth >= _maxDepth) return _leaf(context, '$value');
    if (value is Map) {
      final entries = (value as Map).entries.toList();
      if (entries.isEmpty) return _leaf(context, '无');
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final entry in entries)
            _Field(name: '${entry.key}', value: entry.value, depth: depth),
        ],
      );
    }
    if (value is List) {
      final items = value as List;
      if (items.isEmpty) return _leaf(context, '无');
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0) const SizedBox(height: 6),
            StructuredValue(value: items[i], depth: depth + 1),
          ],
        ],
      );
    }
    return _leaf(context, _text(value));
  }

  static Widget _leaf(BuildContext context, String text) {
    return Text(
      text,
      style: TextStyle(
        fontSize: 13,
        height: 1.4,
        color: context.colors.ink.withValues(alpha: 0.82),
      ),
    );
  }

  static String _text(Object? value) {
    if (value == null) return '无';
    if (value is String) return value.isEmpty ? '无' : value;
    return '$value';
  }
}

class _Field extends StatelessWidget {
  const _Field({required this.name, required this.value, required this.depth});

  final String name;
  final Object? value;
  final int depth;

  bool get _nested => value is Map || value is List;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final nameStyle = TextStyle(
      fontSize: 12,
      height: 1.35,
      color: colors.inactive,
    );
    if (_nested) {
      return Padding(
        padding: const EdgeInsets.only(top: 4, bottom: 2),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(name, style: nameStyle),
            const SizedBox(height: 2),
            Padding(
              padding: const EdgeInsets.only(left: 12),
              child: StructuredValue(value: value, depth: depth + 1),
            ),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 108,
            child: Text(
              name,
              style: nameStyle,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          Expanded(
            child: StructuredValue._leaf(context, StructuredValue._text(value)),
          ),
        ],
      ),
    );
  }
}
