import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/theme/app_text.dart';
import '../../core/theme/hero_skin.dart';
import '../../core/utils/ledger_date.dart';
import 'animated_money.dart';

/// 摘要卡内的金额：`-` `¥` `1,234.56` 三段，中间那段字号小一档。
///
/// ## 为什么货币符号要单独一段
///
/// 这张卡上原本是「标签后面跟一个 `(元)`，数字本身不带符号」。那样做的代价是
/// 单位跑到了离数字最远的地方（标签行的末尾），而括号又把标签切成两截。
///
/// 现在把 `¥` 放回数字前面，但**字号压到 0.55 倍、颜色降到 [HeroSkin.foregroundSoft]**：
/// 单位回到它该在的位置，同时不和数字抢视觉重量——一屏里最该被读到的是
/// 「2428」这四位数，不是那个所有金额都一样的货币符号。
///
/// 符号（`-` / `+`）留在货币符号**之前**，和货币符号等高：`¥-1,234` 是错的，
/// 负号修饰的是整个金额，不是货币单位。
///
/// 数字那一段交给 [AnimatedMoneyText] 逐位翻到新值。这也是这里从
/// [Text.rich] 换成分段的原因——富文本能自动按基线对齐不同字号，但它没法让
/// 单个字符各自动画。基线对齐改由 [AnimatedMoneyText] 里的 Row 显式处理。
class HeroMoney extends StatelessWidget {
  const HeroMoney({
    super.key,
    required this.cents,
    required this.grouped,
    required this.size,
    required this.hero,
    required this.weight,
    this.signed = false,
  });

  final int cents;
  final bool grouped;
  final double size;
  final HeroSkin hero;
  final FontWeight weight;

  /// true 时正数也带 `+`（净收支要区分方向）。
  final bool signed;

  /// 货币符号相对主数字的字号比例。
  static const _currencyScale = 0.55;

  /// 货币符号的字号下限。
  ///
  /// 纯按比例缩会让次级数字上的 `¥` 掉到 11px（20 × 0.55），比它旁边的标签
  /// 还小——那时它已经不是「退到后面的单位」，而是一个认不出来的小疙瘩。
  /// 压小货币符号的收益只在大数字上成立，小数字本来就不存在「符号抢戏」。
  static const _currencyMinSize = 13.0;

  double get _currencySize =>
      math.max(size * _currencyScale, math.min(size, _currencyMinSize));

  @override
  Widget build(BuildContext context) {
    final base = AppText.money(
      size,
      color: hero.foreground,
      weight: weight,
      height: 1.1,
    );
    final digits = formatMoneyDigits(cents, grouped: grouped);
    final decimal = digits.indexOf('.');
    return AnimatedMoneyText(
      segments: [
        // 正负号不逐位翻：它不是一个「位」，翻转反而会让人以为数值在变。
        MoneySegment(
          _sign,
          style: AppText.money(
            _currencySize,
            color: hero.foregroundSoft,
            weight: FontWeight.w500,
            height: 1.1,
          ),
        ),
        MoneySegment(
          '¥',
          style: AppText.money(
            _currencySize,
            color: hero.foregroundSoft,
            weight: FontWeight.w500,
            height: 1.1,
          ).copyWith(letterSpacing: size * 0.06),
        ),
        if (size == AppText.moneyXl) ...[
          MoneySegment(
            digits.substring(0, decimal),
            style: base,
            animate: true,
          ),
          MoneySegment(
            digits.substring(decimal),
            style: AppText.money(
              AppText.moneyLg,
              color: hero.foreground,
              weight: FontWeight.w600,
              height: 1.1,
            ),
            animate: true,
          ),
        ] else
          MoneySegment(digits, style: base, animate: true),
      ],
    );
  }

  String get _sign => cents < 0 ? '-' : (signed && cents > 0 ? '+' : '');
}
