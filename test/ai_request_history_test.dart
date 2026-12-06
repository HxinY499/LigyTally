import 'dart:typed_data';

import 'package:flutter_ai_client/flutter_ai_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ligy_tally/features/ai/application/ai_chat_session.dart';

void main() {
  test('请求带上全部历史，工具调用和图片都留在原位', () {
    final image = AiMessage(
      id: 'u-image',
      role: AiRole.user,
      parts: [
        const TextPart('看这张小票'),
        FilePart(mediaType: 'image/jpeg', bytes: Uint8List.fromList([1, 2, 3])),
      ],
    );
    final toolCall = AiMessage(
      id: 'a-tool',
      role: AiRole.assistant,
      parts: [
        const ToolCallPart(
          toolCallId: 'call-1',
          toolName: 'get_cashflow_summary',
          args: {'from': '2026-11-01', 'to': '2026-11-30'},
        ),
      ],
    );
    final toolResult = AiMessage(
      id: 't-1',
      role: AiRole.tool,
      parts: [
        const ToolResultPart(toolCallId: 'call-1', result: {'ok': true}),
      ],
    );
    final older = [
      for (var i = 0; i < 8; i++)
        AiMessage.text(id: 'm$i', role: AiRole.user, text: '更早的问题 $i'),
    ];
    final history = [
      AiMessage.text(id: 'old-system', role: AiRole.system, text: '旧提示词'),
      image,
      toolCall,
      toolResult,
      ...older,
      AiMessage.text(id: 'u-now', role: AiRole.user, text: '这个月呢'),
    ];

    final sent = messagesForRequest(history, systemPrompt: '固定提示词');

    expect(sent.first.role, AiRole.system);
    expect(sent.first.text, '固定提示词');
    expect(
      sent.where((message) => message.role == AiRole.system),
      hasLength(1),
    );
    expect(sent.skip(1).map((message) => message.id).toList(), [
      image.id,
      toolCall.id,
      toolResult.id,
      for (final message in older) message.id,
      'u-now',
    ]);
    expect(sent[1].parts.whereType<FilePart>(), isNotEmpty);
    expect(sent[2].parts.whereType<ToolCallPart>(), isNotEmpty);
    expect(sent[3].parts.whereType<ToolResultPart>(), isNotEmpty);
  });
}
