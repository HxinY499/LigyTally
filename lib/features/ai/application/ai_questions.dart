import 'dart:async';

import 'package:flutter_ai_tools/flutter_ai_tools.dart';

const askUserQuestion = 'ask_user_question';

final questionTool = ToolSpec(
  name: askUserQuestion,
  description:
      '需要用户补充关键信息时单独调用。一次提出 1～5 个相关问题，'
      '每题可给 2～6 个简短选项，允许多选时设 multiSelect。'
      '纯填写题省略 options。界面自动支持自填和取消，不要添加“其他”选项。'
      '等待答案再行动，不要同时调用其他工具。不能替代写入确认。',
  parametersSchema: const {
    'type': 'object',
    'properties': {
      'desc': {'type': 'string', 'maxLength': 40},
      'questions': {
        'type': 'array',
        'minItems': 1,
        'maxItems': 5,
        'items': {
          'type': 'object',
          'properties': {
            'question': {'type': 'string', 'minLength': 1, 'maxLength': 160},
            'options': {
              'type': 'array',
              'minItems': 2,
              'maxItems': 6,
              'items': {'type': 'string', 'minLength': 1, 'maxLength': 60},
            },
            'multiSelect': {'type': 'boolean'},
          },
          'required': ['question'],
          'additionalProperties': false,
        },
      },
    },
    'required': ['desc', 'questions'],
    'additionalProperties': false,
  },
  // 等待用户操作由会话处理，随当前工具调用一起取消。
  execute: null,
);

class AiQuestionSpec {
  const AiQuestionSpec(this.text, this.options, this.multiSelect);
  final String text;
  final List<String> options;
  final bool multiSelect;

  static List<AiQuestionSpec> parse(Object? raw) {
    if (raw is! List || raw.isEmpty || raw.length > 5) {
      throw const FormatException('请一次提出 1～5 个问题');
    }
    final questions = <AiQuestionSpec>[];
    for (final item in raw) {
      if (item is! Map || item['question'] is! String) {
        throw const FormatException('缺少问题');
      }
      final text = (item['question'] as String).trim();
      if (text.isEmpty ||
          text.length > 160 ||
          questions.any((q) => q.text == text)) {
        throw const FormatException('问题为空、重复或过长');
      }
      final values = item['options'];
      if (values != null &&
          (values is! List || values.length < 2 || values.length > 6)) {
        throw const FormatException('选择题需 2～6 个选项');
      }
      final options = <String>[];
      if (values is List) {
        for (final label in values) {
          if (label is! String ||
              label.trim().isEmpty ||
              label.length > 60 ||
              options.contains(label.trim())) {
            throw const FormatException('选项为空、重复或过长');
          }
          options.add(label.trim());
        }
      }
      questions.add(
        AiQuestionSpec(
          text,
          options,
          options.isNotEmpty && item['multiSelect'] == true,
        ),
      );
    }
    return questions;
  }
}

class AiQuestionRequest {
  AiQuestionRequest(this.questions);
  final List<AiQuestionSpec> questions;
  final _response = Completer<List<List<String>>?>();
  Future<List<List<String>>?> get response => _response.future;

  void cancel() {
    if (!_response.isCompleted) _response.complete(null);
  }

  void submit(List<List<String>> answers) {
    if (_response.isCompleted || answers.length != questions.length) return;
    for (final (index, answer) in answers.indexed) {
      if (answer.isEmpty ||
          answer.any((s) => s.trim().isEmpty) ||
          (!questions[index].multiSelect && answer.length > 1)) {
        return;
      }
    }
    _response.complete(answers);
  }
}
