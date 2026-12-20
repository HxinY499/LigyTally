import '../../../core/database/app_database.dart';
import '../../../core/utils/ledger_date.dart';

/// 推荐问题和洞察仅使用本机分类汇总，不读取备注、位置或图片。
List<String> recentQuestions(List<CategoryDelta> rows, {bool income = false}) {
  final active = rows.where((row) => row.currentCents > 0).toList()
    ..sort((a, b) => b.currentCents.compareTo(a.currentCents));
  if (active.isEmpty) return const [];
  final top = active.first;
  final frequent = active.reduce(
    (a, b) => a.currentCount >= b.currentCount ? a : b,
  );
  final changed = rows.reduce(
    (a, b) => a.deltaCents.abs() >= b.deltaCents.abs() ? a : b,
  );
  final subject = income ? '收入' : '支出';
  final questions = [
    '近30天「${top.name}」${income ? '收入多少' : '花了多少'}？',
    if (changed.deltaCents != 0 && rows.any((r) => r.comparisonCents > 0))
      '近30天「${changed.name}」$subject比前30天为何${changed.deltaCents > 0 ? "增加" : "减少"}？',
    if (frequent.currentCount > 1) '近30天「${frequent.name}」的$subject集中在哪几天？',
    if (active.length > 1) '近30天「${top.name}」和「${active[1].name}」各占$subject多少？',
    '近30天最大一笔$subject是什么？',
  ];
  return questions.take(3).toList();
}

Stream<List<String>> watchRecentQuestions(AppDatabase db, DateTime now) async* {
  final end = DateTime(now.year, now.month, now.day + 1);
  final start = DateTime(now.year, now.month, now.day - 29);
  final current = LedgerDateRange(start, end);
  final comparison = LedgerDateRange(
    DateTime(start.year, start.month, start.day - 30),
    start,
  );
  await for (final rows in db.watchCategoryDeltas(
    current: current,
    comparison: comparison,
    kind: 0,
  )) {
    final expenses = recentQuestions(rows);
    if (expenses.isNotEmpty) {
      yield expenses;
    } else {
      yield recentQuestions(
        await db.categoryDeltasIn(
          current: current,
          comparison: comparison,
          kind: 1,
        ),
        income: true,
      );
    }
  }
}

/// 只解释已记录的变化。对照期无支出时不给出涨跌判断。
String? spendingInsight(
  List<CategoryDelta> rows, {
  required String previousLabel,
  required bool grouped,
}) {
  final current = rows.fold(0, (n, row) => n + row.currentCents);
  if (current == 0) return null;
  String money(int amount) => formatMoney(amount, grouped: grouped);
  final previous = rows.fold(0, (n, row) => n + row.comparisonCents);
  final top = rows.reduce((a, b) => a.currentCents >= b.currentCents ? a : b);
  final delta = current - previous;
  if (previous == 0 || rows.every((row) => row.deltaCents == 0)) {
    if (top.currentCents == current && top.currentCount == 1) {
      return '本期只记录了 1 笔「${top.name}」支出，${money(current)}。';
    }
    final share = (100 * top.currentCents / current)
        .toStringAsFixed(1)
        .replaceFirst(RegExp(r'\.0$'), '');
    final avg = top.currentCount > 1
        ? '，平均每笔${money((top.currentCents / top.currentCount).round())}'
        : '';
    return '「${top.name}」占本期支出的 $share%$avg。';
  }
  final driver = rows.reduce((a, b) {
    final order = a.deltaCents.compareTo(b.deltaCents);
    return (delta < 0 ? order <= 0 : order >= 0) ? a : b;
  });
  final change = delta == 0
      ? '持平'
      : '${delta > 0 ? "多" : "少"}花 ${money(delta.abs())}';
  final direction = driver.deltaCents > 0 ? '增加' : '减少';
  final frequency = driver.currentCount == driver.comparisonCount
      ? '笔数不变'
      : '从 ${driver.comparisonCount} 笔变为 ${driver.currentCount} 笔';
  return '本期支出$previousLabel$change。「${driver.name}」$direction ${money(driver.deltaCents.abs())}，$frequency。';
}
