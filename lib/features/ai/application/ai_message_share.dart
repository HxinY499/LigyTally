import 'dart:typed_data';

import 'package:flutter_ai_client/flutter_ai_client.dart';

import 'ai_turn_format.dart';

/// 这条助手回复能不能分享。纯标记解析失败时没有可画的内容。
bool answerIsShareable(String answer) {
  if (plainAnswerText(answer) != null) return true;
  return splitAnswerBlocks(answer).isNotEmpty;
}

/// 正文里有统计图时，转图片要等图表动画画完。
bool answerHasChart(String answer) =>
    splitAnswerBlocks(answer).any((block) => block is AiAnswerChartBlock);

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
