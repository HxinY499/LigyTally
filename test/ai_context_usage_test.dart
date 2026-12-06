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

    expect(find.text('1,020 / 1,000,000'), findsOneWidget);
    expect(find.text('1,000'), findsOneWidget);
    expect(find.text('20'), findsOneWidget);
    expect(find.text('600'), findsOneWidget);
    expect(find.text('缓存命中'), findsOneWidget);
    expect(find.text('400'), findsOneWidget);
    expect(find.text('缓存未命中'), findsOneWidget);
  });
}
