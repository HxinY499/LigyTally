import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:ligy_tally/app/home_shell.dart';
import 'package:ligy_tally/core/appearance/appearance.dart';
import 'package:ligy_tally/core/database/app_database.dart';
import 'package:ligy_tally/core/preferences/summary_notifications.dart';
import 'package:ligy_tally/core/theme/app_theme.dart';
import 'package:ligy_tally/core/utils/ledger_date.dart';
import 'package:ligy_tally/features/ai/presentation/zhima.dart';
import 'package:ligy_tally/features/ledger/application/providers.dart';
import 'package:ligy_tally/shared/widgets/app_page_header.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 底栏第三个 tab 用芝麻头像，而不是线标。
///
/// 锁住三件事：头像来自入口头像集且切页、重绘、换底栏样式都不换；
/// 四个文字基线对齐；贴底（58）和悬浮（54）在有无安全区时都不把图标裁掉。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({summaryNotificationPrefsKey: ''});
  });

  const shares = MethodChannel('com.ligy.ligy_tally/image_shares');
  const labels = ['明细', '统计', '芝麻', '设置'];
  final heads = {for (final avatar in ZhimaAvatar.values) avatar.asset};

  Future<void> frames(WidgetTester tester) async {
    await tester.pump();
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Finder navRow() =>
      find.ancestor(of: find.text('芝麻'), matching: find.byType(Row)).first;

  Finder inNav(Finder matching) =>
      find.descendant(of: navRow(), matching: matching);

  Finder labelOf(String label) => inNav(find.text(label));

  double baselineOf(WidgetTester tester, String label) {
    final finder = labelOf(label);
    final text = tester.widget<Text>(finder);
    final painter = TextPainter(
      text: TextSpan(text: text.data, style: text.style),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(tester.element(finder)),
    )..layout();
    final offset = painter.computeDistanceToActualBaseline(
      TextBaseline.alphabetic,
    );
    painter.dispose();
    return tester.getTopLeft(finder).dy + offset;
  }

  void expectInside(Rect inner, Rect outer) {
    expect(inner.left, greaterThanOrEqualTo(outer.left - 0.1));
    expect(inner.top, greaterThanOrEqualTo(outer.top - 0.1));
    expect(inner.right, lessThanOrEqualTo(outer.right + 0.1));
    expect(inner.bottom, lessThanOrEqualTo(outer.bottom + 0.1));
  }

  void expectNavFits(
    WidgetTester tester, {
    required double rowHeight,
    required double rowBottom,
    double? capsuleHeight,
  }) {
    final rowRect = tester.getRect(navRow());
    expect(rowRect.height, closeTo(rowHeight, 0.1));
    expect(rowRect.bottom, closeTo(rowBottom, 0.5));
    final glass = find.ancestor(
      of: navRow(),
      matching: find.byType(AppChromeGlass),
    );
    final filter = find.ancestor(
      of: navRow(),
      matching: find.byType(BackdropFilter),
    );
    expect(filter, findsOneWidget);
    expect(tester.widget<AppChromeGlass>(glass).translucency, 1);
    final surface =
        tester
                .widget<DecoratedBox>(
                  find
                      .descendant(
                        of: filter,
                        matching: find.byType(DecoratedBox),
                      )
                      .first,
                )
                .decoration
            as BoxDecoration;
    expect(surface.color!.a, closeTo(0.82, 0.01));
    expect(surface.border, isNull, reason: '底栏不应带上页头的下沿分隔线');

    final page = find.byType(PageView).first;
    final bounds = tester.getRect(page);
    final blur = tester.getRect(filter);
    expect(bounds.bottom, 844, reason: '页面要延伸到毛玻璃后面');
    expect(
      MediaQuery.paddingOf(tester.element(page)).bottom,
      closeTo(bounds.bottom - blur.top, 0.1),
      reason: '底栏和安全区只避让一次',
    );
    if (capsuleHeight != null) {
      // 悬浮胶囊的高度含 1px 上下边；内容行在边框内侧。
      final capsule = find
          .ancestor(of: navRow(), matching: find.byType(Container))
          .first;
      final capsuleRect = tester.getRect(capsule);
      expect(capsuleRect.height, closeTo(capsuleHeight, 0.1));
      expectInside(rowRect, capsuleRect);
      expect(blur, capsuleRect);
      final clip = find
          .ancestor(of: filter, matching: find.byType(ClipRRect))
          .first;
      expect(
        tester.widget<ClipRRect>(clip).borderRadius,
        BorderRadius.circular(capsuleHeight / 2),
      );
    } else {
      expect(
        blur,
        Rect.fromLTRB(bounds.left, rowRect.top, bounds.right, bounds.bottom),
      );
    }

    final image = inNav(find.byType(Image));
    expect(image, findsOneWidget);
    final imageRect = tester.getRect(image);
    expect(imageRect.size, const Size.square(ZhimaEntryIcon.inlineSize));
    expectInside(imageRect, rowRect);

    final baselines = [for (final label in labels) baselineOf(tester, label)];
    for (final baseline in baselines) {
      expect(baseline, closeTo(baselines.first, 0.1));
    }
    for (final label in labels) {
      expectInside(tester.getRect(labelOf(label)), rowRect);
    }

    final iconCenter = tester.getCenter(image).dy;
    for (final icon in [
      FLucideIcons.receiptText,
      FLucideIcons.chartPie,
      FLucideIcons.settings2,
    ]) {
      final glyph = inNav(find.byIcon(icon));
      expect(glyph, findsOneWidget);
      expect(tester.widget<Icon>(glyph).size, 20);
      expect(tester.getCenter(glyph).dy, closeTo(iconCenter, 0.5));
      expectInside(tester.getRect(glyph), rowRect);
    }

    expect(inNav(find.byIcon(FLucideIcons.sparkles)), findsNothing);
    expect(inNav(find.byType(ColorFiltered)), findsOneWidget);
    expect(tester.widget<Image>(image).color, isNull);
    expect(tester.takeException(), isNull);
  }

  Color labelColor(WidgetTester tester, String label) =>
      tester.widget<Text>(labelOf(label)).style!.color!;

  testWidgets('滚动时收起模板区，浮钮高度不变，反向滚动恢复', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(bottom: 34);
    tester.view.viewPadding = const FakeViewPadding(bottom: 34);
    addTearDown(tester.view.reset);

    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(shares, (call) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(shares, null));

    final database = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);

    final forui = buildForuiTheme();
    final now = DateTime.now();
    for (var i = 0; i < 16; i++) {
      final stamp = now.millisecondsSinceEpoch - i;
      await database.saveTransaction(
        entry: TransactionsCompanion.insert(
          id: 'dock-$i',
          kind: 0,
          amountCents: 100,
          categoryId: 'expense_food',
          accountingDate: dateKey(now),
          occurredAt: stamp,
          createdAt: stamp,
          updatedAt: stamp,
        ),
        newImages: const [],
        removedImageIds: const {},
      );
    }
    await tester.pumpWidget(
      ProviderScope(
        overrides: [databaseProvider.overrideWithValue(database)],
        child: MaterialApp(
          theme: buildMaterialTheme(Brightness.light),
          builder: (context, child) => FTheme(
            data: forui,
            child: FToaster(child: child!),
          ),
          home: const HomeShell(),
        ),
      ),
    );
    await frames(tester);

    final dock = find.byKey(const ValueKey('ledger-add-dock'));
    final full = tester.getSize(dock);
    expect(full.height, 52);
    expect(full.width, greaterThan(100));
    expect(find.byTooltip('模板记账'), findsOneWidget);
    await tester.dragFrom(const Offset(200, 520), const Offset(0, -180));
    await frames(tester);
    expect(tester.getSize(dock), const Size.square(52));
    expect(find.byTooltip('模板记账'), findsNothing);
    expect(find.bySemanticsLabel('记一笔'), findsOneWidget);
    await tester.dragFrom(const Offset(200, 320), const Offset(0, 120));
    await frames(tester);
    expect(tester.getSize(dock), full);
    expect(find.byTooltip('模板记账'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
  });

  testWidgets('第三个 tab 是稳定的芝麻头像，两种底栏都不溢出', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(bottom: 34);
    tester.view.viewPadding = const FakeViewPadding(bottom: 34);
    addTearDown(tester.view.reset);

    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(shares, (call) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(shares, null));

    final database = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);

    final forui = buildForuiTheme();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [databaseProvider.overrideWithValue(database)],
        child: MaterialApp(
          theme: buildMaterialTheme(Brightness.light),
          builder: (context, child) => FTheme(
            data: forui,
            child: FToaster(child: child!),
          ),
          home: const HomeShell(),
        ),
      ),
    );
    await frames(tester);

    final container = ProviderScope.containerOf(
      tester.element(find.byType(HomeShell)),
    );
    await container.read(appearanceProvider.notifier).ready;
    await frames(tester);

    final mark = inNav(find.byType(ZhimaEntryIcon));
    expect(mark, findsOneWidget);
    expect(tester.widget<ZhimaEntryIcon>(mark).size, ZhimaEntryIcon.inlineSize);
    final avatar = tester.widget<ZhimaEntryIcon>(mark).avatar;
    expect(heads, contains(avatar!.asset));
    expect(
      (tester.widget<Image>(inNav(find.byType(Image))).image as AssetImage)
          .assetName,
      avatar.asset,
    );

    final iconState = tester.state(mark);
    final colors = tester.element(labelOf('芝麻')).colors;
    expect(labelColor(tester, '芝麻'), colors.muted);
    expect(labelColor(tester, '明细'), colors.action);
    expectNavFits(tester, rowHeight: 58, rowBottom: 844 - 34);

    for (final label in ['统计', '芝麻', '设置', '明细']) {
      await tester.tap(labelOf(label));
      await frames(tester);
      expect(tester.state(mark), same(iconState));
      expect(tester.widget<ZhimaEntryIcon>(mark).avatar, same(avatar));
    }
    expect(labelColor(tester, '明细'), colors.action);
    expect(labelColor(tester, '芝麻'), colors.muted);

    final muted = tester
        .widget<ColorFiltered>(inNav(find.byType(ColorFiltered)))
        .colorFilter;
    await tester.tap(labelOf('芝麻'));
    await frames(tester);
    expect(labelColor(tester, '芝麻'), colors.action);
    expect(
      tester
          .widget<ColorFiltered>(inNav(find.byType(ColorFiltered)))
          .colorFilter,
      isNot(muted),
    );
    expect(labelColor(tester, '明细'), colors.muted);
    expect(tester.widget<Image>(inNav(find.byType(Image))).color, isNull);
    expect(tester.state(mark), same(iconState));

    await container
        .read(appearanceProvider.notifier)
        .setNavBarStyle(NavBarStyle.floating);
    await frames(tester);
    expect(tester.state(mark), same(iconState));
    expect(tester.widget<ZhimaEntryIcon>(mark).avatar, same(avatar));
    // 悬浮：胶囊 54，离屏幕底 10，再加安全区 34。内容行让出 1px 边框。
    expectNavFits(
      tester,
      rowHeight: 52,
      rowBottom: 844 - 45,
      capsuleHeight: 54,
    );

    tester.view.padding = FakeViewPadding.zero;
    tester.view.viewPadding = FakeViewPadding.zero;
    await frames(tester);
    expect(tester.state(mark), same(iconState));
    expectNavFits(
      tester,
      rowHeight: 52,
      rowBottom: 844 - 11,
      capsuleHeight: 54,
    );

    await container
        .read(appearanceProvider.notifier)
        .setNavBarStyle(NavBarStyle.docked);
    await frames(tester);
    expect(tester.state(mark), same(iconState));
    expect(tester.widget<ZhimaEntryIcon>(mark).avatar, same(avatar));
    expectNavFits(tester, rowHeight: 58, rowBottom: 844);

    for (var i = 0; i < 4; i++) {
      await tester.pump();
      expect(tester.widget<ZhimaEntryIcon>(mark).avatar, same(avatar));
      expect(tester.state(mark), same(iconState));
    }

    await tester.pumpWidget(const SizedBox.shrink());
    // Drift 在取消订阅时用 Timer.run 延迟清缓存，要推进零时长才会消掉。
    await tester.pump(Duration.zero);
  });
}
