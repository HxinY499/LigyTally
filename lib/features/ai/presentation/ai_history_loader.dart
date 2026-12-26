import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';

/// 放在懒列表的旧消息一端，用最早一轮的 ID 作 key。进入预取区后
/// 拉取一次，成功后由下一页的新 key 接替，失败时等用户重试。
class AiHistoryLoader extends StatefulWidget {
  const AiHistoryLoader({required super.key, required this.load});

  final Future<void> Function() load;

  @override
  State<AiHistoryLoader> createState() => _AiHistoryLoaderState();
}

class _AiHistoryLoaderState extends State<AiHistoryLoader> {
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load();
    });
  }

  Future<void> _load() async {
    if (_failed) setState(() => _failed = false);
    try {
      await widget.load();
    } on Object {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 48,
    child: Center(
      child: _failed
          ? TextButton(onPressed: _load, child: const Text('加载失败，点此重试'))
          : SizedBox.square(
              dimension: 16,
              child: CircularProgressIndicator(
                color: context.colors.muted,
                strokeWidth: 1.8,
                semanticsLabel: '正在加载更早的消息',
              ),
            ),
    ),
  );
}
