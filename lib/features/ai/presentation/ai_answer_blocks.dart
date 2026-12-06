import 'package:flutter/material.dart';
import 'package:flutter_ai_elements/flutter_ai_elements.dart';

import '../application/ai_turn_format.dart';
import 'ai_chart_card.dart';
import 'ai_transaction_cards.dart';

/// 回答正文。账单和图表标记画在它们出现的位置。
class AiAnswerBlocks extends StatelessWidget {
  const AiAnswerBlocks({super.key, required this.text, this.streaming = false});

  final String text;
  final bool streaming;

  @override
  Widget build(BuildContext context) {
    final blocks = splitAnswerBlocks(text);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final block in blocks)
          switch (block) {
            AiAnswerTextBlock(:final text) => _AnswerText(
              text: text,
              streaming: streaming,
            ),
            AiAnswerBillsBlock(:final ids) => Padding(
              key: ValueKey('bills-${ids.join(',')}'),
              padding: const EdgeInsets.only(top: 4, bottom: 8),
              child: AiTransactionCards(ids: ids),
            ),
            AiAnswerChartBlock(:final spec) => Padding(
              key: ValueKey('chart-${spec.identityKey}'),
              padding: const EdgeInsets.only(top: 6, bottom: 10),
              child: AiChartCard(spec: spec),
            ),
          },
      ],
    );
  }
}

class _AnswerText extends StatelessWidget {
  const _AnswerText({required this.text, required this.streaming});

  final String text;
  final bool streaming;

  @override
  Widget build(BuildContext context) {
    if (text.trim().isEmpty) return const SizedBox.shrink();
    return const MarkdownTextRenderer().render(text, isStreaming: streaming);
  }
}
