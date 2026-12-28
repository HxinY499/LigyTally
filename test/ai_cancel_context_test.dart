import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_ai_client/flutter_ai_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ligy_tally/core/database/app_database.dart';
import 'package:ligy_tally/core/media/image_storage.dart';
import 'package:ligy_tally/features/ai/application/ai_approval.dart';
import 'package:ligy_tally/features/ai/application/ai_chat_session.dart';
import 'package:ligy_tally/features/ai/application/ai_context.dart';
import 'package:ligy_tally/features/ai/application/ai_entry.dart';
import 'package:ligy_tally/features/ai/application/ai_settings.dart';
import 'package:ligy_tally/features/ai/data/ai_timeline_store.dart';
import 'package:ligy_tally/features/ledger/application/ledger_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase database;
  late LedgerService ledger;
  late Directory root;
  late AiChatSession session;
  late ToolApprovalCoordinator approvals;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    root = Directory.systemTemp.createTempSync('ligy_cancel_ctx_');
    database = AppDatabase.forTesting(NativeDatabase.memory());
    ledger = LedgerService(database, ImageStorage.atRoot(root.path));
    approvals = ToolApprovalCoordinator();
    session = await AiChatSession.create(
      database: database,
      contextService: AiContextService(
        AiTimelineStore(database, directory: Directory('${root.path}/chat')),
      ),
      ledgerService: ledger,
      approval: approvals,
      initial: null,
      settings: const AiSettings(keys: {AiPlatform.deepseek: 'mock'}),
    );
  });

  tearDown(() async {
    session.dispose();
    await session.timeline.flushed;
    await database.close();
    root.deleteSync(recursive: true);
  });

  test('取消记账确认后，下一句仍能看到刚才那笔草稿且不会入账', () async {
    final provider = _CancelThenFollowUp();
    session.chat.setProvider(provider);
    approvals.handler = (_) async => const ToolApprovalDecision.cancelled();

    await AiEntry.shared([
      FilePart(mediaType: 'image/jpeg', bytes: Uint8List.fromList([1, 2, 3])),
    ]).send(session.chat);
    await session.timeline.flushed;

    expect(await database.transactionsIn(), isEmpty);
    expect(provider.requests, hasLength(2));

    await session.chat.sendText('这个是小车周边');
    await session.timeline.flushed;

    expect(await database.transactionsIn(), isEmpty);
    expect(provider.requests, hasLength(3));
    final followUp = provider.requests.last.messages;
    final encoded = followUp.map((m) => m.toJson()).toList().toString();
    expect(encoded, contains('模型笔'));
    expect(encoded, contains('544'));
    expect(encoded, contains('用户取消了这次操作'));
    expect(encoded, contains('已取消'));
    expect(encoded, contains('这个是小车周边'));
    expect(
      followUp.where((m) => m.role == AiRole.user).map((m) => m.text).join(),
      contains('请识别截图'),
    );
  });
}

class _CancelThenFollowUp implements LlmProvider {
  final requests = <AiConversation>[];

  @override
  Stream<AiStreamEvent> send(
    AiConversation conversation, {
    List<ToolDefinition>? tools,
    AiRequestOptions? options,
  }) async* {
    requests.add(conversation);
    final id = 'reply-${requests.length}';
    yield MessageStarted(messageId: id, role: AiRole.assistant);
    final lastUser = conversation.messages.lastWhere(
      (message) => message.role == AiRole.user,
    );
    if (lastUser.text.contains('这个是小车周边')) {
      yield TextDelta(messageId: id, delta: '按刚才取消的那笔继续。');
      yield MessageFinished(messageId: id, reason: FinishReason.stop);
      return;
    }
    final answered = conversation.messages.any(
      (message) => message.parts.any((part) => part is ToolResultPart),
    );
    if (!answered) {
      const args = {
        'desc': '识别截图',
        'items': [
          {
            'kind': 'expense',
            'categoryId': 'expense_food',
            'accountingDate': '2026-12-26',
            'amountCents': 544,
            'note': '模型笔',
            'occurredAt': '2026-12-26T18:32:00',
          },
        ],
      };
      yield ToolCallStarted(
        messageId: id,
        toolCallId: id,
        toolName: 'save_transactions',
      );
      yield ToolCallDelta(toolCallId: id, argumentsDelta: jsonEncode(args));
      yield ToolCallReady(toolCallId: id);
      yield MessageFinished(messageId: id, reason: FinishReason.toolCalls);
      return;
    }
    yield TextDelta(messageId: id, delta: '老板，这笔您已取消，没有记账。截图里是模型笔，实付5.44元。');
    yield MessageFinished(messageId: id, reason: FinishReason.stop);
  }
}
