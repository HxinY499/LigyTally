import 'dart:typed_data';

import 'package:flutter_ai_client/flutter_ai_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ligy_tally/features/ai/application/ai_message_share.dart';
import 'package:ligy_tally/features/ai/application/ai_turn_format.dart';
import 'package:ligy_tally/features/ai/presentation/ai_share_cards.dart';

void main() {
  test('选择列表中的摘要隐藏标记，另列账单和图表类型', () {
    const raw =
        '这个月餐饮花得最多。\n'
        '<chart>{"type":"category","from":"2026-11-01","to":"2026-11-30"}</chart>\n'
        '最大的一笔是：\n'
        '<bills>["tx-1"]</bills>';
    expect(plainAnswerText(raw), '这个月餐饮花得最多。\n\n最大的一笔是：');
    expect(answerIsShareable(raw), isTrue);
    const message = AiShareMessage(id: 'a', answer: raw);
    expect(message.attachments, '账单 · 图表');
  });

  test('只剩标记时没有可分享的文本，图表仍然可以画成图片', () {
    const raw =
        '<chart>{"type":"trend","from":"2026-11-01","to":"2026-11-30"}</chart>';
    expect(plainAnswerText(raw), isNull);
    expect(answerIsShareable(raw), isTrue);
    const message = AiShareMessage(id: 'a', answer: raw);
    expect(message.attachments, '图表');
  });

  test('半截标记不进分享文本', () {
    expect(plainAnswerText('看看构成：\n<cha'), '看看构成：');
    expect(plainAnswerText('地铁 **6 元**。'), '地铁 6 元。');
    expect(plainAnswerText('   '), isNull);
    expect(answerIsShareable('   '), isFalse);
  });

  test('用户消息分享文字和图片，空消息不能分享', () {
    final textOnly = AiMessage.text(
      id: 'u1',
      role: AiRole.user,
      text: ' 这个月呢 ',
    );
    expect(userShareText(textOnly), '这个月呢');
    expect(messageImageBytes(textOnly), isEmpty);
    expect(userMessageIsShareable(textOnly), isTrue);

    final bytes = Uint8List.fromList([1, 2, 3]);
    final withImage = AiMessage(
      id: 'u2',
      role: AiRole.user,
      parts: [
        TextPart('看这张小票'),
        FilePart(mediaType: 'image/jpeg', bytes: bytes, name: 'a.jpg'),
        FilePart(mediaType: 'application/pdf', bytes: Uint8List.fromList([9])),
      ],
    );
    expect(userShareText(withImage), '看这张小票');
    expect(messageImageBytes(withImage), [bytes]);

    final empty = AiMessage(id: 'u3', role: AiRole.user, parts: const []);
    expect(userMessageIsShareable(empty), isFalse);
  });
  test('按轮次组织可选消息，跳过系统数据、过程和未完成的回答', () {
    final items = shareMessages([
      AiMessage.text(id: 'system', role: AiRole.system, text: '系统指令'),
      const AiMessage(
        id: 'u',
        role: AiRole.user,
        parts: [
          TextPart('帮我记一下'),
          DataPart(dataType: 'ledger-lookup', data: {'id': 'private'}),
        ],
      ),
      const AiMessage(
        id: 'a',
        role: AiRole.assistant,
        parts: [
          ReasoningPart('不可分享'),
          TextPart('过渡说明'),
          ToolCallPart(
            toolCallId: 'call',
            toolName: 'save_transaction',
            state: ToolCallState.outputAvailable,
          ),
        ],
      ),
      const AiMessage(
        id: 'tool',
        role: AiRole.tool,
        parts: [
          ToolResultPart(
            toolCallId: 'call',
            result: {'ok': true, 'transactionId': 'private'},
          ),
        ],
      ),
      AiMessage.text(id: 'tail', role: AiRole.assistant, text: '好的。'),
      AiMessage.text(id: 'u2', role: AiRole.user, text: '还有一笔'),
      AiMessage.text(id: 'busy', role: AiRole.assistant, text: '尚未完成'),
    ], busy: true);
    expect(items.map((m) => m.id), ['u', 'a', 'u2']);
    expect(items.map((m) => m.user != null), [true, false, true]);
    expect(items.first.user!.parts.single, isA<TextPart>());
    expect(items[1].summary, '好的。 已记入 1 笔');
    expect(items[1].saved, isTrue);
  });

  test('分享文本只拼接实际选中的消息，并保持原来的时间顺序', () {
    final user = AiShareMessage(
      id: 'u',
      user: AiMessage.text(id: 'u', role: AiRole.user, text: '午饭记一下'),
    );
    const reply = AiShareMessage(id: 'a', answer: '已记好午饭。');
    const later = AiShareMessage(id: 'a2', answer: '晚上还有一笔。');

    expect(shareTranscriptText([reply], const {}), '芝麻\n已记好午饭。');
    expect(shareTranscriptText([user], const {}), '我\n午饭记一下');
    expect(
      shareTranscriptText([user, reply, later], const {}),
      '我\n午饭记一下\n\n芝麻\n已记好午饭。\n\n芝麻\n晚上还有一笔。',
    );
    expect(
      shareTranscriptText([reply, later], const {}),
      '芝麻\n已记好午饭。\n\n芝麻\n晚上还有一笔。',
    );
  });
}
