import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';

import '../../../core/database/app_database.dart';
import '../../../core/appearance/appearance.dart';
import '../../../core/location/place_fix.dart';
import '../../../core/theme/app_density.dart';
import '../../../core/theme/app_text.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/ledger_date.dart';
import '../../../shared/widgets/app_widgets.dart';
import '../../ai/application/ai_entry.dart';
import '../../ai/presentation/ai_chat_screen.dart';
import '../../ai/presentation/zhima.dart';
import '../../ledger/application/providers.dart';
import '../../ledger/presentation/transaction_editor.dart';
import '../application/stats_exclusion.dart';
import 'stats_card.dart';
import 'stats_charts.dart';
import 'stats_design.dart';
import 'stats_states.dart';

/// 下钻面板里可看的一段时间。
///
/// 面板支持一段或两段。一段就是普通的「这个分类在本期有哪几笔」；两段用于
/// 从分类变化下钻——那张卡上的每一行本来就是两个数的对比，只给其中一边等于
/// 让人再回去翻月份。
class StatsSheetPeriod {
  const StatsSheetPeriod({
    required this.range,
    required this.rangeLabel,
    this.tabLabel = '',
    this.placeholderTotalCents,
  });

  final LedgerDateRange range;

  /// 面板头上那行时间说明，如「2026 年 8 月」。
  final String rangeLabel;

  /// 两段时切换器上的短标签，如「本期」。只有一段时用不到。
  final String tabLabel;

  /// 首帧占位金额：来源那一行上已经算好的数，避免金额从空白跳到数字。
  final int? placeholderTotalCents;
}

/// 从底部弹出某个一级分类在给定区间内的账单明细。
///
/// 排行行只给出「合计 + 占比」，看到一个异常高的分类时下一步必然是
/// 「到底哪几笔」。之前点排行只是高亮环形图，等于把用户挡在汇总层。
///
/// [periods] 传两段时面板里出现期段切换器，见 [StatsSheetPeriod]。
Future<void> showCategoryTransactionsSheet(
  BuildContext context, {
  required String categoryId,
  required String categoryName,
  required List<StatsSheetPeriod> periods,
  required int kind,
  required Color color,
  required List<PeriodSpan> trendSpans,
  required String trendCaption,
  int? placeholderEntryCount,
}) {
  assert(periods.isNotEmpty, '至少要有一段时间可看');
  return showModalBottomSheet<void>(
    context: context,
    // 圆角与安全区由内容自己画，外层必须透明，否则圆角外会露出白直角。
    backgroundColor: Colors.transparent,
    // 明细可能很长，需要自己控制高度上限。
    isScrollControlled: true,
    builder: (_) => _CategoryTransactionsSheet(
      categoryId: categoryId,
      categoryName: categoryName,
      periods: periods,
      kind: kind,
      color: color,
      trendSpans: trendSpans,
      trendCaption: trendCaption,
      placeholderEntryCount: placeholderEntryCount,
    ),
  );
}

class _CategoryTransactionsSheet extends ConsumerStatefulWidget {
  const _CategoryTransactionsSheet({
    required this.categoryId,
    required this.categoryName,
    required this.periods,
    required this.kind,
    required this.color,
    required this.trendSpans,
    required this.trendCaption,
    required this.placeholderEntryCount,
  });

  final String categoryId;
  final String categoryName;
  final List<StatsSheetPeriod> periods;

  /// 0 = 支出，1 = 收入。
  final int kind;

  /// 与来源那一行同一个色：从环形图排行来就是分类色，从分类变化来就是增减色。
  final Color color;

  /// 走势图的周期区间，与统计页「周期对比」用的是同一组。
  final List<PeriodSpan> trendSpans;

  /// 走势图的范围说明，如「最近 6 个月」。
  final String trendCaption;

  /// 首帧占位笔数。分类变化那边算不出笔数，传 null 时首帧不显示笔数。
  final int? placeholderEntryCount;

  @override
  ConsumerState<_CategoryTransactionsSheet> createState() =>
      _CategoryTransactionsSheetState();
}

class _CategoryTransactionsSheetState
    extends ConsumerState<_CategoryTransactionsSheet> {
  int _periodIndex = 0;

  /// 面板高度上限。留出约三成屏幕看得见背后的统计页，
  /// 明白这是一层浮层而不是新页面。
  static const _maxHeightRatio = 0.72;

  @override
  Widget build(BuildContext context) {
    final stats = StatsTokens.of(context);
    final database = ref.watch(databaseProvider);
    final grouped = ref.watch(moneyGroupedProvider);
    final excluded = ref.watch(statsExclusionProvider).ids;
    final periods = widget.periods;
    final period = periods[_periodIndex];

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * _maxHeightRatio,
      ),
      child: Material(
        color: stats.surface,
        shape: context.radii.sheetTopShape,
        clipBehavior: Clip.antiAlias,
        child: SafeArea(
          top: false,
          child: StreamBuilder<List<LedgerItem>>(
            stream: database.watchCategoryTransactions(
              period.range,
              rootCategoryId: widget.categoryId,
              excludedCategoryIds: excluded,
              kind: widget.kind,
            ),
            builder: (context, snapshot) {
              final items = snapshot.data;
              final totalCents = items == null
                  ? period.placeholderTotalCents
                  : items.fold<int>(
                      0,
                      (sum, item) => sum + item.transaction.amountCents,
                    );
              final entryCount = items?.length ?? widget.placeholderEntryCount;

              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const _Grabber(),
                  _Header(
                    onAsk: () {
                      final entry = AiEntry(
                        question: '这个分类有哪些值得关注的账单？',
                        lookup: {
                          'categoryId': widget.categoryId,
                          'kind': widget.kind == 0 ? 'expense' : 'income',
                          'excludedCategoryIds': excluded.toList(),
                        },
                        reference:
                            '${aiDateRange(period.range)} · ${widget.kind == 0 ? "支出" : "收入"}'
                            ' · ${widget.categoryName}，沿用统计页排除分类',
                      );
                      Navigator.of(context).push<void>(
                        MaterialPageRoute(
                          builder: (_) => AiChatScreen(entry: entry),
                        ),
                      );
                    },
                    name: widget.categoryName,
                    color: widget.color,
                    kind: widget.kind,
                    rangeLabel: period.rangeLabel,
                    totalCents: totalCents,
                    entryCount: entryCount,
                    grouped: grouped,
                  ),
                  if (periods.length > 1)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 14),
                      child: StatsPillToggle(
                        labels: [for (final item in periods) item.tabLabel],
                        selected: _periodIndex,
                        onChanged: (value) =>
                            setState(() => _periodIndex = value),
                      ),
                    ),
                  // 走势放在汇总头之后、明细列表之前：看到「本期 1200 元」
                  // 之后要判断的是这个数是常态还是异常，而这个问题在翻明细
                  // 之前就该有答案。
                  _CategoryTrend(
                    spans: widget.trendSpans,
                    caption: widget.trendCaption,
                    rootCategoryId: widget.categoryId,
                    kind: widget.kind,
                    color: widget.color,
                  ),
                  Divider(height: 1, thickness: 0, color: stats.divider),
                  Flexible(
                    child: _Body(
                      items: items,
                      error: snapshot.error,
                      grouped: grouped,
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _Grabber extends StatelessWidget {
  const _Grabber();

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 4),
      child: Container(
        width: 36,
        height: 4,
        decoration: BoxDecoration(
          color: colors.line,
          borderRadius: BorderRadius.circular(2),
        ),
      ),
    );
  }
}

/// 面板头：色点+分类名 → 区间·笔数 → 大号合计，整体居中。
///
/// 刻意与下面的明细行**结构相反**。原来这里是「左图标 + 两行文字 +
/// 右侧金额」，和明细行是同一套排布，只是金额粗一点——读起来就是
/// 「列表第一行」，分不清是汇总还是某一笔。
///
/// 现在换成居中、无图标底座、标签在上大数字在下：这是全应用汇总语义的
/// 写法（同概览 Hero 卡），列表行不可能长成这样。居中标题也和项目其他
/// 底部面板（分类编辑、图标选择）的壳一致。
///
/// 色点沿用图例那颗 8×8 圆点，而不是明细行的圆形图标底座：既指回环形图
/// 里对应的那一片，又不会和下面的图标列撞形状。
class _Header extends StatelessWidget {
  const _Header({
    required this.onAsk,
    required this.name,
    required this.color,
    required this.kind,
    required this.rangeLabel,
    required this.totalCents,
    required this.entryCount,
    required this.grouped,
  });

  final VoidCallback onAsk;
  final String name;
  final Color color;
  final int kind;
  final String rangeLabel;

  /// null 表示首帧还没有任何数可显示（来源那行也没给占位值）。
  final int? totalCents;
  final int? entryCount;

  final bool grouped;

  @override
  Widget build(BuildContext context) {
    final stats = StatsTokens.of(context);
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 6, 20, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: stats.titleSection,
                ),
              ),
              AppHeaderAction.mark(
                mark: const ZhimaEntryIcon(),
                tooltip: '问问 AI',
                onTap: onAsk,
              ),
            ],
          ),
          const SizedBox(height: 3),
          Text(
            entryCount == null ? rangeLabel : '$rangeLabel · 共 $entryCount 笔',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: stats.rowMeta,
          ),
          const SizedBox(height: 5),
          // 金额位数多时整体缩小而不是换行或被截断——合计数字断掉最难接受。
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              formatMoney(totalCents ?? 0, grouped: grouped),
              style: AppText.money(
                AppText.moneyLg,
                color: kind == 0 ? colors.expense : colors.income,
                weight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 该分类近几个周期的走势：折线面积图 + 均值。
///
/// 画的是「这个分类」的曲线而不是统计页那条全局趋势线：下钻的问题是
/// 本期这个分类的金额相对它自己的常态是高还是低，全局趋势答不了。
class _CategoryTrend extends ConsumerWidget {
  const _CategoryTrend({
    required this.spans,
    required this.caption,
    required this.rootCategoryId,
    required this.kind,
    required this.color,
  });

  final List<PeriodSpan> spans;
  final String caption;
  final String rootCategoryId;
  final int kind;
  final Color color;

  /// 图区高度（含横轴刻度）。加上标题行约占 99，面板高度上限有余量。
  static const _chartHeight = 76.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stats = StatsTokens.of(context);
    final database = ref.watch(databaseProvider);
    final grouped = ref.watch(moneyGroupedProvider);

    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 0, 18, 14),
      child: StreamBuilder<List<PeriodBar>>(
        stream: database.watchPeriodBars(
          spans,
          rootCategoryId: rootCategoryId,
          excludedCategoryIds: ref.watch(statsExclusionProvider).ids,
        ),
        builder: (context, snapshot) {
          final bars = snapshot.data;
          // 单个周期连不成折线，也谈不上「常态」，这时整块不出现。
          if (bars == null || bars.length < 2) {
            return const SizedBox(height: _chartHeight + 23);
          }
          final values = [
            for (final bar in bars)
              kind == 0 ? bar.expenseCents : bar.incomeCents,
          ];
          // 均值只算有金额的周期：把「这个分类还没出现过」的月份算进分母，
          // 均值会被拉低到没有参考意义。
          final active = values.where((value) => value > 0).toList();
          final hasAverage = active.length >= 2;
          final average = hasAverage
              ? active.reduce((a, b) => a + b) ~/ active.length
              : 0;

          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(child: Text(caption, style: stats.rowMeta)),
                  if (hasAverage)
                    Text(
                      '均值 ${formatMoney(average, grouped: grouped)}',
                      style: stats.rowMeta,
                    ),
                ],
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: _chartHeight,
                child: CategoryTrendAreaChart(
                  bars: bars,
                  kind: kind,
                  color: color,
                  // 只有一个有效周期时「均值」等于它自己，画出来是噪音。
                  averageCents: average,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _Body extends StatelessWidget {
  const _Body({
    required this.items,
    required this.error,
    required this.grouped,
  });

  final List<LedgerItem>? items;
  final Object? error;
  final bool grouped;

  /// 三种非列表状态共用一个高度，切换时面板不会跳动。
  static const _stateHeight = 168.0;

  @override
  Widget build(BuildContext context) {
    final stats = StatsTokens.of(context);
    if (error != null) {
      return StatsError(body: '$error', height: _stateHeight);
    }
    final items = this.items;
    if (items == null) {
      return SizedBox(
        height: _stateHeight,
        child: Center(
          child: CircularProgressIndicator(color: context.colors.primary),
        ),
      );
    }
    // 打开面板后这个分类的账单被删空（从明细里逐条删、或别处改了分类）。
    if (items.isEmpty) {
      return const StatsEmpty(
        icon: FLucideIcons.receipt,
        title: '这个分类下已没有账单',
        height: _stateHeight,
      );
    }
    return ListView.separated(
      // shrinkWrap 让面板贴合内容：只有两三笔时不该撑满七成屏。
      // 它仍是懒构建——填满高度上限就停，长列表不会全量 build。
      shrinkWrap: true,
      padding: const EdgeInsets.only(top: 4, bottom: 8),
      itemCount: items.length,
      separatorBuilder: (_, _) => Divider(
        height: 1,
        thickness: 0,
        indent: 18 + CategoryIconBadge.small + 12,
        endIndent: 18,
        color: stats.divider,
      ),
      itemBuilder: (context, index) =>
          _TransactionRow(item: items[index], grouped: grouped),
    );
  }
}

/// 明细行：图标 + 二级分类名 + 日期/时间·备注 + 金额。
///
/// 与账单页的行刻意不同：这里整屏都属于同一个一级分类，主标题给
/// **二级分类名**（「餐饮」下的「外卖」「聚餐」）才有区分度；日期挪进副行，
/// 因为面板里是跨天的一段区间，缺了日期无法定位到具体某笔。
class _TransactionRow extends StatelessWidget {
  const _TransactionRow({required this.item, required this.grouped});

  final LedgerItem item;
  final bool grouped;

  Future<void> _openEditor(BuildContext context) async {
    final navigator = Navigator.of(context);
    navigator.pop();
    await navigator.push<void>(
      MaterialPageRoute(builder: (_) => TransactionEditor(existing: item)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final stats = StatsTokens.of(context);
    final colors = context.colors;
    final isExpense = item.transaction.kind == 0;
    final color = isExpense ? colors.expense : colors.income;
    final day = dateFromKey(item.transaction.accountingDate);
    final occurredAt = DateTime.fromMillisecondsSinceEpoch(
      item.transaction.occurredAt,
    );
    final extra = item.transaction.locationAndNote;
    final meta = extra.isEmpty
        ? '${formatDay(day)} ${formatClock(occurredAt)}'
        : '${formatDay(day)} ${formatClock(occurredAt)} · $extra';

    return InkWell(
      onTap: () => _openEditor(context),
      highlightColor: colors.pressed,
      splashColor: colors.ripple,
      hoverColor: colors.ripple,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: 18,
          vertical: context.density.space(11),
        ),
        child: Row(
          children: [
            CategoryIconBadge.ledger(
              iconKey: item.category.iconKey,
              colors: colors,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    item.category.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: stats.rowTitle,
                  ),
                  const SizedBox(height: 3),
                  Text(
                    meta,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: stats.rowMeta,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: MediaQuery.sizeOf(context).width * 0.45,
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  formatMoney(item.transaction.amountCents, grouped: grouped),
                  style: stats.rowAmount.copyWith(color: color),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
