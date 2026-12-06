import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ligy_tally/core/database/app_database.dart';
import 'package:ligy_tally/core/summary/summary_schedule.dart';
import 'package:ligy_tally/core/utils/ledger_date.dart';

void main() {
  test('日报默认 21:00，周报周一 8 点报上周，月报 1 日 8 点报上月', () {
    final now = DateTime(2026, 12, 2, 10);
    expect(now.weekday, DateTime.wednesday);

    final slots = planSummarySlots(now);
    final daily = slots.where((slot) => slot.kind == SummaryKind.day).toList();
    final weekly = slots
        .where((slot) => slot.kind == SummaryKind.week)
        .toList();
    final monthly = slots
        .where((slot) => slot.kind == SummaryKind.month)
        .toList();

    expect(daily, hasLength(kSummaryDailyCount));
    expect(daily.first.fireAt, DateTime(2026, 12, 2, 21));
    expect(daily.first.range.start, DateTime(2026, 12, 2));
    expect(daily[1].fireAt, DateTime(2026, 12, 3, 21));

    final morning = planSummarySlots(now, dailyHour: 8);
    expect(
      morning.firstWhere((slot) => slot.kind == SummaryKind.day).fireAt,
      DateTime(2026, 12, 3, 8),
    );

    expect(weekly.first.fireAt, DateTime(2026, 12, 7, 8));
    expect(weekly.first.range.start, DateTime(2026, 11, 30));
    expect(weekly.first.range.endExclusive, DateTime(2026, 12, 7));
    expect(monthly.first.fireAt, DateTime(2027, 1, 1, 8));
    expect(monthly.first.range.start, DateTime(2026, 12));
    expect(monthly.first.range.endExclusive, DateTime(2027, 1));
    expect(slots.map((slot) => slot.id).toSet(), hasLength(slots.length));
  });

  test('时刻已过就排到下一档', () {
    final now = DateTime(2026, 12, 6, 21);
    expect(nextDailyFire(now), DateTime(2026, 12, 7, 21));
    expect(nextWeeklyFire(now), DateTime(2026, 12, 7, 8));
    expect(nextMonthlyFire(now), DateTime(2027, 1, 1, 8));
    expect(nextWeeklyFire(DateTime(2026, 12, 7, 8)), DateTime(2026, 12, 14, 8));
    expect(nextMonthlyFire(DateTime(2027, 1, 1, 8)), DateTime(2027, 2, 1, 8));
    expect(
      previousMonthRange(DateTime(2026, 3, 1, 8)).start,
      DateTime(2026, 2),
    );
    expect(
      previousMonthRange(DateTime(2024, 3, 1, 8)).endExclusive,
      DateTime(2024, 3),
    );
  });

  test('没记账和有支出时文案不同', () {
    const empty = LedgerSummary(
      incomeCents: 0,
      expenseCents: 0,
      entryCount: 0,
      activeDayCount: 0,
    );
    final day = dayRange(DateTime(2026, 12, 6));
    expect(
      summaryNotificationBody(
        kind: SummaryKind.day,
        range: day,
        summary: empty,
      ),
      '12月6日 还没有记账',
    );
    expect(
      summaryNotificationBody(
        kind: SummaryKind.day,
        range: day,
        summary: const LedgerSummary(
          incomeCents: 5000,
          expenseCents: 1280,
          entryCount: 2,
          activeDayCount: 1,
        ),
        topExpenseName: '餐饮',
      ),
      '12月6日 支出 ¥12.80，餐饮最多 · 收入 ¥50.00',
    );
    expect(
      summaryPeriodLabel(SummaryKind.week, weekRange(DateTime(2026, 12, 6))),
      '11月30日–12月6日',
    );
    expect(
      summaryPeriodLabel(SummaryKind.month, monthRange(DateTime(2026, 12, 6))),
      '2026年12月',
    );
  });

  test('排程按记账日汇总，二级支出归到一级分类', () async {
    final database = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final client = _FakeClient();
    final scheduler = SummaryNotificationScheduler(
      database: database,
      client: client,
      clock: () => DateTime(2026, 12, 2, 10),
    );
    final stamp = DateTime(2026, 12, 2, 12).millisecondsSinceEpoch;
    Future<void> add({
      required String id,
      required int kind,
      required int cents,
      required String categoryId,
    }) {
      return database.saveTransaction(
        entry: TransactionsCompanion.insert(
          id: id,
          kind: kind,
          amountCents: cents,
          categoryId: categoryId,
          accountingDate: '2026-12-02',
          occurredAt: stamp,
          createdAt: stamp,
          updatedAt: stamp,
        ),
        newImages: const [],
        removedImageIds: const {},
      );
    }

    await add(
      id: 'meal',
      kind: 0,
      cents: 1280,
      categoryId: 'expense_food_meals',
    );
    await add(id: 'pay', kind: 1, cents: 5000, categoryId: 'income_salary');

    await scheduler.refresh();

    final daily = client.items.firstWhere(
      (item) => item.id == summaryNotificationId(SummaryKind.day, 0),
    );
    expect(daily.title, '日总结');
    expect(daily.fireAt, DateTime(2026, 12, 2, 21));
    expect(daily.body, '12月2日 支出 ¥12.80，餐饮最多 · 收入 ¥50.00');

    final tomorrow = client.items.firstWhere(
      (item) => item.id == summaryNotificationId(SummaryKind.day, 1),
    );
    expect(tomorrow.body, '12月3日 还没有记账');

    final week = client.items.firstWhere(
      (item) => item.id == summaryNotificationId(SummaryKind.week, 0),
    );
    expect(week.title, '周总结');
    expect(week.fireAt, DateTime(2026, 12, 7, 8));
    expect(week.body, '11月30日–12月6日 支出 ¥12.80，餐饮最多 · 收入 ¥50.00');

    final month = client.items.firstWhere(
      (item) => item.id == summaryNotificationId(SummaryKind.month, 0),
    );
    expect(month.title, '月总结');
    expect(month.fireAt, DateTime(2027, 1, 1, 8));
    expect(month.body, '2026年12月 支出 ¥12.80，餐饮最多 · 收入 ¥50.00');

    await scheduler.clear();
    expect(client.cleared, 1);
    expect(client.items, isEmpty);
  });

  test('只排打开的周期', () async {
    final database = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final client = _FakeClient();
    final scheduler = SummaryNotificationScheduler(
      database: database,
      client: client,
      clock: () => DateTime(2026, 12, 2, 10),
    );

    await scheduler.refresh(kinds: {SummaryKind.day});

    expect(client.items, isNotEmpty);
    expect(client.items.every((item) => item.title == '日总结'), isTrue);
  });
}

class _FakeClient implements SummaryNotificationClient {
  List<ScheduledSummary> items = const [];
  var cleared = 0;

  @override
  Future<void> clearPending() async {
    cleared++;
    items = const [];
  }

  @override
  Future<void> openSettings() async {}

  @override
  Future<void> replace(List<ScheduledSummary> next) async {
    items = next;
  }

  @override
  Future<bool> hasPermission() async => true;

  @override
  Future<bool> requestPermission() async => true;
}
