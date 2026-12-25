import 'package:flutter/material.dart';

import '../../../core/branding/app_brand.dart';
import '../application/ai_message_share.dart';
import '../application/ai_turn_format.dart';

/// 每个会话各自缓存已经画出的卡片。只存无交互的视图和对应的可读文字，
/// 不持有 State、数据库订阅或聊天页的 BuildContext。
typedef AiCardSnapshot = ({String text, Widget view});
typedef AiCardKey = (String, int, String);

AiCardKey cardKey(String messageId, int index, AiAnswerBlock block) => (
  messageId,
  index,
  switch (block) {
    AiAnswerBillsBlock(:final ids) => 'bills:$ids',
    AiAnswerChartBlock(:final spec) =>
      'chart:${spec.identityKey}:${spec.title}',
    AiAnswerTextBlock() => throw ArgumentError('正文没有卡片'),
  },
);

typedef AiShareCards = Map<AiCardKey, AiCardSnapshot>;

/// 聊天中的卡片会随查询更新，分享时先复制该表。未滚动到的历史消息
/// 可能还没有加载过，导出首次加载完成后即固定，不再重新查询。
class AiCardScope extends InheritedWidget {
  AiCardScope({
    required this.cards,
    required this.slot,
    this.onReady,
    required super.child,
  }) : super(key: ValueKey(slot));

  final AiShareCards cards;
  final AiCardKey slot;
  final VoidCallback? onReady;

  static void record(BuildContext context, AiCardSnapshot card) {
    final scope = context.dependOnInheritedWidgetOfExactType<AiCardScope>();
    if (scope == null) return;
    if (scope.onReady != null && scope.cards.containsKey(scope.slot)) return;
    scope.cards[scope.slot] = card;
    scope.onReady?.call();
  }

  static Widget unavailable(BuildContext context, String text) {
    record(context, (text: text, view: Text(text)));
    return const SizedBox.shrink();
  }

  @override
  bool updateShouldNotify(AiCardScope oldWidget) =>
      cards != oldWidget.cards || slot != oldWidget.slot;
}

String shareTranscriptText(List<AiShareMessage> messages, AiShareCards cards) {
  return messages
      .map((message) {
        final user = message.user;
        if (user != null) {
          final photos = message.attachments;
          return [
            '我',
            if (photos.isNotEmpty) '[$photos]',
            ?userShareText(user),
          ].join('\n');
        }
        final blocks = splitAnswerBlocks(message.answer ?? '');
        final parts = [
          kAiAssistantName,
          for (final (index, block) in blocks.indexed)
            if (block is AiAnswerTextBlock)
              ?plainAnswerText(block.text)
            else
              cards[cardKey(message.id, index, block)]!.text,
          for (final receipt in message.receipts) receipt.label,
        ];
        return parts.join('\n');
      })
      .join('\n\n');
}
