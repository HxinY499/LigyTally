import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/theme/app_density.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/ledger_date.dart';
import '../../ledger/application/providers.dart';
import '../../ai/presentation/zhima.dart';

/// 设置页顶部的记账习惯块：已连续记账 / 总记账天数 / 记账总笔数。
///
/// 它不是设置项：没有图标、不可点击、没有 chevron，也不配分组标题——
/// 但外壳与设置分组卡共用白底和圆角，靠「一行三列、上小字标签下数字」
/// 的版式和下面的设置项拉开区别。口径全部历史累计，不跟随统计页区间。
class LedgerHabitCard extends ConsumerWidget {
  const LedgerHabitCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final density = context.density;
    final database = ref.watch(databaseProvider);
    return Material(
      color: colors.surface,
      shape: context.radii.cardShape(),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: 16,
          vertical: density.space(17),
        ),
        child: StreamBuilder<LedgerHabit>(
          stream: database.watchLedgerHabit(),
          builder: (context, snapshot) {
            final habit = snapshot.data;
            final streak = habit?.streakDays ?? 0;
            final milestone =
                habit?.entryCount == 1 || {7, 30, 100, 365}.contains(streak);
            final divider = SizedBox(
              height: 26,
              child: VerticalDivider(
                width: 1,
                thickness: .6,
                color: colors.lineSoft,
              ),
            );
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    _HabitCell(
                      label: '已连续记账',
                      value: habit?.streakDays,
                      unit: '天',
                    ),
                    divider,
                    _HabitCell(
                      label: '总记账天数',
                      value: habit?.activeDayCount,
                      unit: '天',
                    ),
                    divider,
                    _HabitCell(
                      label: '记账总笔数',
                      value: habit?.entryCount,
                      unit: '笔',
                    ),
                  ],
                ),
                if (milestone) ...[
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Image.asset(
                        ZhimaAvatar.saved.asset,
                        width: 30,
                        height: 30,
                        excludeFromSemantics: true,
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          habit?.entryCount == 1
                              ? '第一笔账，记好啦'
                              : '连续记账 $streak 天啦',
                          style: TextStyle(
                            color: colors.action,
                            fontWeight: FontWeight.w600,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

class _HabitCell extends StatelessWidget {
  const _HabitCell({
    required this.label,
    required this.value,
    required this.unit,
  });

  final String label;

  /// null 表示首帧还没读到，用占位符顶住，数字就位时不跳版。
  final int? value;
  final String unit;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Expanded(
      child: Column(
        children: [
          Text(
            label,
            style: TextStyle(fontSize: 12, color: colors.muted, height: 1.3),
          ),
          const SizedBox(height: 3),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: value == null ? '—' : formatCount(value!),
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                      color: value == null ? colors.inactive : colors.ink,
                      height: 1.2,
                    ),
                  ),
                  if (value != null)
                    TextSpan(
                      text: ' $unit',
                      style: TextStyle(fontSize: 12, color: colors.muted),
                    ),
                ],
              ),
              maxLines: 1,
            ),
          ),
        ],
      ),
    );
  }
}
