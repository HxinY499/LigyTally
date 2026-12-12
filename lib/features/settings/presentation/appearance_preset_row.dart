import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/appearance/appearance.dart';
import '../../../core/theme/app_motion.dart';
import '../../../core/theme/app_radius.dart';
import '../../../core/theme/app_theme.dart';

/// 一排可横滑的风格预设卡。
///
/// ## 每张卡上画的是那套风格自己的颜色
///
/// 卡片里那块小样张用的是**预设自己解析出来的色板**，而不是当前生效的色板——
/// 浅色主题下也能看到「墨夜」是深的。这靠 [AppColors.resolve] 是个纯函数：
/// 给它一个亮度和一套配置就能算出色板，不需要真的把主题换过去。
///
/// 小样张同时表现三件事：页底色、主题色、圆角档位。密度和动效画不出来。
class AppearancePresetRow extends StatelessWidget {
  const AppearancePresetRow({
    super.key,
    required this.config,
    required this.onPick,
  });

  final AppearanceConfig config;
  final ValueChanged<AppearancePreset> onPick;

  /// 卡片宽度。96 是「三张半露出第四张」的宽度，在 6 英寸屏上刚好提示
  /// 「右边还有」，不需要额外的箭头或小圆点。
  static const _cardWidth = 96.0;

  @override
  Widget build(BuildContext context) {
    final matched = matchedPreset(config);
    // 「跟随系统」的预设要按当前平台亮度画样张，否则浅色手机上
    // 「素白」会画成一张深色卡。
    final platform = context.colors.brightness;
    return SizedBox(
      height: 100 + MediaQuery.textScalerOf(context).scale(12.5) * 1.2,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        // 卡片本身没有左右外边距，靠这里统一给：ListView 的第一 / 最后一张
        // 才能和页面 gutter 对齐，中间的间距也只有一处定义。
        padding: EdgeInsets.zero,
        itemCount: kAppearancePresets.length,
        separatorBuilder: (context, index) => const SizedBox(width: 10),
        itemBuilder: (context, index) {
          final preset = kAppearancePresets[index];
          return _PresetCard(
            width: _cardWidth,
            preset: preset,
            config: config,
            platform: platform,
            selected: preset == matched,
            onTap: () {
              HapticFeedback.selectionClick();
              onPick(preset);
            },
          );
        },
      ),
    );
  }
}

class _PresetCard extends StatelessWidget {
  const _PresetCard({
    required this.width,
    required this.preset,
    required this.config,
    required this.platform,
    required this.selected,
    required this.onTap,
  });

  final double width;
  final AppearancePreset preset;
  final AppearanceConfig config;
  final Brightness platform;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    // 这套预设自己的色板与圆角，与当前生效的主题无关。
    final brightness = preset.brightnessFor(platform);
    final swatch = AppColors.resolve(brightness, preset.applyTo(config));
    final radius = AppRadius(scale: preset.corner.scale);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        width: width,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: AnimatedContainer(
                duration: context.motion(const Duration(milliseconds: 180)),
                curve: Curves.easeOutCubic,
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: swatch.canvasBase,
                  borderRadius: context.radii.cardAll,
                  // 选中态用主色粗描边。不做「打勾角标」：卡片只有 96 宽，
                  // 角标会压在样张上，反而看不清这套风格长什么样。
                  border: Border.all(
                    color: selected ? colors.action : colors.line,
                    width: selected ? 1.8 : 1,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: _Swatch(colors: swatch, radius: radius, preset: preset),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              preset.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                color: selected ? colors.action : colors.muted,
                height: 1.2,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 卡内小样张：摘要、收支明细、底栏。
///
/// 只画这三块，是因为它们对应用户在这一排里唯一想比较的三件事：
/// 底色深浅、主色是什么、圆角有多圆。
class _Swatch extends StatelessWidget {
  const _Swatch({
    required this.colors,
    required this.radius,
    required this.preset,
  });

  final AppColors colors;
  final AppRadius radius;
  final AppearancePreset preset;

  @override
  Widget build(BuildContext context) {
    final hero = colors.hero;
    final floating = preset.navBarStyle == NavBarStyle.floating;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          flex: 3,
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: hero.gradient,
              color: hero.color,
              border: Border.fromBorderSide(hero.side),
              borderRadius: BorderRadius.circular(radius.card / 4),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _line(18, 2, hero.foregroundSoft),
                  const SizedBox(height: 4),
                  _line(34, 5, hero.foreground),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 5),
        Expanded(child: _placeholderRow(colors.expense)),
        const SizedBox(height: 3),
        Expanded(child: _placeholderRow(colors.income)),
        const SizedBox(height: 5),
        // 底栏形态：贴底档是一条贴边的横杠，悬浮档是一颗内缩的胶囊。
        // 这是这一排里唯一能顺手表现出来的第四个差别。
        Container(
          height: 7,
          margin: floating
              ? const EdgeInsets.symmetric(horizontal: 6)
              : EdgeInsets.zero,
          decoration: BoxDecoration(
            color: colors.surface,
            border: Border.all(color: colors.lineSoft),
            borderRadius: floating
                ? BorderRadius.circular(3.5)
                : BorderRadius.zero,
          ),
        ),
      ],
    );
  }

  Widget _line(double width, double height, Color color) => Container(
    width: width,
    height: height,
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(radius.block / 4),
    ),
  );

  Widget _placeholderRow(Color sign) => Row(
    children: [
      const SizedBox(width: 2),
      _line(8, 8, colors.line),
      const SizedBox(width: 4),
      _line(22, 3, colors.faint),
      const Spacer(),
      _line(14, 3, sign),
      const SizedBox(width: 2),
    ],
  );
}
