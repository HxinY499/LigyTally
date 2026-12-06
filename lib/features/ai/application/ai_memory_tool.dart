import 'package:flutter_ai_tools/flutter_ai_tools.dart';

import '../data/ai_memory_store.dart';
import 'ai_memory.dart';

/// 主对话择时调用。说明放在 description，不写进会变动的系统提示词。
ToolSpec memoryUpdateTool(AiMemoryStore store) {
  return ToolSpec(
    name: 'update_memory',
    description:
        '更新跨会话长期记忆。只在用户说出以后仍然有效的习惯或偏好，'
        '或纠正、否定已有记忆时调用。'
        '一次性要求不要调用，例如「这次」「今天」「刚才」「先查一下」。'
        '不要从单笔账单推测喜好。不要写入金额、日期、账单 id。'
        'ops 只提交要改的行：add 新增一句；replace 用 id 覆盖已有行；delete 删除一行。'
        '同一件事用 replace，不要再 add。没出现在 ops 里的行保持原样。'
        '每次调用都必须带 desc：给用户看的一句简短中文，不要写工具名。',
    parametersSchema: const {
      'type': 'object',
      'properties': {
        'ops': {
          'type': 'array',
          'minItems': 1,
          'maxItems': 8,
          'items': {
            'type': 'object',
            'properties': {
              'op': {
                'type': 'string',
                'enum': ['add', 'replace', 'delete'],
              },
              'id': {
                'type': 'string',
                'description': 'replace 和 delete 的行 id，例如 m1',
              },
              'text': {
                'type': 'string',
                'description': 'add 和 replace 的一句话，不要写金额、日期或账单 id',
              },
            },
            'required': ['op'],
            'additionalProperties': false,
          },
        },
        'desc': {
          'type': 'string',
          'maxLength': 40,
          'description': '给用户看的一句话，说明这次在记什么。简短中文，不要写工具名。',
        },
      },
      'required': ['ops', 'desc'],
      'additionalProperties': false,
    },
    execute: (args) async {
      try {
        final memory = await store.apply(parseMemoryOps(args['ops']));
        return memory.toToolResult();
      } on MemoryUpdateException catch (error) {
        final current = await store.read();
        return {'ok': false, 'error': error.message, ...current.toToolResult()};
      }
    },
  );
}
