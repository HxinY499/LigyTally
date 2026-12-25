import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_ai_elements/flutter_ai_elements.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:ligy_tally/core/appearance/appearance.dart';
import 'package:ligy_tally/core/database/app_database.dart';
import 'package:ligy_tally/core/media/image_storage.dart';
import 'package:ligy_tally/core/theme/app_theme.dart';
import 'package:ligy_tally/features/ai/application/ai_message_share.dart';
import 'package:ligy_tally/features/ai/presentation/ai_chat_pane.dart';
import 'package:ligy_tally/features/ai/presentation/ai_receipt.dart';
import 'package:ligy_tally/features/ai/presentation/ai_share_bar.dart';
import 'package:ligy_tally/features/ledger/application/ledger_service.dart';
import 'package:ligy_tally/features/ledger/application/providers.dart';
import 'package:ligy_tally/features/ledger/presentation/transaction_editor.dart';
import 'package:ligy_tally/shared/widgets/app_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
    yield const TextDelta(messageId: 'assistant-1', delta: '记好了。');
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
    theme: buildMaterialTheme(Brightness.light, config).copyWith(
      extensions: [
        ...buildMaterialTheme(Brightness.light, config).extensions.values,
        AiThemeExtension.fallback(),
      ],
    ),
    builder: (context, child) => FTheme(
      data: foruiThemeFor(Brightness.light, config),
      child: FToaster(child: child!),
    ),
    home: home,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase database;
  late Directory mediaRoot;
  late LedgerService ledger;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    database = AppDatabase.forTesting(NativeDatabase.memory());
    mediaRoot = Directory.systemTemp.createTempSync('ligy_ai_receipt_');
    ledger = LedgerService(database, ImageStorage.atRoot(mediaRoot.path));
    await database.exportCategories();
  });

  tearDown(() async {
    await database.close();
    mediaRoot.deleteSync(recursive: true);
  });

  Future<String> saveBill({
    required String id,
    required int cents,
    required String note,
    String categoryId = 'expense_food_meals',
  }) {
    return ledger.save(
      id: id,
      kind: 0,
      amountCents: cents,
      categoryId: categoryId,
      accountingDate: DateTime(2026, 10, 12),
      occurredAt: DateTime(2026, 10, 12, 12, 30),
      note: note,
      pendingImages: const [],
      existingImages: const [],
      removedImageIds: const {},
    );
  }

  Future<void> pumpChat(
    WidgetTester tester,
    UseChatController controller,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(database),
          ledgerServiceProvider.overrideWithValue(ledger),
        ],
        child: _host(
          Scaffold(
            body: AppTopBar(
              title: 'AI 助手',
              body: AiChatPane(controller: controller),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> disposeChat(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
  }

  UseChatController chatWith({
    required Map<String, Object?> result,
    String answer = '已经帮你记好了。',
    bool error = false,
  }) {
    return UseChatController(
      provider: _ScriptProvider(),
      initial: AiConversation(
        id: 'receipt',
        messages: [
          AiMessage.text(id: 'u', role: AiRole.user, text: '帮我记两笔'),
          AiMessage(
            id: 'a',
            role: AiRole.assistant,
            parts: [
              const ToolCallPart(
                toolCallId: 'save',
                toolName: 'save_transactions',
                args: {'desc': '记账'},
                state: ToolCallState.outputAvailable,
              ),
              TextPart(answer),
            ],
          ),
          AiMessage(
            id: 't',
            role: AiRole.tool,
            parts: [
              ToolResultPart(
                toolCallId: 'save',
                result: result,
                isError: error,
              ),
            ],
          ),
        ],
      ),
    );
  }

  testWidgets('记账回执出现在正文下方，点开可查看并修改账单', (tester) async {
    await saveBill(id: 'meal', cents: 2800, note: '午饭');
    await saveBill(
      id: 'taxi',
      cents: 1800,
      note: '打车',
      categoryId: 'expense_transport_taxi',
    );
    final controller = chatWith(
      result: {
        'ok': true,
        'savedCount': 2,
        'transactionIds': ['meal', 'taxi'],
      },
    );
    addTearDown(controller.dispose);
    await pumpChat(tester, controller);

    final answer = tester.getTopLeft(find.text('已经帮你记好了。'));
    final receipt = tester.getTopLeft(find.text('已记入 2 笔'));
    expect(receipt.dy, greaterThan(answer.dy));
    expect(find.byIcon(FLucideIcons.chevronRight), findsOneWidget);

    await tester.tap(find.text('已记入 2 笔'));
    await tester.pumpAndSettle();
    expect(find.text('本次记入的账单'), findsOneWidget);
    expect(find.textContaining('午饭'), findsOneWidget);
    expect(find.textContaining('打车'), findsWidgets);
    expect(find.textContaining('28.00'), findsOneWidget);
    expect(find.textContaining('18.00'), findsOneWidget);

    await tester.tap(find.textContaining('午饭'));
    await tester.pumpAndSettle();
    expect(find.byType(TransactionEditor), findsOneWidget);
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(find.text('本次记入的账单'), findsOneWidget);

    await ledger.save(
      id: 'meal',
      existing: (await database.transactionsByIds(['meal'])).single,
      kind: 0,
      amountCents: 3200,
      categoryId: 'expense_food_meals',
      accountingDate: DateTime(2026, 10, 12),
      occurredAt: DateTime(2026, 10, 12, 12, 30),
      note: '午饭改过',
      pendingImages: const [],
      existingImages: const [],
      removedImageIds: const {},
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('午饭改过'), findsOneWidget);
    expect(find.textContaining('32.00'), findsOneWidget);

    await ledger.delete((await database.transactionsByIds(['taxi'])).single);
    await tester.pumpAndSettle();
    expect(find.textContaining('打车'), findsNothing);
    expect(find.text('有 1 笔已删除'), findsOneWidget);

    await ledger.delete((await database.transactionsByIds(['meal'])).single);
    await tester.pumpAndSettle();
    expect(find.text('对应账单已删除'), findsOneWidget);

    await disposeChat(tester);
  });

  testWidgets('旧回执、取消和出错状态不可点，也不显示箭头', (tester) async {
    final legacy = chatWith(result: {'ok': true, 'savedCount': 2});
    addTearDown(legacy.dispose);
    await pumpChat(tester, legacy);
    expect(find.text('已记入 2 笔'), findsOneWidget);
    expect(find.byIcon(FLucideIcons.chevronRight), findsNothing);
    await tester.tap(find.text('已记入 2 笔'));
    await tester.pumpAndSettle();
    expect(find.text('本次记入的账单'), findsNothing);

    final cancelled = chatWith(
      result: {'ok': false, 'error': '用户取消了这次操作'},
      error: true,
    );
    addTearDown(cancelled.dispose);
    await pumpChat(tester, cancelled);
    expect(find.text('已取消记账'), findsOneWidget);
    expect(find.byIcon(FLucideIcons.chevronRight), findsNothing);
    await tester.tap(find.text('已取消记账'));
    await tester.pumpAndSettle();
    expect(find.text('本次记入的账单'), findsNothing);

    await disposeChat(tester);
  });

  testWidgets('分享长图把回执放在正文后面，且不显示可点箭头', (tester) async {
    await saveBill(id: 'meal', cents: 2800, note: '午饭');
    const receipt = (
      id: 'save',
      label: '已记入 1 笔',
      saved: true,
      warning: false,
      transactionIds: ['meal'],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [databaseProvider.overrideWithValue(database)],
        child: _host(
          AiSharePoster(
            messages: const [
              AiShareMessage(
                id: 'a',
                turnId: 'u',
                answer: '已经帮你记好了。',
                receipts: [receipt],
                saved: true,
              ),
            ],
            cards: const {},
            broken: const {},
            onCardReady: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final poster = find.byType(AiSharePoster);
    final answer = tester.getTopLeft(
      find.descendant(of: poster, matching: find.text('已经帮你记好了。')),
    );
    final label = tester.getTopLeft(
      find.descendant(of: poster, matching: find.text('已记入 1 笔')),
    );
    expect(label.dy, greaterThan(answer.dy));
    expect(
      find.descendant(
        of: find.byType(AiReceiptCard),
        matching: find.byIcon(FLucideIcons.chevronRight),
      ),
      findsNothing,
    );
    await tester.tap(find.text('已记入 1 笔'));
    await tester.pumpAndSettle();
    expect(find.text('本次记入的账单'), findsNothing);

    await disposeChat(tester);
  });
}
