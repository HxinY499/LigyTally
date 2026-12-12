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

/// 能首尾相接画进同一根进度条的一段。
///
/// 各段不重叠：缓存命中、缓存未命中拆的是输入，推理从输出里划出来。
class ContextUsagePart {
  const ContextUsagePart(this.label, this.tokens);

  final String label;
  final int tokens;
}

/// 这一轮用量里，能叠到同一根条上的分段。token 为 0 的段不出现。
List<ContextUsagePart> contextUsageParts(AiUsage usage) {
  final parts = <ContextUsagePart>[];
  final input = usage.inputTokens;
  final cached = usage.cachedInputTokens;
  if (input != null && input > 0) {
    if (cached != null) {
      final hit = cached.clamp(0, input);
      final miss = input - hit;
      if (hit > 0) parts.add(ContextUsagePart('缓存命中', hit));
      if (miss > 0) parts.add(ContextUsagePart('缓存未命中', miss));
    } else {
      parts.add(ContextUsagePart('输入', input));
    }
  } else if (cached != null && cached > 0) {
    parts.add(ContextUsagePart('缓存命中', cached));
  }

  final output = usage.outputTokens;
  if (output != null && output > 0) {
    final reasoning = usage.reasoningTokens;
    if (reasoning != null && reasoning > 0) {
      final thought = reasoning.clamp(0, output);
      final answer = output - thought;
      if (thought > 0) parts.add(ContextUsagePart('推理', thought));
      if (answer > 0) parts.add(ContextUsagePart('输出', answer));
    } else {
      parts.add(ContextUsagePart('输出', output));
    }
  }

  if (parts.isEmpty) {
    final total = usage.resolvedTotal;
    if (total != null && total > 0) parts.add(ContextUsagePart('已用', total));
  }
  return parts;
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
