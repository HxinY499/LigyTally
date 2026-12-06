import '../database/app_database.dart';
import '../utils/ledger_date.dart';

/// 一条总结通知覆盖的周期。周从周一开始，和统计页一致。
enum SummaryKind { day, week, month }

/// 预先排进系统的条数。
///
/// 账单只在打开应用时才会变，所以通知文案可以在当时算好。
/// 应用每次回到前台或账本有变动时重排这一窗；窗内还没到点的通知会换成最新数字。
const kSummaryDailyCount = 30;
const kSummaryWeeklyCount = 8;
const kSummaryMonthlyCount = 6;

/// 日总结、周总结、月总结都在这一时刻发出。
const kSummaryFireHour = 21;

class SummarySlot {
  const SummarySlot({
    required this.kind,
    required this.index,
    required this.fireAt,
    required this.range,
  });

  final SummaryKind kind;
  final int index;
  final DateTime fireAt;
  final LedgerDateRange range;

  int get id => summaryNotificationId(kind, index);
}

class ScheduledSummary {
  const ScheduledSummary({
    required this.id,
    required this.title,
    required this.body,
    required this.fireAt,
  });

  final int id;
  final String title;
  final String body;
  final DateTime fireAt;
}

abstract class SummaryNotificationClient {
  Future<bool> requestPermission();

  Future<bool> hasPermission();

  Future<void> openSettings();

  /// 用这一批替换尚未发出的总结。已经出现在通知栏里的保留。
  Future<void> replace(List<ScheduledSummary> items);

  Future<void> clearPending();
}

int summaryNotificationId(SummaryKind kind, int index) {
  final base = switch (kind) {
    SummaryKind.day => 41000,
    SummaryKind.week => 42000,
    SummaryKind.month => 43000,
  };
  return base + index;
}

DateTime _atFireHour(DateTime day) =>
    DateTime(day.year, day.month, day.day, kSummaryFireHour);

DateTime nextDailyFire(DateTime now) {
  final today = _atFireHour(dateOnly(now));
  if (now.isBefore(today)) return today;
  return today.add(const Duration(days: 1));
}

DateTime nextWeeklyFire(DateTime now) {
  final day = dateOnly(now);
  final sunday = day.add(Duration(days: DateTime.sunday - day.weekday));
  final fire = _atFireHour(sunday);
  if (now.isBefore(fire)) return fire;
  return fire.add(const Duration(days: 7));
}

DateTime monthEndFire(int year, int month) {
  final last = DateTime(year, month + 1, 0);
  return _atFireHour(last);
}

DateTime nextMonthlyFire(DateTime now) {
  final fire = monthEndFire(now.year, now.month);
  if (now.isBefore(fire)) return fire;
  return monthEndFire(now.year, now.month + 1);
}

List<SummarySlot> planSummarySlots(DateTime now) {
  final slots = <SummarySlot>[];
  final firstDay = nextDailyFire(now);
  for (var i = 0; i < kSummaryDailyCount; i++) {
    final fire = firstDay.add(Duration(days: i));
    slots.add(
      SummarySlot(
        kind: SummaryKind.day,
        index: i,
        fireAt: fire,
        range: dayRange(fire),
      ),
    );
  }
  final firstWeek = nextWeeklyFire(now);
  for (var i = 0; i < kSummaryWeeklyCount; i++) {
    final fire = firstWeek.add(Duration(days: 7 * i));
    slots.add(
      SummarySlot(
        kind: SummaryKind.week,
        index: i,
        fireAt: fire,
        range: weekRange(fire),
      ),
    );
  }
  var month = nextMonthlyFire(now);
  for (var i = 0; i < kSummaryMonthlyCount; i++) {
    slots.add(
      SummarySlot(
        kind: SummaryKind.month,
        index: i,
        fireAt: month,
        range: monthRange(month),
      ),
    );
    month = monthEndFire(month.year, month.month + 1);
  }
  return slots;
}

String summaryNotificationTitle(SummaryKind kind) => switch (kind) {
  SummaryKind.day => '日总结',
  SummaryKind.week => '周总结',
  SummaryKind.month => '月总结',
};

String summaryPeriodLabel(SummaryKind kind, LedgerDateRange range) {
  switch (kind) {
    case SummaryKind.day:
      final day = range.start;
      return '${day.month}月${day.day}日';
    case SummaryKind.week:
      final start = range.start;
      final end = range.endExclusive.subtract(const Duration(days: 1));
      if (start.year == end.year && start.month == end.month) {
        return '${start.month}月${start.day}日–${end.day}日';
      }
      if (start.year == end.year) {
        return '${start.month}月${start.day}日–${end.month}月${end.day}日';
      }
      return '${start.year}年${start.month}月${start.day}日–${end.year}年${end.month}月${end.day}日';
    case SummaryKind.month:
      return '${range.start.year}年${range.start.month}月';
  }
}

String summaryNotificationBody({
  required SummaryKind kind,
  required LedgerDateRange range,
  required LedgerSummary summary,
  String? topExpenseName,
}) {
  final period = summaryPeriodLabel(kind, range);
  if (summary.entryCount == 0) return '$period 还没有记账';
  final expense = formatMoney(summary.expenseCents);
  final income = formatMoney(summary.incomeCents);
  final expenseText = topExpenseName == null || summary.expenseCents <= 0
      ? '支出 $expense'
      : '支出 $expense，$topExpenseName最多';
  return '$period $expenseText · 收入 $income';
}

/// 按当前账本算出下一批总结，交给 [SummaryNotificationClient] 排进系统。
class SummaryNotificationScheduler {
  SummaryNotificationScheduler({
    required this.database,
    required this.client,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final AppDatabase database;
  final SummaryNotificationClient client;
  final DateTime Function() _clock;
  Future<void> _tail = Future<void>.value();

  Future<void> refresh({Set<SummaryKind>? kinds}) =>
      _enqueue(() => _schedule(kinds));

  Future<void> clear() => _enqueue(client.clearPending);

  Future<void> _enqueue(Future<void> Function() action) {
    final run = _tail.then((_) => action());
    _tail = run.then((_) {}, onError: (_, _) {});
    return run;
  }

  Future<void> _schedule(Set<SummaryKind>? kinds) async {
    final allowed = kinds ?? SummaryKind.values.toSet();
    if (allowed.isEmpty) {
      await client.clearPending();
      return;
    }
    final items = <ScheduledSummary>[];
    for (final slot in planSummarySlots(_clock())) {
      if (!allowed.contains(slot.kind)) continue;
      final summary = await database.summaryIn(slot.range);
      String? topExpense;
      if (summary.expenseCents > 0) {
        final totals = await database.categoryTotalsIn(slot.range, 0);
        if (totals.isNotEmpty) topExpense = totals.first.name;
      }
      items.add(
        ScheduledSummary(
          id: slot.id,
          title: summaryNotificationTitle(slot.kind),
          body: summaryNotificationBody(
            kind: slot.kind,
            range: slot.range,
            summary: summary,
            topExpenseName: topExpense,
          ),
          fireAt: slot.fireAt,
        ),
      );
    }
    await client.replace(items);
  }
}
