import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ligy_tally/features/ai/application/ai_context.dart';
import 'package:ligy_tally/features/ai/data/ai_timeline_store.dart';
import 'package:drift/native.dart';
import 'package:flutter_ai_client/flutter_ai_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ligy_tally/core/database/app_database.dart';
import 'package:ligy_tally/core/media/image_storage.dart';
import 'package:ligy_tally/features/ai/application/ai_approval.dart';
import 'package:ligy_tally/features/ai/application/ai_chat_session.dart';
import 'package:ligy_tally/features/ai/application/ai_entry.dart';
import 'package:ligy_tally/features/ai/application/ai_insights.dart';
import 'package:ligy_tally/features/ai/application/ai_questions.dart';
import 'package:ligy_tally/features/ai/application/ai_settings.dart';
import 'package:ligy_tally/features/ledger/application/ledger_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('洞察说明贡献最大的同向分类和笔数变化，无对照记录不推断涨跌', () {
    const food = CategoryDelta(
      categoryId: 'food',
      name: '餐饮',
      iconKey: 'food',
      currentCents: 30000,
      comparisonCents: 10000,
      currentCount: 6,
      comparisonCount: 2,
    );
    const taxi = CategoryDelta(
      categoryId: 'taxi',
      name: '交通',
      iconKey: 'taxi',
      currentCents: 2000,
      comparisonCents: 6000,
      currentCount: 1,
      comparisonCount: 3,
    );
    String? insight(List<CategoryDelta> rows) =>
        spendingInsight(rows, previousLabel: '较上月同期', grouped: false);
    expect(insight([]), isNull);
    expect(
      insight([food, taxi]),
      '本期支出较上月同期多花 ¥160.00。「餐饮」增加 ¥200.00，从 2 笔变为 6 笔。',
    );
    expect(insight([taxi]), contains('少花 ¥40.00'));
    expect(
      insight([
        const CategoryDelta(
          categoryId: 'food',
          name: '餐饮',
          iconKey: 'food',
          currentCents: 30000,
          comparisonCents: 0,
          currentCount: 6,
        ),
      ]),
      contains('平均每笔¥50.00'),
    );
    expect(recentQuestions([]), isEmpty);
    final questions = recentQuestions([food, taxi]);
    expect(questions, hasLength(3));
    expect(questions[1], contains('增加'));
    expect(questions[2], contains('集中在哪几天'));
  });

  late AppDatabase database;
  late LedgerService ledger;
  late Directory root;
  late AiChatSession session;
  late ToolApprovalCoordinator approvals;
  final when = DateTime(2026, 12, 20, 12);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    root = Directory.systemTemp.createTempSync('ligy_entry_');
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

  Future<String> add(DateTime day) => ledger.save(
    kind: 0,
    amountCents: 2800,
    categoryId: 'expense_food_meals',
    accountingDate: day,
    occurredAt: day,
    note: '午饭',
    pendingImages: const [],
    existingImages: const [],
    removedImageIds: const {},
  );

  test('推荐问题只看最近 30 天，账单引用经过历史序列化后仍能精确定位', () async {
    await add(when.subtract(const Duration(days: 30)));
    expect(await watchRecentQuestions(database, when).first, isEmpty);
    final id = await add(when);
    expect(
      (await watchRecentQuestions(database, when).first).first,
      contains('餐饮'),
    );
    final entry = AiEntry.bill((await database.transactionsByIds([id])).single);
    final provider = _Reply();
    session.chat.setProvider(provider);
    await entry.send(session.chat);
    final saved = AiConversation.fromJson(
      session.chat.conversation.toJson(),
    ).messages.first;
    expect(saved.text, isNot(contains(id)));
    expect(AiEntry.forRequest(saved).text, contains(id));
    expect(provider.firstRequest.messages.last.text, contains(id));
  });

  Future<AiQuestionRequest> ask(_Reply provider) async {
    session.chat.setProvider(provider);
    final ready = Completer<AiQuestionRequest>();
    void onChange() {
      final request = session.questions.value;
      if (request != null) ready.complete(request);
    }

    session.questions.addListener(onChange);
    unawaited(session.chat.sendText('帮我记一下'));
    final request = await ready.future.timeout(const Duration(seconds: 3));
    session.questions.removeListener(onChange);
    return request;
  }

  _Reply questionProvider() => _Reply(
    tool: askUserQuestion,
    args: {
      'desc': '确认用途',
      'questions': [
        {
          'question': '用途？',
          'options': ['借款', '消费'],
        },
        {'question': '金额？'},
      ],
    },
  );

  test('实际发送先显示消息，等待输入时已启动的摘要，工具续请求复用上下文', () async {
    final prior = DateTime.now().subtract(const Duration(days: 1));
    await session.timeline.save([
      AiMessage.text(
        id: 'prior',
        role: AiRole.user,
        text: '昨天的计划原文',
        createdAt: prior,
      ),
      AiMessage.text(
        id: 'prior-reply',
        role: AiRole.assistant,
        text: '昨天的详细回复',
        createdAt: prior,
      ),
    ], completed: true);
    final started = Completer<void>();
    final summary = Completer<String>();
    await session.timeline.typing((input) {
      expect(input, isNot(contains('新的问题')));
      started.complete();
      return summary.future;
    });
    await started.future;
    final provider = _Reply(
      tool: 'search_chat_history',
      args: {'keyword': '之前的计划', 'desc': '查询计划'},
    );
    session.chat.setProvider(provider);
    final done = session.chat.sendText('新的问题');
    expect(session.chat.messages.last.text, '新的问题');
    expect(session.chat.status.isBusy, isTrue);
    await session.timeline.flushed;
    expect(provider.requests, isEmpty);
    summary.complete('昨天的简短摘要');
    await done;
    expect(provider.requests, hasLength(2));
    for (final request in provider.requests) {
      expect(request.messages.first.text, contains('昨天的简短摘要'));
      expect(
        request.messages.map((m) => m.text).join(),
        isNot(contains('昨天的计划原文')),
      );
    }
    await session.timeline.newTopic();
    await session.chat.sendText('另一个话题');
    expect(provider.requests.last.messages, hasLength(2));
    expect(
      provider.requests.last.messages.first.text,
      isNot(contains('昨天的简短摘要')),
    );
  });

  test('请求通过工具定义提供操作说明和参数约束，系统提示只保留协作规则', () async {
    final provider = _Reply();
    session.chat.setProvider(provider);
    await session.chat.sendText('帮我核对账单');
    final prompt = provider.firstRequest.messages.first.text;
    expect(prompt, contains('search_transactions'));
    expect(prompt, contains('ask_user_question'));
    expect(prompt, isNot(contains('nextOffset')));
    expect(prompt, isNot(contains('multiSelect')));
    final definitions = {
      for (final tool in provider.definitions) tool.name: tool,
    };
    expect(
      definitions.keys,
      containsAll([
        'save_transactions',
        'search_transactions',
        'update_memory',
        'search_chat_history',
        askUserQuestion,
      ]),
    );
    for (final tool in definitions.values) {
      final schema = tool.parametersSchema;
      expect(schema['required'], contains('desc'), reason: tool.name);
      expect(
        (schema['properties'] as Map)['desc'],
        containsPair('maxLength', 40),
      );
      expect(tool.description, isNotEmpty);
      expect(tool.description, isNot(contains('每次调用都必须带 desc')));
      expect(prompt, isNot(contains(tool.description)));
    }
    expect(
      definitions['search_transactions']!.description,
      contains('nextOffset'),
    );
    final save = definitions['save_transactions']!.parametersSchema;
    expect((save['properties'] as Map)['items'], containsPair('maxItems', 20));
  });

  test('提问暂停调用，提交后同轮带答案继续', () async {
    final provider = questionProvider();
    final request = await ask(provider);
    expect(provider.requests, hasLength(1));
    request.submit([
      ['消费'],
      ['28'],
    ]);
    await Future<void>.delayed(Duration.zero);
    expect(session.questions.value, isNull);
    expect(provider.requests, hasLength(2));
    final result = provider.requests.last.messages.last.parts
        .whereType<ToolResultPart>()
        .single;
    expect(result.result, {
      'answers': [
        {
          'question': '用途？',
          'answers': ['消费'],
        },
        {
          'question': '金额？',
          'answers': ['28'],
        },
      ],
    });
  });

  test('用户取消回传取消状态，停止对话直接清除问题', () async {
    final provider = questionProvider();
    (await ask(provider)).cancel();
    await Future<void>.delayed(Duration.zero);
    final result = provider.requests.last.messages.last.parts
        .whereType<ToolResultPart>()
        .single;
    expect((result.result as Map)['cancelled'], true);
    final next = questionProvider();
    await ask(next);
    session.chat.stop();
    await Future<void>.delayed(Duration.zero);
    expect(session.questions.value, isNull);
    expect(next.requests, hasLength(1));
  });

  test('真实会话的批量工具通过结构校验并只执行勾选项', () async {
    final a = await add(when);
    final b = await add(when);
    final provider = _Reply(
      tool: 'update_transactions',
      args: {
        'desc': '调整两笔分类',
        'items': [
          {'id': a, 'categoryId': 'expense_food'},
          {'id': b, 'categoryId': 'expense_food'},
        ],
      },
    );
    session.chat.setProvider(provider);
    var count = 0;
    approvals.handler = (request) async {
      count++;
      return ToolApprovalDecision.approved([request.bills.last]);
    };
    await session.chat.sendText('重新分类');
    expect(session.chat.error, isNull);
    expect(count, 1);
    expect(
      (await database.transactionsByIds([a])).single.category.id,
      'expense_food_meals',
    );
    expect(
      (await database.transactionsByIds([b])).single.category.id,
      'expense_food',
    );
  });

  test('分享截图发送附件，识别只可提议新增，用户取消后没有写入', () async {
    final provider = _Reply(
      tool: 'save_transactions',
      args: {
        'desc': '识别截图',
        'items': [
          {
            'kind': 'expense',
            'categoryId': 'expense_food',
            'accountingDate': '2026-12-20',
            'amountCents': 2800,
          },
        ],
      },
    );
    session.chat.setProvider(provider);
    var count = 0;
    approvals.handler = (request) async {
      count++;
      return const ToolApprovalDecision.cancelled();
    };
    final entry = AiEntry.shared([
      FilePart(mediaType: 'image/jpeg', bytes: Uint8List.fromList([1, 2, 3])),
    ]);
    await entry.send(session.chat);
    expect(count, 1);
    expect(provider.requests, hasLength(2));
    final prompt = provider.firstRequest.messages.first.text;
    expect(prompt, contains('本轮是系统分享的截图'));
    expect(prompt, contains('只允许用 save_transactions'));
    expect(prompt, isNot(contains('search_transactions')));
    expect(provider.requests.last.messages.first.text, prompt);
    expect(
      provider.firstRequest.messages.last.parts.whereType<FilePart>(),
      hasLength(1),
    );
    expect(await database.transactionsIn(), isEmpty);
    final id = await add(when);
    session.chat.setProvider(
      _Reply(
        tool: 'delete_transactions',
        args: {
          'desc': '删除',
          'ids': [id],
        },
      ),
    );
    await entry.send(session.chat);
    expect(count, 1);
    expect(await database.transactionsIn(), hasLength(1));
  });

  test('分享截图只限制本轮，换模型时仅调整请求中的图片和看图说明', () async {
    final provider = _Reply();
    session.chat.setProvider(provider);
    final image = FilePart(
      mediaType: 'image/jpeg',
      bytes: Uint8List.fromList([1, 2, 3]),
    );
    await AiEntry.shared([image]).send(session.chat);
    expect(provider.firstRequest.messages.first.text, contains('本轮是系统分享的截图'));

    session.useModel('deepseek-v4-pro', apiKey: 'mock');
    await session.chat.sendText('昨天花了多少？');
    final textRequest = provider.requests.last.messages;
    expect(textRequest.first.text, contains('当前模型无法看图'));
    expect(textRequest.first.text, isNot(contains('本轮是系统分享的截图')));
    expect(textRequest.first.text, contains('search_transactions'));
    expect(textRequest[1].parts.whereType<FilePart>(), isEmpty);
    expect(textRequest[1].text, contains('曾上传图片'));
    expect(session.chat.messages.first.parts, contains(image));

    session.useModel('deepseek-flash', apiKey: 'mock');
    await session.chat.sendText('刚刚的图片写了什么？');
    final visionRequest = provider.requests.last.messages;
    expect(visionRequest.first.text, contains('当前模型可以看图'));
    expect(visionRequest.first.text, isNot(contains('本轮是系统分享的截图')));
    expect(visionRequest[1].parts.whereType<FilePart>(), isEmpty);
    expect(visionRequest[1].text, contains('曾上传图片'));
  });
}

class _Reply implements LlmProvider {
  _Reply({this.tool, this.args = const {}});
  final String? tool;
  final Map<String, Object?> args;
  List<ToolDefinition> definitions = const [];
  final requests = <AiConversation>[];
  AiConversation get firstRequest => requests.first;
  int index = 0;
  @override
  Stream<AiStreamEvent> send(
    AiConversation conversation, {
    List<ToolDefinition>? tools,
    AiRequestOptions? options,
  }) async* {
    definitions = tools ?? const [];
    requests.add(conversation);
    final id = 'reply-${conversation.messages.length}-${++index}';
    yield MessageStarted(messageId: id, role: AiRole.assistant);
    if (index == 1 && tool != null) {
      yield ToolCallStarted(messageId: id, toolCallId: id, toolName: tool!);
      yield ToolCallDelta(toolCallId: id, argumentsDelta: jsonEncode(args));
      yield ToolCallReady(toolCallId: id);
      yield MessageFinished(messageId: id, reason: FinishReason.toolCalls);
    } else {
      yield TextDelta(messageId: id, delta: '已处理');
      yield MessageFinished(messageId: id, reason: FinishReason.stop);
    }
  }
}
