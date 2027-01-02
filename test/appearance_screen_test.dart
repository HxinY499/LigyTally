import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:ligy_tally/core/appearance/appearance.dart';
import 'package:ligy_tally/core/preferences/app_icon.dart';
import 'package:ligy_tally/core/theme/app_accent.dart';
import 'package:ligy_tally/core/theme/app_density.dart';
import 'package:ligy_tally/core/theme/app_radius.dart';
import 'package:ligy_tally/core/theme/app_theme.dart';
import 'package:ligy_tally/core/theme/hero_skin.dart';
import 'package:ligy_tally/features/settings/presentation/appearance_screen.dart';
import 'package:ligy_tally/features/settings/presentation/settings_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'surface_probe.dart';

/// 外观二级页测试。
///
/// 重点不是「页面能打开」，而是两件事：
/// 1. 顶部那张共享样张真的跟着底下的档位变——把外观从设置首页收进二级页，
///    换来的就是这一件事；样张一旦读了静态值，这次拆分就只剩「多点一次」的坏处。
/// 2. 风格预设是「一按换一整套」，且改任何一项之后它会诚实地取消选中。
void main() {
  /// 把页面挂在一个跟随偏好重建主题的宿主里，模拟真实的 MaterialApp 接线。
  Widget host() => ProviderScope(
    child: Consumer(
      builder: (context, ref, _) {
        final config = ref.watch(appearanceProvider);
        return MaterialApp(
          localizationsDelegates: const [FLocalizations.delegate],
          theme: buildMaterialTheme(Brightness.light, config),
          builder: (context, child) => FTheme(
            data: foruiThemeFor(Brightness.light, config),
            child: FToaster(child: child!),
          ),
          home: const AppearanceScreen(),
        );
      },
    ),
  );

  /// 整页一次铺开再 pump。
  ///
  /// 外观页是 SliverList，默认 800 高的测试视口里靠后的几组落在折叠线以下
  /// 压根不会被构建——找不到不代表页面写错了。
  Future<void> pumpPage(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.binding.setSurfaceSize(const Size(420, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(host());
    await tester.pumpAndSettle();
  }

  ProviderContainer containerOf(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(MaterialApp)));

  AppearanceConfig configOf(WidgetTester tester) =>
      containerOf(tester).read(appearanceProvider);

  /// 样张里那张 Hero 卡的装饰。
  ///
  /// 是 [ShapeDecoration]（超椭圆卡面只能画在这个类里），所以圆角要从
  /// `shape` 里取，见 surface_probe.dart。
  Decoration heroDecoration(WidgetTester tester) {
    final box = tester.widget<AnimatedContainer>(
      find
          .ancestor(
            of: find.text('1,280.00'),
            matching: find.byType(AnimatedContainer),
          )
          .first,
    );
    return box.decoration!;
  }

  double heroRadius(WidgetTester tester) =>
      surfaceRadius(heroDecoration(tester))!.topLeft.x;

  testWidgets('各组外观设置都在这一屏上，不再散落在设置首页', (tester) async {
    await pumpPage(tester);

    expect(find.text('深浅模式'), findsOneWidget);
    expect(find.text('主题色'), findsOneWidget);
    expect(find.text('收支配色'), findsOneWidget);
    expect(find.text('显示密度'), findsOneWidget);
    // 千分位从设置首页收了进来：它和「数字等宽」是同一件事的两半。
    expect(find.text('金额千分位'), findsOneWidget);
    expect(find.text('数字等宽'), findsOneWidget);
    expect(find.text('摘要卡样式'), findsOneWidget);
    expect(find.text('底栏样式'), findsOneWidget);
    expect(find.text('动效强度'), findsOneWidget);
    expect(find.text('选择壁纸'), findsOneWidget);
    expect(find.text('账单图片'), findsOneWidget);
    expect(find.text('分类选择样式'), findsOneWidget);
    expect(find.text('应用图标'), findsOneWidget);
    // 圆角是直接摊开的档位排，不再是一行 + 一个浮层。
    for (final style in AppCornerStyle.values) {
      expect(find.text(style.label), findsOneWidget);
    }
  });

  for (final (oldKey, replacement) in [
    ('blue', AppIconStyle.dark),
    ('tint', AppIconStyle.light),
  ]) {
    testWidgets('旧版图标 $oldKey 升级后对应${replacement.label}', (tester) async {
      expect(AppIconStyle.fromKey(oldKey), replacement);
      SharedPreferences.setMockInitialValues({'app_icon_style': oldKey});
      const channel = MethodChannel('com.ligy.ligy_tally/app_icon');
      final messenger = tester.binding.defaultBinaryMessenger;
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return replacement.key;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final container = ProviderContainer();
      addTearDown(container.dispose);
      container.read(appIconProvider);
      await tester.idle();
      expect(calls, ['getCurrent']);
      expect(container.read(appIconProvider), replacement);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('app_icon_style'), replacement.key);
    });
  }

  testWidgets('窄屏显示四款图标，选中圆脸芝麻后同步预览和偏好', (tester) async {
    const channel = MethodChannel('com.ligy.ligy_tally/app_icon');
    final messenger = tester.binding.defaultBinaryMessenger;
    final changes = <Object?>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getCurrent') return 'dark';
      if (call.method == 'setIcon') changes.add(call.arguments);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await pumpPage(tester);
    await tester.binding.setSurfaceSize(const Size(320, 568));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('应用图标'),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('应用图标'));
    await tester.pumpAndSettle();
    expect(AppIconStyle.values.map((style) => style.label), [
      '墨黑',
      '素白',
      '芝麻',
      '圆脸芝麻',
    ]);
    expect(AppIconStyle.fromKey('zhima_round'), AppIconStyle.zhimaRound);
    expect(find.text('品牌蓝'), findsNothing);
    expect(find.text('浅蓝'), findsNothing);
    for (final style in AppIconStyle.values) {
      expect(find.text(style.label).hitTestable(), findsOneWidget);
    }
    await tester.tap(find.text('圆脸芝麻'));
    await tester.pumpAndSettle();
    expect(changes, [
      {'key': 'zhima_round'},
    ]);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('app_icon_style'), 'zhima_round');
    final preview = tester.widget<AppIconPreview>(find.byType(AppIconPreview));
    expect(preview.style, AppIconStyle.zhimaRound);
    expect(tester.takeException(), isNull);
  });

  testWidgets('点圆角档位，顶部共享样张当场跟着变形', (tester) async {
    await pumpPage(tester);

    expect(heroRadius(tester), AppRadius.cardBase);

    await tester.tap(find.text(AppCornerStyle.sharp.label));
    await tester.pumpAndSettle();
    expect(heroRadius(tester), 0);

    await tester.tap(find.text(AppCornerStyle.extraRound.label));
    await tester.pumpAndSettle();
    expect(
      heroRadius(tester),
      AppRadius.cardBase * AppCornerStyle.extraRound.scale,
    );
  });

  testWidgets('分类选择样式的分段轨道跟着圆角档走，不是永远胶囊', (tester) async {
    await pumpPage(tester);

    double layoutTrackRadius() {
      final box = tester
          .widgetList<Container>(
            find.descendant(
              of: find.descendant(
                of: find.ancestor(
                  of: find.text('分类选择样式'),
                  matching: find.byType(SettingsItem),
                ),
                matching: find.byType(SettingsToggleTrack),
              ),
              matching: find.byType(Container),
            ),
          )
          .first;
      return ((box.decoration! as BoxDecoration).borderRadius! as BorderRadius)
          .topLeft
          .x;
    }

    expect(layoutTrackRadius(), AppRadius.blockBase);

    await tester.tap(find.text(AppCornerStyle.sharp.label));
    await tester.pumpAndSettle();
    expect(layoutTrackRadius(), 0);
  });

  testWidgets('背景模糊只在背板模式下出现，贴纸模式下整行收起', (tester) async {
    await pumpPage(tester);

    // 默认是拍立得，背景模糊跟背板走，整行不在。
    expect(find.text('背景模糊'), findsNothing);

    Finder imageStyleIcon(IconData icon) => find.descendant(
      of: find.ancestor(
        of: find.text('账单图片'),
        matching: find.byType(SettingsItem),
      ),
      matching: find.byIcon(icon),
    );

    await tester.tap(imageStyleIcon(FLucideIcons.wallpaper));
    await tester.pumpAndSettle();
    expect(find.text('背景模糊'), findsOneWidget);

    await tester.tap(imageStyleIcon(FLucideIcons.sticker));
    await tester.pumpAndSettle();
    expect(find.text('背景模糊'), findsNothing);
  });

  testWidgets('纯黑档只在深色生效时出现，浅色下整行收起', (tester) async {
    // 宿主钉在浅色，纯黑档在这里一个像素都改不了。置灰摆着让人猜它归谁管，
    // 不如跟着深色一起收起来（与背景模糊同一条规则）。
    await pumpPage(tester);
    expect(find.text('纯黑深色'), findsNothing);
  });

  testWidgets('样张通栏写的是「按钮」，不是「确定」', (tester) async {
    await pumpPage(tester);
    expect(find.text('按钮'), findsOneWidget);
    expect(find.text('确定'), findsNothing);
  });

  testWidgets('预览跟随金额千分位，切换预设也保留数字偏好', (tester) async {
    await pumpPage(tester);
    final notifier = containerOf(tester).read(appearanceProvider.notifier);
    expect(find.text('1,280.00'), findsOneWidget);
    await notifier.setMoneyGrouped(false);
    for (final preset in kAppearancePresets) {
      await notifier.applyPreset(preset);
      await tester.pumpAndSettle();
      expect(find.text('1280.00'), findsOneWidget, reason: preset.label);
      expect(find.text('¥19042.60'), findsOneWidget, reason: preset.label);
      expect(find.text('1,280.00'), findsNothing);
    }
  });

  testWidgets('换主题色，顶部共享样张的 Hero 渐变跟着变', (tester) async {
    await pumpPage(tester);
    final before =
        (surfaceGradient(heroDecoration(tester))! as LinearGradient).colors;

    containerOf(tester)
        .read(appearanceProvider.notifier)
        .setAccent(const AccentChoice.preset(AppAccent.purple));
    await tester.pumpAndSettle();

    final after =
        (surfaceGradient(heroDecoration(tester))! as LinearGradient).colors;
    expect(after, isNot(before));
  });

  testWidgets('摘要卡换成描边档，样张的卡面和字色一起翻过来', (tester) async {
    // 这条锁的是「卡面和前景成套发放」：只换背景不换字色，描边档下
    // 卡上的数字会直接消失在白面里。
    await pumpPage(tester);
    // 渐变档的卡面是一条**真**渐变，也就是没有退化成单色。
    expect(
      flatGradientColor(surfaceGradient(heroDecoration(tester))),
      isNull,
      reason: '渐变档的卡面退化成实色了',
    );

    containerOf(
      tester,
    ).read(appearanceProvider.notifier).setHeroStyle(HeroCardStyle.outline);
    await tester.pumpAndSettle();

    final decoration = heroDecoration(tester) as ShapeDecoration;
    // 描边档：卡面翻成白实底 + 主色描边。
    //
    // 实底是表达成首尾同色的退化渐变、而不是 `color` 字段的——那是为了让
    // 三档之间能被 AnimatedContainer 平滑插值，见 HeroSkin.decoration。
    // 所以这里验「渐变已退化成 surface 这个实色」，不是验 gradient 为 null。
    expect(flatGradientColor(decoration.gradient), AppColors.light.surface);
    // 描边在 shape 的 side 上：ShapeDecoration 没有 BoxDecoration 那个
    // border 字段。
    expect((decoration.shape as OutlinedBorder).side, isNot(BorderSide.none));
    expect(
      tester.widget<Text>(find.text('1,280.00')).style!.color,
      isNot(Colors.white),
      reason: '描边档下大数字还是白的，压在白卡面上等于看不见',
    );
  });

  testWidgets('按一下风格预设，同时换掉深浅、主题色、圆角、密度和底栏', (tester) async {
    await pumpPage(tester);
    // 「纯黑」这套预设改动最多，拿它验「一按换一整套」。
    final preset = kAppearancePresets.firstWhere((item) => item.label == '纯黑');

    await tester.tap(find.text(preset.label));
    await tester.pumpAndSettle();

    final config = configOf(tester);
    expect(config.themeMode, preset.themeMode);
    expect(config.accent, preset.accent);
    expect(config.corner, preset.corner);
    expect(config.density, preset.density);
    expect(config.trueBlack, isTrue);
    expect(config.navBarStyle, preset.navBarStyle);
    expect(matchedPreset(config), preset);
  });

  testWidgets('窄屏 + 宽松密度下整页不溢出', (tester) async {
    // 320 宽是最窄的在售机型，宽松密度又把每一行的字号和行高一起放大——
    // 这一屏在这次改动里从四组涨到八组，其中好几行右侧带滑杆或胶囊，
    // 是最容易挤爆的地方。
    await pumpPage(tester);
    await tester.binding.setSurfaceSize(const Size(320, 2600));
    containerOf(
      tester,
    ).read(appearanceProvider.notifier).setDensity(AppDensityLevel.relaxed);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull, reason: '外观页在窄屏宽松档下溢出了');
    expect(find.text('显示密度'), findsOneWidget);
    expect(find.text('摘要卡样式'), findsOneWidget);
  });

  testWidgets('预设不碰收支配色和千分位，改一项则整排取消选中', (tester) async {
    await pumpPage(tester);
    final notifier = containerOf(tester).read(appearanceProvider.notifier);

    await notifier.setMoneyGrouped(false);
    await notifier.applyPreset(
      kAppearancePresets.firstWhere((item) => item.label == '墨夜'),
    );
    await tester.pumpAndSettle();
    // 千分位是用户自己的格式偏好，换皮肤不该顺手改掉。
    expect(configOf(tester).moneyGrouped, isFalse);
    expect(matchedPreset(configOf(tester)), isNotNull);

    // 但改一项风格字段之后，就该诚实地变成「自定义」。
    // 墨夜是适中档，改到紧凑才能跟预设错开。
    await notifier.setDensity(AppDensityLevel.compact);
    await tester.pumpAndSettle();
    expect(matchedPreset(configOf(tester)), isNull);
  });
}
