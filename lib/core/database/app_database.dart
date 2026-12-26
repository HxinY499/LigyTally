import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

import '../utils/ledger_date.dart';
import 'default_categories.dart';

part 'app_database.g.dart';

@DataClassName('CategoryEntry')
class Categories extends Table {
  TextColumn get id => text()();
  IntColumn get kind => integer()();
  TextColumn get name => text()();
  TextColumn get iconKey => text()();
  TextColumn get parentId => text().nullable()();
  IntColumn get level => integer().withDefault(const Constant(1))();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  BoolColumn get isActive => boolean().withDefault(const Constant(true))();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

@DataClassName('TransactionEntry')
class Transactions extends Table {
  TextColumn get id => text()();
  IntColumn get kind => integer()();
  IntColumn get amountCents => integer()();
  TextColumn get categoryId => text().references(Categories, #id)();
  TextColumn get accountingDate => text()();
  IntColumn get occurredAt => integer()();
  TextColumn get note => text().withDefault(const Constant(''))();

  /// 现场记下的纬度。和 [locationLongitude] 成对出现，缺一即视为没有位置。
  RealColumn get locationLatitude => real().nullable()();
  RealColumn get locationLongitude => real().nullable()();

  /// 给人看的地点文案（逆地理预填或用户手改）。可空：有坐标但没地名时界面显示「已记录位置」。
  TextColumn get locationName => text().nullable()();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

@DataClassName('TransactionImageEntry')
class TransactionImages extends Table {
  TextColumn get id => text()();
  TextColumn get transactionId =>
      text().references(Transactions, #id, onDelete: KeyAction.cascade)();
  TextColumn get imagePath => text()();
  TextColumn get thumbnailPath => text()();
  TextColumn get mimeType => text().withDefault(const Constant('image/jpeg'))();
  IntColumn get width => integer().withDefault(const Constant(0))();
  IntColumn get height => integer().withDefault(const Constant(0))();
  IntColumn get sizeBytes => integer()();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  IntColumn get createdAt => integer()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// 记账模板：每月固定的房租、话费、工资这类账单，点一下就记一笔。
///
/// 只存「这笔账是什么」（收支、金额、分类、备注），不存日期、位置和图片——
/// 那些属于某一次记账，套用模板时取当下。
///
/// 分类删除时模板跟着删（cascade）：分类都没了，模板记出来的账无处可挂。
@DataClassName('TemplateEntry')
class TallyTemplates extends Table {
  TextColumn get id => text()();
  IntColumn get kind => integer()();
  IntColumn get amountCents => integer()();
  TextColumn get categoryId =>
      text().references(Categories, #id, onDelete: KeyAction.cascade)();
  TextColumn get note => text().withDefault(const Constant(''))();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

@DriftDatabase(
  tables: [Categories, Transactions, TransactionImages, TallyTemplates],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase() : super(driftDatabase(name: 'ligy_tally'));

  AppDatabase.forTesting(super.executor);

  @override
  int get schemaVersion => 7;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (migrator) async {
      await migrator.createAll();
      await _createChatTables();
      await _seedCategories();
    },
    onUpgrade: (migrator, from, to) async {
      if (from < 2) {
        await migrator.addColumn(categories, categories.parentId);
        await migrator.addColumn(categories, categories.level);
      }
      if (from < 3) {
        await _seedCategories(insertOrIgnore: true);
        final mappings = {
          ...legacyCategoryMapping,
          ...deprecatedCategoryMapping,
        };
        for (final mapping in mappings.entries) {
          if (mapping.key == mapping.value) continue;
          await customStatement(
            'UPDATE transactions SET category_id = ? WHERE category_id = ?',
            [mapping.value, mapping.key],
          );
        }
        final defaultIds = defaultCategorySeeds.map((seed) => seed.id).toSet();
        final obsoleteIds = mappings.keys
            .where((id) => !defaultIds.contains(id))
            .toList();
        await (delete(
          categories,
        )..where((row) => row.id.isIn(obsoleteIds))).go();
      }
      if (from < 4) {
        await migrator.addColumn(transactions, transactions.locationLatitude);
        await migrator.addColumn(transactions, transactions.locationLongitude);
        await migrator.addColumn(transactions, transactions.locationName);
      }
      if (from < 5) {
        await migrator.createTable(tallyTemplates);
      }
      if (from < 6) await _createChatTables();
      if (from >= 6 && from < 7) {
        await customStatement(
          'ALTER TABLE ai_chat_turns ADD COLUMN quote_json TEXT',
        );
      }
    },
    beforeOpen: (_) async {
      await customStatement('PRAGMA foreign_keys = ON');
    },
  );

  // 对话只保存在本机，不参与账本导出、替换和统计。
  Future<void> _createChatTables() async {
    await customStatement('''CREATE TABLE IF NOT EXISTS ai_chat_turns (
      seq INTEGER PRIMARY KEY AUTOINCREMENT, user_id TEXT UNIQUE NOT NULL,
      started INTEGER NOT NULL, ended INTEGER NOT NULL, day TEXT NOT NULL,
      complete INTEGER NOT NULL, question TEXT NOT NULL, answer TEXT NOT NULL,
      quote_json TEXT
    )''');
    await customStatement(
      'CREATE INDEX IF NOT EXISTS ai_chat_day ON ai_chat_turns(day,seq)',
    );
    await customStatement('''CREATE TABLE IF NOT EXISTS ai_chat_messages (
      turn_seq INTEGER NOT NULL REFERENCES ai_chat_turns(seq) ON DELETE CASCADE,
      position INTEGER NOT NULL, payload TEXT NOT NULL,
      PRIMARY KEY(turn_seq,position)
    )''');
    await customStatement('''CREATE TABLE IF NOT EXISTS ai_chat_actions (
      turn_seq INTEGER NOT NULL REFERENCES ai_chat_turns(seq) ON DELETE CASCADE,
      call_id TEXT NOT NULL, payload TEXT NOT NULL, PRIMARY KEY(turn_seq,call_id)
    )''');
    await customStatement('''CREATE TABLE IF NOT EXISTS ai_chat_segments (
      id INTEGER PRIMARY KEY AUTOINCREMENT, first_seq INTEGER NOT NULL,
      last_seq INTEGER NOT NULL, reason TEXT NOT NULL, day TEXT NOT NULL,
      state TEXT NOT NULL, summary TEXT NOT NULL, retry_after INTEGER NOT NULL DEFAULT 0,
      UNIQUE(last_seq,reason)
    )''');
    await customStatement('''CREATE TABLE IF NOT EXISTS ai_chat_imports (
      thread TEXT PRIMARY KEY
    )''');
  }

  Future<void> _seedCategories({bool insertOrIgnore = false}) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await batch((batch) {
      for (final seed in defaultCategorySeeds) {
        batch.insert(
          categories,
          CategoriesCompanion.insert(
            id: seed.id,
            kind: seed.kind,
            name: seed.name,
            iconKey: seed.iconKey,
            parentId: Value(seed.parentId),
            level: Value(seed.level),
            sortOrder: Value(seed.sortOrder),
            createdAt: now,
            updatedAt: now,
          ),
          mode: insertOrIgnore ? InsertMode.insertOrIgnore : InsertMode.insert,
        );
      }
    });
  }

  Stream<List<CategoryEntry>> watchCategories(
    int kind, {
    bool activeOnly = true,
  }) {
    final query = select(categories)
      ..where((row) => row.kind.equals(kind))
      ..orderBy([
        (row) => OrderingTerm.asc(row.level),
        (row) => OrderingTerm.asc(row.parentId),
        (row) => OrderingTerm.asc(row.sortOrder),
      ]);
    if (activeOnly) {
      query.where((row) => row.isActive.equals(true));
    }
    return query.watch();
  }

  /// 支出与收入的全部分类，支出在前。
  ///
  /// 给统计页的排除浮层用：那里排除的是分类，不是某一侧，两类得在同一份
  /// 列表里一路滑下去，而不是先让人在「支出 / 收入」之间切一下。
  Stream<List<CategoryEntry>> watchAllCategories({bool activeOnly = true}) {
    final query = select(categories)
      ..orderBy([
        (row) => OrderingTerm.asc(row.kind),
        (row) => OrderingTerm.asc(row.level),
        (row) => OrderingTerm.asc(row.parentId),
        (row) => OrderingTerm.asc(row.sortOrder),
      ]);
    if (activeOnly) {
      query.where((row) => row.isActive.equals(true));
    }
    return query.watch();
  }

  Future<void> addCategory({
    required String id,
    required int kind,
    required String name,
    String iconKey = 'other',
    String? parentId,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final maxSort = categories.sortOrder.max();
    final query = selectOnly(categories)..addColumns([maxSort]);
    query.where(
      categories.kind.equals(kind) &
          (parentId == null
              ? categories.parentId.isNull()
              : categories.parentId.equals(parentId)),
    );
    final result = await query.getSingle();
    await into(categories).insert(
      CategoriesCompanion.insert(
        id: id,
        kind: kind,
        name: name,
        iconKey: iconKey,
        parentId: Value(parentId),
        level: Value(parentId == null ? 1 : 2),
        sortOrder: Value((result.read(maxSort) ?? 0) + 1),
        createdAt: now,
        updatedAt: now,
      ),
    );
  }

  /// 按 [ids] 的顺序，把同一 scope 内的 `sortOrder` 重写成 `0..n-1`。
  ///
  /// scope 由列表里每一项共同决定：一级是 `(kind, parent_id IS NULL)`，
  /// 二级是 `(kind, parent_id = 该项的父级)`。不能跨层级、不能跨父级，
  /// 也不能漏掉同 scope 里的停用项——漏掉的那条会带着旧序号留在原位，
  /// 下次拖拽又会插回来。
  ///
  /// [ids] 少于 2 个是空操作：一张卡、一个格子没有可交换的位置。
  Future<void> reorderCategories(List<String> ids) async {
    if (ids.length < 2) return;
    await transaction(() async {
      final rows = await (select(
        categories,
      )..where((row) => row.id.isIn(ids))).get();
      if (rows.length != ids.length) {
        throw StateError('分类已变化，请重试');
      }
      final byId = {for (final row in rows) row.id: row};
      final first = byId[ids.first]!;
      for (final id in ids) {
        final row = byId[id]!;
        if (row.kind != first.kind ||
            row.parentId != first.parentId ||
            row.level != first.level) {
          throw StateError('不能跨层级排序');
        }
      }
      final scope =
          await (select(categories)..where(
                (row) =>
                    row.kind.equals(first.kind) &
                    (first.parentId == null
                        ? row.parentId.isNull()
                        : row.parentId.equals(first.parentId!)),
              ))
              .get();
      if (scope.length != ids.length) {
        throw StateError('分类已变化，请重试');
      }
      final now = DateTime.now().millisecondsSinceEpoch;
      await batch((batch) {
        for (var i = 0; i < ids.length; i++) {
          batch.update(
            categories,
            CategoriesCompanion(sortOrder: Value(i), updatedAt: Value(now)),
            where: (row) => row.id.equals(ids[i]),
          );
        }
      });
    });
  }

  /// 改分类的名称与图标。层级和归属不可改——分类一旦被账单引用，
  /// 换父级等于悄悄改写历史账单的归类，统计口径会前后不一致。
  Future<void> updateCategory({
    required String id,
    required String name,
    required String iconKey,
  }) {
    return (update(categories)..where((row) => row.id.equals(id))).write(
      CategoriesCompanion(
        name: Value(name),
        iconKey: Value(iconKey),
        updatedAt: Value(DateTime.now().millisecondsSinceEpoch),
      ),
    );
  }

  /// 同一层级下是否已有同名分类（[excludeId] 用于编辑时排除自己）。
  ///
  /// 放在数据层而不是界面层去 `_categories.any(...)`：界面手里只有当前
  /// kind 的列表，且停用项是否参与判重容易各处写法不一。重名会让记账时
  /// 的分类选择器出现两个一模一样的格子，必须统一在入口拦住。
  Future<bool> categoryNameExists({
    required int kind,
    required String name,
    String? parentId,
    String? excludeId,
  }) async {
    final query = select(categories)
      ..where(
        (row) =>
            row.kind.equals(kind) &
            row.name.equals(name) &
            (parentId == null
                ? row.parentId.isNull()
                : row.parentId.equals(parentId)),
      );
    final rows = await query.get();
    return rows.any((row) => row.id != excludeId);
  }

  /// 启用 / 停用分类。
  ///
  /// 返回 [CategoryToggleResult.lastRoot] 表示这次停用会让该收支类型
  /// 一个可用的一级分类都不剩——记账页的分类选择器会直接空掉，没法记账，
  /// 所以拦在这里。删除路径上早有同样的约束（[CategoryDeleteResult.lastRoot]），
  /// 停用只是「软删除」，不该能绕过它。
  Future<CategoryToggleResult> setCategoryActive(String id, bool active) {
    final now = DateTime.now().millisecondsSinceEpoch;
    return transaction(() async {
      final category = await (select(
        categories,
      )..where((row) => row.id.equals(id))).getSingle();
      if (!active && category.level == 1) {
        final rootCount = categories.id.count();
        final activeRoots =
            await (selectOnly(categories)
                  ..addColumns([rootCount])
                  ..where(
                    categories.kind.equals(category.kind) &
                        categories.level.equals(1) &
                        categories.isActive.equals(true),
                  ))
                .map((row) => row.read(rootCount) ?? 0)
                .getSingle();
        if (activeRoots <= 1) return CategoryToggleResult.lastRoot;
      }
      await (update(categories)..where((row) => row.id.equals(id))).write(
        CategoriesCompanion(isActive: Value(active), updatedAt: Value(now)),
      );
      if (active && category.parentId != null) {
        await (update(
          categories,
        )..where((row) => row.id.equals(category.parentId!))).write(
          CategoriesCompanion(
            isActive: const Value(true),
            updatedAt: Value(now),
          ),
        );
      }
      if (!active) {
        await (update(
          categories,
        )..where((row) => row.parentId.equals(id))).write(
          CategoriesCompanion(
            isActive: const Value(false),
            updatedAt: Value(now),
          ),
        );
      }
      return CategoryToggleResult.ok;
    });
  }

  Future<({Map<String, int> transactions, Map<String, int> templates})>
  categoryUsageCounts() async {
    final txRows = await customSelect(
      'SELECT category_id, COUNT(*) AS cnt FROM transactions GROUP BY category_id',
      readsFrom: {transactions},
    ).get();
    final tplRows = await customSelect(
      'SELECT category_id, COUNT(*) AS cnt FROM tally_templates GROUP BY category_id',
      readsFrom: {tallyTemplates},
    ).get();
    return (
      transactions: {
        for (final row in txRows)
          row.read<String>('category_id'): row.read<int>('cnt'),
      },
      templates: {
        for (final row in tplRows)
          row.read<String>('category_id'): row.read<int>('cnt'),
      },
    );
  }

  Future<CategoryDeleteResult> deleteCategory(String id) =>
      deleteCategories({id});

  Future<CategoryDeleteResult> deleteCategories(Set<String> targetIds) {
    if (targetIds.isEmpty) return Future.value(CategoryDeleteResult.deleted);
    return transaction(() async {
      final targets = await (select(
        categories,
      )..where((row) => row.id.isIn(targetIds))).get();
      if (targets.length != targetIds.length) {
        throw StateError('部分分类已不存在');
      }
      for (final kind in const [0, 1]) {
        final removingActiveRoots = targets
            .where((c) => c.kind == kind && c.level == 1 && c.isActive)
            .length;
        if (removingActiveRoots == 0) continue;
        final rootCount = categories.id.count();
        final activeRoots =
            await (selectOnly(categories)
                  ..addColumns([rootCount])
                  ..where(
                    categories.kind.equals(kind) &
                        categories.level.equals(1) &
                        categories.isActive.equals(true),
                  ))
                .map((row) => row.read(rootCount) ?? 0)
                .getSingle();
        if (activeRoots - removingActiveRoots < 1) {
          return CategoryDeleteResult.lastRoot;
        }
      }
      final parentIds = [
        for (final c in targets)
          if (c.level == 1) c.id,
      ];
      final childIds = parentIds.isEmpty
          ? const <String>[]
          : await (selectOnly(categories)
                  ..addColumns([categories.id])
                  ..where(categories.parentId.isIn(parentIds)))
                .map((row) => row.read(categories.id)!)
                .get();
      final ids = {...targetIds, ...childIds};
      final count = transactions.id.count();
      final usage =
          await (selectOnly(transactions)
                ..addColumns([count])
                ..where(transactions.categoryId.isIn(ids)))
              .map((row) => row.read(count) ?? 0)
              .getSingle();
      if (usage > 0) return CategoryDeleteResult.inUse;
      await (delete(categories)..where((row) => row.id.isIn(ids))).go();
      return CategoryDeleteResult.deleted;
    });
  }

  Future<void> replaceActiveCategoryConfig(List<CategoryEntry> rows) {
    return transaction(() async {
      await update(categories).write(
        CategoriesCompanion(
          isActive: const Value(false),
          updatedAt: Value(DateTime.now().millisecondsSinceEpoch),
        ),
      );
      await batch((batch) {
        batch.insertAllOnConflictUpdate(categories, rows);
      });
      // 模板引用的分类同账单一样保留：导入是批量替换，不该顺手把用户的
      // 模板删掉（分类删除会 cascade 到模板）。
      await customStatement('''
        DELETE FROM categories
        WHERE is_active = 0
          AND id NOT IN (
            SELECT category_id FROM transactions
            UNION SELECT category_id FROM tally_templates
          )
          AND id NOT IN (
            SELECT parent_id FROM categories
            WHERE id IN (
                SELECT category_id FROM transactions
                UNION SELECT category_id FROM tally_templates
              )
              AND parent_id IS NOT NULL
          )
      ''');
    });
  }

  Stream<List<LedgerItem>> watchTransactions(
    LedgerDateRange range, {
    int? kind,
  }) {
    final query =
        select(transactions).join([
            innerJoin(
              categories,
              categories.id.equalsExp(transactions.categoryId),
            ),
          ])
          ..where(
            transactions.accountingDate.isBiggerOrEqualValue(
                  dateKey(range.start),
                ) &
                transactions.accountingDate.isSmallerThanValue(
                  dateKey(range.endExclusive),
                ),
          )
          ..orderBy([OrderingTerm.desc(transactions.occurredAt)]);
    if (kind != null) {
      query.where(transactions.kind.equals(kind));
    }
    return query.watch().map(
      (rows) => rows
          .map(
            (row) => LedgerItem(
              transaction: row.readTable(transactions),
              category: row.readTable(categories),
            ),
          )
          .toList(),
    );
  }

  /// 区间内账单的一次性快照，按记账日、发生时间升序。
  ///
  /// [range] 为 null 表示全部账单——「导出全部」不该用 2000–2100 这种假区间
  /// 去碰运气，记账日一旦落在窗外就会被静默丢掉。
  ///
  /// 给 CSV 导出用：表格软件从上往下读应该是时间线，不是明细页那种最新在上。
  /// 和 [watchTransactions] 分开，是因为那边是 Stream、倒序，硬扭成升序快照会
  /// 让调用方看起来像在「订阅一份不会再变的列表」。
  Future<List<LedgerItem>> transactionsIn([LedgerDateRange? range]) async {
    final query = select(transactions).join([
      innerJoin(categories, categories.id.equalsExp(transactions.categoryId)),
    ]);
    if (range != null) {
      query.where(
        transactions.accountingDate.isBiggerOrEqualValue(dateKey(range.start)) &
            transactions.accountingDate.isSmallerThanValue(
              dateKey(range.endExclusive),
            ),
      );
    }
    query.orderBy([
      OrderingTerm.asc(transactions.accountingDate),
      OrderingTerm.asc(transactions.occurredAt),
    ]);
    final rows = await query.get();
    return [
      for (final row in rows)
        LedgerItem(
          transaction: row.readTable(transactions),
          category: row.readTable(categories),
        ),
    ];
  }

  /// 页内明细和全量合计在同一读事务中获取。最后按唯一 id 排序，避免
  /// 同一时间、同一金额的账单在翻页时跳动。查询值全部绑定为参数。
  Future<({List<LedgerItem> items, int count, int expense, int income})>
  searchTransactionPage({
    required LedgerDateRange range,
    required int offset,
    required int limit,
    required String sortBy,
    required List<String> tokens,
    required Set<String> excludedCategoryIds,
    int? kind,
    String? id,
    String? categoryId,
    int? amount,
    int? minAmount,
    int? maxAmount,
  }) => transaction(() async {
    final exclusion = _CategoryExclusion(excludedCategoryIds);
    final filters = <String>['t.accounting_date >= ?', 't.accounting_date < ?'];
    final variables = <Variable<Object>>[
      Variable.withString(dateKey(range.start)),
      Variable.withString(dateKey(range.endExclusive)),
    ];
    void filter(String sql, Variable<Object> value) {
      filters.add(sql);
      variables.add(value);
    }

    if (id != null) filter('t.id = ?', Variable.withString(id));
    if (kind != null) filter('t.kind = ?', Variable.withInt(kind));
    if (categoryId != null && categoryId.isNotEmpty) {
      filters.add('(c.id = ? OR c.parent_id = ?)');
      variables.addAll([
        Variable.withString(categoryId),
        Variable.withString(categoryId),
      ]);
    }
    if (amount != null) filter('t.amount_cents = ?', Variable.withInt(amount));
    if (minAmount != null) {
      filter('t.amount_cents >= ?', Variable.withInt(minAmount));
    }
    if (maxAmount != null) {
      filter('t.amount_cents <= ?', Variable.withInt(maxAmount));
    }
    for (final token in tokens) {
      filter(
        '''instr(lower(t.note || char(10) || c.name || char(10) ||
          coalesce(p.name, '') || char(10) || coalesce(t.location_name, '')), ?) > 0''',
        Variable.withString(token),
      );
    }
    variables.addAll(exclusion.keptVariables);
    final source =
        '''
      FROM transactions t JOIN categories c ON c.id = t.category_id
      ${tokens.isEmpty ? '' : 'LEFT JOIN categories p ON p.id = c.parent_id'}
      WHERE ${filters.join(' AND ')} ${exclusion.keptWhere}''';
    final order = switch (sortBy) {
      'time_asc' => 't.occurred_at ASC',
      'amount_desc' => 't.amount_cents DESC, t.occurred_at DESC',
      'amount_asc' => 't.amount_cents ASC, t.occurred_at DESC',
      'time_desc' => 't.occurred_at DESC',
      _ => throw ArgumentError('不支持的排序方式'),
    };
    final totals = await customSelect('''
      SELECT COUNT(*) AS n,
        COALESCE(SUM(CASE WHEN t.kind = 0 THEN t.amount_cents ELSE 0 END), 0) AS expense,
        COALESCE(SUM(CASE WHEN t.kind = 1 THEN t.amount_cents ELSE 0 END), 0) AS income
      $source''', variables: variables).getSingle();
    final rows = await customSelect(
      'SELECT t.id $source ORDER BY $order, t.id ASC LIMIT ? OFFSET ?',
      variables: [
        ...variables,
        Variable.withInt(limit),
        Variable.withInt(offset),
      ],
    ).get();
    final ids = rows.map((row) => row.read<String>('id')).toList();
    final byId = {
      for (final item in await transactionsByIds(ids))
        item.transaction.id: item,
    };
    return (
      items: [for (final id in ids) byId[id]!],
      count: totals.read<int>('n'),
      expense: totals.read<int>('expense'),
      income: totals.read<int>('income'),
    );
  });

  /// 按 id 取账单和分类，给批量删除、详情确认这类按 id 操作的入口用。
  ///
  /// 不返回不存在的 id：调用方必须自己比对「请求了哪些、实际拿到哪些」，
  /// 不能把缺失当成已删除。
  Future<List<LedgerItem>> transactionsByIds(Iterable<String> ids) async {
    final wanted = ids.toSet();
    if (wanted.isEmpty) return const [];
    final query = select(transactions).join([
      innerJoin(categories, categories.id.equalsExp(transactions.categoryId)),
    ])..where(transactions.id.isIn(wanted));
    final rows = await query.get();
    return [
      for (final row in rows)
        LedgerItem(
          transaction: row.readTable(transactions),
          category: row.readTable(categories),
        ),
    ];
  }

  /// 按 id 订阅账单。编辑或删除后，打开中的回执列表跟着刷新。
  Stream<List<LedgerItem>> watchTransactionsByIds(Iterable<String> ids) {
    final wanted = ids.toSet();
    if (wanted.isEmpty) return Stream.value(const []);
    final query = select(transactions).join([
      innerJoin(categories, categories.id.equalsExp(transactions.categoryId)),
    ])..where(transactions.id.isIn(wanted));
    return query.watch().map(
      (rows) => [
        for (final row in rows)
          LedgerItem(
            transaction: row.readTable(transactions),
            category: row.readTable(categories),
          ),
      ],
    );
  }

  /// 一次性快照：区间内按业务口径汇总的收支。
  ///
  /// 与 [watchSummary] 共用同一段 SQL 口径，AI 工具不要另写一套聚合。
  Future<LedgerSummary> summaryIn(
    LedgerDateRange range, {
    Set<String> excludedCategoryIds = const {},
  }) {
    return watchSummary(range, excludedCategoryIds: excludedCategoryIds).first;
  }

  /// 一次性快照：区间内某个收支类型的分类排行。
  ///
  /// 与 [watchCategoryTotals] 共用口径；AI 报出的分类金额才能和统计页对上。
  Future<List<CategoryTotal>> categoryTotalsIn(
    LedgerDateRange range,
    int kind, {
    Set<String> excludedCategoryIds = const {},
  }) {
    return watchCategoryTotals(
      range,
      kind,
      excludedCategoryIds: excludedCategoryIds,
    ).first;
  }

  /// 某个一级分类下的二级分类汇总（按金额降序）。
  ///
  /// 直接挂在一级分类本身上的账单（未选二级分类）会归为「××（未细分）」，
  /// 保证各子项相加严格等于统计页该一级分类的总额。
  Stream<List<CategoryTotal>> watchSubcategoryTotals(
    LedgerDateRange range, {
    required String rootCategoryId,
    required int kind,
    Set<String> excludedCategoryIds = const {},
  }) {
    final exclusion = _CategoryExclusion(excludedCategoryIds);
    return customSelect(
      '''
      SELECT c.id AS id,
             CASE
               WHEN c.id = ? AND EXISTS (
                 SELECT 1 FROM categories ch WHERE ch.parent_id = c.id
               ) THEN c.name || '（未细分）'
               ELSE c.name
             END AS name,
             c.icon_key AS icon_key,
             SUM(t.amount_cents) AS total,
             COUNT(*) AS entry_count
      FROM transactions t
      JOIN categories c ON c.id = t.category_id
      WHERE t.accounting_date >= ? AND t.accounting_date < ?
        AND t.kind = ?
        AND (c.id = ? OR c.parent_id = ?)
        ${exclusion.keptWhere}
      GROUP BY c.id, name, c.icon_key
      ORDER BY total DESC
      ''',
      variables: [
        Variable.withString(rootCategoryId),
        Variable.withString(dateKey(range.start)),
        Variable.withString(dateKey(range.endExclusive)),
        Variable.withInt(kind),
        Variable.withString(rootCategoryId),
        Variable.withString(rootCategoryId),
        ...exclusion.keptVariables,
      ],
      readsFrom: {transactions, categories},
    ).watch().map(
      (rows) => [
        for (final row in rows)
          CategoryTotal(
            categoryId: row.read<String>('id'),
            name: row.read<String>('name'),
            iconKey: row.read<String>('icon_key'),
            totalCents: row.read<int>('total'),
            entryCount: row.read<int>('entry_count'),
          ),
      ],
    );
  }

  Future<List<CategoryTotal>> subcategoryTotalsIn(
    LedgerDateRange range, {
    required String rootCategoryId,
    required int kind,
    Set<String> excludedCategoryIds = const {},
  }) {
    return watchSubcategoryTotals(
      range,
      rootCategoryId: rootCategoryId,
      kind: kind,
      excludedCategoryIds: excludedCategoryIds,
    ).first;
  }

  /// 按一级分类分组取出区间内实际有用到二级分类的子项明细。
  ///
  /// 只有当某个一级分类在本区间确实出现了二级分类账单时才返回它的拆分，
  /// 全挂在一级分类上的分类返回空（避免产生无意义的「××（未细分）100%」）。
  Future<Map<String, List<CategoryTotal>>> subcategoriesByRootIn(
    LedgerDateRange range,
    int kind, {
    Set<String> excludedCategoryIds = const {},
  }) async {
    final exclusion = _CategoryExclusion(excludedCategoryIds);
    final rows = await customSelect(
      '''
      SELECT COALESCE(c.parent_id, c.id) AS root_id,
             c.id AS id,
             CASE
               WHEN c.parent_id IS NULL THEN c.name || '（未细分）'
               ELSE c.name
             END AS name,
             c.icon_key AS icon_key,
             CASE WHEN c.parent_id IS NOT NULL THEN 1 ELSE 0 END AS is_child,
             SUM(t.amount_cents) AS total,
             COUNT(*) AS entry_count
      FROM transactions t
      JOIN categories c ON c.id = t.category_id
      WHERE t.accounting_date >= ? AND t.accounting_date < ?
        AND t.kind = ?
        ${exclusion.keptWhere}
      GROUP BY root_id, c.id, name, c.icon_key, is_child
      ORDER BY total DESC
      ''',
      variables: [
        Variable.withString(dateKey(range.start)),
        Variable.withString(dateKey(range.endExclusive)),
        Variable.withInt(kind),
        ...exclusion.keptVariables,
      ],
      readsFrom: {transactions, categories},
    ).get();

    final hasChild = <String>{};
    final grouped = <String, List<CategoryTotal>>{};
    for (final row in rows) {
      final rootId = row.read<String>('root_id');
      if (row.read<int>('is_child') == 1) hasChild.add(rootId);
      grouped
          .putIfAbsent(rootId, () => [])
          .add(
            CategoryTotal(
              categoryId: row.read<String>('id'),
              name: row.read<String>('name'),
              iconKey: row.read<String>('icon_key'),
              totalCents: row.read<int>('total'),
              entryCount: row.read<int>('entry_count'),
            ),
          );
    }
    grouped.removeWhere((rootId, _) => !hasChild.contains(rootId));
    return grouped;
  }

  Future<List<CategoryDelta>> categoryDeltasIn({
    required LedgerDateRange current,
    required LedgerDateRange comparison,
    required int kind,
    Set<String> excludedCategoryIds = const {},
  }) {
    return watchCategoryDeltas(
      current: current,
      comparison: comparison,
      kind: kind,
      excludedCategoryIds: excludedCategoryIds,
    ).first;
  }

  Future<List<TrendPoint>> trendIn(
    LedgerDateRange range, {
    required bool groupByMonth,
    String? categoryId,
    Set<String> excludedCategoryIds = const {},
  }) {
    return watchTrend(
      range,
      groupByMonth: groupByMonth,
      categoryId: categoryId,
      excludedCategoryIds: excludedCategoryIds,
    ).first;
  }

  /// 某个一级分类在区间内的账单明细，按发生时间倒序。
  ///
  /// 归属口径与 [watchCategoryTotals] 一致：交易挂在二级分类上时也算进它的
  /// 一级分类。只按 `category_id == rootCategoryId` 过滤会漏掉全部二级分类的
  /// 账单——排行里的合计是按 root 聚合的，两处口径必须相同，否则明细的
  /// 笔数/金额对不上排行行上的数字。
  ///
  /// 分类树只有两级（见 [watchCategoryTotals] 的 `COALESCE(parent_id, id)`），
  /// 所以「自身 or 父为 root」已覆盖全部情况。
  Stream<List<LedgerItem>> watchCategoryTransactions(
    LedgerDateRange range, {
    required String rootCategoryId,
    required int kind,
    Set<String> excludedCategoryIds = const {},
  }) {
    if (excludedCategoryIds.contains(rootCategoryId)) {
      return Stream.value(const []);
    }
    final query =
        select(transactions).join([
            innerJoin(
              categories,
              categories.id.equalsExp(transactions.categoryId),
            ),
          ])
          ..where(
            transactions.accountingDate.isBiggerOrEqualValue(
                  dateKey(range.start),
                ) &
                transactions.accountingDate.isSmallerThanValue(
                  dateKey(range.endExclusive),
                ) &
                transactions.kind.equals(kind) &
                (categories.id.equals(rootCategoryId) |
                    categories.parentId.equals(rootCategoryId)),
          )
          ..orderBy([OrderingTerm.desc(transactions.occurredAt)]);
    if (excludedCategoryIds.isNotEmpty) {
      query.where(categories.id.isNotIn(excludedCategoryIds));
    }
    return query.watch().map(
      (rows) => rows
          .map(
            (row) => LedgerItem(
              transaction: row.readTable(transactions),
              category: row.readTable(categories),
            ),
          )
          .toList(),
    );
  }

  /// [excludedCategoryIds] 非空时，收入、支出、笔数、有记录天数都不计入这些
  /// 分类。一级会连同它的二级一起去掉；二级只去掉自己。空集合保持全量口径。
  ///
  /// 这是统计页的分析镜头，首页的本月支出不传这个参数。
  Stream<LedgerSummary> watchSummary(
    LedgerDateRange range, {
    Set<String> excludedCategoryIds = const {},
  }) {
    final exclusion = _CategoryExclusion(excludedCategoryIds);
    final sql = exclusion.isEmpty
        ? '''
      SELECT
        COALESCE(SUM(CASE WHEN kind = 1 THEN amount_cents ELSE 0 END), 0) AS income,
        COALESCE(SUM(CASE WHEN kind = 0 THEN amount_cents ELSE 0 END), 0) AS expense,
        COUNT(*) AS entry_count,
        COUNT(DISTINCT accounting_date) AS active_days
      FROM transactions
      WHERE accounting_date >= ? AND accounting_date < ?
      '''
        : '''
      SELECT
        COALESCE(SUM(CASE WHEN t.kind = 1 THEN t.amount_cents ELSE 0 END), 0) AS income,
        COALESCE(SUM(CASE WHEN t.kind = 0 THEN t.amount_cents ELSE 0 END), 0) AS expense,
        COUNT(*) AS entry_count,
        COUNT(DISTINCT t.accounting_date) AS active_days
      FROM transactions t
      JOIN categories c ON c.id = t.category_id
      WHERE t.accounting_date >= ? AND t.accounting_date < ?
        ${exclusion.keptWhere}
      ''';
    return customSelect(
      sql,
      variables: [
        Variable.withString(dateKey(range.start)),
        Variable.withString(dateKey(range.endExclusive)),
        ...exclusion.keptVariables,
      ],
      readsFrom: exclusion.isEmpty
          ? {transactions}
          : {transactions, categories},
    ).watchSingle().map(
      (row) => LedgerSummary(
        incomeCents: row.read<int>('income'),
        expenseCents: row.read<int>('expense'),
        entryCount: row.read<int>('entry_count'),
        activeDayCount: row.read<int>('active_days'),
      ),
    );
  }

  /// 记账习惯的全量口径：总笔数、有账天数、连续记账天数。
  ///
  /// 一条 GROUP BY 同时给出笔数与去重日期集合，连续天数在内存里从今天
  /// （今天没记则从昨天）往前推。不带区间、不可排除：这是「一直以来的
  /// 习惯」，不跟随统计页的时间窗口与分类镜头。
  Stream<LedgerHabit> watchLedgerHabit() {
    return customSelect(
      'SELECT accounting_date AS day, COUNT(*) AS cnt '
      'FROM transactions GROUP BY accounting_date',
      readsFrom: {transactions},
    ).watch().map((rows) {
      final days = <String>{};
      var count = 0;
      for (final row in rows) {
        days.add(row.read<String>('day'));
        count += row.read<int>('cnt');
      }
      return LedgerHabit(
        entryCount: count,
        activeDayCount: days.length,
        streakDays: ledgerStreakDays(days, DateTime.now()),
      );
    });
  }

  Stream<List<CategoryTotal>> watchCategoryTotals(
    LedgerDateRange range,
    int kind, {
    Set<String> excludedCategoryIds = const {},
  }) {
    final exclusion = _CategoryExclusion(excludedCategoryIds);
    return customSelect(
      '''
      SELECT root.id, root.name, root.icon_key,
             SUM(t.amount_cents) AS total, COUNT(*) AS entry_count
      FROM transactions t
      JOIN categories c ON c.id = t.category_id
      JOIN categories root ON root.id = COALESCE(c.parent_id, c.id)
      WHERE t.accounting_date >= ? AND t.accounting_date < ? AND t.kind = ?
        ${exclusion.keptWhere}
      GROUP BY root.id, root.name, root.icon_key
      ORDER BY total DESC
      ''',
      variables: [
        Variable.withString(dateKey(range.start)),
        Variable.withString(dateKey(range.endExclusive)),
        Variable.withInt(kind),
        ...exclusion.keptVariables,
      ],
      readsFrom: {transactions, categories},
    ).watch().map(
      (rows) => rows
          .map(
            (row) => CategoryTotal(
              categoryId: row.read<String>('id'),
              name: row.read<String>('name'),
              iconKey: row.read<String>('icon_key'),
              totalCents: row.read<int>('total'),
              entryCount: row.read<int>('entry_count'),
            ),
          )
          .toList(),
    );
  }

  /// 一级分类在 [current] 与 [comparison] 两个区间内的金额对照。
  ///
  /// 归属口径与 [watchCategoryTotals] 完全一致（`COALESCE(parent_id, id)`），
  /// 所以两张卡上同一个分类的当期金额必然相等。
  ///
  /// 用一条 SQL 的 CASE WHEN 同时聚合两个区间，而不是订阅两次再在内存里 join：
  /// 只出现在其中一个区间的分类必须以「新增」或「归零」的形式出现，
  /// 分两次查再合并的话，这类分类要靠调用方补齐 key，很容易漏掉一侧。
  ///
  /// 两个区间不允许重叠（[comparison] 恒在 [current] 之前），否则同一笔账单
  /// 会被两列同时计入，差额失去意义。
  Stream<List<CategoryDelta>> watchCategoryDeltas({
    required LedgerDateRange current,
    required LedgerDateRange comparison,
    required int kind,
    Set<String> excludedCategoryIds = const {},
  }) {
    final currentStart = dateKey(current.start);
    final currentEnd = dateKey(current.endExclusive);
    final comparisonStart = dateKey(comparison.start);
    final comparisonEnd = dateKey(comparison.endExclusive);
    final exclusion = _CategoryExclusion(excludedCategoryIds);
    return customSelect(
      '''
      SELECT root.id AS id, root.name AS name, root.icon_key AS icon_key,
        COALESCE(SUM(CASE WHEN t.accounting_date >= ? AND t.accounting_date < ?
          THEN t.amount_cents ELSE 0 END), 0) AS current_total,
        COALESCE(SUM(CASE WHEN t.accounting_date >= ? AND t.accounting_date < ?
          THEN t.amount_cents ELSE 0 END), 0) AS comparison_total,
        COUNT(CASE WHEN t.accounting_date >= ? AND t.accounting_date < ? THEN 1 END) AS current_count,
        COUNT(CASE WHEN t.accounting_date >= ? AND t.accounting_date < ? THEN 1 END) AS comparison_count
      FROM transactions t
      JOIN categories c ON c.id = t.category_id
      JOIN categories root ON root.id = COALESCE(c.parent_id, c.id)
      WHERE t.kind = ?
        AND ((t.accounting_date >= ? AND t.accounting_date < ?)
          OR (t.accounting_date >= ? AND t.accounting_date < ?))
        ${exclusion.keptWhere}
      GROUP BY root.id, root.name, root.icon_key
      ''',
      // 顺序必须与 SQL 中 `?` 的出现顺序一致。
      variables: [
        Variable.withString(currentStart),
        Variable.withString(currentEnd),
        Variable.withString(comparisonStart),
        Variable.withString(comparisonEnd),
        Variable.withString(currentStart),
        Variable.withString(currentEnd),
        Variable.withString(comparisonStart),
        Variable.withString(comparisonEnd),
        Variable.withInt(kind),
        Variable.withString(currentStart),
        Variable.withString(currentEnd),
        Variable.withString(comparisonStart),
        Variable.withString(comparisonEnd),
        ...exclusion.keptVariables,
      ],
      readsFrom: {transactions, categories},
    ).watch().map(
      (rows) => rows
          .map(
            (row) => CategoryDelta(
              categoryId: row.read<String>('id'),
              name: row.read<String>('name'),
              iconKey: row.read<String>('icon_key'),
              currentCents: row.read<int>('current_total'),
              comparisonCents: row.read<int>('comparison_total'),
              currentCount: row.read<int>('current_count'),
              comparisonCount: row.read<int>('comparison_count'),
            ),
          )
          .toList(),
    );
  }

  Stream<List<TrendPoint>> watchTrend(
    LedgerDateRange range, {
    required bool groupByMonth,
    String? categoryId,
    Set<String> excludedCategoryIds = const {},
  }) {
    final exclusion = _CategoryExclusion(excludedCategoryIds);
    final scoped = categoryId != null && categoryId.isNotEmpty;
    final needsJoin = scoped || !exclusion.isEmpty;
    final bucket = !needsJoin
        ? (groupByMonth ? "substr(accounting_date, 1, 7)" : 'accounting_date')
        : (groupByMonth
              ? "substr(t.accounting_date, 1, 7)"
              : 't.accounting_date');
    final sql = !needsJoin
        ? '''
      SELECT $bucket AS bucket,
        COALESCE(SUM(CASE WHEN kind = 1 THEN amount_cents ELSE 0 END), 0) AS income,
        COALESCE(SUM(CASE WHEN kind = 0 THEN amount_cents ELSE 0 END), 0) AS expense
      FROM transactions
      WHERE accounting_date >= ? AND accounting_date < ?
      GROUP BY bucket
      ORDER BY bucket ASC
      '''
        : '''
      SELECT $bucket AS bucket,
        COALESCE(SUM(CASE WHEN t.kind = 1 THEN t.amount_cents ELSE 0 END), 0) AS income,
        COALESCE(SUM(CASE WHEN t.kind = 0 THEN t.amount_cents ELSE 0 END), 0) AS expense
      FROM transactions t
      JOIN categories c ON c.id = t.category_id
      WHERE t.accounting_date >= ? AND t.accounting_date < ?
        ${scoped ? 'AND (t.category_id = ? OR c.parent_id = ?)' : ''}
        ${exclusion.keptWhere}
      GROUP BY bucket
      ORDER BY bucket ASC
      ''';
    return customSelect(
      sql,
      variables: [
        Variable.withString(dateKey(range.start)),
        Variable.withString(dateKey(range.endExclusive)),
        if (scoped) ...[
          Variable.withString(categoryId),
          Variable.withString(categoryId),
        ],
        ...exclusion.keptVariables,
      ],
      readsFrom: !needsJoin ? {transactions} : {transactions, categories},
    ).watch().map(
      (rows) => rows
          .map(
            (row) => TrendPoint(
              bucket: row.read<String>('bucket'),
              incomeCents: row.read<int>('income'),
              expenseCents: row.read<int>('expense'),
            ),
          )
          .toList(),
    );
  }

  /// 近 [count] 个周期的支出/收入总额，用于"周期支出对比"柱状图。
  ///
  /// [ranges] 由调用方按周期类型（日/周/月/年）算好并按时间升序传入，
  /// 这里用一条 SQL 的 CASE WHEN 把每个区间聚合成一列，避免 N 次订阅。
  ///
  /// [rootCategoryId] 非空时只统计该一级分类及其二级分类，归集口径与
  /// [watchCategoryTotals] 一致，用于分类下钻面板里的走势。
  ///
  /// [excludedCategoryIds] 从支出柱和收入柱里一起拿掉这些分类，
  /// 一级会连同二级一起去掉。下钻时仍须排除被单独过滤的二级分类。
  Stream<List<PeriodBar>> watchPeriodBars(
    List<PeriodSpan> ranges, {
    String? rootCategoryId,
    Set<String> excludedCategoryIds = const {},
  }) {
    if (ranges.isEmpty) {
      return Stream.value(const <PeriodBar>[]);
    }
    final expenseCases = StringBuffer();
    final incomeCases = StringBuffer();
    final variables = <Variable<Object>>[];
    // 列名一律带 `t.` 前缀：分类过滤要 join categories，而它同样有 kind 列，
    // 裸列名会变成歧义引用。
    for (var i = 0; i < ranges.length; i++) {
      expenseCases.write(
        'COALESCE(SUM(CASE WHEN t.kind = 0 AND t.accounting_date >= ? AND t.accounting_date < ? THEN t.amount_cents ELSE 0 END), 0) AS e$i, ',
      );
      incomeCases.write(
        'COALESCE(SUM(CASE WHEN t.kind = 1 AND t.accounting_date >= ? AND t.accounting_date < ? THEN t.amount_cents ELSE 0 END), 0) AS n$i, ',
      );
    }
    // 变量顺序需与 SQL 中 `?` 出现顺序一致：先所有 expense 段，再所有 income 段。
    for (final span in ranges) {
      variables
        ..add(Variable.withString(dateKey(span.range.start)))
        ..add(Variable.withString(dateKey(span.range.endExclusive)));
    }
    for (final span in ranges) {
      variables
        ..add(Variable.withString(dateKey(span.range.start)))
        ..add(Variable.withString(dateKey(span.range.endExclusive)));
    }
    final overallStart = dateKey(ranges.first.range.start);
    final overallEnd = dateKey(ranges.last.range.endExclusive);
    variables
      ..add(Variable.withString(overallStart))
      ..add(Variable.withString(overallEnd));
    final scoped = rootCategoryId != null;
    if (scoped) variables.add(Variable.withString(rootCategoryId));
    final exclusion = _CategoryExclusion(excludedCategoryIds);
    if (!exclusion.isEmpty) variables.addAll(exclusion.keptVariables);
    final join = (scoped || !exclusion.isEmpty)
        ? 'JOIN categories c ON c.id = t.category_id '
        : '';
    return customSelect(
      'SELECT ${expenseCases.toString()}${incomeCases.toString().replaceAll(RegExp(r', $'), '')} '
      'FROM transactions t '
      '$join'
      'WHERE t.accounting_date >= ? AND t.accounting_date < ?'
      '${scoped ? ' AND COALESCE(c.parent_id, c.id) = ?' : ''}'
      '${exclusion.keptWhere}',
      variables: variables,
      readsFrom: (scoped || !exclusion.isEmpty)
          ? {transactions, categories}
          : {transactions},
    ).watchSingle().map((row) {
      return [
        for (var i = 0; i < ranges.length; i++)
          PeriodBar(
            label: ranges[i].label,
            expenseCents: row.read<int>('e$i'),
            incomeCents: row.read<int>('n$i'),
          ),
      ];
    });
  }

  Future<List<TransactionImageEntry>> imagesFor(String transactionId) {
    return (select(transactionImages)
          ..where((row) => row.transactionId.equals(transactionId))
          ..orderBy([(row) => OrderingTerm.asc(row.sortOrder)]))
        .get();
  }

  /// 一批账单各自的图片，按 [sortOrder] 排好。
  ///
  /// 导出带图表格时一行一次 [imagesFor] 会变成 N 次查询，按 id 一把捞回来
  /// 再分组。
  Future<Map<String, List<TransactionImageEntry>>> imagesGroupedFor(
    List<String> transactionIds,
  ) async {
    if (transactionIds.isEmpty) return const {};
    final rows =
        await (select(transactionImages)
              ..where((row) => row.transactionId.isIn(transactionIds))
              ..orderBy([
                (row) => OrderingTerm.asc(row.transactionId),
                (row) => OrderingTerm.asc(row.sortOrder),
              ]))
            .get();
    final grouped = <String, List<TransactionImageEntry>>{};
    for (final row in rows) {
      grouped.putIfAbsent(row.transactionId, () => []).add(row);
    }
    return grouped;
  }

  /// 一批账单各自挂了几张图。CSV 只记数量、不带文件。
  Future<Map<String, int>> imageCountsFor(List<String> transactionIds) async {
    if (transactionIds.isEmpty) return const {};
    final count = transactionImages.id.count();
    final rows =
        await (selectOnly(transactionImages)
              ..addColumns([transactionImages.transactionId, count])
              ..where(transactionImages.transactionId.isIn(transactionIds))
              ..groupBy([transactionImages.transactionId]))
            .get();
    return {
      for (final row in rows)
        row.read(transactionImages.transactionId)!: row.read(count) ?? 0,
    };
  }

  /// [range] 内每条账单首图的缩略图相对路径，键为账单 id。
  ///
  /// 明细列表要给有图的账单铺行背景。一行一次 [imagesFor] 会变成几十次查询，
  /// 所以按月一把捞回来在内存里配对；只留每条账单排序最靠前的那张，
  /// 后面的图列表用不上。
  Stream<Map<String, String>> watchFirstImagePaths(LedgerDateRange range) {
    final query =
        select(transactionImages).join([
            innerJoin(
              transactions,
              transactions.id.equalsExp(transactionImages.transactionId),
            ),
          ])
          ..where(
            transactions.accountingDate.isBiggerOrEqualValue(
                  dateKey(range.start),
                ) &
                transactions.accountingDate.isSmallerThanValue(
                  dateKey(range.endExclusive),
                ),
          )
          ..orderBy([OrderingTerm.asc(transactionImages.sortOrder)]);
    return query.watch().map((rows) {
      final paths = <String, String>{};
      for (final row in rows) {
        final image = row.readTable(transactionImages);
        paths.putIfAbsent(image.transactionId, () => image.thumbnailPath);
      }
      return paths;
    });
  }

  /// 全部账单图片。占用空间页用来浏览和批量删除。
  ///
  /// 只返回库里有记录的图，不扫磁盘：分类图标、缩略图副本、孤儿文件
  /// 都不该出现在「账单图」里。
  ///
  /// [sort] 决定顺序：默认新的在前、同一笔按 [sortOrder] 挨着；
  /// [LedgerImageSort.largest] 是给「腾空间」用的，先删最大的那几张
  /// 比按时间翻找有效得多。
  Stream<List<LedgerImageItem>> watchAllImages({
    LedgerImageSort sort = LedgerImageSort.newest,
  }) {
    final query =
        select(transactionImages).join([
          innerJoin(
            transactions,
            transactions.id.equalsExp(transactionImages.transactionId),
          ),
          // 连分类：图库按账单分组时要靠分类图标和名字认出「这是哪笔账」，
          // 光有日期和金额认不出来；跳去编辑这笔账也需要完整的 LedgerItem。
          innerJoin(
            categories,
            categories.id.equalsExp(transactions.categoryId),
          ),
        ])..orderBy([
          if (sort == LedgerImageSort.largest)
            OrderingTerm.desc(transactionImages.sizeBytes),
          OrderingTerm.desc(transactions.accountingDate),
          OrderingTerm.desc(transactions.occurredAt),
          OrderingTerm.asc(transactionImages.sortOrder),
        ]);
    return query.watch().map(
      (rows) => [
        for (final row in rows)
          LedgerImageItem(
            image: row.readTable(transactionImages),
            transaction: row.readTable(transactions),
            category: row.readTable(categories),
          ),
      ],
    );
  }

  Future<void> deleteImages(Set<String> ids) async {
    if (ids.isEmpty) return;
    await (delete(transactionImages)..where((row) => row.id.isIn(ids))).go();
  }

  /// 重压之后写回图片的实际尺寸与体积。
  ///
  /// 必须写回：占用空间的「平均每张」和图库的按大小排序都读这一列，
  /// 不更新的话重压完列表还按旧体积排，用户会以为没压。
  Future<void> updateImageMetrics({
    required String id,
    required int sizeBytes,
    required int width,
    required int height,
  }) async {
    await (update(transactionImages)..where((row) => row.id.equals(id))).write(
      TransactionImagesCompanion(
        sizeBytes: Value(sizeBytes),
        width: Value(width),
        height: Value(height),
      ),
    );
  }

  /// 回收数据库文件里的空闲页，让删除后的文件真正变小。
  ///
  /// VACUUM 会重建整个库文件，不能包在事务里，所以这里直接发裸语句。
  Future<void> compact() async {
    await customStatement('VACUUM');
  }

  Future<void> saveTransaction({
    required TransactionsCompanion entry,
    required List<TransactionImagesCompanion> newImages,
    required Set<String> removedImageIds,
  }) {
    return transaction(() async {
      await into(transactions).insertOnConflictUpdate(entry);
      if (removedImageIds.isNotEmpty) {
        await (delete(
          transactionImages,
        )..where((row) => row.id.isIn(removedImageIds))).go();
      }
      if (newImages.isNotEmpty) {
        await batch((batch) {
          batch.insertAll(transactionImages, newImages);
        });
      }
    });
  }

  Future<void> deleteTransaction(String id) async {
    await deleteTransactions({id});
  }

  /// 一次删多笔。图片行靠外键 cascade 跟着走。
  Future<void> deleteTransactions(Set<String> ids) async {
    if (ids.isEmpty) return;
    await (delete(transactions)..where((row) => row.id.isIn(ids))).go();
  }

  /// 主库文件的绝对路径。内存库没有文件，返回 null。
  ///
  /// 占用空间必须拿这条路径去读磁盘，不能用 `transaction_images.size_bytes`
  /// 加总：那一列只有原图，不含缩略图、分类图标和 WAL。
  Future<String?> mainDatabaseFilePath() async {
    final rows = await customSelect('PRAGMA database_list').get();
    for (final row in rows) {
      if (row.read<String>('name') != 'main') continue;
      final path = row.read<String>('file');
      if (path.isEmpty || path == ':memory:') return null;
      return path;
    }
    return null;
  }

  /// 全部模板连同分类，按 [TallyTemplates.sortOrder] 排。
  ///
  /// 不过滤停用分类：管理页要能看到它们才能改；记账面板自己筛。
  Stream<List<TemplateItem>> watchTemplates() {
    final query =
        select(tallyTemplates).join([
          innerJoin(
            categories,
            categories.id.equalsExp(tallyTemplates.categoryId),
          ),
        ])..orderBy([
          OrderingTerm.asc(tallyTemplates.sortOrder),
          OrderingTerm.asc(tallyTemplates.createdAt),
        ]);
    return query.watch().map(
      (rows) => [
        for (final row in rows)
          TemplateItem(
            template: row.readTable(tallyTemplates),
            category: row.readTable(categories),
          ),
      ],
    );
  }

  /// 新建或覆盖一个模板。新建时排到最后。
  Future<void> saveTemplate({
    String? existingId,
    required String newId,
    required int kind,
    required int amountCents,
    required String categoryId,
    required String note,
  }) {
    final now = DateTime.now().millisecondsSinceEpoch;
    return transaction(() async {
      if (existingId != null) {
        await (update(
          tallyTemplates,
        )..where((row) => row.id.equals(existingId))).write(
          TallyTemplatesCompanion(
            kind: Value(kind),
            amountCents: Value(amountCents),
            categoryId: Value(categoryId),
            note: Value(note),
            updatedAt: Value(now),
          ),
        );
        return;
      }
      final maxSort = tallyTemplates.sortOrder.max();
      final result = await (selectOnly(
        tallyTemplates,
      )..addColumns([maxSort])).getSingle();
      await into(tallyTemplates).insert(
        TallyTemplatesCompanion.insert(
          id: newId,
          kind: kind,
          amountCents: amountCents,
          categoryId: categoryId,
          note: Value(note),
          sortOrder: Value((result.read(maxSort) ?? -1) + 1),
          createdAt: now,
          updatedAt: now,
        ),
      );
    });
  }

  Future<void> deleteTemplate(String id) async {
    await (delete(tallyTemplates)..where((row) => row.id.equals(id))).go();
  }

  Future<List<CategoryEntry>> exportCategories() => select(categories).get();

  Future<List<TransactionEntry>> exportTransactions() =>
      select(transactions).get();

  Future<List<TransactionImageEntry>> exportImages() =>
      select(transactionImages).get();

  Future<List<TemplateEntry>> exportTemplates() => select(tallyTemplates).get();

  Future<void> replaceAllData({
    required List<CategoryEntry> categoryRows,
    required List<TransactionEntry> transactionRows,
    required List<TransactionImageEntry> imageRows,
    required List<TemplateEntry> templateRows,
  }) {
    return transaction(() async {
      await delete(tallyTemplates).go();
      await delete(transactionImages).go();
      await delete(transactions).go();
      await delete(categories).go();
      await batch((batch) {
        batch.insertAll(categories, categoryRows);
        batch.insertAll(transactions, transactionRows);
        batch.insertAll(transactionImages, imageRows);
        batch.insertAll(tallyTemplates, templateRows);
      });
    });
  }
}

enum CategoryDeleteResult { deleted, inUse, lastRoot }

/// 停用/启用的结果。[lastRoot] 表示停用后该收支类型没有可用一级分类了。
enum CategoryToggleResult { ok, lastRoot }

class LedgerItem {
  const LedgerItem({required this.transaction, required this.category});

  final TransactionEntry transaction;
  final CategoryEntry category;
}

class TemplateItem {
  const TemplateItem({required this.template, required this.category});

  final TemplateEntry template;
  final CategoryEntry category;

  /// 列表里的名字：备注优先，没写备注就用分类名。
  ///
  /// 不单独设名称字段：模板要和记账填的东西一致，备注本来就是用户给这笔账
  /// 起的名字，多一个框只会让人纠结两个框各写什么。
  String get title => template.note.isEmpty ? category.name : template.note;
}

class LedgerImageItem {
  const LedgerImageItem({
    required this.image,
    required this.transaction,
    required this.category,
  });

  final TransactionImageEntry image;
  final TransactionEntry transaction;
  final CategoryEntry category;

  /// 这张图所属的账单，可直接交给编辑页。
  LedgerItem get ledgerItem =>
      LedgerItem(transaction: transaction, category: category);
}

/// 图库的排序方式。
enum LedgerImageSort {
  /// 新的在前，同一笔的图挨在一起。翻找某笔账单的图时用这个。
  newest,

  /// 大的在前。腾空间时用这个。
  largest,
}

class LedgerSummary {
  const LedgerSummary({
    required this.incomeCents,
    required this.expenseCents,
    required this.entryCount,
    required this.activeDayCount,
  });

  final int incomeCents;
  final int expenseCents;
  final int entryCount;

  /// 区间内至少有一笔记录的天数。
  ///
  /// 用来暴露样本完整度：日均、环比、分类占比都建立在「这段时间记全了」
  /// 的前提上，而这个前提在页面上原本无处可查。
  final int activeDayCount;

  int get netCents => incomeCents - expenseCents;
}

/// 设置页「记账习惯」块的数据：全部历史累计，不随统计页区间变。
class LedgerHabit {
  const LedgerHabit({
    required this.entryCount,
    required this.activeDayCount,
    required this.streakDays,
  });

  /// 有效账单总条数。删除是物理删除，已删的不会留在表里。
  final int entryCount;

  /// 至少有一笔记账的不同日历日数量（按记账日 accounting_date）。
  final int activeDayCount;

  /// 截至今天连续有记账的天数；今天还没记时从昨天往前算。
  final int streakDays;
}

class CategoryTotal {
  const CategoryTotal({
    required this.categoryId,
    required this.name,
    required this.iconKey,
    required this.totalCents,
    required this.entryCount,
  });

  final String categoryId;
  final String name;
  final String iconKey;
  final int totalCents;
  final int entryCount;
}

/// 一个一级分类在「本期」与「对照期」的金额对照。
class CategoryDelta {
  const CategoryDelta({
    required this.categoryId,
    required this.name,
    required this.iconKey,
    required this.currentCents,
    required this.comparisonCents,
    this.currentCount = 0,
    this.comparisonCount = 0,
  });

  final String categoryId;
  final String name;
  final String iconKey;
  final int currentCents;
  final int comparisonCents;
  final int currentCount;
  final int comparisonCount;

  /// 正数表示本期比对照期多花（或多收）。
  int get deltaCents => currentCents - comparisonCents;

  /// 变化幅度。对照期为 0 时算不出比例，返回 null——
  /// 这种情况该显示「新增」而不是 100% 或 ∞。
  double? get ratio =>
      comparisonCents == 0 ? null : deltaCents / comparisonCents;
}

class TrendPoint {
  const TrendPoint({
    required this.bucket,
    required this.incomeCents,
    required this.expenseCents,
  });

  final String bucket;
  final int incomeCents;
  final int expenseCents;
}

/// 「周期支出对比」的输入：一个时间区间 + 展示用短标签（如 "8月" / "本周"）。
class PeriodSpan {
  const PeriodSpan({required this.range, required this.label});

  final LedgerDateRange range;
  final String label;
}

/// 「周期支出对比」的一根柱：某个周期的支出/收入合计。
class PeriodBar {
  const PeriodBar({
    required this.label,
    required this.expenseCents,
    required this.incomeCents,
  });

  final String label;
  final int expenseCents;
  final int incomeCents;
}

/// 统计查询共用的「按分类排除」SQL 片段。
///
/// [ids] 里的一级分类会连同二级一起去掉；二级只去掉自己。
/// 支出和收入一视同仁：排除的是分类，不是某一侧——名单里放一个收入分类，
/// 那笔收入就不该再出现在这一页的任何一个数里。
///
/// 空集合时所有片段都是空串，调用方保持原 SQL，避免无排除时多一次 JOIN。
class _CategoryExclusion {
  _CategoryExclusion(Set<String> ids)
    : ids = [
        for (final id in ids)
          if (id.isNotEmpty) id,
      ];

  final List<String> ids;
  bool get isEmpty => ids.isEmpty;

  String get _inPlaceholders => List.filled(ids.length, '?').join(', ');

  List<Variable<Object>> get variables => [
    for (final id in ids) Variable.withString(id),
  ];

  /// `category_id` 与 `parent_id` 各用一份 `?`，调用方必须接 [keptVariables]。
  List<Variable<Object>> get keptVariables => [...variables, ...variables];

  /// 已有 `FROM transactions t JOIN categories c` 时：留下未被排除的账单。
  String get keptWhere {
    if (isEmpty) return '';
    return ' AND t.category_id NOT IN ($_inPlaceholders)'
        " AND COALESCE(c.parent_id, '') NOT IN ($_inPlaceholders)";
  }
}
