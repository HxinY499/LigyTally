import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_ai_elements/flutter_ai_elements.dart';
import 'package:forui/forui.dart';

import '../../../core/theme/app_density.dart';
import '../../../core/theme/app_motion.dart';
import '../../../core/theme/app_theme.dart';
import '../application/ai_message_share.dart';
import '../application/ai_turn_format.dart';
import 'ai_answer_blocks.dart';
import 'ai_arrival.dart';
import 'ai_downward_reveal.dart';
import 'ai_message_share.dart';
import 'ai_tool_row.dart';
import 'ai_turn_label.dart';
import 'zhima.dart';

/// 一轮助手回复。
///
/// 进行中时过程摊开，但每段思考结束后自己收起。整轮结束后过程和工具再收成一行。
/// 点开那一行时，思考仍然是收起的。
class AiTurnBody extends StatelessWidget {
  const AiTurnBody({
    super.key,
    required this.turn,
    required this.results,
    required this.working,
    this.fixedMs,
    this.startedAt,
  });

  final List<AiMessage> turn;
  final Map<String, ToolResultPart> results;
  final bool working;
  final int? fixedMs;
  final DateTime? startedAt;

  @override
  Widget build(BuildContext context) {
    final content = splitAssistantTurn(turn);
    final copyText = content.answer?.text.trim() ?? '';
    final theme = AiThemeExtension.of(context);
    return DefaultTextStyle.merge(
      style: theme.textStyle.copyWith(color: theme.assistantTextColor),
      child: Padding(
        padding: EdgeInsets.only(bottom: context.density.space(7)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AiTurnLabel(
              avatar: ZhimaAvatar.forTurn(turn, working: working),
              fixedMs: fixedMs,
              startedAt: startedAt,
            ),
            if (working && content.process.isEmpty && content.answer == null)
              const SizedBox(
                height: 24,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: AiLoader(),
                ),
              ),
            if (content.process.isNotEmpty)
              _WorkProcess(
                pieces: content.process,
                results: results,
                working: working,
                hasAnswer: content.answer != null,
              ),
            for (final call
                in turn.expand((m) => m.parts).whereType<ToolCallPart>())
              if (toolCategory(call.toolName) == AiToolCategory.write)
                _SaveReceipt(
                  key: ValueKey(call.toolCallId),
                  call: call,
                  result: results[call.toolCallId],
                  working: working,
                ),
            if (content.answer != null)
              AiAnswerBlocks(text: content.answer!.text),
            if (!working && copyText.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _CopyAnswerButton(text: copyText),
                    if (answerIsShareable(copyText))
                      AiMessageShareButton.answer(answer: copyText),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// A receipt comes from the local tool, never from model-authored bills tags.
class _SaveReceipt extends StatelessWidget {
  const _SaveReceipt({
    super.key,
    required this.call,
    required this.result,
    required this.working,
  });
  final ToolCallPart call;
  final ToolResultPart? result;
  final bool working;

  @override
  Widget build(BuildContext context) {
    final data = result?.result;
    final failed =
        call.state == ToolCallState.error || (result?.isError ?? false);
    if (result == null && working && !failed) return const SizedBox.shrink();
    final count = switch (data) {
      {'ok': true, 'savedCount': final int n} when !failed && n >= 0 => n,
      {'ok': true, 'transactionId': final String id}
          when !failed && id.isNotEmpty =>
        1,
      _ => null,
    };
    final saved = count != null && count > 0;
    final cancelled = data is Map && data['error'] == '用户取消了这次操作';
    final label = saved
        ? '已记入 $count 笔'
        : cancelled
        ? '已取消记账'
        : count == 0
        ? '未选中账单'
        : failed
        ? '记账出错，请核对账本'
        : '未收到记账结果，请核对账本';
    final colors = context.colors;
    final card = Semantics(
      liveRegion: true,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 6),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: context.radii.chipAll,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              saved ? Icons.check_circle_outline : Icons.info_outline,
              size: 17,
              color: saved
                  ? colors.action
                  : cancelled || count == 0
                  ? colors.muted
                  : colors.danger,
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                style: TextStyle(color: colors.ink, fontSize: 14),
              ),
            ),
          ],
        ),
      ),
    );
    return saved
        ? AiArrival(id: 'receipt-${call.toolCallId}', child: card)
        : card;
  }
}

class _ProcessToggle extends StatelessWidget {
  const _ProcessToggle({
    required this.icon,
    required this.label,
    required this.open,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Semantics(
      button: true,
      expanded: open,
      child: Material(
        color: colors.surface,
        borderRadius: context.radii.chipAll,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: 15,
                  color: open ? colors.action : colors.muted,
                ),
                const SizedBox(width: 7),
                Flexible(
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.3,
                      fontWeight: FontWeight.w500,
                      color: colors.muted,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                AnimatedRotation(
                  turns: open ? 0.5 : 0,
                  duration: context.motion(const Duration(milliseconds: 180)),
                  child: Icon(
                    FLucideIcons.chevronDown,
                    size: 14,
                    color: colors.muted,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _WorkProcess extends StatefulWidget {
  const _WorkProcess({
    required this.pieces,
    required this.results,
    required this.working,
    required this.hasAnswer,
  });

  final List<TurnPiece> pieces;
  final Map<String, ToolResultPart> results;
  final bool working;
  final bool hasAnswer;

  @override
  State<_WorkProcess> createState() => _WorkProcessState();
}

class _WorkProcessState extends State<_WorkProcess> {
  late bool _open = widget.working;
  bool _pinned = false;

  @override
  void didUpdateWidget(_WorkProcess oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.working) {
      _open = true;
      return;
    }
    if (oldWidget.working && !_pinned) _open = false;
  }

  @override
  Widget build(BuildContext context) {
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < widget.pieces.length; i++)
          _piece(widget.pieces[i], i),
      ],
    );
    if (widget.working || processStaysOpen(widget.pieces)) return body;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _ProcessToggle(
          open: _open,
          icon: FLucideIcons.listTree,
          label: workProcessLabel(widget.pieces),
          onTap: () => setState(() {
            _pinned = true;
            _open = !_open;
          }),
        ),
        const SizedBox(height: 8),
        AiDownwardReveal(
          open: _open,
          child: Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 6),
            child: body,
          ),
        ),
      ],
    );
  }

  Widget _piece(TurnPiece piece, int index) {
    final part = piece.part;
    if (part is ReasoningPart) {
      final last = index == widget.pieces.length - 1;
      final live =
          widget.working &&
          !widget.hasAnswer &&
          last &&
          piece.message.status == AiMessageStatus.streaming;
      return _ThinkingBlock(
        text: part.text.trim(),
        live: live,
        stayOpen: processStaysOpen(widget.pieces),
      );
    }
    if (part is ToolCallPart) {
      return AiToolRow(
        working: widget.working,
        call: part,
        result: widget.results[part.toolCallId],
      );
    }
    if (part is TextPart) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: const MarkdownTextRenderer().render(
          part.text,
          isStreaming: false,
        ),
      );
    }
    if (part is FilePart) return AiAttachment(file: part);
    return const SizedBox.shrink();
  }
}

class _ThinkingBlock extends StatefulWidget {
  const _ThinkingBlock({
    required this.text,
    required this.live,
    required this.stayOpen,
  });

  final String text;
  final bool live;

  /// 整轮里只有这一段思考时，结束后仍然摊开。
  final bool stayOpen;

  @override
  State<_ThinkingBlock> createState() => _ThinkingBlockState();
}

class _ThinkingBlockState extends State<_ThinkingBlock> {
  late bool _open = widget.live || widget.stayOpen;
  bool _pinned = false;

  @override
  void didUpdateWidget(_ThinkingBlock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_pinned) return;
    if (widget.live || widget.stayOpen) {
      _open = true;
      return;
    }
    if (oldWidget.live) _open = false;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final label = widget.live ? '思考中' : '思考';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _ProcessToggle(
          open: _open,
          icon: FLucideIcons.brain,
          label: label,
          onTap: () => setState(() {
            _pinned = true;
            _open = !_open;
          }),
        ),
        AiDownwardReveal(
          open: _open,
          child: Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 6),
            child: AiDetailFrame(
              maxHeight: 180,
              reverse: widget.live,
              child: Text(
                widget.text,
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

class _CopyAnswerButton extends StatefulWidget {
  const _CopyAnswerButton({required this.text});

  final String text;

  @override
  State<_CopyAnswerButton> createState() => _CopyAnswerButtonState();
}

class _CopyAnswerButtonState extends State<_CopyAnswerButton> {
  bool _copied = false;
  Timer? _resetTimer;

  @override
  void didUpdateWidget(_CopyAnswerButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text && _copied) {
      _resetTimer?.cancel();
      _copied = false;
    }
  }

  @override
  void dispose() {
    _resetTimer?.cancel();
    super.dispose();
  }

  void _copy() {
    unawaited(HapticFeedback.lightImpact());
    unawaited(Clipboard.setData(ClipboardData(text: widget.text)));
    _resetTimer?.cancel();
    setState(() => _copied = true);
    _resetTimer = Timer(const Duration(milliseconds: 1600), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final color = _copied ? colors.action : colors.muted;
    return Tooltip(
      message: _copied ? '已复制' : '复制',
      child: InkWell(
        onTap: _copy,
        borderRadius: context.radii.chipAll,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                _copied ? FLucideIcons.check : FLucideIcons.copy,
                size: 16,
                color: color,
              ),
              if (_copied) ...[
                const SizedBox(width: 4),
                Text(
                  '已复制',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    height: 1.2,
                    color: color,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
