import 'package:flutter_test/flutter_test.dart';
import 'package:ligy_tally/features/ai/application/ai_memory.dart';
import 'package:ligy_tally/features/ai/application/ai_system_prompt.dart';
import 'package:ligy_tally/features/ai/application/ai_turn_format.dart';

void main() {
  final prompt = AiSystemPrompt(
    categories: const [],
    statsExcludedIds: const {},
    memory: const AiMemory(
      lines: [MemoryLine(id: 'm1', text: '咖啡通常算餐饮')],
      nextId: 2,
    ),
  );

  String render(DateTime time) => prompt.forTurn(
    localTime: time,
    acceptsImages: true,
    sharedReceipt: false,
  );

  test('同一会话跨日后更新本地日期和星期，保留芝麻的人设和记忆', () {
    final before = render(DateTime(2026, 12, 31, 23, 59));
    final after = render(DateTime(2027, 1, 1, 0, 1));
    expect(before, contains('2026-12-31 周四 23:59'));
    expect(after, contains('2027-01-01 周五 00:01'));
    expect(after, isNot(contains('2026-12-31')));
    for (final text in [before, after]) {
      expect(text, contains('「芝麻」'));
      expect(text, contains('「里格账」'));
      expect(text, contains('一只小狸花猫'));
      expect(text, contains('m1 | 咖啡通常算餐饮'));
    }
  });

  test('提示词中的卡片示例可以被对话页直接解析', () {
    final blocks = splitAnswerBlocks(render(DateTime(2026, 12, 24)));
    expect(blocks.whereType<AiAnswerBillsBlock>().single.ids, ['id1', 'id2']);
    expect(
      blocks.whereType<AiAnswerChartBlock>().map((block) => block.spec.type),
      [AiChartType.trend, AiChartType.category, AiChartType.delta],
    );
  });
}
