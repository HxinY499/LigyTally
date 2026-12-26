import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';

import '../../../core/database/app_database.dart';
import '../../../core/appearance/appearance.dart';
import '../../../features/ledger/application/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../ai/application/ai_entry.dart';
import '../../ai/application/ai_insights.dart';
import '../../ai/presentation/ai_chat_screen.dart';
import '../../ai/presentation/zhima.dart';
import '../../../shared/widgets/app_widgets.dart';
import '../application/stats_exclusion.dart';
import 'stats_card.dart';
import 'stats_category.dart';
import 'stats_category_delta.dart';
import 'stats_charts.dart';
import 'stats_design.dart';
import 'stats_exclusion.dart';
import 'stats_overview.dart';
import 'stats_states.dart';
import 'statistics_window.dart';

/// 收支统计页。
///
/// 结构：页头（过滤在右上）→ 周期选择器 → 概览 Hero 卡 → 收支趋势 → 分类构成 → 周期对比。
/// 页面本身只做「组合 + 状态派发」，日期语义在 [StatisticsWindow]，
/// 样式令牌在 [StatsTokens]，图表在 stats_charts.dart，
/// 加载/空/异常态在 stats_states.dart。
///
/// 排除分类是整页同一套口径：概览、趋势、构成、环比、周期对比都吃同一份
/// 分类黑名单（一级或二级，收支两侧都能进）。首页的本月支出不读这份名单。
class StatisticsScreen extends ConsumerStatefulWidget {
  const StatisticsScreen({super.key});

  @override
  ConsumerState<StatisticsScreen> createState() => _StatisticsScreenState();
}

class _StatisticsScreenState extends ConsumerState<StatisticsScreen> {
  StatisticsWindow _window = StatisticsWindow.now();
  int _categoryKind = 0;
  int _trendKind = 0;

  /// 周期对比卡的口径：0 支出 / 1 收入 / 2 结余。
  ///
  /// 与 [_categoryKind] 分开而不是共用一个全局开关：分类构成与分类变化讲的是
  /// 同一批分类，联动是必要的；而周期对比换的是整张图的 Y 轴口径，
  /// 让它跟着上面两张卡走，会出现「只想看收入分类，最下面的柱子也跟着变」
  /// 这种没人要求的连带效果。结余只加在这张卡上：分类构成没法把净额画成饼。
  int _comparisonKind = 0;

  void _shift(int direction) {
    setState(() => _window = _window.shifted(direction));
  }

  /// 选周期。自定义模式需要先弹日期区间选择器，用户取消则不改变当前状态。
  Future<void> _selectPeriod(StatisticsPeriod value) async {
    if (value != StatisticsPeriod.custom) {
      setState(() => _window = _window.copyWith(period: value));
      return;
    }
    await _pickCustomRange();
  }

  Future<void> _pickCustomRange() async {
    final selected = await showAppDateRangePicker(
      context,
      initial: _window.range,
    );
    if (selected == null || !mounted) return;
    setState(() {
      _window = StatisticsWindow(
        period: StatisticsPeriod.custom,
        anchor: _window.anchor,
        customRange: selected,
      );
    });
  }

  /// 中间区间文案的点击：仅自定义模式可改区间。
  void _onRangeTap() {
    if (_window.period == StatisticsPeriod.custom) _pickCustomRange();
  }

  /// 排除名单还没从本地读回来时不要订阅查询，避免先画出全量数字再跳变。
  Stream<T> _whenReady<T>(bool ready, Stream<T> Function() create) {
    return ready ? create() : Stream<T>.empty();
  }

  void _askAi({String? insight}) {
    const kinds = ['支出', '收入', '结余'];
    final comparison = _window.comparisonRange;
    final entry = AiEntry(
      analyzeNow: insight != null,
      lookup: {
        'excludedCategoryIds': ref.read(statsExclusionProvider).ids.toList(),
      },
      question: insight == null
          ? '帮我分析这段时间的收支，有哪些变化值得关注？'
          : '请用具体账单分析下面的消费变化，区分消费频率、单笔金额和大额支出的影响。\n$insight',
      reference: [
        '统计页 · ${aiDateRange(_window.range)}',
        if (comparison.dayCount > 0) '对照期 ${aiDateRange(comparison)}',
        '趋势看${kinds[_trendKind]}，分类看${kinds[_categoryKind]}，周期对比看${kinds[_comparisonKind]}',
        '沿用统计页排除分类',
      ].join(' · '),
    );
    ref.read(aiTabNavigationProvider).show(context, entry);
  }

  @override
  Widget build(BuildContext context) {
    final database = ref.watch(databaseProvider);
    final grouped = ref.watch(moneyGroupedProvider);
    final exclusion = ref.watch(statsExclusionProvider);
    final excludedIds = exclusion.ids;
    final ready = exclusion.ready;
    final range = _window.range;

    return AppPageHeader(
      title: '统计',
      actions: [
        AppHeaderAction.mark(
          mark: const ZhimaEntryIcon(),
          tooltip: '问问 AI',
          onTap: ready ? () => _askAi() : null,
        ),
        SizedBox.square(
          dimension: kAppHeaderActionSize,
          child: StreamBuilder<List<CategoryEntry>>(
            stream: database.watchAllCategories(activeOnly: false),
            builder: (context, snapshot) {
              return StatsExclusionAction(
                categories: snapshot.data ?? const <CategoryEntry>[],
                excludedIds: excludedIds,
                onChanged: (ids) =>
                    ref.read(statsExclusionProvider.notifier).setIds(ids),
              );
            },
          ),
        ),
      ],
      slivers: [
        SliverPadding(
          // 底栏和系统安全区之上再留 28。
          padding: EdgeInsets.only(
            bottom: 28 + MediaQuery.paddingOf(context).bottom,
          ),
          sliver: SliverList.list(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  StatsTokens.gutter,
                  4,
                  StatsTokens.gutter,
                  0,
                ),
                child: StatsPeriodSelector(
                  selected: _window.period,
                  onChanged: _selectPeriod,
                ),
              ),

              // ---------------------------------------------- 概览 Hero 卡
              _Slot(
                child: _OverviewSlot(
                  window: _window,
                  grouped: grouped,
                  onShift: _shift,
                  onPickRange: _onRangeTap,
                ),
              ),

              if (ready && _window.elapsedDayCount > 0)
                StreamBuilder<List<CategoryDelta>>(
                  key: ValueKey((range.start, range.endExclusive, excludedIds)),
                  stream: database.watchCategoryDeltas(
                    current: range,
                    comparison: _window.comparisonRange,
                    kind: 0,
                    excludedCategoryIds: excludedIds,
                  ),
                  builder: (context, snapshot) {
                    final insight = spendingInsight(
                      snapshot.data ?? const [],
                      previousLabel: _window.previousLabel,
                      grouped: grouped,
                    );
                    if (insight == null) return const SizedBox.shrink();
                    final colors = context.colors;
                    return _Slot(
                      child: StatsCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    '消费洞察',
                                    style: StatsTokens.of(context).titleSection,
                                  ),
                                ),
                                TextButton(
                                  style: TextButton.styleFrom(
                                    foregroundColor: colors.action,
                                    backgroundColor: colors.primarySoft,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: context.radii.chipAll,
                                    ),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 9,
                                    ),
                                    minimumSize: const Size(64, 32),
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                  ),
                                  onPressed: () => _askAi(insight: insight),
                                  child: const Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        '芝麻解读',
                                        style: TextStyle(fontSize: 13),
                                      ),
                                      Icon(FLucideIcons.chevronRight, size: 15),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 9),
                            Text.rich(
                              _insightSpan(insight, colors),
                              style: TextStyle(
                                color: colors.ink,
                                height: 1.55,
                                fontSize: 14,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),

              // ---------------------------------------------- 收支趋势
              _Slot(
                child: StatsCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      StatsSectionHeader(
                        title: _window.trendTitle,
                        caption: _window.trendCaption,
                        trailing: StatsPillToggle(
                          key: const ValueKey('trend-kind-toggle'),
                          labels: const ['支出', '收入'],
                          selected: _trendKind,
                          onChanged: (value) =>
                              setState(() => _trendKind = value),
                        ),
                      ),
                      const SizedBox(height: 18),
                      SizedBox(
                        height: 176,
                        child: StatsStreamBuilder<List<TrendPoint>>(
                          // 换支出/收入时整条折线换的是另一份数据，
                          // 让它淡入淡出而不是硬切。
                          dataKey: _trendKind,
                          stream: _whenReady(
                            ready,
                            () => database.watchTrend(
                              range,
                              groupByMonth: _window.groupByMonth,
                              excludedCategoryIds: excludedIds,
                            ),
                          ),
                          loading: const StatsChartSkeleton(height: 176),
                          builder: (context, points) {
                            final hasData = points.any(
                              (point) => _trendKind == 0
                                  ? point.expenseCents > 0
                                  : point.incomeCents > 0,
                            );
                            if (!hasData) {
                              return StatsEmpty(
                                title: '本期还没有${_trendKind == 0 ? '支出' : '收入'}',
                                body:
                                    '记一笔${_trendKind == 0 ? '支出' : '收入'}后，'
                                    '这里会显示金额随时间的变化趋势',
                                height: 176,
                              );
                            }
                            return TrendLineChart(
                              key: ValueKey(_trendKind),
                              points: points,
                              kind: _trendKind,
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              // ---------------------------------------------- 分类构成
              _Slot(
                child: StatsCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      StatsSectionHeader(
                        title: '分类构成',
                        caption: '点扇区看占比，点排行看明细',
                        trailing: StatsPillToggle(
                          labels: const ['支出', '收入'],
                          selected: _categoryKind,
                          onChanged: (value) =>
                              setState(() => _categoryKind = value),
                        ),
                      ),
                      const SizedBox(height: 14),
                      StatsStreamBuilder<List<CategoryTotal>>(
                        dataKey: _categoryKind,
                        stream: _whenReady(
                          ready,
                          () => database.watchCategoryTotals(
                            range,
                            _categoryKind,
                            excludedCategoryIds: excludedIds,
                          ),
                        ),
                        loading: const Padding(
                          padding: EdgeInsets.symmetric(vertical: 12),
                          child: StatsDonutSkeleton(),
                        ),
                        builder: (context, totals) {
                          if (totals.isEmpty) {
                            return StatsEmpty(
                              icon: FLucideIcons.chartPie,
                              title:
                                  '本期没有${_categoryKind == 0 ? '支出' : '收入'}记录',
                              body: '换一个时间范围，或先记录一笔账单',
                            );
                          }
                          return CategoryComposition(
                            // kind 变化时强制重建，让内部选中态跟着复位。
                            key: ValueKey(_categoryKind),
                            totals: totals,
                            kind: _categoryKind,
                            grouped: grouped,
                            range: range,
                            rangeLabel: _window.rangeLabel,
                            trendSpans: _window.comparisonSpans,
                            trendCaption: _window.comparisonCaption,
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ),

              // ---------------------------------------------- 分类环比
              _Slot(
                child: StatsCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      StatsSectionHeader(
                        title: '分类变化',
                        caption: '${_window.previousLabel}的增减',
                      ),
                      const SizedBox(height: 14),
                      StatsStreamBuilder<List<CategoryDelta>>(
                        dataKey: _categoryKind,
                        // 跟随分类构成卡的支出/收入切换：两张卡讲的是同一批分类，
                        // 各带一个切换开关会让「哪张卡现在是收入」变得要猜。
                        stream: _whenReady(
                          ready,
                          () => database.watchCategoryDeltas(
                            current: range,
                            comparison: _window.comparisonRange,
                            kind: _categoryKind,
                            excludedCategoryIds: excludedIds,
                          ),
                        ),
                        loading: const StatsDeltaSkeleton(),
                        errorHeight: 148,
                        builder: (context, deltas) => CategoryDeltaList(
                          deltas: deltas,
                          kind: _categoryKind,
                          grouped: grouped,
                          range: range,
                          rangeLabel: _window.rangeLabel,
                          comparisonRange: _window.comparisonRange,
                          comparisonRangeLabel: _window.comparisonRangeLabel,
                          trendSpans: _window.comparisonSpans,
                          trendCaption: _window.comparisonCaption,
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              // ---------------------------------------------- 周期对比
              _Slot(
                child: StatsCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      StatsSectionHeader(
                        title: _window.comparisonTitle(_comparisonKind),
                        caption: _window.comparisonCaption,
                        trailing: StatsPillToggle(
                          key: const ValueKey('comparison-kind-toggle'),
                          labels: const ['支出', '收入', '结余'],
                          selected: _comparisonKind,
                          onChanged: (value) =>
                              setState(() => _comparisonKind = value),
                        ),
                      ),
                      const SizedBox(height: 18),
                      SizedBox(
                        height: 196,
                        child: StatsStreamBuilder<List<PeriodBar>>(
                          dataKey: _comparisonKind,
                          stream: _whenReady(
                            ready,
                            () => database.watchPeriodBars(
                              _window.comparisonSpans,
                              excludedCategoryIds: excludedIds,
                            ),
                          ),
                          loading: const StatsChartSkeleton(
                            height: 196,
                            bars: 6,
                          ),
                          builder: (context, bars) {
                            final hasData = bars.any((bar) {
                              if (_comparisonKind == 2) {
                                return bar.expenseCents > 0 ||
                                    bar.incomeCents > 0;
                              }
                              return (_comparisonKind == 0
                                      ? bar.expenseCents
                                      : bar.incomeCents) >
                                  0;
                            });
                            if (!hasData) {
                              final subject = switch (_comparisonKind) {
                                1 => '收入',
                                2 => '收支',
                                _ => '支出',
                              };
                              return StatsEmpty(
                                icon: FLucideIcons.chartColumn,
                                title: '近期没有可对比的$subject',
                                body: '积累几个周期的记录后即可看到横向对比',
                                height: 196,
                              );
                            }
                            return PeriodBarChart(
                              key: ValueKey(_comparisonKind),
                              bars: bars,
                              kind: _comparisonKind,
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 卡片槽位：统一左右边距与卡间距。
class _Slot extends StatelessWidget {
  const _Slot({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        StatsTokens.gutter,
        StatsTokens.gapCard,
        StatsTokens.gutter,
        0,
      ),
      child: child,
    );
  }
}

/// 概览卡的数据装配：把本期与上期两条 Stream 合到一处。
///
/// 用两层 StreamBuilder 而不是 combineLatest：上期数据只影响一个环比徽章，
/// 它慢一帧到达时徽章缺席即可，不该拖住主数字的首帧。
class _OverviewSlot extends ConsumerWidget {
  const _OverviewSlot({
    required this.window,
    required this.grouped,
    required this.onShift,
    required this.onPickRange,
  });

  final StatisticsWindow window;
  final bool grouped;
  final ValueChanged<int> onShift;
  final VoidCallback onPickRange;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final database = ref.watch(databaseProvider);
    final exclusion = ref.watch(statsExclusionProvider);
    return StreamBuilder<List<CategoryEntry>>(
      // 取两侧：名单里可以有收入分类，只查支出的话「不含工资」会解析不出名字。
      stream: database.watchAllCategories(activeOnly: false),
      builder: (context, catSnap) {
        final categories = catSnap.data ?? const <CategoryEntry>[];
        final caption = statsExclusionCaption(
          resolveExcludedCategories(categories, exclusion.ids),
        );
        if (!exclusion.ready) {
          return StatsOverviewCard(
            window: window,
            current: null,
            previous: null,
            grouped: grouped,
            onShift: onShift,
            onPickRange: onPickRange,
            exclusionCaption: caption,
          );
        }
        return StreamBuilder<LedgerSummary>(
          stream: database.watchSummary(
            window.range,
            excludedCategoryIds: exclusion.ids,
          ),
          builder: (context, currentSnap) {
            return StreamBuilder<LedgerSummary>(
              // 对照区间而不是完整上一周期：当期没走完时两者长度不同，
              // 直接比会让徽章长期误报。口径见 [StatisticsWindow.comparisonRange]。
              stream: database.watchSummary(
                window.comparisonRange,
                excludedCategoryIds: exclusion.ids,
              ),
              builder: (context, prevSnap) {
                return StatsOverviewCard(
                  window: window,
                  current: currentSnap.data,
                  previous: prevSnap.data,
                  grouped: grouped,
                  onShift: onShift,
                  onPickRange: onPickRange,
                  exclusionCaption: caption,
                );
              },
            );
          },
        );
      },
    );
  }
}

/// 只强调洞察里的金额与占比，保持原文和发送给芝麻的内容一致。
TextSpan _insightSpan(String text, AppColors colors) {
  final pattern = RegExp(r'¥[0-9,]+(?:\.[0-9]+)?|[0-9]+(?:\.[0-9]+)?%');
  final spans = <TextSpan>[];
  var start = 0;
  for (final match in pattern.allMatches(text)) {
    spans.add(TextSpan(text: text.substring(start, match.start)));
    spans.add(
      TextSpan(
        text: match[0],
        style: TextStyle(color: colors.action, fontWeight: FontWeight.w700),
      ),
    );
    start = match.end;
  }
  spans.add(TextSpan(text: text.substring(start)));
  return TextSpan(children: spans);
}
