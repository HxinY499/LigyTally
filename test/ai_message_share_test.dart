import 'dart:typed_data';

import 'package:flutter_ai_client/flutter_ai_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ligy_tally/features/ai/application/ai_message_share.dart';
import 'package:ligy_tally/features/ai/application/ai_turn_format.dart';

void main() {
  test('分享文本去掉账单和图表标记，留下前后正文', () {
    const raw =
        '这个月餐饮花得最多。\n'
        '<chart>{"type":"category","from":"2026-11-01","to":"2026-11-30"}</chart>\n'
        '最大的一笔是：\n'
        '<bills>["tx-1"]</bills>';
    expect(plainAnswerText(raw), '这个月餐饮花得最多。\n\n最大的一笔是：');
    expect(answerIsShareable(raw), isTrue);
    expect(answerHasChart(raw), isTrue);
  });

  test('只剩标记时没有可分享的文本，图表仍然可以画成图片', () {
    const raw =
        '<chart>{"type":"trend","from":"2026-11-01","to":"2026-11-30"}</chart>';
    expect(plainAnswerText(raw), isNull);
    expect(answerIsShareable(raw), isTrue);
    expect(answerHasChart(raw), isTrue);
  });

  test('半截标记不进分享文本', () {
    expect(plainAnswerText('看看构成：\n<cha'), '看看构成：');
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
}
