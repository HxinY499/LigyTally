import 'package:flutter/material.dart';
import 'package:flutter_ai_elements/flutter_ai_elements.dart';

import '../application/ai_turn_format.dart';
import 'ai_chart_card.dart';
import 'ai_transaction_cards.dart';

/// 回答正文。账单和图表标记画在它们出现的位置。
class AiAnswerBlocks extends StatelessWidget {
  const AiAnswerBlocks({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final blocks = splitAnswerBlocks(text);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final block in blocks)
          switch (block) {
            // Streaming MarkdownTextRenderer uses a separate typewriter.
            // Paint each controller snapshot directly, including the first.
            AiAnswerTextBlock(:final text) =>
              text.trim().isEmpty
                  ? const SizedBox.shrink()
                  : AiResponse(text: text),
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
