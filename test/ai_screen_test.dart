import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:ligy_tally/app/home_shell.dart';
import 'package:ligy_tally/core/preferences/quick_tally_mode.dart';
import 'package:ligy_tally/core/appearance/appearance.dart';
import 'package:ligy_tally/core/database/app_database.dart';
import 'package:ligy_tally/core/media/image_storage.dart';
import 'package:ligy_tally/core/theme/app_theme.dart';
import 'package:ligy_tally/features/ai/application/ai_entry.dart';
import 'package:ligy_tally/features/ai/application/ai_context.dart';
import 'package:ligy_tally/features/ai/application/ai_message_share.dart';
import 'package:ligy_tally/features/ai/application/ai_questions.dart';
import 'package:ligy_tally/features/ai/application/ai_settings.dart';
import 'package:ligy_tally/features/ai/application/ai_turn_format.dart';
import 'package:ligy_tally/features/ai/application/ai_approval.dart';
import 'package:ligy_tally/features/ai/data/ai_chat_store.dart';
import 'package:ligy_tally/features/ai/data/deepseek_key_store.dart';
import 'package:ligy_tally/features/ai/presentation/ai_category_confirm_content.dart';
import 'package:ligy_tally/features/ai/presentation/ai_chat_images.dart';
import 'package:ligy_tally/features/ai/presentation/ai_chat_pane.dart';
import 'package:ligy_tally/features/ai/presentation/ai_arrival.dart';
import 'package:ligy_tally/features/ai/presentation/ai_tool_row.dart';
import 'package:ligy_tally/features/ai/presentation/ai_turn_label.dart';
import 'package:ligy_tally/features/ai/presentation/ai_share_bar.dart';
import 'package:ligy_tally/features/ai/presentation/ai_chat_screen.dart';
import 'package:ligy_tally/features/ai/presentation/ai_settings_screen.dart';
import 'package:ligy_tally/features/ai/presentation/zhima.dart';
import 'package:ligy_tally/features/ledger/application/ledger_service.dart';
import 'package:ligy_tally/features/ledger/application/providers.dart';
import 'package:ligy_tally/shared/widgets/app_widgets.dart';
import 'package:flutter_ai_elements/flutter_ai_elements.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'zhima_test_assets.dart';

class _EmptyKeyStore extends DeepSeekKeyStore {
  @override
  Future<String?> readFor(AiPlatform platform) async => null;

  @override
  Future<void> writeFor(AiPlatform platform, String value) async {}

  @override
  Future<void> clearFor(AiPlatform platform) async {}
}

class _ConfiguredKeyStore extends DeepSeekKeyStore {
  @override
  Future<String?> readFor(AiPlatform platform) async =>
      platform == AiPlatform.deepseek ? 'test-deepseek-key' : null;

  @override
  Future<void> writeFor(AiPlatform platform, String value) async {}

  @override
  Future<void> clearFor(AiPlatform platform) async {}
}

class _ControlledProvider implements LlmProvider {
  final events = StreamController<AiStreamEvent>();

  @override
  Stream<AiStreamEvent> send(
    AiConversation conversation, {
    List<ToolDefinition>? tools,
    AiRequestOptions? options,
  }) => events.stream;
}

class _ScriptProvider implements LlmProvider {
  @override
  Stream<AiStreamEvent> send(
    AiConversation conversation, {
    List<ToolDefinition>? tools,
    AiRequestOptions? options,
  }) async* {
    yield const MessageStarted(
      messageId: 'assistant-1',
      role: AiRole.assistant,
    );
    yield const TextDelta(messageId: 'assistant-1', delta: '本月支出 ¥100.00。');
    yield const MessageFinished(
      messageId: 'assistant-1',
      reason: FinishReason.stop,
    );
  }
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

Widget _chatHost(UseChatController controller) {
  return _host(
    Scaffold(
      body: AppTopBar(
        title: 'AI 助手',
        body: AiChatPane(controller: controller),
      ),
    ),
  );
}

Future<void> _pumpReveal(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
}

Future<List<FilePart>> _chatPhotos(
  WidgetTester tester,
  List<ZhimaAvatar> avatars,
) async {
  await tester.pumpWidget(_host(const Scaffold()));
  final context = tester.element(find.byType(Scaffold));
  final files = <FilePart>[];
  // 真实 PNG 解码要在测试的模拟时钟外完成，否则加载动画会一直运行。
  await tester.runAsync(() async {
    for (final avatar in avatars) {
      final bytes = Uint8List.sublistView(await rootBundle.load(avatar.asset));
      if (!context.mounted) return;
      await precacheImage(MemoryImage(bytes), context);
      files.add(
        FilePart(mediaType: 'image/png', bytes: bytes, name: avatar.name),
      );
    }
  });
  return files;
}

class _ShareDatabase extends AppDatabase {
  _ShareDatabase() : super.forTesting(NativeDatabase.memory());
  int reads = 0;
  Completer<void>? blocked;

  @override
  Future<List<LedgerItem>> transactionsByIds(Iterable<String> ids) async {
    reads++;
    await blocked?.future;
    return super.transactionsByIds(ids);
  }
}

InkWell _shareOption(WidgetTester tester, String label) =>
    tester.widget<InkWell>(
      find.ancestor(of: find.text(label), matching: find.byType(InkWell)),
    );

Future<void> _waitForExport(WidgetTester tester, bool Function() done) async {
  // PNG 编码、临时文件写入由引擎与系统异步完成。
  for (var i = 0; i < 100; i++) {
    if (done() && find.byType(CircularProgressIndicator).evaluate().isEmpty) {
      break;
    }
    await tester.pump(const Duration(milliseconds: 16));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
  }
  expect(done(), isTrue);
  await tester.pumpAndSettle();
}

Future<void> _cacheAvatars(WidgetTester tester) async {
  await tester.pumpWidget(_host(const Scaffold()));
  final context = tester.element(find.byType(Scaffold));
  await precacheChatAvatars(tester, context);
}

void main() {
  testWidgets('打开页面、外部预填、点击和空白不触发摘要，首个有效编辑才触发', (tester) async {
    final controller = UseChatController(provider: _ScriptProvider());
    addTearDown(controller.dispose);
    var count = 0;
    await tester.pumpWidget(
      _host(
        Scaffold(
          body: AiChatPane(
            controller: controller,
            entry: const AiEntry(question: '预填内容'),
            onTyping: () => count++,
          ),
        ),
      ),
    );
    final field = find.byType(TextField);
    await tester.tap(field);
    await tester.enterText(field, '  ');
    await tester.pumpAndSettle();
    expect(count, 0);
    await tester.enterText(field, '午饭');
    await tester.enterText(field, '午饭35');
    await tester.pumpAndSettle();
    expect(count, 1);
  });

  testWidgets('输入区逐题答复，返回修改，单选自填互斥，多选可追加文字', (tester) async {
    tester.binding.platformDispatcher.accessibilityFeaturesTestValue =
        FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(
      tester.binding.platformDispatcher.clearAccessibilityFeaturesTestValue,
    );
    final controller = UseChatController(provider: _ScriptProvider());
    addTearDown(controller.dispose);
    final pending = ValueNotifier<AiQuestionRequest?>(null);
    addTearDown(pending.dispose);
    await tester.pumpWidget(
      _host(
        Scaffold(
          body: AiChatPane(controller: controller, questions: pending),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), '未发送草稿');
    final request = AiQuestionRequest(const [
      AiQuestionSpec('这笔是什么？', ['借款', '代垫'], false),
      AiQuestionSpec('分析哪些方面？', ['餐饮', '交通'], true),
      AiQuestionSpec('具体金额？', [], false),
    ]);
    pending.value = request;
    await tester.pumpAndSettle();
    expect(find.text('未发送草稿'), findsNothing);
    expect(find.text('1 / 3'), findsOneWidget);
    expect(find.text('单选'), findsOneWidget);
    await tester.tap(find.text('下一题'));
    await tester.pumpAndSettle();
    expect(find.text('这笔是什么？'), findsOneWidget);
    expect(find.text('分析哪些方面？'), findsNothing);
    Future<void> tap(String label) async {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    await tap('借款');
    await tap('下一题');
    await tap('餐饮');
    await tap('交通');
    await tester.enterText(find.byType(TextField), '旅行');
    await tap('上一题');
    await tester.enterText(find.byType(TextField), '礼物');
    await tester.pump();
    await tap('下一题');
    expect(find.text('旅行'), findsOneWidget);
    await tap('下一题');
    await tester.enterText(find.byType(TextField), '28');
    await tester.pump();
    await tap('提交回答');
    expect(await request.response, [
      ['礼物'],
      ['餐饮', '交通', '旅行'],
      ['28'],
    ]);
    pending.value = null;
    await tester.pumpAndSettle();
    expect(find.text('未发送草稿'), findsOneWidget);
  });

  testWidgets('小屏键盘下长选项可以滚动，提交按钮不被遮挡且可取消', (tester) async {
    tester.binding.platformDispatcher.accessibilityFeaturesTestValue =
        FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(
      tester.binding.platformDispatcher.clearAccessibilityFeaturesTestValue,
    );
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    tester.view.viewInsets = const FakeViewPadding(bottom: 310);
    addTearDown(tester.view.reset);
    final controller = UseChatController(provider: _ScriptProvider());
    addTearDown(controller.dispose);
    final request = AiQuestionRequest([
      AiQuestionSpec('想看看哪些分类的详细开销？', List.generate(6, (i) => '分类 $i'), true),
    ]);
    final pending = ValueNotifier<AiQuestionRequest?>(request);
    addTearDown(pending.dispose);
    await tester.pumpWidget(
      _host(
        Scaffold(
          body: AiChatPane(controller: controller, questions: pending),
        ),
      ),
    );
    await tester.ensureVisible(find.text('分类 5'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('分类 5'));
    await tester.pumpAndSettle();
    expect(tester.getBottomLeft(find.text('提交回答')).dy, lessThan(330));
    await tester.ensureVisible(find.byTooltip('取消回答'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('取消回答'));
    expect(await request.response, isNull);
  });

  for (final reduced in [false, true]) {
    testWidgets('只有新气泡入场，等待行保留到首段文字（减少动画 $reduced）', (tester) async {
      tester.binding.platformDispatcher.accessibilityFeaturesTestValue =
          FakeAccessibilityFeatures(disableAnimations: reduced);
      addTearDown(
        tester.binding.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      final provider = _ControlledProvider();
      final controller = UseChatController(
        provider: provider,
        initial: AiConversation(
          id: 'test',
          messages: [
            AiMessage.text(id: 'old', role: AiRole.user, text: '历史消息'),
          ],
        ),
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(_chatHost(controller));
      final arrivals = find.descendant(
        of: find.byType(AiArrival),
        matching: find.byType(TweenAnimationBuilder<double>),
      );
      expect(arrivals, findsNothing);
      await tester.enterText(find.byType(TextField), '新消息');
      await tester.pump();
      await tester.tap(find.byTooltip('发送'));
      await tester.pump();
      await tester.pump();
      expect(arrivals, reduced ? findsNothing : findsOneWidget);
      expect(find.byTooltip('停止'), findsOneWidget);
      final header = tester.element(find.byType(AiTurnLabel));
      provider.events.add(
        const MessageStarted(messageId: 'reply', role: AiRole.assistant),
      );
      await tester.pump();
      await tester.pump();
      expect(find.byType(AiLoader), findsOneWidget);
      provider.events.add(const TextDelta(messageId: 'reply', delta: '第一段'));
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('第一段'), findsOneWidget);
      expect(tester.element(find.byType(AiTurnLabel)), same(header));
      expect(find.byType(AiLoader), findsNothing);
      await tester.tap(find.byTooltip('停止'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('发送'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(_chatHost(controller));
      expect(arrivals, findsNothing);
    });
  }

  testWidgets('流式增长保持阅读位置，回到最新后继续贴底', (tester) async {
    final provider = _ControlledProvider();
    final controller = UseChatController(provider: provider);
    addTearDown(controller.dispose);
    await tester.pumpWidget(_chatHost(controller));
    unawaited(controller.sendText('长回答'));
    await tester.pump();
    provider.events.add(
      const MessageStarted(messageId: 'reply', role: AiRole.assistant),
    );
    provider.events.add(
      TextDelta(
        messageId: 'reply',
        delta: List.generate(50, (i) => '这是回答的第 $i 段文字。').join('\n\n'),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    final position = tester
        .widget<ListView>(find.byType(ListView))
        .controller!
        .position;
    expect(position.pixels, 0);
    position.jumpTo(120);
    await tester.pump();
    await tester.pump();
    expect(find.byTooltip('回到最新'), findsOneWidget);
    // The lazy list estimates maxScrollExtent. Check a visible paragraph.
    final anchor = find.textContaining('第 40 段');
    final before = tester.getTopLeft(anchor).dy;
    expect(before, greaterThan(0));
    provider.events.add(
      const TextDelta(messageId: 'reply', delta: '\n\n继续补充。'),
    );
    await tester.pump();
    await tester.pump();
    expect(position.pixels, greaterThan(120));
    expect(tester.getTopLeft(anchor).dy, closeTo(before, 1));
    await tester.tap(find.byTooltip('回到最新'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(position.pixels, 0);
    controller.stop();
    await tester.pumpAndSettle();
  });

  testWidgets('翻阅历史时发送回到底部，切换会话不继承滚动位置或动效', (tester) async {
    UseChatController history(String name) => UseChatController(
      provider: _ScriptProvider(),
      initial: AiConversation(
        id: name,
        messages: [
          for (var i = 0; i < 30; i++)
            AiMessage.text(
              id: '$name-$i',
              role: AiRole.user,
              text: '$name 的历史消息 $i',
            ),
        ],
      ),
    );
    final first = history('甲');
    final second = history('乙');
    addTearDown(first.dispose);
    addTearDown(second.dispose);
    ScrollPosition position() =>
        tester.widget<ListView>(find.byType(ListView)).controller!.position;
    await tester.pumpWidget(_chatHost(first));
    position().jumpTo(600);
    await tester.pumpAndSettle();
    expect(find.byTooltip('回到最新'), findsOneWidget);
    unawaited(first.sendText('新问题'));
    await tester.pumpAndSettle();
    expect(position().pixels, 0);
    expect(find.text('新问题'), findsOneWidget);
    position().jumpTo(600);
    await tester.pumpAndSettle();
    await tester.pumpWidget(_chatHost(second));
    await tester.pumpAndSettle();
    expect(position().pixels, 0);
    expect(find.byTooltip('回到最新'), findsNothing);
    expect(find.text('乙 的历史消息 29'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AiArrival),
        matching: find.byType(TweenAnimationBuilder<double>),
      ),
      findsNothing,
    );
  });

  testWidgets('记账回执只统计成功返回的笔数', (tester) async {
    final controller = UseChatController(
      provider: _ScriptProvider(),
      initial: AiConversation(
        id: 'ledger',
        messages: [
          AiMessage.text(id: 'u', role: AiRole.user, text: '记账'),
          AiMessage(
            id: 'a',
            role: AiRole.assistant,
            parts: [
              for (final id in ['saved', 'cancel', 'error', 'pending'])
                ToolCallPart(
                  toolCallId: id,
                  toolName: 'save_transactions',
                  args: const {'desc': '记账', 'proposedCount': 9},
                  state: ToolCallState.outputAvailable,
                ),
            ],
          ),
          const AiMessage(
            id: 't',
            role: AiRole.tool,
            parts: [
              ToolResultPart(
                toolCallId: 'saved',
                result: {'ok': true, 'savedCount': 2, 'proposedCount': 9},
              ),
              ToolResultPart(
                toolCallId: 'cancel',
                result: {'ok': false, 'error': '用户取消了这次操作'},
                isError: true,
              ),
              ToolResultPart(
                toolCallId: 'error',
                result: 'error',
                isError: true,
              ),
            ],
          ),
        ],
      ),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(_chatHost(controller));
    await tester.pump();
    expect(find.textContaining('已记入'), findsOneWidget);
    expect(find.text('已记入 2 笔'), findsOneWidget);
    expect(find.text('已取消记账'), findsOneWidget);
    expect(find.text('记账出错，请核对账本'), findsOneWidget);
    expect(find.text('未收到记账结果，请核对账本'), findsOneWidget);
    expect(find.byIcon(FLucideIcons.chevronRight), findsNothing);
  });

  testWidgets('芝麻按本机时间展示一张小图和一句问候，所有素材都是单帧', (tester) async {
    final assets = {for (final avatar in ZhimaAvatar.values) avatar.asset};
    for (final (hour, greeting, name) in [
      (0, '晚上好', 'night'),
      (6, '早上好', 'morning'),
      (10, '上午好', 'day'),
      (12, '中午好', 'day'),
      (14, '下午好', 'reading'),
      (18, '晚上好', 'resting'),
      (22, '晚上好', 'night'),
    ]) {
      await tester.pumpWidget(
        _host(Scaffold(body: Center(child: ZhimaHeading.forHour(hour)))),
      );
      final heading = find.byType(ZhimaHeading);
      final text = find.descendant(of: heading, matching: find.byType(Text));
      expect(tester.widget<Text>(text).data, greeting);
      final image = find.descendant(of: heading, matching: find.byType(Image));
      expect(tester.getSize(image).longestSide, lessThanOrEqualTo(88));
      final asset = tester.widget<Image>(image).image as AssetImage;
      expect(asset.assetName, endsWith('/$name.png'));
      assets.add(asset.assetName);
    }

    await tester.runAsync(() async {
      for (final path in assets) {
        final bytes = await rootBundle.load(path);
        final codec = await ui.instantiateImageCodec(
          bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
        );
        expect(codec.frameCount, 1, reason: path);
        codec.dispose();
      }
    });
  });

  test('芝麻仅在本轮实际新增或修改账单后使用记好账的头像', () {
    ZhimaAvatar avatar(
      Map<String, Object?> result, {
      bool working = false,
      bool failed = false,
    }) => ZhimaAvatar.forTurn([
      AiMessage.text(id: 'a', role: AiRole.assistant, text: '记好了'),
      AiMessage(
        id: 't',
        role: AiRole.tool,
        parts: [
          ToolResultPart(toolCallId: 'c', result: result, isError: failed),
        ],
      ),
    ], working: working);

    const saved = {'ok': true, 'savedCount': 1};
    expect(avatar(saved, working: true), ZhimaAvatar.thinking);
    expect(avatar(saved), ZhimaAvatar.saved);
    expect(avatar({'ok': true, 'updatedCount': 2}), ZhimaAvatar.saved);
    expect(
      avatar({'ok': true, 'transactionId': 't', 'changed': false}),
      ZhimaAvatar.listening,
    );
    expect(avatar({'ok': true, 'savedCount': 0}), ZhimaAvatar.listening);
    expect(avatar({'ok': false, 'error': '用户取消了这次操作'}), ZhimaAvatar.listening);
    expect(avatar(saved, failed: true), ZhimaAvatar.listening);
  });

  testWidgets('问问 AI 可改写问题，筛选条件只附加在第一轮', (tester) async {
    final controller = UseChatController(provider: _ScriptProvider());
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _host(
        Scaffold(
          body: AiChatPane(
            controller: controller,
            entry: const AiEntry(
              question: '看一下',
              reference: '统计页 · 2026-10-01 至 2026-10-31',
              lookup: {'categoryId': 'expense_food'},
            ),
            empty: const Text('看推荐'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('看推荐'), findsNothing);
    expect(controller.messages, isEmpty);
    await tester.enterText(find.byType(TextField), '哪些账单多花了钱？');
    await tester.tap(find.byTooltip('发送'));
    await tester.pumpAndSettle();
    expect(controller.messages.first.text, contains('哪些账单多花了钱？'));
    expect(controller.messages.first.text, contains('2026-10-01 至 2026-10-31'));
    expect(find.byTooltip('移除引用'), findsNothing);
    expect(find.text('ledger-lookup'), findsNothing);
    expect(controller.messages.first.text, isNot(contains('expense_food')));
    expect(
      AiEntry.forRequest(controller.messages.first).text,
      contains('expense_food'),
    );
    await tester.enterText(find.byType(TextField), '还有吗');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('发送'));
    await tester.pumpAndSettle();
    expect(
      controller.messages.where((m) => m.role == AiRole.user).last.text,
      '还有吗',
    );
  });

  testWidgets('没有 Key 时 AI 页面显示配置引导，而不是崩溃或空白', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          deepSeekKeyStoreProvider.overrideWithValue(_EmptyKeyStore()),
        ],
        child: _host(const AiChatScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('芝麻'), findsOneWidget);
    expect(find.text('你好，我是芝麻'), findsOneWidget);
    expect(find.byType(ZhimaHeading), findsOneWidget);
    expect(find.textContaining('选择一个平台，连接你的 AI 助手'), findsNothing);
    expect(find.text('配置 AI 服务'), findsOneWidget);
  });

  testWidgets('流式正文能在 AI 页面布局里渲染', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final controller = UseChatController(provider: _ScriptProvider());
    addTearDown(controller.dispose);
    await tester.pumpWidget(_chatHost(controller));
    await controller.sendText('本月花了多少？');
    await tester.pumpAndSettle();

    expect(find.textContaining('本月支出'), findsOneWidget);
    expect(find.text('芝麻'), findsOneWidget);
    expect(find.byType(ZhimaHeading), findsNothing);
    final avatar = find.image(AssetImage(ZhimaAvatar.listening.asset));
    expect(tester.getSize(avatar), const Size.square(24));
    final answer = tester.getRect(find.textContaining('本月支出'));
    final field = tester.getRect(find.byType(TextField));
    expect(
      field.top - answer.bottom,
      inInclusiveRange(16, 88),
      reason: '短回复也该贴在输入框上方，而不是悬在标题下面。answer=$answer field=$field',
    );
    expect(
      find.ancestor(
        of: find.byType(TextField),
        matching: find.byType(CustomScrollView),
      ),
      findsNothing,
      reason: '输入框不能再挂在页头的滚动体上',
    );
  });

  testWidgets('键盘弹起后，新消息贴在输入框上方，不被标题挡住', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(top: 47, bottom: 34);
    addTearDown(tester.view.reset);

    final longText = List.filled(14, '上一轮回答用来把对话撑出一屏。').join();
    final initial = AiConversation(
      id: 'c',
      messages: [
        for (var i = 0; i < 4; i++) ...[
          AiMessage(
            id: 'u$i',
            role: AiRole.user,
            parts: [TextPart('更早的问题 $i')],
          ),
          AiMessage(
            id: 'a$i',
            role: AiRole.assistant,
            parts: [TextPart(longText)],
            status: AiMessageStatus.complete,
          ),
        ],
      ],
    );
    final controller = UseChatController(
      provider: _ScriptProvider(),
      initial: initial,
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(_chatHost(controller));
    await tester.pump();

    const headerBottom = 47.0 + kAppHeaderHeight;
    final listTop = tester.getTopLeft(find.byType(ListView)).dy;
    expect(listTop, greaterThanOrEqualTo(headerBottom - 0.5));
    expect(find.text('更早的问题 0'), findsNothing);

    await tester.tap(find.byType(TextField));
    await tester.pump();
    tester.view.viewInsets = const FakeViewPadding(bottom: 320);
    await tester.pump();
    await tester.enterText(find.byType(TextField), '午饭花了多少');
    await tester.pump();
    await tester.tap(find.byTooltip('发送'));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }

    final question = tester.getRect(find.text('午饭花了多少'));
    final answer = tester.getRect(find.textContaining('本月支出'));
    final field = tester.getRect(find.byType(TextField));
    final distToField = field.top - answer.bottom;
    final distToHeader = question.top - headerBottom;

    expect(
      tester.getTopLeft(find.byType(ListView)).dy,
      greaterThanOrEqualTo(headerBottom - 0.5),
    );
    expect(question.top, greaterThanOrEqualTo(headerBottom));
    expect(answer.top, greaterThanOrEqualTo(question.bottom - 1));
    expect(distToField, inInclusiveRange(16, 88));
    expect(
      distToField,
      lessThan(distToHeader),
      reason:
          '新消息应留在输入框附近，而不是钉到标题下。'
          ' question=$question answer=$answer field=$field',
    );
    expect(field.bottom, lessThanOrEqualTo(844 - 320 + 1));
  });

  testWidgets('AI 设置页展示三个平台，没配 Key 时不列出模型', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          deepSeekKeyStoreProvider.overrideWithValue(_EmptyKeyStore()),
        ],
        child: _host(const AiSettingsScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('AI 助手设置'), findsWidgets);
    expect(find.text('配置'), findsNWidgets(3));
    expect(find.text('连接 AI 助手'), findsOneWidget);
    expect(find.text('DeepSeek'), findsOneWidget);
    expect(find.text('智谱'), findsOneWidget);
    expect(find.text('Kimi'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('当前模型'), findsNothing);
    expect(find.text('deepseek-flash'), findsNothing);
    expect(find.text('glm-5.3'), findsNothing);
    expect(find.text('kimi-k3.1-pro'), findsNothing);
    expect(find.text('关'), findsOneWidget);
    expect(find.text('低'), findsOneWidget);
    expect(find.text('高'), findsOneWidget);
    expect(find.text('最高'), findsOneWidget);
    expect(find.textContaining('日常查账'), findsNothing);
    expect(find.textContaining('复杂分析'), findsNothing);

    for (final platform in kAiPlatforms) {
      await tester.tap(find.text(platform.label));
      await tester.pumpAndSettle();
      expect(find.text('申请 Key'), findsOneWidget);
      expect(find.text('测试连接'), findsOneWidget);
      expect(find.text('清除 Key'), findsNothing);
      expect(
        tester.widget<TextField>(find.byType(TextField)).obscureText,
        isTrue,
      );
      expect(
        tester.widget<AppButton>(find.widgetWithText(AppButton, '保存')).onPress,
        isNull,
      );
      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();
    }
  });

  testWidgets('AI 设置切换模型、思考强度和自动识别，密钥始终脱敏', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      overrides: [
        deepSeekKeyStoreProvider.overrideWithValue(_ConfiguredKeyStore()),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: _host(const AiSettingsScreen()),
      ),
    );
    await tester.pumpAndSettle();
    AiSettings settings() => container.read(aiSettingsProvider).requireValue;
    expect(find.text('test…-key'), findsOneWidget);
    expect(find.text('test-deepseek-key'), findsNothing);
    expect(find.text('支持文字和图片'), findsOneWidget);
    expect(find.text('deepseek-v4-pro'), findsNothing);
    await tester.tap(find.text('切换'));
    await tester.pumpAndSettle();
    expect(find.text('支持图片'), findsOneWidget);
    expect(find.text('仅支持文字'), findsOneWidget);
    expect(find.text('glm-5.3'), findsNothing);
    await tester.tap(find.text('deepseek-v4-pro'));
    await tester.pumpAndSettle();
    expect(settings().model, 'deepseek-v4-pro');
    expect(find.text('仅支持文字'), findsOneWidget);
    expect(find.textContaining('切换到支持图片的模型'), findsOneWidget);
    await tester.tap(find.text('低'));
    await tester.pumpAndSettle();
    expect(settings().reasoning, AiReasoningEffort.low);
    final slider = find.byType(Slider);
    expect(tester.widget<Slider>(slider).divisions, 3);
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('低')).translate(0, -32),
    );
    await gesture.moveTo(tester.getCenter(slider));
    await tester.pump();
    await gesture.moveTo(tester.getCenter(slider).translate(130, 0));
    await tester.pump();
    expect(settings().reasoning, AiReasoningEffort.low);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(settings().reasoning, AiReasoningEffort.max);
    await tester.tap(find.byType(AppSwitch));
    await tester.pumpAndSettle();
    expect(settings().autoRecognizeShares, isTrue);
    await tester.tap(find.text('管理'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      isEmpty,
    );
    expect(find.text('test-deepseek-key'), findsNothing);
    expect(find.text('清除 Key'), findsOneWidget);
    expect(
      tester.widget<AppButton>(find.widgetWithText(AppButton, '测试连接')).onPress,
      isNotNull,
    );
    expect(
      tester
          .widget<AppButton>(find.widgetWithText(AppButton, '更新 Key'))
          .onPress,
      isNull,
    );
  });

  testWidgets('小屏弹出键盘后可保存和更换 Key，清除前需要确认', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      overrides: [deepSeekKeyStoreProvider.overrideWithValue(_EmptyKeyStore())],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: _host(const AiSettingsScreen()),
      ),
    );
    await tester.pumpAndSettle();
    AiSettings settings() => container.read(aiSettingsProvider).requireValue;
    Future<void> tap(String label) async {
      final target = find.text(label).last;
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tap('智谱');
    tester.view.viewInsets = const FakeViewPadding(bottom: 320);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '  demo-first-1234  ');
    await tester.pumpAndSettle();
    expect(find.text('保存').hitTestable(), findsOneWidget);
    await tap('保存');
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(settings().keyFor(AiPlatform.glm), 'demo-first-1234');
    expect(find.text('demo…1234'), findsOneWidget);
    expect(find.text('glm-5.3'), findsOneWidget);
    expect(find.textContaining('仍按「低」处理'), findsOneWidget);
    await tap('管理');
    await tester.enterText(find.byType(TextField), 'demo-new-5678');
    await tester.pumpAndSettle();
    await tap('更新 Key');
    expect(settings().keyFor(AiPlatform.glm), 'demo-new-5678');
    expect(find.text('demo…5678'), findsOneWidget);
    await tap('管理');
    await tap('清除 Key');
    await tap('取消');
    expect(settings().hasKey, isTrue);
    await tap('清除 Key');
    await tap('清除 Key');
    expect(settings().hasKey, isFalse);
    expect(find.text('当前模型'), findsNothing);
    expect(find.text('分享后自动识别'), findsNothing);
    expect(find.text('连接 AI 助手'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  });

  Future<void> pumpConfigured(
    WidgetTester tester,
    Size size, {
    Future<void> Function()? prepare,
    Widget home = const AiChatScreen(),
    bool floating = false,
  }) async {
    SharedPreferences.setMockInitialValues({});
    if (prepare != null) await prepare();
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final database = AppDatabase.forTesting(NativeDatabase.memory());
    final mediaRoot = Directory.systemTemp.createTempSync('ligy_ai_screen_');
    addTearDown(() async {
      await database.close();
      mediaRoot.deleteSync(recursive: true);
    });
    await database.exportCategories();
    final ledger = LedgerService(database, ImageStorage.atRoot(mediaRoot.path));

    await ledger.save(
      kind: 0,
      amountCents: 2800,
      categoryId: 'expense_food_meals',
      accountingDate: DateTime.now(),
      occurredAt: DateTime.now(),
      note: '午饭',
      pendingImages: const [],
      existingImages: const [],
      removedImageIds: const {},
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          if (floating)
            navBarStyleProvider.overrideWithValue(NavBarStyle.floating),
          deepSeekKeyStoreProvider.overrideWithValue(_ConfiguredKeyStore()),
          databaseProvider.overrideWithValue(database),
          ledgerServiceProvider.overrideWithValue(ledger),
        ],
        child: _host(home),
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final style in NavBarStyle.values) {
    testWidgets('从账单进入 AI 带上原账单，${style.label}底栏和键盘不会遮住输入框', (tester) async {
      await pumpConfigured(
        tester,
        const Size(390, 844),
        home: const HomeShell(),
        floating: style == NavBarStyle.floating,
      );
      await tester.tap(find.textContaining('午饭'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('问问 AI'));
      await tester.pumpAndSettle();
      final pane = tester.widget<AiChatPane>(find.byType(AiChatPane));
      expect(pane.entry!.reference, contains('账单详情'));
      expect(pane.entry!.lookup['id'], isNotEmpty);
      expect(pane.controller.messages, isEmpty);
      expect(find.text('明细'), findsOneWidget);
      final field = find.byType(TextField);
      final nav = find.ancestor(
        of: find.text('明细'),
        matching: find.byType(BackdropFilter),
      );
      final gap =
          tester.getTopLeft(nav).dy -
          tester.getBottomLeft(find.byTooltip('发送')).dy;
      expect(gap, inInclusiveRange(10, 25), reason: '输入框避开底栏，不重复加留白');
      await tester.tap(field);
      tester.view.viewInsets = const FakeViewPadding(bottom: 320);
      await tester.pumpAndSettle();
      expect(tester.getBottomLeft(field).dy, lessThanOrEqualTo(844 - 320));
      expect(tester.getBottomLeft(field).dy, greaterThan(844 - 320 - 125));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(Duration.zero);
    });
  }

  testWidgets('启动 AI 和统计提问共用主标签，切页保留草稿且不自动发送', (tester) async {
    const shares = MethodChannel('com.ligy.ligy_tally/image_shares');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(shares, (call) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(shares, null));
    await pumpConfigured(
      tester,
      const Size(390, 844),
      home: const HomeShell(),
      prepare: () async {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(launchPagePrefsKey, LaunchPage.ai.name);
      },
    );
    await tester.pumpAndSettle();
    expect(find.text('明细'), findsOneWidget);
    expect(find.byType(AiChatPane), findsOneWidget);
    expect(find.text('记一笔'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byTooltip('日历'), findsOneWidget);
    await tester.tap(find.text('统计'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('问问 AI'));
    await tester.pumpAndSettle();
    final pane = tester.widget<AiChatPane>(find.byType(AiChatPane));
    expect(pane.entry!.reference, contains('统计页'));
    expect(pane.entry!.lookup, contains('excludedCategoryIds'));
    expect(pane.controller.messages, isEmpty);
    expect(find.text(pane.entry!.question), findsOneWidget);
    await tester.enterText(find.byType(TextField), '改写后保留的草稿');
    await tester.pumpAndSettle();
    await tester.tap(find.text('明细'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('芝麻'));
    await tester.pumpAndSettle();
    expect(find.text('改写后保留的草稿'), findsOneWidget);
    expect(
      tester.widget<AiChatPane>(find.byType(AiChatPane)).controller,
      same(pane.controller),
    );
    expect(pane.controller.messages, isEmpty);
    expect(find.byType(AiChatScreen, skipOffstage: false), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
  });

  testWidgets('消费洞察的芝麻解读仍跳到统计提问', (tester) async {
    const shares = MethodChannel('com.ligy.ligy_tally/image_shares');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(shares, (call) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(shares, null));
    await pumpConfigured(tester, const Size(390, 844), home: const HomeShell());
    await tester.pumpAndSettle();
    await tester.tap(find.text('统计'));
    await tester.pumpAndSettle();
    expect(find.text('消费洞察'), findsOneWidget);
    expect(find.text('芝麻解读'), findsOneWidget);
    await tester.tap(find.text('芝麻解读'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final pane = tester.widget<AiChatPane>(find.byType(AiChatPane));
    expect(pane.controller.messages, isNotEmpty);
    expect(pane.controller.messages.first.text, contains('请用具体账单分析下面的消费变化'));
    expect(pane.controller.messages.first.text, contains('统计页'));
    expect(find.text('明细'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
  });

  testWidgets('窄屏空状态不占满输入区，键盘弹起后仍可编辑长草稿及切换模型', (tester) async {
    await pumpConfigured(tester, const Size(320, 640));
    final first = tester.getRect(find.text('近30天「餐饮」花了多少？'));
    final second = tester.getRect(find.text('近30天最大一笔支出是什么？'));
    expect(
      tester.getBottomLeft(find.byType(ZhimaHeading)).dy,
      lessThan(first.top),
    );
    expect(first.left, second.left);
    expect(
      second.bottom,
      lessThan(tester.getTopLeft(find.byType(TextField)).dy),
    );
    expect(second.top, greaterThan(first.bottom));
    expect(find.text('这个月花了多少？'), findsNothing);
    expect(find.text('本月哪类花得最多？'), findsNothing);
    expect(find.byTooltip('切换模型'), findsOneWidget);
    await tester.tap(find.byType(TextField));
    tester.view.viewInsets = const FakeViewPadding(bottom: 285);
    await tester.pumpAndSettle();
    expect(find.byType(ZhimaHeading), findsNothing);
    expect(find.text('近30天「餐饮」花了多少？').hitTestable(), findsOneWidget);
    await tester.enterText(
      find.byType(TextField),
      List.filled(10, '午餐 28 元').join('\n'),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('近30天「餐饮」花了多少？'), findsNothing);
    expect(find.byType(ZhimaHeading), findsNothing);
    expect(
      tester.getBottomRight(find.byTooltip('发送')).dy,
      lessThanOrEqualTo(355),
    );
    expect(find.byTooltip('切换模型').hitTestable(), findsOneWidget);
    expect(find.byTooltip('思考强度').hitTestable(), findsOneWidget);
  });

  testWidgets('配置 Key 后可以打开聊天记录', (tester) async {
    await pumpConfigured(tester, const Size(390, 844));
    expect(find.byTooltip('切换模型'), findsOneWidget);
    expect(find.byTooltip('思考强度'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('近30天「餐饮」花了多少？')).dy,
      lessThan(tester.getTopLeft(find.text('近30天最大一笔支出是什么？')).dy),
    );
    expect(find.text('问问你的账本'), findsNothing);
    expect(find.text('这个月花了多少？'), findsNothing);
    expect(find.byType(ZhimaHeading), findsOneWidget);
    expect(find.text('我会先查账单，记账或删除前请你确认。'), findsNothing);
    expect(find.text('AI 可能出错，请核对金额和分类'), findsNothing);
    expect(find.byTooltip('聊天记录'), findsOneWidget);
    expect(find.byIcon(FLucideIcons.search), findsOneWidget);
    expect(find.byTooltip('开启新话题'), findsNothing);
    expect(find.text('新会话'), findsNothing);
    expect(find.text('芝麻'), findsOneWidget);
    expect(find.byIcon(FLucideIcons.chevronLeft), findsNothing);

    await tester.tap(find.byTooltip('聊天记录'));
    await tester.pumpAndSettle();

    expect(find.text('聊天记录'), findsOneWidget);
    expect(find.text('新建'), findsNothing);
    expect(find.text('还没有聊天记录'), findsOneWidget);
    expect(find.text('新会话'), findsNothing);
    expect(find.byIcon(FLucideIcons.chevronLeft), findsNothing);

    Navigator.of(tester.element(find.text('聊天记录'))).pop();
    await tester.pumpAndSettle();
    expect(find.byIcon(FLucideIcons.chevronLeft), findsNothing);

    await tester.tap(find.byType(TextField));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('切换模型'));
    await tester.pumpAndSettle();
    expect(find.text('deepseek-flash'), findsWidgets);
    expect(find.text('deepseek-v4-pro'), findsOneWidget);
    expect(find.text('glm-5.3'), findsNothing);
    expect(find.text('kimi-k3.1-pro'), findsNothing);
    expect(find.textContaining('可以看图'), findsNothing);
    expect(find.textContaining('不能看图'), findsNothing);

    Navigator.of(tester.element(find.text('模型'))).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('思考强度'));
    await tester.pumpAndSettle();
    expect(find.text('关'), findsOneWidget);
    expect(find.text('低'), findsOneWidget);
    expect(find.text('高'), findsWidgets);
    expect(find.text('最高'), findsOneWidget);
    final slider = find.byType(Slider);
    expect(tester.widget<Slider>(slider).divisions, 3);
    await tester.drag(slider, const Offset(-200, 0));
    await tester.pumpAndSettle();
    expect(slider, findsNothing);
    final pane = tester.widget<AiChatPane>(find.byType(AiChatPane));
    expect(pane.reasoningLabel, '关');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('ai_deepseek_reasoning_v1'), 'off');
  });

  Future<void> seedThreads() async {
    final store = PrefsChatThreadStore();
    for (final (id, text) in [('food', '上月餐饮花了多少？'), ('rent', '房租是多少？')]) {
      await store.save(
        id,
        AiConversation(
          id: id,
          messages: [
            AiMessage.text(
              id: '$id-user',
              role: AiRole.user,
              text: text,
              createdAt: DateTime(2026, 11, 2, 18, 53),
            ),
          ],
        ),
      );
    }
    await store.writeActiveThreadId('rent');
  }

  testWidgets('输入不落盘，首发收起页头，手动切话题保留记录', (tester) async {
    await pumpConfigured(tester, const Size(390, 844));
    final store = PrefsChatThreadStore();
    final pane = find.byType(AiChatPane);
    final title = find.descendant(
      of: find.byType(AppChromeGlass),
      matching: find.text('芝麻'),
    );
    double fontSize() => tester.widget<Text>(title).style!.fontSize!;
    double height() => tester.getTopLeft(pane).dy;
    void expectExpanded() {
      expect(fontSize(), 28);
      expect(height(), kAppHeaderExpandedHeight);
      expect(tester.getTopLeft(title).dx, kAppHeaderGutter);
      expect(
        tester.getCenter(find.byTooltip('聊天记录')).dy,
        closeTo(tester.getCenter(title).dy, 0.5),
      );
    }

    expectExpanded();
    final chat = tester.widget<AiChatPane>(pane).controller;
    final provider = _ControlledProvider();
    chat.setProvider(provider);
    await tester.enterText(find.byType(TextField), '今天吃了什么？');
    tester.view.viewInsets = const FakeViewPadding(bottom: 290);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expectExpanded();
    expect(find.byType(ZhimaHeading), findsOneWidget);
    expect(await store.listThreads(), isEmpty);
    expect(await store.readActiveThreadId(), isNull);
    expect(await store.load(chat.conversation.id), isNull);

    await tester.tap(find.byTooltip('发送'));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(height(), allOf(greaterThan(56), lessThan(88)));
    expect(fontSize(), allOf(greaterThan(20), lessThan(28)));
    expect(find.byType(ZhimaHeading), findsOneWidget);
    final timeline = ProviderScope.containerOf(
      tester.element(pane),
      listen: false,
    ).read(aiContextProvider);
    expect((await timeline.page()).messages.single.text, '今天吃了什么？');

    await tester.pump(const Duration(milliseconds: 150));
    expect(height(), kAppHeaderHeight);
    expect(fontSize(), 20);
    expect(find.byType(ZhimaHeading), findsNothing);
    expect(find.text('今天吃了什么？'), findsOneWidget);
    await tester.tap(find.byTooltip('停止'));
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pumpAndSettle();
    expect(height(), kAppHeaderHeight);

    await tester.tap(find.byTooltip('开启新话题'));
    await tester.pumpAndSettle();
    expect(height(), kAppHeaderHeight);
    expect(find.text('新话题'), findsOneWidget);
    expect(find.text('今天吃了什么？'), findsOneWidget);
    expect((await timeline.page()).topics, contains(chat.messages.first.id));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
  });

  testWidgets('旧会话合并为单一时间流，切话题仍保留输入草稿', (tester) async {
    await pumpConfigured(tester, const Size(320, 640), prepare: seedThreads);
    expect(find.text('上月餐饮花了多少？'), findsOneWidget);
    expect(find.text('房租是多少？'), findsOneWidget);
    expect(find.text('2026-11-02'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '还没发出去');
    await tester.tap(find.byTooltip('开启新话题'));
    await tester.pumpAndSettle();
    expect(find.text('还没发出去'), findsOneWidget);
    expect(find.text('新话题'), findsOneWidget);
    await tester.tap(find.byTooltip('开启新话题'));
    await tester.pumpAndSettle();
    expect(find.text('新话题'), findsOneWidget);
  });

  testWidgets('底栏芝麻原地选择消息，取消和系统返回都先退出多选', (tester) async {
    const shares = MethodChannel('com.ligy.ligy_tally/image_shares');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(shares, (call) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(shares, null));
    await pumpConfigured(
      tester,
      const Size(390, 844),
      home: const HomeShell(),
      prepare: seedThreads,
    );
    await tester.tap(find.text('芝麻'));
    await tester.pumpAndSettle();
    final pane = find.byType(AiChatPane);
    final original = tester.state(pane);
    await tester.enterText(find.byType(TextField), '还没写完');
    for (final cancel in [false, true]) {
      await tester.longPress(find.text('房租是多少？'));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
      await tester.tap(find.text('分享'));
      await tester.pumpAndSettle();
      expect(tester.state(pane), same(original));
      expect(find.text('选择对话'), findsOneWidget);
      expect(find.text('明细'), findsNothing);
      expect(find.byTooltip('聊天记录'), findsNothing);
      expect(find.byType(TextField), findsNothing);
      expect(find.text('文本').hitTestable(), findsOneWidget);
      expect(find.text('图片').hitTestable(), findsOneWidget);
      await tester.dragFrom(
        tester.getCenter(find.text('房租是多少？')),
        const Offset(-340, 0),
      );
      await tester.pumpAndSettle();
      if (cancel) {
        await tester.tap(find.text('取消'));
      } else {
        await tester.binding.handlePopRoute();
      }
      await tester.pumpAndSettle();
      expect(find.text('选择对话'), findsNothing);
      expect(find.text('明细'), findsOneWidget);
      expect(find.text('还没写完'), findsOneWidget);
      expect(find.byTooltip('聊天记录'), findsOneWidget);
    }
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
  });

  testWidgets('底栏芝麻页开关聊天记录、切话题不出现返回按钮', (tester) async {
    const shares = MethodChannel('com.ligy.ligy_tally/image_shares');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(shares, (call) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(shares, null));

    await pumpConfigured(
      tester,
      const Size(390, 844),
      home: const HomeShell(),
      prepare: seedThreads,
    );

    expect(find.text('芝麻'), findsOneWidget);
    expect(find.text('AI'), findsNothing);
    await tester.tap(find.text('芝麻'));
    await tester.pumpAndSettle();
    expect(find.byIcon(FLucideIcons.messageSquarePlus), findsOneWidget);
    expect(find.byTooltip('返回'), findsNothing);
    expect(find.byIcon(FLucideIcons.chevronLeft), findsNothing);

    await tester.tap(find.byTooltip('聊天记录'));
    await tester.pumpAndSettle();
    expect(find.text('聊天记录'), findsOneWidget);
    expect(find.byTooltip('返回'), findsNothing);
    expect(find.byIcon(FLucideIcons.chevronLeft), findsNothing);

    Navigator.of(tester.element(find.text('聊天记录'))).pop();
    await tester.pumpAndSettle();
    expect(find.text('聊天记录'), findsNothing);
    expect(find.byTooltip('返回'), findsNothing);
    expect(find.byIcon(FLucideIcons.chevronLeft), findsNothing);

    await tester.tap(find.byTooltip('开启新话题'));
    await tester.pumpAndSettle();
    expect(find.text('新话题'), findsOneWidget);
    expect(find.byTooltip('返回'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
  });

  testWidgets('推入的芝麻对话在聊天记录开关后仍能返回', (tester) async {
    await pumpConfigured(
      tester,
      const Size(390, 844),
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute<void>(builder: (_) => const AiChatScreen()),
              ),
              child: const Text('打开芝麻'),
            ),
          ),
        ),
      ),
    );

    expect(find.byTooltip('返回'), findsNothing);
    await tester.tap(find.text('打开芝麻'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('返回'), findsOneWidget);
    expect(find.byIcon(FLucideIcons.messageSquarePlus), findsNothing);

    await tester.tap(find.byTooltip('聊天记录'));
    await tester.pumpAndSettle();
    expect(find.text('聊天记录'), findsOneWidget);
    expect(find.byTooltip('返回'), findsOneWidget);

    Navigator.of(tester.element(find.text('聊天记录'))).pop();
    await tester.pumpAndSettle();
    expect(find.byTooltip('返回'), findsOneWidget);

    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(find.text('打开芝麻'), findsOneWidget);
    expect(find.byType(AiChatScreen), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
  });

  testWidgets('时间流和聊天记录靠近旧消息才翻页，翻页不移动阅读位置，搜索重新从头加载', (tester) async {
    await pumpConfigured(
      tester,
      const Size(390, 844),
      prepare: () => PrefsChatThreadStore().save(
        'pages',
        AiConversation(
          id: 'pages',
          messages: [
            for (var i = 1; i <= 55; i++)
              AiMessage.text(
                id: 'u$i',
                role: AiRole.user,
                text: '午餐记录 $i',
                createdAt: DateTime(2026, 12, 26, 10, i),
              ),
          ],
        ),
      ),
    );
    final chat = find.byType(AiChatPane);
    AiChatPane pane() => tester.widget<AiChatPane>(chat);
    final list = find.descendant(of: chat, matching: find.byType(ListView));
    final scroll = tester.widget<ListView>(list).controller!;
    expect(pane().controller.messages, hasLength(24));
    expect(pane().older, isEmpty);
    expect(scroll.offset, 0);
    for (final count in [24, 31]) {
      final target = scroll.position.maxScrollExtent - 60;
      scroll.jumpTo(target);
      await tester.pumpAndSettle();
      expect(scroll.offset, closeTo(target, 1));
      expect(pane().older, hasLength(count));
    }
    expect(pane().loadEarlier, isNull);
    expect(pane().older.first.text, '午餐记录 1');
    expect(pane().controller.messages, hasLength(24));

    await tester.tap(find.byTooltip('聊天记录'));
    await tester.pumpAndSettle();
    final sheet = find.byType(BottomSheet);
    final results = find.descendant(of: sheet, matching: find.byType(ListView));
    int? rowCount() =>
        tester.widget<ListView>(results).childrenDelegate.estimatedChildCount;
    // 有下一页时，末尾还有一个加载指示器。
    expect(rowCount(), 25);
    expect(find.text('加载更多'), findsNothing);
    for (final count in [49, 55]) {
      final previous = rowCount();
      for (var i = 0; i < 10 && rowCount() == previous; i++) {
        await tester.drag(results, const Offset(0, -340));
        await tester.pumpAndSettle();
      }
      expect(rowCount(), count);
    }
    await tester.enterText(find.byType(TextField).last, '午餐记录 55');
    await tester.pumpAndSettle();
    expect(rowCount(), 1);
    expect(
      find.descendant(of: results, matching: find.text('午餐记录 55')),
      findsOneWidget,
    );
    await tester.tap(find.byTooltip('清除搜索'));
    await tester.pumpAndSettle();
    expect(rowCount(), 25);
  });

  testWidgets('聊天记录支持关键词筛选和单轮删除', (tester) async {
    await pumpConfigured(tester, const Size(390, 844), prepare: seedThreads);
    await tester.tap(find.byTooltip('聊天记录'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '房租');
    await tester.pumpAndSettle();
    final sheet = find.byType(BottomSheet);
    expect(
      find.descendant(of: sheet, matching: find.text('上月餐饮花了多少？')),
      findsNothing,
    );
    await tester.tap(find.descendant(of: sheet, matching: find.text('房租是多少？')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除这轮对话'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除').last);
    await tester.pumpAndSettle();
    expect(find.text('房租是多少？'), findsNothing);
    expect(find.text('上月餐饮花了多少？'), findsOneWidget);
  });

  testWidgets('生成中过程默认收起，手动展开后完成时保持打开', (tester) async {
    final provider = _ControlledProvider();
    final controller = UseChatController(provider: provider);
    addTearDown(controller.dispose);
    await tester.pumpWidget(_chatHost(controller));
    unawaited(controller.sendText('帮我看看'));
    await tester.pump();
    provider.events
      ..add(const MessageStarted(messageId: 'reply', role: AiRole.assistant))
      ..add(const ReasoningDelta(messageId: 'reply', delta: '先核对日期'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('思考中'), findsOneWidget);
    expect(find.text('先核对日期'), findsNothing);

    await tester.tap(find.text('思考中'));
    await _pumpReveal(tester);
    expect(find.text('思考中'), findsNWidgets(2));
    expect(find.text('先核对日期'), findsNothing);
    await tester.tap(find.byType(AiReasoningRow));
    await _pumpReveal(tester);
    expect(find.text('先核对日期'), findsOneWidget);

    provider.events.add(
      const ReasoningDelta(messageId: 'reply', delta: '，再看星期'),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('先核对日期，再看星期'), findsOneWidget);

    provider.events
      ..add(const TextDelta(messageId: 'reply', delta: '今天是周一。'))
      ..add(
        const MessageFinished(messageId: 'reply', reason: FinishReason.stop),
      );
    await provider.events.close();
    await tester.pumpAndSettle();
    expect(find.text('先核对日期，再看星期'), findsOneWidget);
    expect(find.text('今天是周一。'), findsOneWidget);
    await tester.tap(find.text('思考过程'));
    await tester.pumpAndSettle();
    expect(find.text('先核对日期，再看星期'), findsNothing);
    expect(find.text('已思考'), findsNothing);
    await tester.tap(find.text('思考过程'));
    await tester.pumpAndSettle();
    expect(find.text('已思考'), findsOneWidget);
    expect(find.text('先核对日期，再看星期'), findsNothing);
    await tester.tap(find.byType(AiReasoningRow));
    await tester.pumpAndSettle();
    expect(find.text('先核对日期，再看星期'), findsOneWidget);
    await tester.tap(find.text('思考过程'));
    await tester.pumpAndSettle();
    expect(find.text('先核对日期，再看星期'), findsNothing);
    expect(find.text('今天是周一。'), findsOneWidget);
  });

  testWidgets('长对话中展开最新回复的过程时，入口保持在原位置', (tester) async {
    final controller = UseChatController(
      provider: _ScriptProvider(),
      initial: AiConversation(
        id: 'scroll',
        messages: [
          AiMessage.text(id: 'u', role: AiRole.user, text: '查询支出'),
          AiMessage.text(
            id: 'a',
            role: AiRole.assistant,
            text: '支出明细\n\n' * 50,
          ),
          AiMessage.text(id: 'u2', role: AiRole.user, text: '看看趋势'),
          AiMessage(
            id: 'a2',
            role: AiRole.assistant,
            parts: [
              ReasoningPart('对比各月支出\n' * 12),
              const TextPart('这个月支出略有增加。'),
            ],
          ),
        ],
      ),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(_chatHost(controller));
    await tester.pumpAndSettle();
    final label = find.text('思考过程');
    final before = tester.getCenter(label).dy;
    await tester.tap(label);
    await tester.pumpAndSettle();
    expect(tester.getCenter(label).dy, closeTo(before, 1));
    await tester.tap(label);
    await tester.pumpAndSettle();
    expect(tester.getCenter(label).dy, closeTo(before, 1));
  });

  testWidgets('历史记录中单次查询也折叠，普通回复仅显示用时', (tester) async {
    final controller = UseChatController(
      provider: _ScriptProvider(),
      initial: AiConversation(
        id: 'history',
        messages: [
          AiMessage.text(id: 'u', role: AiRole.user, text: '餐饮支出'),
          const AiMessage(
            id: 'a',
            role: AiRole.assistant,
            parts: [
              ToolCallPart(
                toolCallId: 'c1',
                toolName: 'search_transactions',
                args: {'desc': '查看餐饮账单'},
                state: ToolCallState.outputAvailable,
              ),
              TextPart('餐饮支出为 20 元。'),
            ],
          ),
          AiMessage.text(id: 'u2', role: AiRole.user, text: '谢谢'),
          const AiMessage(
            id: 'a2',
            role: AiRole.assistant,
            parts: [
              DataPart(dataType: kTurnTimingDataType, data: {'ms': 2300}),
              TextPart('不用谢。'),
            ],
          ),
        ],
      ),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(_chatHost(controller));
    await tester.pumpAndSettle();
    expect(find.text('用时 2.3 秒'), findsOneWidget);
    expect(find.byTooltip('分享'), findsNWidgets(2));
    expect(find.text('查看餐饮账单'), findsNothing);
    await tester.tap(find.text('查询过程'));
    await tester.pumpAndSettle();
    expect(find.text('查看餐饮账单'), findsOneWidget);
    expect(find.text('餐饮支出为 20 元。'), findsOneWidget);
  });

  testWidgets('查询过程与用时在芝麻同一行，展开能看到思考和工具说明', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final controller = UseChatController(
      provider: _ScriptProvider(),
      initial: AiConversation(
        id: 'c',
        messages: [
          AiMessage.text(id: 'u', role: AiRole.user, text: '这个月花了多少'),
          AiMessage(
            id: 'a',
            role: AiRole.assistant,
            parts: [
              const DataPart(dataType: kTurnTimingDataType, data: {'ms': 1200}),
              const ReasoningPart('先对一下这个月的范围'),
              const ToolCallPart(
                toolCallId: 'c1',
                toolName: 'get_cashflow_summary',
                args: {
                  'desc': '查询这个月的收支',
                  'from': '2026-11-01',
                  'to': '2026-11-14',
                },
                state: ToolCallState.outputAvailable,
              ),
              const TextPart('本月支出不多。'),
            ],
          ),
          const AiMessage(
            id: 'tool',
            role: AiRole.tool,
            parts: [
              ToolResultPart(toolCallId: 'c1', result: {'expenseCents': 10000}),
            ],
          ),
        ],
      ),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(_chatHost(controller));
    await tester.pumpAndSettle();

    final process = find.text('查询过程 · 1.2 秒');
    expect(process, findsOneWidget);
    expect(
      tester.getCenter(process).dy,
      closeTo(tester.getCenter(find.text('芝麻')).dy, 1),
    );
    expect(find.textContaining('本月支出不多'), findsOneWidget);
    expect(find.textContaining('先对一下'), findsNothing);
    expect(find.text('查询这个月的收支'), findsNothing);

    await tester.tap(process);
    await tester.pumpAndSettle();
    expect(find.text('已思考'), findsOneWidget);
    expect(find.textContaining('先对一下'), findsNothing);
    expect(find.text('查询这个月的收支'), findsOneWidget);
    expect(find.text('get_cashflow_summary'), findsNothing);

    await tester.tap(find.byType(AiReasoningRow));
    await tester.pumpAndSettle();
    expect(find.textContaining('先对一下'), findsOneWidget);

    await tester.tap(find.text('查询这个月的收支'));
    await tester.pumpAndSettle();
    expect(find.text('get_cashflow_summary'), findsOneWidget);
    expect(find.textContaining('expenseCents'), findsOneWidget);
  });

  testWidgets('处理中外层过程默认收起，展开后思考和工具仍各自收起', (tester) async {
    final provider = _ControlledProvider();
    final controller = UseChatController(provider: provider);
    addTearDown(controller.dispose);
    await tester.pumpWidget(_chatHost(controller));
    unawaited(controller.sendText('这个月花了多少'));
    await tester.pump();
    provider.events
      ..add(const MessageStarted(messageId: 'reply', role: AiRole.assistant))
      ..add(const ReasoningDelta(messageId: 'reply', delta: '先核对这个月范围'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('思考中'), findsOneWidget);
    expect(find.text('先核对这个月范围'), findsNothing);
    expect(find.text('已思考'), findsNothing);

    provider.events.add(
      const ToolCallStarted(
        messageId: 'reply',
        toolCallId: 'c1',
        toolName: 'get_cashflow_summary',
      ),
    );
    provider.events.add(
      const ToolCallDelta(
        toolCallId: 'c1',
        argumentsDelta: '{"desc":"查询这个月的收支"}',
      ),
    );
    provider.events.add(const ToolCallReady(toolCallId: 'c1'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('查询这个月的收支'), findsOneWidget);
    expect(find.text('先核对这个月范围'), findsNothing);
    expect(find.text('思考中'), findsNothing);

    await tester.tap(find.text('查询这个月的收支'));
    await _pumpReveal(tester);
    expect(find.text('已思考'), findsOneWidget);
    expect(find.text('先核对这个月范围'), findsNothing);
    expect(find.text('get_cashflow_summary'), findsNothing);

    await tester.tap(find.byType(AiReasoningRow));
    await _pumpReveal(tester);
    expect(find.text('先核对这个月范围'), findsOneWidget);
    await tester.tap(find.byType(AiToolRow));
    await _pumpReveal(tester);
    expect(find.text('get_cashflow_summary'), findsOneWidget);

    await provider.events.close();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('多选时收起已展开的过程，取消后仍保持收起', (tester) async {
    final controller = UseChatController(
      provider: _ScriptProvider(),
      initial: AiConversation(
        id: 'select-process',
        messages: [
          AiMessage.text(id: 'u', role: AiRole.user, text: '这个月花了多少'),
          AiMessage(
            id: 'a',
            role: AiRole.assistant,
            parts: [
              const ReasoningPart('先对一下这个月的范围'),
              const ToolCallPart(
                toolCallId: 'c1',
                toolName: 'get_cashflow_summary',
                args: {'desc': '查询这个月的收支'},
                state: ToolCallState.outputAvailable,
              ),
              const TextPart('本月支出不多。'),
            ],
          ),
          const AiMessage(
            id: 'tool',
            role: AiRole.tool,
            parts: [
              ToolResultPart(toolCallId: 'c1', result: {'expenseCents': 10000}),
            ],
          ),
        ],
      ),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(_chatHost(controller));
    await tester.pumpAndSettle();

    await tester.tap(find.text('查询过程'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(AiReasoningRow));
    await tester.pumpAndSettle();
    expect(find.textContaining('先对一下'), findsOneWidget);
    expect(find.text('查询这个月的收支'), findsOneWidget);

    await tester.tap(find.byTooltip('分享'));
    await tester.pumpAndSettle();
    expect(find.text('选择对话'), findsOneWidget);
    expect(find.text('查询过程'), findsNothing);
    expect(find.text('已思考'), findsNothing);
    expect(find.textContaining('先对一下'), findsNothing);
    expect(find.text('查询这个月的收支'), findsNothing);
    expect(find.textContaining('本月支出不多'), findsOneWidget);

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('查询过程'), findsOneWidget);
    expect(find.textContaining('先对一下'), findsNothing);
    expect(find.text('查询这个月的收支'), findsNothing);
  });

  testWidgets('正文中包含 <chart> 标记时实时查库渲染内嵌图表卡', (tester) async {
    await _cacheAvatars(tester);
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final database = AppDatabase.forTesting(NativeDatabase.memory());
    final mediaRoot = Directory.systemTemp.createTempSync('ligy_ai_chart_');
    addTearDown(() async {
      await database.close();
      mediaRoot.deleteSync(recursive: true);
    });
    await database.exportCategories();
    final ledger = LedgerService(database, ImageStorage.atRoot(mediaRoot.path));

    await ledger.save(
      kind: 0,
      amountCents: 6000,
      categoryId: 'expense_food_meals',
      accountingDate: DateTime(2026, 10, 12),
      occurredAt: DateTime(2026, 10, 12, 12),
      note: '午饭',
      pendingImages: const [],
      existingImages: const [],
      removedImageIds: const {},
    );
    await ledger.save(
      kind: 0,
      amountCents: 4000,
      categoryId: 'expense_transport_taxi',
      accountingDate: DateTime(2026, 10, 15),
      occurredAt: DateTime(2026, 10, 15, 19),
      note: '打车',
      pendingImages: const [],
      existingImages: const [],
      removedImageIds: const {},
    );

    final controller = UseChatController(
      provider: _ScriptProvider(),
      initial: AiConversation(
        id: 'c-chart',
        messages: [
          AiMessage.text(id: 'u1', role: AiRole.user, text: '10月分类占比'),
          AiMessage.text(
            id: 'a1',
            role: AiRole.assistant,
            text:
                '10 月共支出 ¥100.00，分类构成如下：\n'
                '<chart>{"type":"category","from":"2026-10-01","to":"2026-10-31","kind":"expense"}</chart>',
          ),
        ],
      ),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(database),
          ledgerServiceProvider.overrideWithValue(ledger),
        ],
        child: _chatHost(controller),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('支出分类构成'), findsOneWidget);
    expect(find.text('餐饮'), findsOneWidget);
    expect(find.text('60%'), findsOneWidget);
    expect(find.text('交通'), findsOneWidget);
    expect(find.text('40%'), findsOneWidget);
    expect(find.textContaining('<chart>'), findsNothing);

    await tester.tap(find.byTooltip('分享'));
    await tester.pumpAndSettle();
    expect(find.text('支出分类构成'), findsOneWidget);
    expect(find.text('60%'), findsOneWidget);
    expect(find.text('40%'), findsOneWidget);
    final bar = tester.widget<AiShareBar>(find.byType(AiShareBar));
    final summary = bar.cards.values.single.text;
    expect(summary, contains('餐饮 ¥60.00'));
    expect(summary, contains('交通 ¥40.00'));
    expect(summary, isNot(contains('<chart>')));

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
  });

  testWidgets('AI 回答底部复制按钮保留原文包含标签', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    String? copiedText;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            copiedText = (call.arguments as Map)['text'] as String?;
          }
          return null;
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    final database = AppDatabase.forTesting(NativeDatabase.memory());
    final mediaRoot = Directory.systemTemp.createTempSync('ligy_ai_copy_');
    addTearDown(() async {
      await database.close();
      mediaRoot.deleteSync(recursive: true);
    });
    await database.exportCategories();
    final ledger = LedgerService(database, ImageStorage.atRoot(mediaRoot.path));

    const rawAnswer = '找到了这笔：\n<bills>["missing-id"]</bills>\n共 ¥28.00。';
    final controller = UseChatController(
      provider: _ScriptProvider(),
      initial: AiConversation(
        id: 'c-copy',
        messages: [
          AiMessage.text(id: 'u1', role: AiRole.user, text: '查一下'),
          AiMessage.text(id: 'a1', role: AiRole.assistant, text: rawAnswer),
        ],
      ),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(database),
          ledgerServiceProvider.overrideWithValue(ledger),
        ],
        child: _chatHost(controller),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byTooltip('复制'), findsOneWidget);
    await tester.tap(find.byTooltip('复制'));
    await tester.pump();

    expect(copiedText, rawAnswer);
    expect(find.text('已复制'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 1700));
    expect(find.text('已复制'), findsNothing);
    expect(find.byTooltip('复制'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
  });

  testWidgets('上传后和发送后都能从点中的图片看大图，移除附件不触发预览', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await _cacheAvatars(tester);
    final files = await _chatPhotos(tester, chatAvatars);
    final controller = UseChatController(provider: _ScriptProvider());
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _host(
        Scaffold(
          body: AiChatPane(
            controller: controller,
            onPickAttachment: () async => files,
          ),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), '看看这些账单');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('上传图片'));
    await tester.pumpAndSettle();
    final photos = find.byType(AiPhotoPreview);
    expect(photos, findsNWidgets(3));
    await tester.tap(find.byIcon(Icons.close).last);
    await tester.pumpAndSettle();
    expect(photos, findsNWidgets(2));
    expect(find.byType(InteractiveViewer), findsNothing);

    await tester.tap(photos.last);
    await tester.pumpAndSettle();
    expect(find.text('2 / 2'), findsOneWidget);
    final viewer = find.byType(InteractiveViewer);
    final image = find.descendant(of: viewer, matching: find.byType(Image));
    expect(tester.widget<Image>(image).image, MemoryImage(files[1].bytes!));
    await tester.drag(viewer, const Offset(320, 0));
    await tester.pumpAndSettle();
    expect(find.text('1 / 2'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(controller.messages, isEmpty);
    expect(find.text('看看这些账单'), findsOneWidget);
    expect(photos, findsNWidgets(2));
    await tester.tap(find.byTooltip('发送'));
    await tester.pumpAndSettle();
    expect(controller.messages.first.parts.whereType<FilePart>(), hasLength(2));
    expect(photos, findsNWidgets(2));
    await tester.tap(photos.last);
    await tester.pumpAndSettle();
    expect(find.text('2 / 2'), findsOneWidget);
    expect(tester.widget<Image>(image).image, MemoryImage(files[1].bytes!));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.longPress(photos.first);
    await tester.pumpAndSettle();
    expect(viewer, findsNothing);
    expect(find.text('复制'), findsOneWidget);
    expect(find.text('分享'), findsOneWidget);
    await tester.tap(find.text('分享'));
    await tester.pumpAndSettle();
    expect(find.text('已选 1'), findsOneWidget);
    await tester.tapAt(tester.getCenter(photos.first));
    await tester.pumpAndSettle();
    expect(viewer, findsNothing);
    expect(find.text('已选 0'), findsOneWidget);
    await tester.tapAt(tester.getCenter(photos.last));
    await tester.pumpAndSettle();
    expect(find.text('已选 1'), findsOneWidget);
    await tester.tap(find.text('图片'));
    await tester.pump();
    final poster = find.byType(AiSharePoster);
    final images = tester.widgetList<Image>(
      find.descendant(of: poster, matching: find.byType(Image)),
    );
    expect(images.where((image) => image.image is MemoryImage), hasLength(2));
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('分享'), findsOneWidget);
  });

  testWidgets('纯图片历史消息可以看单张大图，长按只提供图片分享', (tester) async {
    final files = await _chatPhotos(tester, [ZhimaAvatar.saved]);
    final controller = UseChatController(
      provider: _ScriptProvider(),
      initial: AiConversation(
        id: 'history',
        messages: [AiMessage(id: 'photo', role: AiRole.user, parts: files)],
      ),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(_chatHost(controller));
    await tester.pumpAndSettle();
    final photo = find.byType(AiPhotoPreview);
    await tester.tap(photo);
    await tester.pumpAndSettle();
    final viewer = find.byType(InteractiveViewer);
    expect(viewer, findsOneWidget);
    await tester.tap(viewer);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tap(viewer);
    await tester.pumpAndSettle();
    final transform = tester
        .widget<InteractiveViewer>(viewer)
        .transformationController!;
    expect(transform.value.getMaxScaleOnAxis(), greaterThan(1));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.longPress(photo);
    await tester.pumpAndSettle();
    expect(find.text('复制'), findsNothing);
    expect(find.text('分享文本'), findsNothing);
    expect(find.text('分享'), findsOneWidget);
    await tester.tap(find.text('分享'));
    await tester.pumpAndSettle();
    expect(find.text('已选 1'), findsOneWidget);
    expect(_shareOption(tester, '文本').onTap, isNull);
    expect(_shareOption(tester, '图片').onTap, isNotNull);
  });

  testWidgets('分享截图的用户消息隐藏来源标记，坏图显示说明并保留文字', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final controller = UseChatController(
      provider: _ScriptProvider(),
      initial: AiConversation(
        id: 'c-photo',
        messages: [
          AiMessage(
            id: 'u-photo',
            role: AiRole.user,
            parts: [
              FilePart(
                mediaType: 'image/png',
                bytes: Uint8List.fromList(const [1, 2, 3]),
                name: 'bad.png',
              ),
              const TextPart('午饭 28 元'),
              const DataPart(dataType: 'shared-receipt'),
            ],
          ),
        ],
      ),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(_chatHost(controller));
    await tester.pump();

    expect(find.text('午饭 28 元'), findsOneWidget);
    expect(find.text('无法显示'), findsOneWidget);
    expect(find.text('bad.png'), findsNothing);
    expect(find.textContaining('shared-receipt'), findsNothing);
    expect(AiEntry.isReceipt(controller.messages.first), isTrue);
  });

  testWidgets('用户气泡长按可复制和分享，复制不带隐藏的来源', (tester) async {
    String? copied;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String?;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    final controller = UseChatController(
      provider: _ScriptProvider(),
      initial: const AiConversation(
        id: 'copy',
        messages: [
          AiMessage(
            id: 'question',
            role: AiRole.user,
            parts: [
              TextPart('午饭花了多少'),
              DataPart(dataType: 'ledger-lookup', data: {'id': 'local-id'}),
            ],
          ),
        ],
      ),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(_chatHost(controller));
    await tester.pumpAndSettle();
    expect(find.byTooltip('分享'), findsNothing);
    await tester.longPress(find.text('午饭花了多少'));
    await tester.pumpAndSettle();
    expect(find.text('分享'), findsOneWidget);
    expect(find.text('分享文本'), findsNothing);
    expect(find.byType(BottomSheet), findsNothing);
    final question = tester.getRect(find.text('午饭花了多少'));
    final option = tester.getRect(find.text('分享'));
    expect(option.bottom, lessThan(question.top));
    expect(question.top - option.bottom, lessThan(95));
    await tester.tapAt(const Offset(10, 90));
    await tester.pumpAndSettle();
    expect(find.text('分享'), findsNothing);
    await tester.longPress(find.text('午饭花了多少'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('复制'));
    await tester.pumpAndSettle();
    expect(copied, '午饭花了多少');
    expect(find.text('已复制'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
  });

  testWidgets('分享时新完成的回答允许手动勾选，不自动加入分享', (tester) async {
    await _cacheAvatars(tester);
    final provider = _ControlledProvider();
    final chat = UseChatController(provider: provider);
    addTearDown(chat.dispose);
    await tester.pumpWidget(_chatHost(chat));
    unawaited(chat.sendText('有几笔？'));
    await tester.pump();
    provider.events.add(
      const MessageStarted(messageId: 'reply', role: AiRole.assistant),
    );
    provider.events.add(const TextDelta(messageId: 'reply', delta: '一共三笔。'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.longPress(find.text('有几笔？'));
    await tester.pump(const Duration(milliseconds: 250));
    await tester.tap(find.text('分享'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('已选 1'), findsOneWidget);
    final answer = find.text('一共三笔。');
    await tester.tapAt(tester.getCenter(answer));
    await tester.pump();
    expect(find.text('已选 1'), findsOneWidget);
    provider.events.add(
      const MessageFinished(messageId: 'reply', reason: FinishReason.stop),
    );
    unawaited(provider.events.close());
    await tester.pumpAndSettle();
    expect(find.text('已选 1'), findsOneWidget);
    await tester.tapAt(tester.getCenter(answer));
    await tester.pumpAndSettle();
    expect(find.text('已选 2'), findsOneWidget);
  });

  testWidgets('翻阅长会话时长按旧问题，开始和取消多选都能看到原消息', (tester) async {
    await _cacheAvatars(tester);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final chat = UseChatController(
      provider: _ScriptProvider(),
      initial: AiConversation(
        id: 'long-history',
        messages: [
          for (var i = 0; i < 36; i++) ...[
            AiMessage.text(id: 'u$i', role: AiRole.user, text: '问题$i'),
            AiMessage.text(
              id: 'a$i',
              role: AiRole.assistant,
              text: '本周餐饮支出为 300 元。',
            ),
          ],
        ],
      ),
    );
    addTearDown(chat.dispose);
    await tester.pumpWidget(
      _host(Scaffold(body: AiChatPane(controller: chat))),
    );
    await tester.pumpAndSettle();
    final question = find.text('问题8');
    await tester.scrollUntilVisible(
      question,
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await Scrollable.ensureVisible(tester.element(question), alignment: .5);
    await tester.pumpAndSettle();
    final y = tester.getCenter(question).dy;
    await tester.longPress(question);
    await tester.pumpAndSettle();
    expect(tester.getCenter(find.text('复制')).dy, greaterThan(y));
    await tester.tap(find.text('分享'));
    await tester.pumpAndSettle();
    expect(tester.getCenter(question).dy, closeTo(y, 60));
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(tester.getCenter(question).dy, closeTo(y, 60));
  });

  testWidgets('从回复分享默认只选该条回复，能跨轮单条调整并保留草稿和选择', (tester) async {
    await _cacheAvatars(tester);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final controller = UseChatController(
      provider: _ScriptProvider(),
      initial: AiConversation(
        id: 'c-share',
        messages: [
          AiMessage.text(id: 'prior', role: AiRole.user, text: '上个月呢'),
          AiMessage.text(id: 'reply', role: AiRole.assistant, text: '交通最多。'),
          AiMessage.text(id: 'u1', role: AiRole.user, text: '这个月呢'),
          AiMessage.text(
            id: 'a1',
            role: AiRole.assistant,
            text: '餐饮最多。\n<bills>["missing"]</bills>',
          ),
        ],
      ),
    );
    addTearDown(controller.dispose);

    final database = AppDatabase.forTesting(NativeDatabase.memory());
    final mediaRoot = Directory.systemTemp.createTempSync('ligy_ai_share_');
    addTearDown(() async {
      await database.close();
      mediaRoot.deleteSync(recursive: true);
    });
    final ledger = LedgerService(database, ImageStorage.atRoot(mediaRoot.path));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(database),
          ledgerServiceProvider.overrideWithValue(ledger),
        ],
        child: _chatHost(controller),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), '没写完的草稿');
    await tester.pumpAndSettle();
    expect(find.byTooltip('分享'), findsNWidgets(2));
    final transcript = find.byType(ListView);
    final original = tester.element(transcript);
    await tester.longPress(find.text('交通最多。'));
    await tester.pumpAndSettle();
    expect(find.text('分享'), findsNothing);
    expect(find.text('复制'), findsNothing);
    await tester.tap(find.byTooltip('分享').first);
    await tester.pumpAndSettle();
    expect(tester.element(transcript), same(original));
    expect(find.text('选择对话'), findsOneWidget);
    expect(find.text('已选 1'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(find.byTooltip('分享'), findsNothing);
    expect(find.byTooltip('复制'), findsNothing);
    await tester.tapAt(tester.getCenter(find.text('上个月呢')));
    await tester.pumpAndSettle();
    expect(find.text('已选 2'), findsOneWidget);
    await tester.tapAt(tester.getCenter(find.text('这个月呢')));
    await tester.pumpAndSettle();
    expect(find.text('已选 3'), findsOneWidget);
    final messenger = tester.binding.defaultBinaryMessenger;
    const channel = MethodChannel('dev.fluttercommunity.plus/share');
    String? shared;
    messenger.setMockMethodCallHandler(channel, (call) async {
      shared = call.arguments['text'] as String;
      return 'test';
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.tapAt(tester.getCenter(find.text('这个月呢')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('文本'));
    await tester.pumpAndSettle();
    expect(shared, '我\n上个月呢\n\n芝麻\n餐饮最多。\n账单已不可用');
    expect(find.text('分享预览'), findsNothing);
    expect(find.text('已选 2'), findsOneWidget);
    await tester.tapAt(tester.getCenter(find.text('上个月呢')));
    await tester.tapAt(tester.getCenter(find.text('餐饮最多。')));
    await tester.pumpAndSettle();
    expect(find.text('已选 0'), findsOneWidget);
    expect(_shareOption(tester, '文本').onTap, isNull);
    expect(_shareOption(tester, '图片').onTap, isNull);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('没写完的草稿'), findsOneWidget);
  });

  testWidgets('文本和长图直接分享聊天显示的金额和回执，排除思考和隐藏数据', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await _cacheAvatars(tester);
    final db = _ShareDatabase();
    final root = Directory.systemTemp.createTempSync('ai-export-');
    addTearDown(() async {
      await db.close();
      root.deleteSync(recursive: true);
    });
    await db.exportCategories();
    final service = LedgerService(db, ImageStorage.atRoot(root.path));
    Future<String> save(int cents, String note) => service.save(
      id: 'private-id',
      kind: 0,
      amountCents: cents,
      categoryId: 'expense_food_meals',
      accountingDate: DateTime(2026, 10, 12),
      occurredAt: DateTime(2026, 10, 12, 12),
      note: note,
      pendingImages: const [],
      existingImages: const [],
      removedImageIds: const {},
    );
    await save(2800, '午饭');
    final chat = UseChatController(
      provider: _ScriptProvider(),
      initial: AiConversation(
        id: 'saved',
        messages: [
          AiMessage.text(id: 'u', role: AiRole.user, text: '帮我记一下'),
          const AiMessage(
            id: 'a',
            role: AiRole.assistant,
            parts: [
              ReasoningPart('不应分享思考'),
              ToolCallPart(
                toolCallId: 's',
                toolName: 'save_transaction',
                state: ToolCallState.outputAvailable,
              ),
            ],
          ),
          const AiMessage(
            id: 't',
            role: AiRole.tool,
            parts: [
              ToolResultPart(
                toolCallId: 's',
                result: {'ok': true, 'transactionId': 'private-id'},
              ),
            ],
          ),
          AiMessage.text(
            id: 'reply',
            role: AiRole.assistant,
            text: '${"明细如下。\n\n" * 24}<bills>["private-id"]</bills>',
          ),
        ],
      ),
    );
    addTearDown(chat.dispose);
    final messenger = tester.binding.defaultBinaryMessenger;
    const shareChannel = MethodChannel('dev.fluttercommunity.plus/share');
    const pathChannel = MethodChannel('plugins.flutter.io/path_provider');
    Uint8List? shared;
    String? text;
    messenger.setMockMethodCallHandler(pathChannel, (call) async => root.path);
    messenger.setMockMethodCallHandler(shareChannel, (call) async {
      if (call.arguments['text'] != null) {
        text = call.arguments['text'] as String;
      } else {
        expect(call.arguments['mimeTypes'], ['image/png']);
        shared = File(
          call.arguments['paths'].single as String,
        ).readAsBytesSync();
      }
      return 'test';
    });
    addTearDown(() {
      for (final channel in [shareChannel, pathChannel]) {
        messenger.setMockMethodCallHandler(channel, null);
      }
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [databaseProvider.overrideWithValue(db)],
        child: _chatHost(chat),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('28.00'), findsOneWidget);
    await save(8900, '修改后的备注');
    await tester.pumpAndSettle();
    expect(find.textContaining('28.00'), findsOneWidget);
    final reads = db.reads;
    await tester.tap(find.byTooltip('分享'));
    await tester.pumpAndSettle();
    expect(find.text('已选 1'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('帮我记一下'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tapAt(tester.getCenter(find.text('帮我记一下')));
    await tester.pumpAndSettle();
    expect(find.text('已选 2'), findsOneWidget);
    expect(db.reads, reads);
    expect(find.textContaining('28.00', skipOffstage: false), findsOneWidget);
    expect(find.textContaining('89.00', skipOffstage: false), findsNothing);
    await tester.tap(find.text('文本'));
    await tester.pumpAndSettle();
    expect(text, contains('我\n帮我记一下\n\n芝麻\n明细如下。'));
    expect(text, contains('已记入 1 笔'));
    final transcript = text!;
    expect(
      transcript.indexOf('已记入 1 笔'),
      greaterThan(transcript.indexOf('明细如下。')),
    );
    expect(text, contains('28.00'));
    expect(text, contains('午饭'));
    expect(text, isNot(contains('private-id')));
    expect(text, isNot(contains('不应分享思考')));
    expect(text, isNot(contains('修改后的备注')));
    await tester.tap(find.text('图片'));
    await tester.pump();
    final poster = find.byType(AiSharePoster);
    final size = tester.getSize(poster);
    expect(size.height, greaterThan(844));
    expect(
      find.descendant(of: poster, matching: find.text('已记入 1 笔')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: poster, matching: find.textContaining('28.00')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: poster, matching: find.textContaining('不应分享思考')),
      findsNothing,
    );
    await _waitForExport(tester, () => shared != null);
    expect(shared!.take(8), [137, 80, 78, 71, 13, 10, 26, 10]);
    expect(
      ByteData.sublistView(shared!).getUint32(20),
      (size.height * 3).ceil(),
    );
    expect(db.reads, reads);
    expect(poster, findsNothing);
    expect(find.text('选择对话'), findsOneWidget);
  });

  testWidgets('分享准备中取消勾选，旧账单加载完也不再唤起分享', (tester) async {
    await _cacheAvatars(tester);
    final db = _ShareDatabase();
    addTearDown(db.close);
    db.blocked = Completer<void>();
    final messenger = tester.binding.defaultBinaryMessenger;
    const channel = MethodChannel('dev.fluttercommunity.plus/share');
    var shared = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      shared = true;
      return 'test';
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final chat = UseChatController(
      provider: _ScriptProvider(),
      initial: AiConversation(
        id: 'cancel',
        messages: [
          AiMessage.text(id: 'user', role: AiRole.user, text: '查看午餐'),
          AiMessage.text(
            id: 'reply',
            role: AiRole.assistant,
            text: '明细如下。<bills>["private-id"]</bills>',
          ),
        ],
      ),
    );
    addTearDown(chat.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [databaseProvider.overrideWithValue(db)],
        child: _chatHost(chat),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('分享'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('文本'));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await tester.tapAt(tester.getCenter(find.text('明细如下。').first));
    await tester.pump();
    db.blocked!.complete();
    await tester.pumpAndSettle();
    expect(find.text('已选 0'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(shared, isFalse);
  });

  testWidgets('未缓存的账单等查询完成再分享，等待期间不能重复提交', (tester) async {
    await _cacheAvatars(tester);
    final db = _ShareDatabase();
    addTearDown(db.close);
    db.blocked = Completer<void>();
    final messenger = tester.binding.defaultBinaryMessenger;
    const channel = MethodChannel('dev.fluttercommunity.plus/share');
    String? shared;
    messenger.setMockMethodCallHandler(channel, (call) async {
      shared = call.arguments['text'] as String;
      return 'test';
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [databaseProvider.overrideWithValue(db)],
        child: _host(
          Scaffold(
            bottomNavigationBar: AiShareBar(
              messages: const [
                AiShareMessage(id: 'a', answer: '<bills>["missing"]</bills>'),
              ],
              cards: {},
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('文本'));
    await tester.pump(const Duration(milliseconds: 700));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(_shareOption(tester, '文本').onTap, isNull);
    expect(_shareOption(tester, '图片').onTap, isNull);
    expect(shared, isNull);
    db.blocked!.complete();
    await tester.pumpAndSettle();
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(shared, '芝麻\n账单已不可用');
    expect(_shareOption(tester, '文本').onTap, isNotNull);
    expect(db.reads, 1);
  });

  testWidgets('分类写操作确认弹窗清晰展示分类图标、归属、字段变动与附注', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    bool? confirmed;
    final request = ToolApprovalRequest(
      toolName: 'update_category',
      title: '修改分类',
      confirmLabel: '确认修改',
      message: '修改分类',
      categories: const [
        ToolApprovalCategoryItem(
          kind: 0,
          name: '一日三餐',
          iconKey: 'fine_dining',
          subtitle: '归属「餐饮」· 支出子分类',
        ),
      ],
      changes: const [
        ToolApprovalChange(label: '名称', before: '三餐', after: '一日三餐'),
        ToolApprovalChange(label: '图标', before: 'meal', after: 'fine_dining'),
      ],
      footnote: '停用后记账时不再显示，历史账单不受影响。',
    );

    await tester.pumpWidget(
      _host(
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  confirmed = await showAppConfirmDialog(
                    context,
                    message: request.message,
                    confirmLabel: request.confirmLabel,
                    accent: context.colors.primary,
                    content: AiCategoryConfirmContent(request: request),
                  );
                },
                child: const Text('打开弹窗'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开弹窗'));
    await tester.pumpAndSettle();

    expect(find.text('修改分类'), findsOneWidget);
    expect(find.text('一日三餐'), findsWidgets);
    expect(find.text('归属「餐饮」· 支出子分类'), findsOneWidget);
    expect(find.text('三餐'), findsOneWidget);
    expect(find.text('fine_dining'), findsOneWidget);
    expect(find.text('停用后记账时不再显示，历史账单不受影响。'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('确认修改'));
    await tester.pumpAndSettle();
    expect(confirmed, isTrue);
  });
}
