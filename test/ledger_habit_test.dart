import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ligy_tally/core/database/app_database.dart';
import 'package:ligy_tally/core/utils/ledger_date.dart';

/// 设置页「记账习惯」块的口径回归测试。
///
/// 锁三件事：
/// 1. 连续天数的锚点规则——今天没记从昨天起算，昨天也没记为 0
/// 2. 总记账天数按记账日去重
/// 3. 总笔数全量累计，物理删除后不再计入
void main() {
  group('ledgerStreakDays 锚点规则', () {
    final today = DateTime(2026, 12, 15, 10, 30);

    test('空账本为 0', () {
      expect(ledgerStreakDays(const {}, today), 0);
    });

    test('今天有记录从今天起算', () {
      expect(
        ledgerStreakDays(const {'2026-12-15', '2026-12-14', '2026-12-13'}, today),
        3,
      );
    });

    test('今天还没记、昨天记了，从昨天往前算不归零', () {
      expect(
        ledgerStreakDays(const {'2026-12-14', '2026-12-13'}, today),
        2,
      );
    });

    test('今天昨天都没记为 0，更早的记录救不回来', () {
      expect(
        ledgerStreakDays(const {'2026-12-12', '2026-12-11'}, today),
        0,
      );
    });

    test('断一天就断签', () {
      expect(
        ledgerStreakDays(
          const {'2026-12-15', '2026-12-14', '2026-12-12', '2026-12-11'},
          today,
        ),
        2,
      );
    });

    test('跨月连续也数得下去', () {
      expect(
        ledgerStreakDays(const {'2026-12-01', '2026-11-30', '2026-11-29'}, today),
        0,
      );
      expect(
        ledgerStreakDays(
          const {'2026-12-15', '2026-12-01', '2026-11-30'},
          DateTime(2026, 12, 1, 8),
        ),
        2,
      );
    });
  });

  group('watchLedgerHabit 全量口径', () {
    Future<String> anyCategoryId(AppDatabase database) async {
      final categories = await database.exportCategories();
      return categories.first.id;
    }

    Future<void> add(
      AppDatabase database,
      String id,
      String date, {
      int kind = 0,
    }) async {
      return database.saveTransaction(
        entry: TransactionsCompanion.insert(
          id: id,
          kind: kind,
          amountCents: 100,
          categoryId: await anyCategoryId(database),
          accountingDate: date,
          occurredAt: 1,
          createdAt: 1,
          updatedAt: 1,
        ),
        newImages: const [],
        removedImageIds: const {},
      );
    }

    test('空账本三项全 0', () async {
      final database = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);

      final habit = await database.watchLedgerHabit().first;
      expect(habit.entryCount, 0);
      expect(habit.activeDayCount, 0);
      expect(habit.streakDays, 0);
    });

    test('笔数全量、天数按记账日去重、连续截至今天', () async {
      final database = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);

      final today = DateTime.now();
      final yesterday = today.subtract(const Duration(days: 1));
      final twoDaysAgo = today.subtract(const Duration(days: 2));
      final lastWeek = today.subtract(const Duration(days: 7));

      // 连续段：今天 1 笔（收入）、昨天 2 笔、前天 1 笔 → 连续 3 天。
      await add(database, 'a', dateKey(today), kind: 1);
      await add(database, 'b', dateKey(yesterday));
      await add(database, 'c', dateKey(yesterday));
      await add(database, 'd', dateKey(twoDaysAgo));
      // 上周有一笔，被断开，不进连续段，但进总天数和总笔数。
      await add(database, 'e', dateKey(lastWeek));

      final habit = await database.watchLedgerHabit().first;
      expect(habit.entryCount, 5);
      expect(habit.activeDayCount, 4);
      expect(habit.streakDays, 3);
    });

    test('今天没记时连续从昨天起算', () async {
      final database = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);

      final today = DateTime.now();
      final yesterday = today.subtract(const Duration(days: 1));
      await add(database, 'a', dateKey(yesterday));

      final habit = await database.watchLedgerHabit().first;
      expect(habit.streakDays, 1);
    });

    test('删除是物理删除，删后不再计入', () async {
      final database = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);

      final today = DateTime.now();
      await add(database, 'a', dateKey(today));
      await add(database, 'b', dateKey(today));
      expect((await database.watchLedgerHabit().first).entryCount, 2);

      await database.deleteTransaction('b');
      final habit = await database.watchLedgerHabit().first;
      expect(habit.entryCount, 1);
      expect(habit.activeDayCount, 1);
      expect(habit.streakDays, 1);
    });
  });
}
