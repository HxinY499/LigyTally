import 'package:flutter/material.dart';
import 'package:flutter_ai_client/flutter_ai_client.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:ligy_tally/core/appearance/appearance.dart';
import 'package:ligy_tally/core/theme/app_theme.dart';
import 'package:ligy_tally/features/ai/application/ai_context_usage.dart';
import 'package:ligy_tally/features/ai/presentation/ai_chat_pane.dart';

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
  });

  testWidgets('点击占用比例可以看到输入、输出和缓存命中', (tester) async {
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

    expect(find.text('0.10%'), findsOneWidget);
    await tester.tap(find.text('0.10%'));
    await tester.pumpAndSettle();

    expect(find.text('0.10%'), findsNWidgets(2));
    expect(find.text('1,020 / 1,000,000'), findsOneWidget);
    expect(find.text('占本轮用量'), findsOneWidget);
    expect(find.text('1,000'), findsOneWidget);
    expect(find.text('20'), findsOneWidget);
    expect(find.text('600'), findsOneWidget);
    expect(find.text('缓存命中'), findsOneWidget);
    expect(find.text('400'), findsOneWidget);
    expect(find.text('缓存未命中'), findsOneWidget);

    final track = tester.getSize(
      find.byKey(const ValueKey('context-occupancy-track')),
    );
    final fill = tester.getSize(
      find.byKey(const ValueKey('context-occupancy-fill')),
    );
    expect(fill.width, greaterThan(0));
    expect(fill.height, track.height);
    expect(fill.width, lessThan(track.width));
    expect(
      tester
          .widget<ColoredBox>(
            find.byKey(const ValueKey('context-occupancy-fill')),
          )
          .color,
      AppColors.light.action,
    );
    final inputFill = tester.getSize(
      find.byKey(const ValueKey('context-part-fill-输入')),
    );
    expect(inputFill.height, 6);
    expect(
      inputFill.width,
      greaterThan(
        tester
            .getSize(find.byKey(const ValueKey('context-part-fill-输出')))
            .width,
      ),
    );
  });

  testWidgets('上下文快满时进度条换成提醒色', (tester) async {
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
    await tester.tap(find.text('95%'));
    await tester.pumpAndSettle();

    final track = tester.getSize(
      find.byKey(const ValueKey('context-occupancy-track')),
    );
    final fill = tester.getSize(
      find.byKey(const ValueKey('context-occupancy-fill')),
    );
    expect(fill.height, track.height);
    expect(fill.width / track.width, closeTo(0.95, 0.02));
    expect(
      tester
          .widget<ColoredBox>(
            find.byKey(const ValueKey('context-occupancy-fill')),
          )
          .color,
      AppColors.light.danger,
    );
  });

  testWidgets('上下文过了七成时进度条换成强调色', (tester) async {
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
            parts: const [TextPart('偏多')],
            usage: const AiUsage(
              inputTokens: 700000,
              outputTokens: 50000,
              totalTokens: 750000,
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
    await tester.tap(find.text('75%'));
    await tester.pumpAndSettle();

    expect(
      tester
          .widget<ColoredBox>(
            find.byKey(const ValueKey('context-occupancy-fill')),
          )
          .color,
      AppColors.light.accent,
    );
  });

  testWidgets('模型没写上下文长度时不画窗口进度条', (tester) async {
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

    expect(find.text('0.10%'), findsNothing);
    expect(find.text('1,020'), findsOneWidget);
    await tester.tap(find.text('1,020'));
    await tester.pumpAndSettle();

    expect(find.text('1,020 / 1,000,000'), findsNothing);
    expect(find.byKey(const ValueKey('context-occupancy-track')), findsNothing);
    expect(find.text('占本轮用量'), findsOneWidget);
    expect(find.text('输入'), findsOneWidget);
    expect(find.text('输出'), findsOneWidget);
  });
}
