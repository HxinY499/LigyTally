import 'dart:typed_data';

import 'package:flutter_ai_client/flutter_ai_client.dart';

import 'ai_turn_format.dart';

/// 这条助手回复能不能分享。纯标记解析失败时没有可画的内容。
bool answerIsShareable(String answer) => splitAnswerBlocks(answer).isNotEmpty;

/// 用户消息里能直接发出去的文字。
String? userShareText(AiMessage message) {
  final parts = [
    for (final part in message.parts)
      if (part is TextPart && part.text.trim().isNotEmpty) part.text.trim(),
  ];
  if (parts.isEmpty) return null;
  return parts.join('\n\n');
}

/// 用户消息里带着的图片字节。
List<Uint8List> messageImageBytes(AiMessage message) => [
  for (final part in message.parts)
    if (part is FilePart &&
        part.mediaType.startsWith('image/') &&
        part.bytes != null &&
        part.bytes!.isNotEmpty)
      part.bytes!,
];

/// 用户这条消息有文字或图片可以分享。
bool userMessageIsShareable(AiMessage message) =>
    userShareText(message) != null || messageImageBytes(message).isNotEmpty;

/// 只保留可见内容。按用户提问划分轮次，工具消息只贡献已确认的回执。
class AiShareMessage {
  const AiShareMessage({
    required this.id,
    required this.turnId,
    this.user,
    this.answer,
    this.receipts = const [],
    this.saved = false,
  });

  final String id;
  final String turnId;
  final AiMessage? user;
  final String? answer;
  final List<AiReceipt> receipts;
  final bool saved;

  String get summary {
    final question = user;
    if (question != null) return userShareText(question) ?? '';
    return [
      ?plainAnswerText(answer ?? ''),
      for (final receipt in receipts) receipt.label,
    ].join(' ');
  }

  String get attachments {
    final question = user;
    if (question != null) {
      final count = messageImageBytes(question).length;
      return count == 0 ? '' : '$count 张图片';
    }
    final blocks = splitAnswerBlocks(answer ?? '');
    return [
      if (blocks.any((block) => block is AiAnswerBillsBlock)) '账单',
      if (blocks.any((block) => block is AiAnswerChartBlock)) '图表',
    ].join(' · ');
  }
}

List<AiShareMessage> shareMessages(
  List<AiMessage> messages, {
  required bool busy,
}) {
  final items = <AiShareMessage>[];
  String? userId;
  final turn = <AiMessage>[];
  void finishTurn() {
    if (turn.isEmpty) return;
    final id = turn.first.id;
    final answer = splitAssistantTurn(turn).answer?.text.trim();
    final receipts = turnReceipts(turn, toolResultsIn(turn), working: false);
    if (receipts.isEmpty && (answer == null || !answerIsShareable(answer))) {
      return;
    }
    items.add(
      AiShareMessage(
        id: id,
        turnId: userId ?? id,
        answer: answer,
        receipts: receipts,
        saved: turnWasSaved(turn),
      ),
    );
  }

  for (final message in messages) {
    if (message.role == AiRole.user) {
      finishTurn();
      turn.clear();
      userId = message.id;
      if (message.status == AiMessageStatus.streaming ||
          !userMessageIsShareable(message)) {
        continue;
      }
      items.add(
        AiShareMessage(
          id: message.id,
          turnId: message.id,
          user: message.copyWith(
            parts: [
              for (final part in message.parts)
                if (part is TextPart ||
                    part is FilePart && part.mediaType.startsWith('image/'))
                  part,
            ],
          ),
        ),
      );
    } else if (message.role == AiRole.assistant ||
        (message.role == AiRole.tool && turn.isNotEmpty)) {
      turn.add(message);
    }
  }
  if (!busy) finishTurn();
  return items;
}
