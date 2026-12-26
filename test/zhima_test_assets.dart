import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ligy_tally/features/ai/presentation/zhima.dart';

/// 聊天与分享只展示这三种状态，入口的随机表情不参与预加载。
const chatAvatars = [
  ZhimaAvatar.listening,
  ZhimaAvatar.thinking,
  ZhimaAvatar.saved,
];

Future<void> precacheChatAvatars(
  WidgetTester tester,
  BuildContext context,
) async {
  await tester.runAsync(() async {
    // 资源清单和解码请求都可能卡在上一用例已停止的模拟时钟里。
    DefaultAssetBundle.of(context).clear();
    final config = createLocalImageConfiguration(context);
    for (final avatar in chatAvatars) {
      final image = AssetImage(avatar.asset);
      await image.evict(configuration: config);
      if (!context.mounted) return;
      await precacheImage(image, context);
    }
  });
}
