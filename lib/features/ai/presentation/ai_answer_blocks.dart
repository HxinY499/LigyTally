import 'package:flutter/material.dart';
import 'package:flutter_ai_elements/flutter_ai_elements.dart';

import '../application/ai_turn_format.dart';
import 'ai_chart_card.dart';
import 'ai_share_cards.dart';
import 'ai_transaction_cards.dart';

/// 回答正文。账单和图表标记画在它们出现的位置。
class AiAnswerBlocks extends StatelessWidget {
  const AiAnswerBlocks({
    super.key,
    required this.text,
    required this.messageId,
    required this.cards,
    this.onCardReady,
  });

  final String text;
  final String messageId;
  final AiShareCards cards;

  /// 只在分享导出时提供，优先展示已固定的卡片。
  final VoidCallback? onCardReady;

  @override
  Widget build(BuildContext context) {
    final blocks = splitAnswerBlocks(text);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (index, block) in blocks.indexed)
          if (block is AiAnswerTextBlock)
            AiResponse(text: block.text)
          else
            _card(index, block),
      ],
    );
  }

  Widget _card(int index, AiAnswerBlock block) {
    final slot = cardKey(messageId, index, block);
    final snapshot = onCardReady == null ? null : cards[slot];
    return Padding(
      key: ValueKey(slot),
      padding: block is AiAnswerBillsBlock
          ? const EdgeInsets.only(top: 4, bottom: 8)
          : const EdgeInsets.only(top: 6, bottom: 10),
      child:
          snapshot?.view ??
          AiCardScope(
            slot: slot,
            cards: cards,
            onReady: onCardReady,
            child: block is AiAnswerBillsBlock
                ? AiTransactionCards(ids: block.ids)
                : AiChartCard(spec: (block as AiAnswerChartBlock).spec),
          ),
    );
  }
}
