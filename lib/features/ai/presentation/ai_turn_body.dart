import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_ai_elements/flutter_ai_elements.dart';
import 'package:forui/forui.dart';

import '../../../core/theme/app_density.dart';
import '../../../core/theme/app_theme.dart';
import '../application/ai_message_share.dart';
import '../application/ai_turn_format.dart';
import 'ai_answer_blocks.dart';
import 'ai_receipt.dart';
import 'ai_downward_reveal.dart';
import 'ai_share_cards.dart';
import 'ai_tool_row.dart';
import 'ai_turn_label.dart';
import 'zhima.dart';

/// 一轮助手回复。
///
/// 过程区默认收在标题行，点开后思考和工具也各自收起。正文和记账回执始终可见。
class AiTurnBody extends StatefulWidget {
  const AiTurnBody({
    super.key,
    required this.turn,
    required this.results,
    required this.working,
    required this.cards,
    required this.onShare,
    required this.onQuote,
    this.selecting = false,
    this.fixedMs,
    this.startedAt,
  });

  final List<AiMessage> turn;
  final Map<String, ToolResultPart> results;
  final bool working;
  final AiShareCards cards;
  final VoidCallback onShare;
  final VoidCallback onQuote;
  final bool selecting;
  final int? fixedMs;
  final DateTime? startedAt;

  @override
  State<AiTurnBody> createState() => _AiTurnBodyState();
}

class _AiTurnBodyState extends State<AiTurnBody> {
  bool _open = false;

  @override
  void didUpdateWidget(AiTurnBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selecting) _open = false;
  }

  @override
  Widget build(BuildContext context) {
    final turn = widget.turn;
    final working = widget.working;
    final content = splitAssistantTurn(turn, working: working);
    final process = content.process;
    final copyText = content.answer?.text.trim() ?? '';
    final receipts = turnReceipts(turn, widget.results, working: working);
    final canShare = receipts.isNotEmpty || answerIsShareable(copyText);
    final theme = AiThemeExtension.of(context);
    return DefaultTextStyle.merge(
      style: theme.textStyle.copyWith(color: theme.assistantTextColor),
      child: Padding(
        padding: EdgeInsets.only(
          bottom: context.density.space(widget.selecting ? 22 : 7),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AiTurnLabel(
              avatar: ZhimaAvatar.forTurn(turn, working: working),
              fixedMs: widget.fixedMs,
              startedAt: widget.startedAt,
              processLabel: widget.selecting || process.isEmpty
                  ? null
                  : workProcessLabel(
                      process,
                      active: working && content.answer == null,
                      results: widget.results,
                    ),
              expanded: !widget.selecting && _open,
              onToggle: () => setState(() => _open = !_open),
            ),
            if (working && process.isEmpty && content.answer == null)
              const SizedBox(
                height: 24,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: AiLoader(),
                ),
              ),
            if (process.isNotEmpty)
              AiDownwardReveal(
                open: !widget.selecting && _open,
                child: _WorkProcess(
                  pieces: process,
                  results: widget.results,
                  working: working,
                  hasAnswer: content.answer != null,
                ),
              ),
            if (content.answer != null)
              AiAnswerBlocks(
                text: content.answer!.text,
                messageId: turn.first.id,
                cards: widget.cards,
              ),
            for (final receipt in receipts)
              AiReceiptCard(
                key: ValueKey(receipt.id),
                receipt: receipt,
                interactive: !widget.selecting,
              ),
            if (!widget.selecting &&
                !working &&
                (copyText.isNotEmpty || canShare))
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (copyText.isNotEmpty) _CopyAnswerButton(text: copyText),
                    if (copyText.isNotEmpty)
                      Tooltip(
                        message: '引用',
                        child: InkWell(
                          onTap: widget.onQuote,
                          borderRadius: context.radii.chipAll,
                          child: Padding(
                            padding: const EdgeInsets.all(10),
                            child: Icon(
                              FLucideIcons.quote,
                              size: 16,
                              color: context.colors.muted,
                            ),
                          ),
                        ),
                      ),
                    if (canShare)
                      Tooltip(
                        message: '分享',
                        child: InkWell(
                          onTap: widget.onShare,
                          borderRadius: context.radii.chipAll,
                          child: Padding(
                            padding: const EdgeInsets.all(10),
                            child: Icon(
                              FLucideIcons.share,
                              size: 16,
                              color: context.colors.muted,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _WorkProcess extends StatelessWidget {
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
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < pieces.length; i++) _piece(context, pieces[i], i),
      ],
    );
  }

  Widget _piece(BuildContext context, TurnPiece piece, int index) {
    final part = piece.part;
    if (part is ReasoningPart) {
      final live =
          working &&
          !hasAnswer &&
          index == pieces.length - 1 &&
          piece.message.status == AiMessageStatus.streaming;
      return AiReasoningRow(
        key: ValueKey('reason-${piece.message.id}-$index'),
        text: part.text,
        live: live,
      );
    }
    if (part is ToolCallPart) {
      return AiToolRow(
        key: ValueKey(part.toolCallId),
        working: working,
        call: part,
        result: results[part.toolCallId],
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
