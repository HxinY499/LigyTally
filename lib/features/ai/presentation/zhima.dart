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
}
