import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:ligy_tally/core/appearance/appearance.dart';
import 'package:ligy_tally/core/database/app_database.dart';
import 'package:ligy_tally/core/media/image_storage.dart';
import 'package:ligy_tally/core/theme/app_theme.dart';
import 'package:ligy_tally/features/ai/application/ai_chat_session.dart';
import 'package:ligy_tally/features/ai/application/ai_settings.dart';
import 'package:ligy_tally/features/ai/data/deepseek_key_store.dart';
import 'package:ligy_tally/features/ai/presentation/ai_chat_pane.dart';
import 'package:ligy_tally/features/ai/presentation/ai_chat_screen.dart';
import 'package:ligy_tally/features/ai/presentation/ai_reasoning_slider.dart';
import 'package:ligy_tally/features/ledger/application/ledger_service.dart';
import 'package:ligy_tally/features/ledger/application/providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _ConfiguredKeyStore extends DeepSeekKeyStore {
  @override
  Future<String?> readFor(AiPlatform platform) async =>
      platform == AiPlatform.deepseek ? 'test-deepseek-key' : null;

  @override
  Future<void> writeFor(AiPlatform platform, String value) async {}

  @override
  Future<void> clearFor(AiPlatform platform) async {}
}

Widget _host(Widget home) {
  const config = AppearanceConfig.initial;
  return MaterialApp(
    locale: const Locale('zh', 'CN'),
    supportedLocales: const [Locale('zh', 'CN')],
    localizationsDelegates: const [
      FLocalizations.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    theme: buildMaterialTheme(Brightness.light, config),
    builder: (context, child) => FTheme(
      data: foruiThemeFor(Brightness.light, config),
      child: FToaster(child: child!),
    ),
    home: home,
  );
}

double _sliderValue(WidgetTester tester) =>
    tester.widget<Slider>(find.byType(Slider)).value;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<ProviderContainer> settingsContainer() async {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer(
      overrides: [
        deepSeekKeyStoreProvider.overrideWithValue(_ConfiguredKeyStore()),
      ],
    );
    addTearDown(container.dispose);
    await container.read(aiSettingsProvider.future);
    return container;
  }

  test('思考强度先写入内存，连续切换后只保留最后一次', () async {
    final container = await settingsContainer();
    final notifier = container.read(aiSettingsProvider.notifier);

    final first = notifier.setReasoning(AiReasoningEffort.low);
    expect(
      container.read(aiSettingsProvider).requireValue.reasoning,
      AiReasoningEffort.low,
    );
    final second = notifier.setReasoning(AiReasoningEffort.max);
    expect(
      container.read(aiSettingsProvider).requireValue.reasoning,
      AiReasoningEffort.max,
    );
    await Future.wait([first, second]);
    await notifier.setReasoning(AiReasoningEffort.low);
    await notifier.setReasoning(AiReasoningEffort.max);

    expect(
      container.read(aiSettingsProvider).requireValue.reasoning,
      AiReasoningEffort.max,
    );
    expect(
      (await container.read(aiSettingsProvider.future)).reasoning,
      AiReasoningEffort.max,
    );
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('ai_deepseek_reasoning_v1'), 'max');
    expect(
      AiChatSession.requestOptions(
        'deepseek-flash',
        container.read(aiSettingsProvider).requireValue.reasoning,
      ).extra,
      thinkingExtraFor('deepseek-flash', AiReasoningEffort.max),
    );
  });

  testWidgets('滑块松手后停在新档位，父组件还没刷新也不回弹', (tester) async {
    var value = AiReasoningEffort.high;
    AiReasoningEffort? picked;
    await tester.pumpWidget(
      _host(
        Scaffold(
          body: AiReasoningSlider(
            value: value,
            onSelect: (effort) => picked = effort,
          ),
        ),
      ),
    );
    expect(_sliderValue(tester), AiReasoningEffort.high.index.toDouble());

    await tester.tap(find.text('最高'));
    await tester.pump();
    expect(picked, AiReasoningEffort.max);
    expect(_sliderValue(tester), AiReasoningEffort.max.index.toDouble());
    expect(
      tester.widget<Text>(find.text('最高')).style!.fontWeight,
      FontWeight.w600,
    );
  });

  Future<void> pumpChat(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final database = AppDatabase.forTesting(NativeDatabase.memory());
    final mediaRoot = Directory.systemTemp.createTempSync('ligy_reasoning_');
    addTearDown(() async {
      await database.close();
      mediaRoot.deleteSync(recursive: true);
    });
    await database.exportCategories();
    final ledger = LedgerService(database, ImageStorage.atRoot(mediaRoot.path));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          deepSeekKeyStoreProvider.overrideWithValue(_ConfiguredKeyStore()),
          databaseProvider.overrideWithValue(database),
          ledgerServiceProvider.overrideWithValue(ledger),
        ],
        child: _host(const AiChatScreen()),
      ),
    );
    await tester.pumpAndSettle();
  }

  ProviderContainer containerOf(WidgetTester tester) {
    return ProviderScope.containerOf(tester.element(find.byType(AiChatScreen)));
  }

  testWidgets('聊天页快捷弹窗松手后滑块不回弹，连续切换后设置页同步最新档位', (tester) async {
    await pumpChat(tester);
    final container = containerOf(tester);
    expect(
      tester.widget<AiChatPane>(find.byType(AiChatPane)).reasoningLabel,
      '高',
    );

    await tester.tap(find.byTooltip('思考强度'));
    await tester.pumpAndSettle();
    expect(_sliderValue(tester), AiReasoningEffort.high.index.toDouble());
    await tester.tap(find.text('低'));
    await tester.pump();
    expect(find.byType(Slider), findsOneWidget);
    expect(_sliderValue(tester), AiReasoningEffort.low.index.toDouble());
    await tester.pumpAndSettle();
    expect(
      tester.widget<AiChatPane>(find.byType(AiChatPane)).reasoningLabel,
      '低',
    );
    expect(
      container.read(aiSettingsProvider).requireValue.reasoning,
      AiReasoningEffort.low,
    );

    await tester.tap(find.byTooltip('思考强度'));
    await tester.pumpAndSettle();
    expect(_sliderValue(tester), AiReasoningEffort.low.index.toDouble());
    final slider = find.byType(Slider);
    final gesture = await tester.startGesture(tester.getCenter(slider));
    await gesture.moveTo(tester.getCenter(slider).translate(140, 0));
    await tester.pump();
    await gesture.up();
    await tester.pump();
    if (find.byType(Slider).evaluate().isNotEmpty) {
      expect(_sliderValue(tester), AiReasoningEffort.max.index.toDouble());
    }
    await tester.pumpAndSettle();
    expect(
      tester.widget<AiChatPane>(find.byType(AiChatPane)).reasoningLabel,
      '最高',
    );
    expect(
      container.read(aiSettingsProvider).requireValue.reasoning,
      AiReasoningEffort.max,
    );

    await tester.tap(find.byTooltip('AI 设置'));
    await tester.pumpAndSettle();
    expect(find.text('AI 助手设置'), findsWidgets);
    expect(_sliderValue(tester), AiReasoningEffort.max.index.toDouble());
    expect(
      tester.widget<Text>(find.text('最高')).style!.fontWeight,
      FontWeight.w600,
    );
    expect(
      AiChatSession.requestOptions(
        'deepseek-flash',
        container.read(aiSettingsProvider).requireValue.reasoning,
      ).extra['reasoning_effort'],
      'max',
    );
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('ai_deepseek_reasoning_v1'), 'max');
  });

  testWidgets('设置页滑块松手不抖动，返回聊天页后档位和请求参数保持一致', (tester) async {
    await pumpChat(tester);
    final container = containerOf(tester);

    await tester.tap(find.byTooltip('AI 设置'));
    await tester.pumpAndSettle();
    expect(_sliderValue(tester), AiReasoningEffort.high.index.toDouble());

    await tester.tap(find.text('低'));
    await tester.pump();
    expect(_sliderValue(tester), AiReasoningEffort.low.index.toDouble());
    expect(
      container.read(aiSettingsProvider).requireValue.reasoning,
      AiReasoningEffort.low,
    );

    final slider = find.byType(Slider);
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('低')).translate(0, -32),
    );
    await gesture.moveTo(tester.getCenter(slider).translate(130, 0));
    await tester.pump();
    await gesture.up();
    await tester.pump();
    expect(_sliderValue(tester), AiReasoningEffort.max.index.toDouble());
    expect(
      container.read(aiSettingsProvider).requireValue.reasoning,
      AiReasoningEffort.max,
    );
    await tester.pumpAndSettle();
    expect(_sliderValue(tester), AiReasoningEffort.max.index.toDouble());

    await tester.tap(find.text('关'));
    await tester.pump();
    expect(_sliderValue(tester), AiReasoningEffort.off.index.toDouble());
    await tester.pumpAndSettle();

    Navigator.of(tester.element(find.text('AI 助手设置'))).pop();
    await tester.pumpAndSettle();
    expect(
      tester.widget<AiChatPane>(find.byType(AiChatPane)).reasoningLabel,
      '关',
    );
    expect(
      container.read(aiSettingsProvider).requireValue.reasoning,
      AiReasoningEffort.off,
    );
    expect(
      AiChatSession.requestOptions(
        'deepseek-flash',
        container.read(aiSettingsProvider).requireValue.reasoning,
      ).extra,
      thinkingExtraFor('deepseek-flash', AiReasoningEffort.off),
    );
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('ai_deepseek_reasoning_v1'), 'off');
  });

  testWidgets('设置页连续改思考强度后聊天页快捷弹窗读到最新值', (tester) async {
    await pumpChat(tester);
    await tester.tap(find.byTooltip('AI 设置'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('低'));
    await tester.pump();
    await tester.tap(find.text('最高'));
    await tester.pump();
    expect(_sliderValue(tester), AiReasoningEffort.max.index.toDouble());
    await tester.pumpAndSettle();

    Navigator.of(tester.element(find.text('AI 助手设置'))).pop();
    await tester.pumpAndSettle();
    expect(
      tester.widget<AiChatPane>(find.byType(AiChatPane)).reasoningLabel,
      '最高',
    );

    await tester.tap(find.byTooltip('思考强度'));
    await tester.pumpAndSettle();
    expect(_sliderValue(tester), AiReasoningEffort.max.index.toDouble());
  });
}
