import 'package:flutter_ai_client/flutter_ai_client.dart';

/// 最近一次接口返回的用量。一轮里有多次工具调用时，取最后一次。
AiUsage? latestTurnUsage(List<AiMessage> messages) {
  for (var i = messages.length - 1; i >= 0; i--) {
    final usage = messages[i].usage;
    if (usage?.resolvedTotal != null) return usage;
  }
  return null;
}

/// 这一轮结束后，对话已经占用的 token：输入加上刚生成的输出。
int occupiedTokens(AiUsage usage) => usage.resolvedTotal!;

/// 输入里没命中缓存的部分。接口把输入拆成命中和未命中两段。
int? cacheMissTokens(AiUsage usage) {
  final input = usage.inputTokens;
  final hit = usage.cachedInputTokens;
  if (input == null || hit == null) return null;
  final miss = input - hit;
  return miss < 0 ? 0 : miss;
}

String formatTokenCount(int value) {
  final negative = value < 0;
  final digits = (negative ? -value : value).toString();
  final buffer = StringBuffer();
  if (negative) buffer.write('-');
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) buffer.write(',');
    buffer.write(digits[i]);
  }
  return buffer.toString();
}

/// 占用占窗口的百分比。不足 1% 时保留两位，避免显示成 0%。
String formatContextShare(int used, int limit) {
  if (limit <= 0) return '0%';
  final ratio = used / limit * 100;
  if (ratio >= 10) return '${ratio.round()}%';
  if (ratio >= 1) return '${ratio.toStringAsFixed(1)}%';
  if (ratio > 0) return '${ratio.toStringAsFixed(2)}%';
  return '0%';
}
