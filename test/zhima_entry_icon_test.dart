import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:ligy_tally/core/database/app_database.dart';
import 'package:ligy_tally/core/storage/storage_usage.dart';
import 'package:ligy_tally/core/theme/app_theme.dart';
import 'package:ligy_tally/core/utils/ledger_date.dart';
import 'package:ligy_tally/features/ai/presentation/zhima.dart';
import 'package:ligy_tally/features/ledger/application/providers.dart';
import 'package:ligy_tally/features/ledger/presentation/ledger_screen.dart';
import 'package:ligy_tally/features/ledger/presentation/transaction_editor.dart';
import 'package:ligy_tally/features/settings/presentation/settings_screen.dart';
import 'package:ligy_tally/features/statistics/presentation/category_transactions_sheet.dart';
import 'package:ligy_tally/features/statistics/presentation/statistics_screen.dart';
import 'package:ligy_tally/shared/widgets/app_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  String assetOf(WidgetTester tester, Finder finder) {
    final image = tester.widget<Image>(finder);
    return (image.image as AssetImage).assetName;
  }

  void expectInside(Rect inner, Rect outer) {
    expect(inner.left, greaterThanOrEqualTo(outer.left - 0.1));
    expect(inner.top, greaterThanOrEqualTo(outer.top - 0.1));
    expect(inner.right, lessThanOrEqualTo(outer.right + 0.1));
    expect(inner.bottom, lessThanOrEqualTo(outer.bottom + 0.1));
  }

  void expectCentered(Rect inner, Rect outer) {
    expect(inner.center.dx, closeTo(outer.center.dx, 0.1));
    expect(inner.center.dy, closeTo(outer.center.dy, 0.1));
  }

  final heads = ZhimaAvatar.values.map((avatar) => avatar.asset).toSet();

  group('ZhimaEntryIcon', () {
    test('页头 28，内联 24，线标仍是 22', () {
      expect(ZhimaEntryIcon.headerSize, 28);
      expect(ZhimaEntryIcon.inlineSize, 24);
      expect(const ZhimaEntryIcon().size, ZhimaEntryIcon.headerSize);
      expect(ZhimaEntryIcon.headerSize, lessThan(kAppHeaderActionSize));
      expect(kAppHeaderIconSize, 22);
    });

    testWidgets('三张头像都能固定展示', (tester) async {
      for (final avatar in ZhimaAvatar.values) {
        await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
        await tester.pumpWidget(
          MaterialApp(
            home: Center(child: ZhimaEntryIcon(avatar: avatar, size: 20)),
          ),
        );
        final image = tester.widget<Image>(find.byType(Image));
        expect((image.image as AssetImage).assetName, avatar.asset);
        expect(image.width, 20);
        expect(image.height, 20);
        expect(image.excludeFromSemantics, isTrue);
      }
    });

    testWidgets('未指定时落在三张对话头像里，重绘和滚动不换', (tester) async {
      final key = GlobalKey<_PairState>();
      await tester.pumpWidget(MaterialApp(home: _Pair(key: key)));

      String side(String name) => assetOf(
        tester,
        find.descendant(
          of: find.byKey(ValueKey(name)),
          matching: find.byType(Image),
        ),
      );

      final left = side('left');
      final right = side('right');
      expect(heads, contains(left));
      expect(heads, contains(right));
      expect(left, isNot(contains('morning')));
      expect(right, isNot(contains('/day.png')));

      for (var i = 0; i < 6; i++) {
        key.currentState!.rebuild();
        await tester.pump();
        expect(side('left'), left);
        expect(side('right'), right);
      }

      await tester.drag(find.byType(ListView), const Offset(0, -240));
      await tester.pump();
      expect(side('left'), left);
      expect(side('right'), right);
    });

    testWidgets('传入 avatar 后跟着参数走，清空参数仍留在上一张', (tester) async {
      final key = GlobalKey<_HarnessState>();
      await tester.pumpWidget(MaterialApp(home: _Harness(key: key)));
      final rolled = assetOf(tester, find.byType(Image));
      expect(heads, contains(rolled));

      key.currentState!.rebuild();
      await tester.pump();
      expect(assetOf(tester, find.byType(Image)), rolled);

      key.currentState!.show(ZhimaAvatar.saved);
      await tester.pump();
      expect(assetOf(tester, find.byType(Image)), ZhimaAvatar.saved.asset);

      key.currentState!.show(ZhimaAvatar.thinking);
      await tester.pump();
      expect(assetOf(tester, find.byType(Image)), ZhimaAvatar.thinking.asset);

      key.currentState!.show(null);
      await tester.pump();
      expect(assetOf(tester, find.byType(Image)), ZhimaAvatar.thinking.asset);
    });

    testWidgets('有语义标签时读得出，浅色和深色都不染色', (tester) async {
      for (final brightness in Brightness.values) {
        var taps = 0;
        await tester.pumpWidget(
          MaterialApp(
            theme: buildMaterialTheme(brightness),
            builder: (context, child) => FTheme(
              data: buildForuiTheme(brightness: brightness),
              child: child!,
            ),
            home: Scaffold(
              body: Center(
                child: AppHeaderAction.mark(
                  mark: const ZhimaEntryIcon(
                    avatar: ZhimaAvatar.listening,
                    semanticLabel: '芝麻',
                  ),
                  tooltip: 'AI 助手',
                  onTap: () => taps++,
                ),
              ),
            ),
          ),
        );
        final button = find.byTooltip('AI 助手');
        expect(button, findsOneWidget);
        expect(find.byType(ColorFiltered), findsNothing);
        final image = tester.widget<Image>(find.byType(Image));
        expect(
          (image.image as AssetImage).assetName,
          ZhimaAvatar.listening.asset,
        );
        expect(image.semanticLabel, '芝麻');
        expect(tester.getSize(button), const Size.square(kAppHeaderActionSize));
        final imageRect = tester.getRect(find.byType(Image));
        final buttonRect = tester.getRect(button);
        expect(imageRect.width, ZhimaEntryIcon.headerSize);
        expect(imageRect.height, ZhimaEntryIcon.headerSize);
        expectCentered(imageRect, buttonRect);
        expectInside(imageRect, buttonRect);
        await tester.tap(button);
        expect(taps, 1);
      }
    });

    testWidgets('禁用时热区还在，头像不换', (tester) async {
      final key = GlobalKey<_GateState>();
      await tester.pumpWidget(
        MaterialApp(
          theme: buildMaterialTheme(Brightness.light),
          builder: (context, child) =>
              FTheme(data: buildForuiTheme(), child: child!),
          home: Scaffold(
            body: Center(child: _Gate(key: key)),
          ),
        ),
      );
      final before = assetOf(tester, find.byType(Image));
      expect(heads, contains(before));
      expect(tester.getSize(find.byTooltip('问问 AI')), const Size.square(40));
      for (var i = 0; i < 8; i++) {
        key.currentState!.toggle();
        await tester.pump();
        expect(assetOf(tester, find.byType(Image)), before);
        expect(tester.getSize(find.byTooltip('问问 AI')), const Size.square(40));
      }
    });
  });

  group('页面入口', () {
    Future<void> settle(WidgetTester tester) async {
      await tester.pump();
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 300));
      }
    }

    Widget themed(Widget home) {
      final forui = buildForuiTheme();
      return MaterialApp(
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN')],
        localizationsDelegates: const [
          FLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        theme: forui.toApproximateMaterialTheme(),
        builder: (context, child) => FTheme(
          data: forui,
          child: FToaster(child: child!),
        ),
        home: home,
      );
    }

    testWidgets('明细页右上角与搜索按钮对齐，滚动不换头像', (tester) async {
      final database = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [databaseProvider.overrideWithValue(database)],
          child: themed(const Scaffold(body: LedgerScreen())),
        ),
      );
      await settle(tester);

      final ai = find.byTooltip('AI 助手');
      final search = find.byTooltip('搜索');
      expect(
        find.descendant(of: ai, matching: find.byType(ZhimaEntryIcon)),
        findsOneWidget,
      );
      expect(find.byIcon(FLucideIcons.hatGlasses), findsNothing);
      final before = assetOf(
        tester,
        find.descendant(of: ai, matching: find.byType(Image)),
      );
      expect(heads, contains(before));
      expect(tester.getSize(ai), const Size.square(kAppHeaderActionSize));
      final aiRect = tester.getRect(ai);
      final searchRect = tester.getRect(search);
      expect(aiRect.center.dy, closeTo(searchRect.center.dy, 0.5));
      final imageRect = tester.getRect(
        find.descendant(of: ai, matching: find.byType(Image)),
      );
      expect(imageRect.width, ZhimaEntryIcon.headerSize);
      expect(imageRect.height, ZhimaEntryIcon.headerSize);
      expectCentered(imageRect, aiRect);
      expectInside(imageRect, aiRect);
      expect(aiRect.top, greaterThanOrEqualTo(0));
      expect(aiRect.bottom, lessThanOrEqualTo(kAppHeaderExpandedHeight));
      expect(
        tester
            .widget<Icon>(
              find.descendant(of: search, matching: find.byType(Icon)),
            )
            .size,
        kAppHeaderIconSize,
      );

      await tester.drag(find.byType(CustomScrollView), const Offset(0, -280));
      await tester.pump();
      expect(
        assetOf(tester, find.descendant(of: ai, matching: find.byType(Image))),
        before,
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(Duration.zero);
    });

    testWidgets('编辑账单右上角与删除按钮对齐', (tester) async {
      tester.view.physicalSize = const Size(1200, 2700);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);

      final database = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      final categories = await database.exportCategories();
      final category = categories.firstWhere(
        (item) => item.kind == 0 && item.level == 1,
      );
      final now = DateTime.now();
      await database.saveTransaction(
        entry: TransactionsCompanion.insert(
          id: 'edit-ai',
          kind: 0,
          amountCents: 2500,
          categoryId: category.id,
          accountingDate: dateKey(now),
          occurredAt: now.millisecondsSinceEpoch,
          createdAt: now.millisecondsSinceEpoch,
          updatedAt: now.millisecondsSinceEpoch,
        ),
        newImages: const [],
        removedImageIds: const {},
      );
      final item = (await database.transactionsByIds(['edit-ai'])).single;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [databaseProvider.overrideWithValue(database)],
          child: themed(TransactionEditor(existing: item)),
        ),
      );
      await settle(tester);

      final ai = find.byTooltip('问问 AI');
      expect(
        find.descendant(of: ai, matching: find.byType(ZhimaEntryIcon)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: ai, matching: find.byIcon(FLucideIcons.sparkles)),
        findsNothing,
      );
      expect(tester.getSize(ai), const Size.square(kAppHeaderActionSize));
      final aiRect = tester.getRect(ai);
      final delete = find.byTooltip('删除账单');
      expect(aiRect.center.dy, closeTo(tester.getRect(delete).center.dy, 0.5));
      final imageRect = tester.getRect(
        find.descendant(of: ai, matching: find.byType(Image)),
      );
      expect(imageRect.width, ZhimaEntryIcon.headerSize);
      expect(imageRect.height, ZhimaEntryIcon.headerSize);
      expectCentered(imageRect, aiRect);
      expectInside(imageRect, aiRect);
      expect(imageRect.top, greaterThanOrEqualTo(0));
      expect(imageRect.bottom, lessThanOrEqualTo(kAppHeaderHeight));
      expect(
        tester.widget<Icon>(find.byIcon(FLucideIcons.trash2)).size,
        kAppHeaderIconSize,
      );
      expect(
        heads,
        contains(
          assetOf(
            tester,
            find.descendant(of: ai, matching: find.byType(Image)),
          ),
        ),
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(Duration.zero);
    });

    testWidgets('统计页切换周期后页头保持原头像，消费洞察标题无头像', (tester) async {
      tester.view.physicalSize = const Size(1000, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final database = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      final categories = await database.exportCategories();
      final category = categories.firstWhere(
        (item) => item.kind == 0 && item.level == 1,
      );
      final now = DateTime.now();
      await database.saveTransaction(
        entry: TransactionsCompanion.insert(
          id: 'insight-ai',
          kind: 0,
          amountCents: 8800,
          categoryId: category.id,
          accountingDate: dateKey(now),
          occurredAt: now.millisecondsSinceEpoch,
          createdAt: now.millisecondsSinceEpoch,
          updatedAt: now.millisecondsSinceEpoch,
        ),
        newImages: const [],
        removedImageIds: const {},
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [databaseProvider.overrideWithValue(database)],
          child: themed(const Scaffold(body: StatisticsScreen())),
        ),
      );
      await settle(tester);

      final header = find.descendant(
        of: find.byTooltip('问问 AI'),
        matching: find.byType(Image),
      );
      final insightRow = find
          .ancestor(of: find.text('消费洞察'), matching: find.byType(Row))
          .first;
      expect(find.text('消费洞察'), findsOneWidget);
      expect(find.text('芝麻解读'), findsOneWidget);
      expect(
        find.descendant(of: insightRow, matching: find.text('芝麻解读')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: insightRow,
          matching: find.byIcon(FLucideIcons.chevronRight),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: insightRow, matching: find.byType(ZhimaEntryIcon)),
        findsNothing,
      );
      expect(
        find.descendant(of: insightRow, matching: find.byType(Image)),
        findsNothing,
      );
      final headerAsset = assetOf(tester, header);
      expect(heads, contains(headerAsset));
      expect(tester.widget<Image>(header).width, ZhimaEntryIcon.headerSize);
      expect(tester.widget<Image>(header).height, ZhimaEntryIcon.headerSize);
      expect(find.byType(ZhimaEntryIcon), findsOneWidget);
      final headerButton = tester.getRect(find.byTooltip('问问 AI'));
      final headerRect = tester.getRect(header);
      expectCentered(headerRect, headerButton);
      expectInside(headerRect, headerButton);
      expect(headerRect.top, greaterThanOrEqualTo(0));
      expect(headerRect.bottom, lessThanOrEqualTo(kAppHeaderExpandedHeight));
      expect(
        tester.getRect(find.text('消费洞察')).left,
        closeTo(tester.getRect(find.text('本期趋势')).left, 0.5),
      );
      expect(
        tester.widget<Icon>(find.byIcon(FLucideIcons.filter)).size,
        kAppHeaderIconSize,
      );

      for (final label in ['年', '月', '年']) {
        await tester.tap(find.text(label));
        await settle(tester);
        expect(assetOf(tester, header), headerAsset);
        expect(find.text('消费洞察'), findsOneWidget);
        expect(find.text('芝麻解读'), findsOneWidget);
        final insightAfter = find
            .ancestor(of: find.text('消费洞察'), matching: find.byType(Row))
            .first;
        expect(
          find.descendant(
            of: insightAfter,
            matching: find.byType(ZhimaEntryIcon),
          ),
          findsNothing,
        );
        expect(find.byType(ZhimaEntryIcon), findsOneWidget);
      }

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(Duration.zero);
    });

    testWidgets('分类明细弹窗的问问 AI 使用芝麻头像', (tester) async {
      tester.view.physicalSize = const Size(1200, 2400);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);

      final database = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      final categories = await database.exportCategories();
      final category = categories.firstWhere(
        (item) => item.kind == 0 && item.level == 1,
      );
      final range = monthRange(DateTime.now());

      await tester.pumpWidget(
        ProviderScope(
          overrides: [databaseProvider.overrideWithValue(database)],
          child: themed(
            Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: TextButton(
                    onPressed: () => showCategoryTransactionsSheet(
                      context,
                      categoryId: category.id,
                      categoryName: category.name,
                      periods: [
                        StatsSheetPeriod(range: range, rangeLabel: '本期'),
                      ],
                      kind: 0,
                      color: const Color(0xFF5190F2),
                      trendSpans: [PeriodSpan(range: range, label: '本期')],
                      trendCaption: '最近 6 个月',
                    ),
                    child: const Text('打开'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开'));
      await settle(tester);

      final ai = find.byTooltip('问问 AI');
      expect(ai, findsOneWidget);
      expect(
        find.descendant(of: ai, matching: find.byType(ZhimaEntryIcon)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: ai, matching: find.byIcon(FLucideIcons.sparkles)),
        findsNothing,
      );
      expect(tester.getSize(ai), const Size.square(kAppHeaderActionSize));
      final aiRect = tester.getRect(ai);
      final image = find.descendant(of: ai, matching: find.byType(Image));
      final imageRect = tester.getRect(image);
      expect(imageRect.width, ZhimaEntryIcon.headerSize);
      expect(imageRect.height, ZhimaEntryIcon.headerSize);
      expectCentered(imageRect, aiRect);
      expectInside(imageRect, aiRect);
      final headerRow = find.ancestor(of: ai, matching: find.byType(Row)).first;
      final name = find.descendant(
        of: headerRow,
        matching: find.text(category.name),
      );
      expect(imageRect.center.dy, closeTo(tester.getRect(name).center.dy, 0.5));
      expectInside(aiRect, tester.getRect(headerRow));
      final sheet = find
          .ancestor(of: ai, matching: find.byType(Material))
          .first;
      expectInside(aiRect, tester.getRect(sheet));
      expect(heads, contains(assetOf(tester, image)));

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(Duration.zero);
    });

    testWidgets('启动页面的 AI 页用芝麻头像，首页和记账页仍是线标', (tester) async {
      tester.view.physicalSize = const Size(1200, 2600);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);

      final database = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(database),
            storageUsageProvider.overrideWith(_QuietUsage.new),
          ],
          child: themed(const Scaffold(body: SettingsScreen())),
        ),
      );
      await settle(tester);
      await tester.tap(find.text('启动页面'));
      await settle(tester);

      expect(find.text('AI页'), findsOneWidget);
      expect(find.byIcon(FLucideIcons.hatGlasses), findsNothing);
      expect(find.byIcon(FLucideIcons.home), findsOneWidget);
      expect(find.byIcon(FLucideIcons.squarePen), findsOneWidget);
      final row = find
          .ancestor(of: find.text('AI页'), matching: find.byType(InkWell))
          .first;
      final icon = find.descendant(
        of: row,
        matching: find.byType(ZhimaEntryIcon),
      );
      expect(icon, findsOneWidget);
      expect(
        tester.widget<ZhimaEntryIcon>(icon).size,
        ZhimaEntryIcon.inlineSize,
      );
      final image = find.descendant(of: row, matching: find.byType(Image));
      final imageRect = tester.getRect(image);
      expect(imageRect.width, ZhimaEntryIcon.inlineSize);
      expect(imageRect.height, ZhimaEntryIcon.inlineSize);
      final badge = find
          .descendant(of: row, matching: find.byType(Container))
          .first;
      final badgeRect = tester.getRect(badge);
      expect(badgeRect.size, const Size.square(32));
      expectCentered(imageRect, badgeRect);
      expectInside(imageRect, badgeRect);
      final labelRect = tester.getRect(find.text('AI页'));
      expect(labelRect.center.dy, closeTo(imageRect.center.dy, 0.5));
      expect(labelRect.left - badgeRect.right, closeTo(12, 0.5));
      final homeRow = find
          .ancestor(
            of: find.byIcon(FLucideIcons.home),
            matching: find.byType(InkWell),
          )
          .first;
      expect(
        tester.getSize(row).height,
        closeTo(tester.getSize(homeRow).height, 0.5),
      );
      expect(tester.widget<Icon>(find.byIcon(FLucideIcons.home)).size, 17);
      expect(tester.widget<Icon>(find.byIcon(FLucideIcons.squarePen)).size, 17);
      expect(heads, contains(assetOf(tester, image)));

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(Duration.zero);
    });
  });
}

class _Pair extends StatefulWidget {
  const _Pair({super.key});

  @override
  State<_Pair> createState() => _PairState();
}

class _PairState extends State<_Pair> {
  int _n = 0;

  void rebuild() => setState(() => _n++);

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text('$_n'),
        const Row(
          children: [
            ZhimaEntryIcon(key: ValueKey('left')),
            ZhimaEntryIcon(key: ValueKey('right')),
          ],
        ),
        Expanded(
          child: ListView(
            children: [
              for (var i = 0; i < 20; i++)
                SizedBox(height: 48, child: Text('row $i')),
            ],
          ),
        ),
      ],
    );
  }
}

class _Harness extends StatefulWidget {
  const _Harness({super.key});

  @override
  State<_Harness> createState() => _HarnessState();
}

class _HarnessState extends State<_Harness> {
  ZhimaAvatar? _avatar;
  int _n = 0;

  void rebuild() => setState(() => _n++);

  void show(ZhimaAvatar? value) => setState(() => _avatar = value);

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text('$_n'),
        ZhimaEntryIcon(avatar: _avatar),
      ],
    );
  }
}

class _Gate extends StatefulWidget {
  const _Gate({super.key});

  @override
  State<_Gate> createState() => _GateState();
}

class _GateState extends State<_Gate> {
  bool _enabled = false;

  void toggle() => setState(() => _enabled = !_enabled);

  @override
  Widget build(BuildContext context) {
    return AppHeaderAction.mark(
      mark: const ZhimaEntryIcon(),
      tooltip: '问问 AI',
      onTap: _enabled ? () {} : null,
    );
  }
}

class _QuietUsage extends StorageUsageController {
  @override
  Future<StorageUsage> build() async {
    return const StorageUsage(
      imageBytes: 0,
      imageCount: 0,
      categoryIconBytes: 0,
      wallpaperBytes: 0,
      databaseBytes: 0,
      cacheBytes: 0,
      orphanBytes: 0,
      orphanFileCount: 0,
    );
  }
}
