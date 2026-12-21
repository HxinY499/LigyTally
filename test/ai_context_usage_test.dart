import 'package:flutter/material.dart';
import 'package:flutter_ai_client/flutter_ai_client.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:ligy_tally/core/appearance/appearance.dart';
import 'package:ligy_tally/core/theme/app_theme.dart';
import 'package:ligy_tally/features/ai/application/ai_context_usage.dart';
import 'package:ligy_tally/features/ai/presentation/ai_chat_pane.dart';
import 'package:ligy_tally/features/ai/presentation/ai_composer_bar.dart';
import 'package:ligy_tally/features/ai/presentation/ai_context_usage_button.dart';

class _IdleProvider implements LlmProvider {
  @override
  Stream<AiStreamEvent> send(
    AiConversation conversation, {
    List<ToolDefinition>? tools,
    AiRequestOptions? options,
  }) async* {}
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
    builder: (context, child) =>
        FTheme(data: foruiThemeFor(Brightness.light, config), child: child!),
    home: home,
  );
}

void main() {
  test('占用取最近一次用量，更早的一轮不算', () {
    final older = AiUsage(inputTokens: 10, outputTokens: 5, totalTokens: 15);
    final latest = AiUsage(
      inputTokens: 1000,
      outputTokens: 20,
      totalTokens: 1020,
      cachedInputTokens: 600,
    );
    final usage = latestTurnUsage([
      AiMessage(
        id: 'a1',
        role: AiRole.assistant,
        parts: const [TextPart('先查')],
        usage: older,
      ),
      AiMessage.text(id: 'u2', role: AiRole.user, text: '继续'),
      AiMessage(
        id: 'a2',
        role: AiRole.assistant,
        parts: const [TextPart('好')],
        usage: latest,
      ),
    ]);
    expect(usage, latest);
    expect(occupiedTokens(latest), 1020);
    expect(formatTokenCount(1020), '1,020');
    expect(formatTokenCount(1000000), '1,000,000');
    expect(contextUsageParts(latest).map((part) => (part.label, part.tokens)), [
      ('缓存命中', 600),
      ('缓存未命中', 400),
      ('输出', 20),
    ]);
  });

  test('推理从输出里划出，没有缓存明细时输入整段保留', () {
    final split = contextUsageParts(
      const AiUsage(
        inputTokens: 1000,
        outputTokens: 20,
        totalTokens: 1020,
        cachedInputTokens: 600,
        reasoningTokens: 12,
      ),
    );
    expect(split.map((part) => (part.label, part.tokens)).toList(), [
      ('缓存命中', 600),
      ('缓存未命中', 400),
      ('推理', 12),
      ('输出', 8),
    ]);

    final wholeInput = contextUsageParts(
      const AiUsage(inputTokens: 1000, outputTokens: 20, totalTokens: 1020),
    );
    expect(wholeInput.map((part) => (part.label, part.tokens)).toList(), [
      ('输入', 1000),
      ('输出', 20),
    ]);
  });

  testWidgets('窄屏收起和展开输入框时，上下文入口都不挤占消息区高度', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    AiConversation history({AiUsage? usage}) => AiConversation(
      id: 'c',
      messages: [
        AiMessage(
          id: 'a',
          role: AiRole.assistant,
          parts: const [TextPart('查完了')],
          usage: usage,
        ),
      ],
    );
    final controller = UseChatController(
      provider: _IdleProvider(),
      initial: history(),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _host(
        Scaffold(
          body: AiChatPane(
            controller: controller,
            model: 'kimi-k3.1-pro-highspeed',
            reasoningLabel: '最高',
            onPickModel: () {},
            onPickReasoning: () {},
            onPickAttachment: () async => const [],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final button = find.descendant(
      of: find.byType(AiComposerBar),
      matching: find.byType(AiContextUsageButton),
    );
    final send = find.byTooltip('发送');
    final messages = find.byType(ListView);
    for (final expanded in [false, true]) {
      if (expanded) {
        await tester.enterText(find.byType(TextField), '再帮我查一下');
        tester.view.viewInsets = const FakeViewPadding(bottom: 280);
        await tester.pumpAndSettle();
      }
      expect(button, findsNothing);
      final before = tester.getRect(messages);
      final sendBefore = tester.getRect(send);
      controller.load(history(usage: const AiUsage(totalTokens: 12000)));
      await tester.pumpAndSettle();

      expect(tester.getRect(messages), before);
      expect(tester.getRect(send), sendBefore);
      expect(button.hitTestable(), findsOneWidget);
      expect(tester.getSize(button), const Size.square(40));
      expect(tester.getCenter(button).dy, tester.getCenter(send).dy);
      expect(tester.getRect(button).right, lessThanOrEqualTo(sendBefore.left));
      expect(find.textContaining('%'), findsNothing);
      expect(find.text('上下文'), findsNothing);
      expect(find.byTooltip('上传图片').hitTestable(), findsOneWidget);
      if (expanded) {
        expect(find.byTooltip('切换模型').hitTestable(), findsOneWidget);
        expect(find.byTooltip('思考强度').hitTestable(), findsOneWidget);
        expect(find.text('再帮我查一下'), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
      controller.load(history());
      await tester.pumpAndSettle();
    }
  });

  testWidgets('点输入框内的小圆环查看输入、输出和缓存命中，不显示百分比', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final controller = UseChatController(
      provider: _IdleProvider(),
      initial: AiConversation(
        id: 'c',
        messages: [
          AiMessage.text(id: 'u', role: AiRole.user, text: '这个月呢'),
          AiMessage(
            id: 'a',
            role: AiRole.assistant,
            parts: const [TextPart('本月支出不多。')],
            usage: const AiUsage(
              inputTokens: 1000,
              outputTokens: 20,
              totalTokens: 1020,
              cachedInputTokens: 600,
            ),
          ),
        ],
      ),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      _host(
        Scaffold(
          body: AiChatPane(controller: controller, model: 'deepseek-flash'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('%'), findsNothing);
    expect(find.text('上下文'), findsNothing);
    await tester.tap(find.byTooltip('上下文'));
    await tester.pumpAndSettle();

    expect(find.textContaining('%'), findsNothing);
    expect(find.text('已用 1,020 / 1,000,000'), findsOneWidget);
    expect(find.text('占本轮用量'), findsNothing);
    expect(find.text('输入'), findsNothing);
    expect(find.text('20'), findsOneWidget);
    expect(find.text('600'), findsOneWidget);
    expect(find.text('缓存命中'), findsOneWidget);
    expect(find.text('400'), findsOneWidget);
    expect(find.text('缓存未命中'), findsOneWidget);

    final track = tester.getSize(
      find.byKey(const ValueKey('context-occupancy-track')),
    );
    final hit = tester.getSize(
      find.byKey(const ValueKey('context-segment-缓存命中')),
    );
    final miss = tester.getSize(
      find.byKey(const ValueKey('context-segment-缓存未命中')),
    );
    final output = tester.getSize(
      find.byKey(const ValueKey('context-segment-输出')),
    );
    expect(hit.height, track.height);
    expect(hit.width, greaterThan(miss.width));
    expect(miss.width, greaterThan(output.width));
    expect(hit.width + miss.width + output.width, lessThan(track.width));
    expect(
      tester
          .widget<ColoredBox>(
            find.byKey(const ValueKey('context-segment-缓存命中')),
          )
          .color,
      AppColors.light.primary,
    );
  });

  testWidgets('上下文快满时占用画满窗口的对应比例', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final controller = UseChatController(
      provider: _IdleProvider(),
      initial: AiConversation(
        id: 'c',
        messages: [
          AiMessage(
            id: 'a',
            role: AiRole.assistant,
            parts: const [TextPart('快满了')],
            usage: const AiUsage(
              inputTokens: 900000,
              outputTokens: 50000,
              totalTokens: 950000,
            ),
          ),
        ],
      ),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      _host(
        Scaffold(
          body: AiChatPane(controller: controller, model: 'deepseek-flash'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final ring = find.descendant(
      of: find.byType(AiContextUsageButton),
      matching: find.byType(CircularProgressIndicator),
    );
    expect(tester.widget<CircularProgressIndicator>(ring).value, 0.95);
    await tester.tap(find.byTooltip('上下文'));
    await tester.pumpAndSettle();

    final track = tester.getSize(
      find.byKey(const ValueKey('context-occupancy-track')),
    );
    final input = tester.getSize(
      find.byKey(const ValueKey('context-segment-输入')),
    );
    final output = tester.getSize(
      find.byKey(const ValueKey('context-segment-输出')),
    );
    expect(input.height, track.height);
    expect((input.width + output.width) / track.width, closeTo(0.95, 0.02));
    expect(input.width, greaterThan(output.width));
    expect(find.text('已用 950,000 / 1,000,000'), findsOneWidget);
    expect(find.textContaining('%'), findsNothing);
  });

  testWidgets('模型没写上下文长度时进度条按本轮构成铺满', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final controller = UseChatController(
      provider: _IdleProvider(),
      initial: AiConversation(
        id: 'c',
        messages: [
          AiMessage(
            id: 'a',
            role: AiRole.assistant,
            parts: const [TextPart('好')],
            usage: const AiUsage(
              inputTokens: 1000,
              outputTokens: 20,
              totalTokens: 1020,
            ),
          ),
        ],
      ),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      _host(
        Scaffold(
          body: AiChatPane(controller: controller, model: 'kimi-k3'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('%'), findsNothing);
    expect(find.text('1,020'), findsNothing);
    expect(find.byIcon(FLucideIcons.circleGauge), findsOneWidget);
    await tester.tap(find.byTooltip('上下文'));
    await tester.pumpAndSettle();

    expect(find.text('已用 1,020'), findsOneWidget);
    expect(find.text('1,020 / 1,000,000'), findsNothing);
    expect(find.text('输入'), findsOneWidget);
    expect(find.text('输出'), findsOneWidget);
    final track = tester.getSize(
      find.byKey(const ValueKey('context-occupancy-track')),
    );
    final input = tester.getSize(
      find.byKey(const ValueKey('context-segment-输入')),
    );
    final output = tester.getSize(
      find.byKey(const ValueKey('context-segment-输出')),
    );
    expect(input.width + output.width, closeTo(track.width, 0.5));
  });
}
