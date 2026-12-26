import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_ai_client/flutter_ai_client.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:ligy_tally/core/appearance/appearance.dart';
import 'package:ligy_tally/core/database/app_database.dart';
import 'package:ligy_tally/core/media/image_storage.dart';
import 'package:ligy_tally/core/theme/app_theme.dart';
import 'package:ligy_tally/features/ai/application/ai_chat_session.dart';
import 'package:ligy_tally/features/ai/application/ai_context.dart';
import 'package:ligy_tally/features/ai/application/ai_entry.dart';
import 'package:ligy_tally/features/ai/application/ai_settings.dart';
import 'package:ligy_tally/features/ai/application/ai_history_format.dart';
import 'package:ligy_tally/features/ai/application/ai_quote.dart';
import 'package:ligy_tally/features/ai/data/ai_chat_store.dart';
import 'package:ligy_tally/features/ai/data/ai_timeline_store.dart';
import 'package:ligy_tally/features/ai/data/deepseek_key_store.dart';
import 'package:ligy_tally/features/ai/presentation/ai_arrival.dart';
import 'package:ligy_tally/features/ai/presentation/ai_chat_pane.dart';
import 'package:ligy_tally/features/ai/presentation/ai_chat_screen.dart';
import 'package:ligy_tally/features/ai/presentation/ai_quote_pill.dart';
import 'package:ligy_tally/features/ai/presentation/ai_turn_body.dart';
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

class _ScriptProvider implements LlmProvider {
  AiConversation? last;

  @override
  Stream<AiStreamEvent> send(
    AiConversation conversation, {
    List<ToolDefinition>? tools,
    AiRequestOptions? options,
  }) async* {
    last = conversation;
    yield const MessageStarted(
      messageId: 'assistant-1',
      role: AiRole.assistant,
    );
    yield const TextDelta(messageId: 'assistant-1', delta: '记下了。');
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

void main() {
  test('默认识图提示在记录标题里改成图片记账或摘要', () {
    const prompt = AiEntry.sharedPrompt;
    expect(
      historyTitle((
        seq: 1,
        time: DateTime(2026, 12, 26),
        question: prompt,
        answer: '已记好一笔，山姆会员商店超市支出 ¥154.60。',
        images: true,
      )).title,
      contains('¥154.60'),
    );
    expect(
      historyTitle((
        seq: 2,
        time: DateTime(2026, 12, 26),
        question: prompt,
        answer: '',
        images: true,
      )),
      (title: '图片记账', image: true),
    );
    expect(
      historyTitle((
        seq: 3,
        time: DateTime(2026, 12, 26),
        question: '这个月餐饮花了多少',
        answer: '三百',
        images: false,
      )).title,
      '这个月餐饮花了多少',
    );
  });

  test('引用写入时间流，升级后旧记录仍在，请求带上被引用原文', () async {
    SharedPreferences.setMockInitialValues({});
    final root = Directory.systemTemp.createTempSync('zhima-quote-');
    addTearDown(() => root.deleteSync(recursive: true));
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final store = AiTimelineStore(db, directory: Directory('${root.path}/img'));
    final quote = AiQuote(
      messageId: 'a1',
      seq: 1,
      role: 'assistant',
      preview: '午饭 28 元',
      text: '今天午饭花了 28 元。',
    );
    await store.save([
      AiMessage.text(id: 'u1', role: AiRole.user, text: '午饭多少'),
      AiMessage.text(id: 'a1', role: AiRole.assistant, text: '今天午饭花了 28 元。'),
    ], completed: true);
    await store.save([
      AiQuote.attach(
        AiMessage.text(id: 'u2', role: AiRole.user, text: '再记一笔同样的'),
        quote,
      ),
      AiMessage.text(id: 'a2', role: AiRole.assistant, text: '已再记一笔。'),
    ], completed: true);

    final loaded = await store.page();
    expect(AiQuote.of(loaded.messages[2])?.text, '今天午饭花了 28 元。');
    expect(await store.locate('a1'), 1);
    expect((await store.turn(1))?.messages.first.id, 'u1');

    final request = messagesForRequest(loaded.messages, systemPrompt: '系统');
    expect(
      request.where((message) => message.role == AiRole.user).last.text,
      contains('引用 · 芝麻：今天午饭花了 28 元。'),
    );
    expect(
      historyTurn(
        ChatTurn(2, loaded.turns.last.messages, DateTime(2026, 12, 26)),
        tools: false,
      ).first.text,
      contains('今天午饭花了 28 元。'),
    );

    final file = File('${root.path}/v6.sqlite');
    final fresh = AppDatabase.forTesting(NativeDatabase(file));
    await AiTimelineStore(fresh).save([
      AiMessage.text(id: 'old-u', role: AiRole.user, text: '旧问题'),
      AiMessage.text(id: 'old-a', role: AiRole.assistant, text: '旧回答'),
    ], completed: true);
    await fresh.customStatement(
      'ALTER TABLE ai_chat_turns DROP COLUMN quote_json',
    );
    await fresh.customStatement('PRAGMA user_version = 6');
    await fresh.close();
    final upgraded = AppDatabase.forTesting(NativeDatabase(file));
    addTearDown(upgraded.close);
    final migrated = AiTimelineStore(upgraded);
    expect((await migrated.page()).messages.first.text, '旧问题');
    await migrated.save([
      AiQuote.attach(
        AiMessage.text(id: 'new-u', role: AiRole.user, text: '接着问'),
        quote,
      ),
      AiMessage.text(id: 'new-a', role: AiRole.assistant, text: '好'),
    ], completed: true);
    expect(AiQuote.of((await migrated.page()).messages[2])?.preview, '午饭 28 元');
  });

  Future<void> pumpConfigured(
    WidgetTester tester, {
    Future<void> Function()? prepare,
  }) async {
    SharedPreferences.setMockInitialValues({});
    if (prepare != null) await prepare();
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final database = AppDatabase.forTesting(NativeDatabase.memory());
    final mediaRoot = Directory.systemTemp.createTempSync('ligy_ai_ux_');
    addTearDown(() async {
      await database.close();
      mediaRoot.deleteSync(recursive: true);
    });
    await database.exportCategories();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          deepSeekKeyStoreProvider.overrideWithValue(_ConfiguredKeyStore()),
          databaseProvider.overrideWithValue(database),
          ledgerServiceProvider.overrideWithValue(
            LedgerService(database, ImageStorage.atRoot(mediaRoot.path)),
          ),
        ],
        child: _host(const AiChatScreen()),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('聊天记录隐藏识图套话，搜索不闪空且不清空全部记录', (tester) async {
    await pumpConfigured(
      tester,
      prepare: () async {
        final store = PrefsChatThreadStore();
        await store.save(
          'mix',
          AiConversation(
            id: 'mix',
            messages: [
              AiMessage(
                id: 'img-u',
                role: AiRole.user,
                createdAt: DateTime(2026, 12, 26, 10),
                parts: [
                  const TextPart(AiEntry.sharedPrompt),
                  const FilePart(mediaType: 'image/png', name: 'shot.png'),
                ],
              ),
              AiMessage.text(
                id: 'img-a',
                role: AiRole.assistant,
                createdAt: DateTime(2026, 12, 26, 10, 1),
                text: '已记好一笔，山姆会员商店超市支出 ¥154.60。',
              ),
              AiMessage.text(
                id: 'ask-u',
                role: AiRole.user,
                createdAt: DateTime(2026, 12, 26, 11),
                text: '这个月餐饮花了多少',
              ),
              AiMessage.text(
                id: 'ask-a',
                role: AiRole.assistant,
                createdAt: DateTime(2026, 12, 26, 11, 1),
                text: '餐饮一共 80 元。',
              ),
            ],
          ),
        );
      },
    );
    await tester.tap(find.byTooltip('聊天记录'));
    await tester.pumpAndSettle();
    final sheet = find.byType(BottomSheet);
    expect(
      find.descendant(of: sheet, matching: find.text(AiEntry.sharedPrompt)),
      findsNothing,
    );
    expect(
      find.descendant(of: sheet, matching: find.textContaining('¥154.60')),
      findsWidgets,
    );
    expect(find.byTooltip('清空记录'), findsOneWidget);

    await tester.enterText(find.byType(TextField).last, '餐饮');
    await tester.pump();
    expect(
      find.descendant(of: sheet, matching: find.textContaining('¥154.60')),
      findsWidgets,
    );
    expect(find.byTooltip('清空记录'), findsNothing);
    await tester.pump(const Duration(milliseconds: 80));
    expect(
      find.descendant(of: sheet, matching: find.textContaining('¥154.60')),
      findsWidgets,
    );
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: sheet, matching: find.text('这个月餐饮花了多少')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sheet, matching: find.textContaining('¥154.60')),
      findsNothing,
    );
    expect(find.byType(CircularProgressIndicator), findsNothing);

    await tester.tap(find.byTooltip('清除搜索'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('清空记录'), findsOneWidget);
    expect(
      find.descendant(of: sheet, matching: find.text('这个月餐饮花了多少')),
      findsOneWidget,
    );
  });

  testWidgets('聊天记录可跳回超过一页的旧消息并保留回到最新', (tester) async {
    await pumpConfigured(
      tester,
      prepare: () async {
        final store = PrefsChatThreadStore();
        await store.save(
          'pages',
          AiConversation(
            id: 'pages',
            messages: [
              for (var i = 1; i <= 40; i++) ...[
                AiMessage.text(
                  id: 'u$i',
                  role: AiRole.user,
                  text: '旧问题 $i',
                  createdAt: DateTime(2026, 12, 20, 10, i),
                ),
                AiMessage.text(
                  id: 'a$i',
                  role: AiRole.assistant,
                  text: '旧回答 $i',
                  createdAt: DateTime(2026, 12, 20, 10, i),
                ),
              ],
            ],
          ),
        );
      },
    );
    expect(find.text('旧问题 1'), findsNothing);
    await tester.tap(find.byTooltip('聊天记录'));
    await tester.pumpAndSettle();
    final sheet = find.byType(BottomSheet);
    final results = find.descendant(of: sheet, matching: find.byType(ListView));
    for (var i = 0; i < 12 && find.text('旧问题 1').evaluate().isEmpty; i++) {
      await tester.drag(results, const Offset(0, -360));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.descendant(of: sheet, matching: find.text('旧问题 1')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('查看原消息'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('查看原消息'));
    await tester.pumpAndSettle();
    expect(find.text('聊天记录'), findsNothing);
    expect(find.text('旧问题 1'), findsOneWidget);
    expect(find.byTooltip('回到最新'), findsOneWidget);
    await tester.tap(find.byTooltip('回到最新'));
    await tester.pumpAndSettle();
    expect(find.text('旧问题 40'), findsOneWidget);
  });

  testWidgets('带关闭按钮的引用胶囊与发出后的引用条一样紧凑', (tester) async {
    var dismissed = false;
    await tester.pumpWidget(
      _host(
        Scaffold(
          body: Center(
            child: SizedBox(
              width: 320,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const AiQuotePill(
                    key: Key('sent-quote'),
                    text: '统计页 · 2026-12-01 至 2026-12-31 · 对照期',
                    icon: FLucideIcons.link,
                  ),
                  AiQuotePill(
                    key: const Key('composer-quote'),
                    text: '统计页 · 2026-12-01 至 2026-12-31 · 对照期',
                    icon: FLucideIcons.link,
                    onDismiss: () => dismissed = true,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final sent = tester.getSize(find.byKey(const Key('sent-quote'))).height;
    final composer = tester
        .getSize(find.byKey(const Key('composer-quote')))
        .height;
    expect(composer, lessThanOrEqualTo(34));
    expect((composer - sent).abs(), lessThanOrEqualTo(4));
    await tester.tap(find.byTooltip('移除引用'));
    await tester.pump();
    expect(dismissed, isTrue);
  });

  testWidgets('引用入口、输入条胶囊和发出后的引用条都能跳回原消息', (tester) async {
    final provider = _ScriptProvider();
    final controller = UseChatController(
      provider: provider,
      initial: AiConversation(
        id: 'quote',
        messages: [
          AiMessage.text(id: 'u1', role: AiRole.user, text: '午饭花了多少'),
          AiMessage.text(id: 'a1', role: AiRole.assistant, text: '午饭 28 元。'),
        ],
      ),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _host(Scaffold(body: AiChatPane(controller: controller))),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('引用'), findsOneWidget);
    expect(find.byTooltip('复制'), findsOneWidget);
    expect(find.byTooltip('分享'), findsOneWidget);

    await tester.tap(find.byTooltip('引用'));
    await tester.pumpAndSettle();
    expect(find.byType(AiQuotePill), findsOneWidget);
    final composer = tester.getRect(find.byType(TextField));
    final pill = tester.getRect(find.byType(AiQuotePill));
    expect(pill.bottom, lessThanOrEqualTo(composer.top + 1));
    expect(find.byTooltip('取消引用'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '按这个再记一笔');
    await tester.pump();
    await tester.tap(find.byTooltip('发送'));
    await tester.pumpAndSettle();
    expect(controller.messages, hasLength(4));
    expect(AiQuote.of(controller.messages[2])?.text, contains('午饭 28 元'));
    expect(find.byType(AiQuotePill), findsOneWidget);
    expect(
      AiEntry.forRequest(controller.messages[2]).text,
      contains('引用 · 芝麻：午饭 28 元。'),
    );

    await tester.longPress(find.text('午饭花了多少'));
    await tester.pumpAndSettle();
    expect(find.text('引用'), findsOneWidget);
    await tester.tap(find.text('引用'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('取消引用'), findsOneWidget);
    await tester.tap(find.byTooltip('取消引用'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('取消引用'), findsNothing);

    await tester.tap(find.byType(AiQuotePill));
    await tester.pumpAndSettle();
    expect(find.text('午饭 28 元。'), findsWidgets);
  });

  testWidgets('统计页上下文改到输入卡片里，发送后不再显示', (tester) async {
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
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('统计页 · 2026-10-01'), findsOneWidget);
    final field = tester.getRect(find.byType(TextField));
    final pill = tester.getRect(find.textContaining('统计页 · 2026-10-01'));
    expect(pill.bottom, lessThanOrEqualTo(field.top + 1));
    await tester.tap(find.byTooltip('发送'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('移除引用'), findsNothing);
    expect(find.byType(AiQuotePill), findsNothing);
  });

  testWidgets('新发出的用户消息按指定曲线上移淡入，助手回复不带动画', (tester) async {
    final controller = UseChatController(provider: _ScriptProvider());
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _host(Scaffold(body: AiChatPane(controller: controller))),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '新消息');
    await tester.pump();
    await tester.tap(find.byTooltip('发送'));
    await tester.pump();
    await tester.pump();
    final arrival = tester.widget<TweenAnimationBuilder<double>>(
      find.descendant(
        of: find.byType(AiArrival),
        matching: find.byType(TweenAnimationBuilder<double>),
      ),
    );
    expect(arrival.duration, const Duration(milliseconds: 260));
    expect(arrival.curve, isA<Cubic>());
    final curve = arrival.curve as Cubic;
    expect(curve.a, 0.22);
    expect(curve.b, 1.0);
    expect(curve.c, 0.36);
    expect(curve.d, 1.0);
    await tester.pumpAndSettle();
    expect(find.text('记下了。'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AiTurnBody),
        matching: find.byType(TweenAnimationBuilder<double>),
      ),
      findsNothing,
    );
  });
}
