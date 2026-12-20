import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_ai_client/flutter_ai_client.dart';

import '../../../core/branding/app_brand.dart';
import '../../../core/theme/app_text.dart';
import '../../../core/theme/app_theme.dart';

const _directory = 'assets/branding/zhima';

/// 新会话只有插画和一行问候。各姿势共用同一尺寸，按原比例贴底。
class ZhimaHeading extends StatelessWidget {
  const ZhimaHeading._(this._image, this.title);

  const ZhimaHeading.setup() : this._('day', '先配置 API Key');

  factory ZhimaHeading.forHour(int hour) => switch (hour) {
    >= 6 && < 10 => const ZhimaHeading._('morning', '早上好'),
    >= 10 && < 12 => const ZhimaHeading._('day', '上午好'),
    >= 12 && < 14 => const ZhimaHeading._('day', '中午好'),
    >= 14 && < 18 => const ZhimaHeading._('reading', '下午好'),
    >= 18 && < 22 => const ZhimaHeading._('resting', '晚上好'),
    _ => const ZhimaHeading._('night', '晚上好'),
  };

  final String _image;
  final String title;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Image.asset(
          '$_directory/$_image.png',
          width: 88,
          height: 88,
          fit: BoxFit.contain,
          alignment: Alignment.bottomCenter,
          semanticLabel: kAiAssistantName,
        ),
        const SizedBox(height: 14),
        Text(
          title,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 22,
            height: 1.3,
            letterSpacing: AppText.tracking(22),
            fontWeight: FontWeight.w600,
            color: context.colors.ink,
          ),
        ),
      ],
    );
  }
}

enum ZhimaAvatar {
  listening,
  thinking,
  saved;

  /// 只看本轮的工具结果，不能从模型回复中的“记好了”推断已落账。
  static ZhimaAvatar forTurn(List<AiMessage> turn, {required bool working}) {
    if (working) return thinking;
    for (final message in turn) {
      if (message.role != AiRole.tool) continue;
      for (final part in message.parts.whereType<ToolResultPart>()) {
        if (part.isError) continue;
        final result = part.result;
        if (result is! Map || result['ok'] != true) continue;
        if (result['savedCount'] case num count when count > 0) return saved;
        if (result['updatedCount'] case num count when count > 0) return saved;
        if (result['transactionId'] is String && result['changed'] != false) {
          return saved;
        }
      }
    }
    return listening;
  }

  String get asset => '$_directory/$name.png';

  /// 入口挂载时用。调用方要跨重建保留同一张时，自己记下返回值。
  static ZhimaAvatar random() {
    final values = ZhimaAvatar.values;
    return values[math.Random().nextInt(values.length)];
  }
}

/// 各处 AI 入口共用的小猫头。
///
/// 挂载时从 [ZhimaAvatar.values] 里随机一张，同一次挂载中的重绘沿用这一张。
/// 传入 [avatar] 时固定展示，父组件若改了这个参数就跟着换。
class ZhimaEntryIcon extends StatefulWidget {
  const ZhimaEntryIcon({
    super.key,
    this.avatar,
    this.size = headerSize,
    this.semanticLabel,
  });

  final ZhimaAvatar? avatar;

  /// 正方形边长。页头入口用 [headerSize]，标题和徽章用 [inlineSize]。
  final double size;

  /// 页头入口边长。
  ///
  /// 尖耳朵和四周留白让同样边长的图比旁边 22 的线标显得小。
  /// 28 落在 40 的热区中央。
  static const double headerSize = 28;

  /// 标题行和选项徽章的边长，与对话里的头像一致。
  static const double inlineSize = 24;

  final String? semanticLabel;

  @override
  State<ZhimaEntryIcon> createState() => _ZhimaEntryIconState();
}

class _ZhimaEntryIconState extends State<ZhimaEntryIcon> {
  late ZhimaAvatar _avatar;

  @override
  void initState() {
    super.initState();
    _avatar = widget.avatar ?? ZhimaAvatar.random();
  }

  @override
  void didUpdateWidget(ZhimaEntryIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    final avatar = widget.avatar;
    if (avatar != null) _avatar = avatar;
  }

  @override
  Widget build(BuildContext context) {
    final label = widget.semanticLabel;
    return Image.asset(
      _avatar.asset,
      width: widget.size,
      height: widget.size,
      fit: BoxFit.contain,
      gaplessPlayback: true,
      semanticLabel: label,
      excludeFromSemantics: label == null,
    );
  }
}
