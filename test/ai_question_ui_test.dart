import 'package:flutter/material.dart';
import 'package:flutter_ai_client/flutter_ai_client.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:ligy_tally/core/appearance/appearance.dart';
import 'package:ligy_tally/core/theme/app_theme.dart';
import 'package:ligy_tally/features/ai/application/ai_questions.dart';
import 'package:ligy_tally/features/ai/presentation/ai_question_panel.dart';
import 'package:ligy_tally/features/ai/presentation/ai_tool_row.dart';

Widget _host(Widget home, {Brightness brightness = Brightness.light}) {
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
    theme: buildMaterialTheme(brightness, config),
    builder: (context, child) =>
        FTheme(data: foruiThemeFor(brightness, config), child: child!),
    home: home,
  );
}

void _reduceMotion(WidgetTester tester) {
  tester.binding.platformDispatcher.accessibilityFeaturesTestValue =
      FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(
    tester.binding.platformDispatcher.clearAccessibilityFeaturesTestValue,
  );
}

void main() {
  testWidgets('单选、多选与多题进度按新面板作答', (tester) async {
    _reduceMotion(tester);
    final request = AiQuestionRequest(const [
      AiQuestionSpec('这笔是什么？', ['借款', '代垫'], false),
      AiQuestionSpec('分析哪些方面？', ['餐饮', '交通'], true),
      AiQuestionSpec('具体金额？', [], false),
    ]);
    await tester.pumpWidget(
      _host(Scaffold(body: AiQuestionPanel(request: request))),
    );
    await tester.pumpAndSettle();

    expect(find.text('单选'), findsOneWidget);
    expect(find.text('1 / 3'), findsOneWidget);
    expect(find.text('这笔是什么？'), findsOneWidget);
    expect(find.byTooltip('取消回答'), findsOneWidget);

    await tester.tap(find.text('下一题'));
    await tester.pumpAndSettle();
    expect(find.text('这笔是什么？'), findsOneWidget);

    await tester.tap(find.text('借款'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '礼物');
    await tester.pump();
    await tester.tap(find.text('下一题'));
    await tester.pumpAndSettle();

    expect(find.text('多选'), findsOneWidget);
    expect(find.text('2 / 3'), findsOneWidget);
    await tester.tap(find.text('餐饮'));
    await tester.tap(find.text('交通'));
    await tester.enterText(find.byType(TextField), '旅行');
    await tester.pump();
    await tester.tap(find.text('上一题'));
    await tester.pumpAndSettle();
    expect(find.text('礼物'), findsOneWidget);
    await tester.tap(find.text('下一题'));
    await tester.pumpAndSettle();
    expect(find.text('旅行'), findsOneWidget);

    await tester.tap(find.text('下一题'));
    await tester.pumpAndSettle();
    expect(find.text('填写'), findsOneWidget);
    expect(find.text('3 / 3'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '28');
    await tester.pump();
    await tester.tap(find.text('提交回答'));
    await tester.pumpAndSettle();

    expect(await request.response, [
      ['礼物'],
      ['餐饮', '交通', '旅行'],
      ['28'],
    ]);
  });

  testWidgets('关闭动画时问题面板可以 settle，流光推进后释放不再挂起', (tester) async {
    final request = AiQuestionRequest(const [
      AiQuestionSpec('用途？', ['借款', '消费'], false),
    ]);
    await tester.pumpWidget(
      _host(Scaffold(body: AiQuestionPanel(request: request))),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(AiQuestionPanel), findsOneWidget);
    expect(find.text('单选'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();

    _reduceMotion(tester);
    await tester.pumpWidget(
      _host(Scaffold(body: AiQuestionPanel(request: request))),
    );
    await tester.pumpAndSettle();
    expect(find.byType(CustomPaint), findsWidgets);
    expect(find.text('用途？'), findsOneWidget);
  });

  testWidgets('已回答面板按题分组，多答案用胶囊，填写题带勾选', (tester) async {
    const call = ToolCallPart(
      toolCallId: 'q1',
      toolName: askUserQuestion,
      args: {
        'desc': '确认用途',
        'questions': [
          {
            'question': '这笔是什么？',
            'options': ['借款', '代垫'],
          },
          {
            'question': '分析哪些方面？',
            'options': ['餐饮', '交通'],
            'multiSelect': true,
          },
          {'question': '具体金额？'},
        ],
      },
      state: ToolCallState.outputAvailable,
    );
    const result = ToolResultPart(
      toolCallId: 'q1',
      result: {
        'answers': [
          {
            'question': '这笔是什么？',
            'answers': ['借款'],
          },
          {
            'question': '分析哪些方面？',
            'answers': ['餐饮', '交通', '旅行'],
          },
          {
            'question': '具体金额？',
            'answers': ['28'],
          },
        ],
      },
    );

    await tester.pumpWidget(
      _host(
        const Scaffold(
          body: AiToolRow(call: call, working: false, result: result),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('这笔是什么？'), findsNothing);
    await tester.tap(find.text('确认用途'));
    await tester.pumpAndSettle();

    expect(find.text('1. 这笔是什么？'), findsOneWidget);
    expect(find.text('2. 分析哪些方面？'), findsOneWidget);
    expect(find.text('3. 具体金额？'), findsOneWidget);
    expect(find.text('借款'), findsOneWidget);
    expect(find.text('餐饮'), findsOneWidget);
    expect(find.text('交通'), findsOneWidget);
    expect(find.text('旅行'), findsOneWidget);
    expect(find.text('28'), findsOneWidget);
    expect(find.text('餐饮、交通、旅行'), findsNothing);
    expect(find.byIcon(FLucideIcons.check), findsOneWidget);
  });

  testWidgets('等待回答与取消回答使用统一状态行', (tester) async {
    const call = ToolCallPart(
      toolCallId: 'q2',
      toolName: askUserQuestion,
      args: {'desc': '确认分类'},
      state: ToolCallState.inputAvailable,
    );
    await tester.pumpWidget(
      _host(const Scaffold(body: AiToolRow(call: call, working: true))),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('等待你回答'));
    await tester.pumpAndSettle();
    expect(find.text('请在下方回答'), findsOneWidget);
    expect(find.byIcon(FLucideIcons.messageCircle), findsWidgets);

    const cancelled = ToolResultPart(
      toolCallId: 'q2',
      result: {'cancelled': true, 'message': '用户取消回答，请停止本轮操作，不要再问。'},
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(
      _host(
        const Scaffold(
          body: AiToolRow(call: call, working: false, result: cancelled),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认分类'));
    await tester.pumpAndSettle();
    expect(find.text('已取消回答'), findsOneWidget);
    expect(find.byIcon(FLucideIcons.circleX), findsOneWidget);
  });
}
