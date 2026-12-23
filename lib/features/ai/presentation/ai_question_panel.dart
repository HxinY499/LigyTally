import 'package:flutter/material.dart';
import 'package:forui/forui.dart';

import '../../../core/theme/app_theme.dart';
import '../application/ai_questions.dart';

/// 在输入区逐题作答，返回上一题时保留选项和自填内容。
class AiQuestionPanel extends StatefulWidget {
  const AiQuestionPanel({super.key, required this.request});
  final AiQuestionRequest request;

  @override
  State<AiQuestionPanel> createState() => _AiQuestionPanelState();
}

class _AiQuestionPanelState extends State<AiQuestionPanel> {
  int _index = 0;
  List<AiQuestionSpec> get _items => widget.request.questions;
  late final _selected = _items.map((_) => <String>{}).toList();
  late final _custom = _items.map((_) => TextEditingController()).toList();

  @override
  void dispose() {
    for (final controller in _custom) {
      controller.dispose();
    }
    super.dispose();
  }

  List<String> _answer(int i) {
    final text = _custom[i].text.trim();
    return {..._selected[i], if (text.isNotEmpty) text}.toList();
  }

  void _move(int delta) {
    FocusScope.of(context).unfocus();
    setState(() => _index += delta);
  }

  void _next() {
    if (_answer(_index).isEmpty) return;
    if (_index + 1 < _items.length) {
      _move(1);
    } else {
      FocusScope.of(context).unfocus();
      widget.request.submit(List.generate(_items.length, _answer));
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final item = _items[_index];
    final choices = _selected[_index];
    final field = _custom[_index];
    final last = _index == _items.length - 1;
    final type = item.options.isEmpty
        ? '填写'
        : item.multiSelect
        ? '多选'
        : '单选';
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: context.radii.blockAll,
          border: Border.all(color: colors.lineSoft),
          boxShadow: colors.shadowCard,
        ),
        child: Material(
          type: MaterialType.transparency,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: SingleChildScrollView(
                  key: ValueKey(_index),
                  primary: false,
                  padding: const EdgeInsets.fromLTRB(14, 6, 14, 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Icon(
                            FLucideIcons.messageCircle,
                            size: 16,
                            color: colors.action,
                          ),
                          const SizedBox(width: 7),
                          Expanded(
                            child: Text(
                              _items.length == 1
                                  ? type
                                  : '${_index + 1} / ${_items.length}  ·  $type',
                              style: TextStyle(
                                fontSize: 13,
                                color: colors.muted,
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: '取消回答',
                            icon: Icon(
                              FLucideIcons.x,
                              size: 18,
                              color: colors.muted,
                            ),
                            onPressed: widget.request.cancel,
                          ),
                        ],
                      ),
                      Semantics(
                        liveRegion: true,
                        header: true,
                        child: Text(
                          item.text,
                          style: TextStyle(
                            fontSize: 17,
                            height: 1.4,
                            fontWeight: FontWeight.w600,
                            color: colors.ink,
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      for (final option in item.options)
                        _option(item, option, choices, field),
                      TextField(
                        key: ValueKey(field),
                        controller: field,
                        minLines: 1,
                        maxLines: 3,
                        maxLength: 500,
                        textInputAction: last
                            ? TextInputAction.send
                            : TextInputAction.next,
                        onChanged: (value) => setState(() {
                          if (!item.multiSelect && value.trim().isNotEmpty) {
                            choices.clear();
                          }
                        }),
                        onSubmitted: (_) => _next(),
                        style: TextStyle(fontSize: 15, color: colors.ink),
                        decoration: InputDecoration(
                          hintText: item.options.isEmpty
                              ? '输入你的回答'
                              : item.multiSelect
                              ? '补充其他答案'
                              : '或自己输入答案',
                          hintStyle: TextStyle(color: colors.muted),
                          filled: true,
                          fillColor: colors.fill,
                          counterText: '',
                          border: OutlineInputBorder(
                            borderRadius: context.radii.chipAll,
                            borderSide: BorderSide.none,
                          ),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 12,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 6, 14, 10),
                child: Row(
                  children: [
                    if (_index > 0)
                      TextButton(
                        onPressed: () => _move(-1),
                        child: const Text('上一题'),
                      ),
                    const Spacer(),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: colors.action,
                        foregroundColor: colors.onAction,
                      ),
                      onPressed: _answer(_index).isEmpty ? null : _next,
                      child: Text(last ? '提交回答' : '下一题'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _option(
    AiQuestionSpec item,
    String option,
    Set<String> choices,
    TextEditingController field,
  ) {
    final colors = context.colors;
    final active = choices.contains(option);
    final radius = context.radii.chipAll;
    return Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: Semantics(
        checked: active,
        inMutuallyExclusiveGroup: !item.multiSelect,
        child: InkWell(
          borderRadius: radius,
          onTap: () {
            FocusScope.of(context).unfocus();
            setState(() {
              if (!item.multiSelect) {
                choices.clear();
                field.clear();
              }
              if (active) {
                choices.remove(option);
              } else {
                choices.add(option);
              }
            });
          },
          child: Ink(
            decoration: BoxDecoration(
              borderRadius: radius,
              color: active ? colors.primarySoft : colors.surface,
              border: Border.all(color: active ? colors.action : colors.line),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    option,
                    style: TextStyle(
                      fontSize: 15,
                      color: active ? colors.action : colors.ink,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  item.multiSelect
                      ? (active
                            ? Icons.check_box_rounded
                            : Icons.check_box_outline_blank_rounded)
                      : (active
                            ? Icons.radio_button_checked
                            : Icons.radio_button_off),
                  size: 19,
                  color: active ? colors.action : colors.inactive,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
