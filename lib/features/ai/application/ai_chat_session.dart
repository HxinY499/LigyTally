import 'package:flutter/foundation.dart';
import 'package:flutter_ai_client/flutter_ai_client.dart';

import '../../../core/database/app_database.dart';
import '../../ledger/application/ledger_service.dart';
import '../../statistics/application/stats_exclusion.dart';
import '../data/ai_memory_store.dart';
import 'ai_approval.dart';
import 'ai_entry.dart';
import 'ai_memory_tool.dart';
import 'ai_questions.dart';
import 'ai_settings.dart';
import 'ai_system_prompt.dart';
import 'ai_turn_format.dart';
import 'deepseek_provider.dart';
import 'ledger_tools.dart';

/// 发给模型的消息由本轮系统提示词和完整会话历史组成。
///
/// 已有的系统消息去掉，避免和这次会话的系统提示词叠成两条。
List<AiMessage> messagesForRequest(
  List<AiMessage> messages, {
  required String systemPrompt,
  bool acceptsImages = true,
}) {
  return [
    AiMessage.text(
      id: 'ledger-ai-system',
      role: AiRole.system,
      text: systemPrompt,
    ),
    for (final message in messages)
      if (message.role != AiRole.system)
        AiEntry.forRequest(message, acceptsImages: acceptsImages),
  ];
}

/// 一次 AI 聊天会话：官方平台的 provider、工具、流式 controller、系统提示词
/// 和本地账目查询的胶水层。
///
/// UI 只拿 [chat] 交给 AiChatView。DeepSeek、智谱、Kimi 都走同一套
/// OpenAI 兼容协议，差别在地址、Key 和思考参数。
class AiChatSession {
  AiChatSession._({
    required this.provider,
    required this.tools,
    required this.approval,
    required String settingsModel,
    required AiReasoningEffort settingsReasoning,
    required AiConversation initial,
    required this._systemPrompt,
    required this._apiKey,
    required this._baseUrl,
  }) : _model = settingsModel,
       _reasoning = settingsReasoning {
    chat = UseChatController(
      provider: provider,
      initial: initial,
      tools: tools.registry.definitions,
      options: requestOptions(_model, _reasoning),
      onToolCalls: _onToolCalls,
      observer: _TurnClock(this),
      maxSteps: 14,
      maxIdenticalToolCalls: 2,
      validateToolArgs: true,
      trimHistory: _trimHistory,
    );
  }

  DeepSeekProvider provider;
  String _apiKey;
  String _baseUrl;
  final List<DeepSeekProvider> _retiredProviders = [];
  final LedgerToolService tools;
  final ToolApprovalCoordinator approval;
  final questions = ValueNotifier<AiQuestionRequest?>(null);
  bool _questionsCancelled = false;
  AiSystemPrompt _systemPrompt;
  String _model;
  AiReasoningEffort _reasoning;
  late final UseChatController chat;

  DateTime? _turnStartedAt;
  bool _closed = false;
  bool _stamping = false;
  final Map<String, int> _elapsedOverrides = {};

  /// 当前会话发给模型的最新系统提示词（分类变更后实时重建）。
  String get systemPrompt => _promptFor(chat.messages);

  static bool _isSharedReceiptTurn(List<AiMessage> messages) {
    final user = messages.where((m) => m.role == AiRole.user).lastOrNull;
    return user != null && AiEntry.isReceipt(user);
  }

  String _promptFor(List<AiMessage> messages) => _systemPrompt.forTurn(
    localTime: _turnStartedAt ?? DateTime.now(),
    acceptsImages: modelAcceptsImages(_model),
    sharedReceipt: _isSharedReceiptTurn(messages),
  );

  /// 重新读取最新分类表以刷新系统提示词。
  Future<void> refreshSystemPrompt() async {
    if (_closed) return;
    _systemPrompt = await _buildSystemPrompt(
      tools.database,
      statsExcludedIds: tools.statsExcludedIds,
    );
  }

  /// 这一轮开始的时刻。回复还没写完时，页面用它走表。
  DateTime? get turnStartedAt => _turnStartedAt;

  /// 失败的那一轮没法写回消息（写回去会把错误状态清掉），只留在当前会话里。
  int? elapsedOverrideFor(String messageId) => _elapsedOverrides[messageId];

  /// 思考内容在 `reasoning_content` 里，由 [DeepSeekProvider] 收下来。
  /// 各家能不能关掉、参数叫什么，由 [thinkingExtraFor] 区分。
  static AiRequestOptions requestOptions(
    String model,
    AiReasoningEffort effort,
  ) => AiRequestOptions(model: model, extra: thinkingExtraFor(model, effort));

  void useModel(String model, {required String apiKey}) {
    final spec = aiModelById(model);
    final baseUrl = spec == null
        ? _baseUrl
        : platformSpec(spec.platform).baseUrl;
    if (apiKey != _apiKey || baseUrl != _baseUrl) {
      final next = DeepSeekProvider(
        apiKey: apiKey,
        baseUrl: Uri.parse(baseUrl),
        defaultModel: model,
        maxRetries: 2,
        timeout: const Duration(seconds: 60),
        errorLabel: spec == null
            ? 'DeepSeek'
            : platformSpec(spec.platform).label,
      );
      chat.setProvider(next);
      // 正在进行的那一轮还拿着旧 client，页面关掉时再释放。
      _retiredProviders.add(provider);
      provider = next;
      _apiKey = apiKey;
      _baseUrl = baseUrl;
    }
    _model = model;
    chat.setOptions(requestOptions(_model, _reasoning));
  }

  void useReasoning(AiReasoningEffort effort) {
    _reasoning = effort;
    chat.setOptions(requestOptions(_model, _reasoning));
  }

  static Future<AiChatSession> create({
    required AppDatabase database,
    required LedgerService ledgerService,
    required AiSettings settings,
    required AiConversation? initial,
    required ToolApprovalCoordinator approval,
  }) async {
    final spec = aiModelById(settings.model);
    final platform = spec?.platform ?? AiPlatform.deepseek;
    final apiKey = settings.keyFor(platform);
    if (apiKey == null) {
      throw StateError('还没有配置 ${platformSpec(platform).label} API Key');
    }
    final baseUrl = platformSpec(platform).baseUrl;
    final statsExcludedIds = await readStatsExcludedIds();
    final systemPrompt = await _buildSystemPrompt(
      database,
      statsExcludedIds: statsExcludedIds,
    );
    final provider = DeepSeekProvider(
      apiKey: apiKey,
      baseUrl: Uri.parse(baseUrl),
      defaultModel: settings.model,
      maxRetries: 2,
      timeout: const Duration(seconds: 60),
      errorLabel: platformSpec(platform).label,
    );
    final toolService = LedgerToolService(
      database,
      ledgerService,
      statsExcludedIds: statsExcludedIds,
    );
    toolService.registry.register(memoryUpdateTool(AiMemoryStore()));
    toolService.registry.register(questionTool);
    return AiChatSession._(
      provider: provider,
      tools: toolService,
      approval: approval,
      initial: initial ?? AiConversation.empty('ledger-ai-main'),
      systemPrompt: systemPrompt,
      settingsModel: settings.model,
      settingsReasoning: settings.reasoning,
      apiKey: apiKey,
      baseUrl: baseUrl,
    );
  }

  static bool _isSaveCall(ToolCallPart call) =>
      call.toolName == 'save_transactions' ||
      call.toolName == 'save_transaction';

  static bool _isCategoryMutationCall(String toolName) =>
      toolName == 'create_categories' ||
      toolName == 'update_category' ||
      toolName == 'delete_categories';

  Future<List<ToolResultPart>> _onToolCalls(
    List<ToolCallPart> calls,
    AiToolCallSignal signal,
  ) async {
    signal.throwIfCancelled();
    if (_questionsCancelled ||
        calls.any((c) => c.toolName == askUserQuestion)) {
      if (!_questionsCancelled && calls.length == 1) {
        return [await _ask(calls.single, signal)];
      }
      // 不允许澄清前就执行同一批里的写操作。
      return [
        for (final call in calls)
          ToolResultPart(
            toolCallId: call.toolCallId,
            isError: true,
            result: {
              'ok': false,
              'error': _questionsCancelled
                  ? '用户已取消，停止本轮操作'
                  : '请合并问题，单独调用 ask_user_question，其他操作均未执行',
            },
          ),
      ];
    }
    // 从系统分享进来的图片属于外部内容，本轮只能提出待确认的新增账单。
    if (_isSharedReceiptTurn(chat.messages) &&
        calls.any((c) => !_isSaveCall(c))) {
      return [
        for (final call in calls)
          ToolResultPart(
            toolCallId: call.toolCallId,
            isError: true,
            result: {
              'ok': false,
              'error': '截图识别只允许新增账单，请仅调用 save_transactions 或询问用户。',
            },
          ),
      ];
    }
    // 同一轮模型若并行发了多次记账或新建分类调用，各自合并进同一张清单确认，避免连弹多个确认框。
    final saveCalls = calls.where(_isSaveCall).toList();
    Map<String, ToolResultPart>? coalescedSaves;
    if (saveCalls.length > 1) {
      coalescedSaves = await _executeCoalescedSaves(saveCalls, signal);
    }

    final createCatCalls = calls
        .where((call) => call.toolName == 'create_categories')
        .toList();
    Map<String, ToolResultPart>? coalescedCategoryCreates;
    var categoriesMutated = false;
    if (createCatCalls.length > 1) {
      final batch = await _executeCoalescedCategoryCreates(
        createCatCalls,
        signal,
      );
      coalescedCategoryCreates = batch.results;
      if (batch.mutated) categoriesMutated = true;
    }

    final results = <ToolResultPart>[];
    for (final call in calls) {
      signal.throwIfCancelled();
      if (coalescedSaves != null &&
          coalescedSaves.containsKey(call.toolCallId)) {
        results.add(coalescedSaves[call.toolCallId]!);
        continue;
      }
      if (coalescedCategoryCreates != null &&
          coalescedCategoryCreates.containsKey(call.toolCallId)) {
        results.add(coalescedCategoryCreates[call.toolCallId]!);
        continue;
      }
      try {
        if (call.toolName == 'create_categories') {
          final nodes = await tools.readCreateCategories(
            call.args,
            toolCallId: call.toolCallId,
          );
          final request = tools.buildCreateCategoriesApprovalRequest(nodes);
          final decision = await approval.request(request);
          if (!decision.approved) {
            results.add(
              ToolResultPart(
                toolCallId: call.toolCallId,
                result: {'ok': false, 'error': '用户取消了这次操作'},
                isError: true,
              ),
            );
            continue;
          }
          signal.throwIfCancelled();
          final result = await tools.commitCreatedCategories(nodes);
          categoriesMutated = true;
          results.add(
            ToolResultPart(toolCallId: call.toolCallId, result: result),
          );
          continue;
        }

        final request = await tools.describe(call);
        ToolApprovalDecision decision = const ToolApprovalDecision.approved();
        if (request != null) {
          decision = await approval.request(request);
          if (!decision.approved) {
            results.add(
              ToolResultPart(
                toolCallId: call.toolCallId,
                result: {'ok': false, 'error': '用户取消了这次操作'},
                isError: true,
              ),
            );
            continue;
          }
          signal.throwIfCancelled();
        }
        if (_isSaveCall(call)) {
          final proposed =
              request?.bills ??
              await tools.readSaveBills(call.args, toolCallId: call.toolCallId);
          final confirmed = decision.bills.isEmpty ? proposed : decision.bills;
          final result = await tools.commitSavedBills(
            confirmed,
            proposed: proposed,
          );
          results.add(
            ToolResultPart(toolCallId: call.toolCallId, result: result),
          );
        } else if (call.toolName == 'update_transactions' && request != null) {
          final result = await tools.commitUpdatedBills(
            request,
            decision.bills.isEmpty ? request.bills : decision.bills,
          );
          results.add(
            ToolResultPart(toolCallId: call.toolCallId, result: result),
          );
        } else if (call.toolName == 'update_transaction' &&
            request?.originalItem != null &&
            request?.bill != null) {
          final confirmed = decision.bills.isEmpty
              ? request!.bill!
              : decision.bills.single;
          final result = await tools.commitUpdatedBill(
            item: request!.originalItem!,
            confirmed: confirmed,
            proposed: request.bill!,
          );
          results.add(
            ToolResultPart(toolCallId: call.toolCallId, result: result),
          );
        } else {
          final ran = await tools.registry.run(call);
          if (!ran.isError && _isCategoryMutationCall(call.toolName)) {
            categoriesMutated = true;
          }
          results.add(ran);
        }
      } on Object catch (error) {
        results.add(
          ToolResultPart(
            toolCallId: call.toolCallId,
            result: error.toString(),
            isError: true,
          ),
        );
      }
    }
    if (categoriesMutated) {
      await refreshSystemPrompt();
    }
    return results;
  }

  Future<({Map<String, ToolResultPart> results, bool mutated})>
  _executeCoalescedCategoryCreates(
    List<ToolCallPart> calls,
    AiToolCallSignal signal,
  ) async {
    final out = <String, ToolResultPart>{};
    final nodesByCall = <String, List<CategoryCreateNode>>{};
    final allNodes = <CategoryCreateNode>[];
    final sharedPlannedNames = <String>{};

    for (var i = 0; i < calls.length; i++) {
      final call = calls[i];
      final keyPrefix = call.toolCallId.isEmpty
          ? 'cat-batch-$i'
          : call.toolCallId;
      try {
        final parsed = await tools.readCreateCategories(
          call.args,
          toolCallId: keyPrefix,
          sharedPlannedNames: sharedPlannedNames,
        );
        nodesByCall[call.toolCallId] = parsed;
        allNodes.addAll(parsed);
      } on Object catch (error) {
        out[call.toolCallId] = ToolResultPart(
          toolCallId: call.toolCallId,
          result: error.toString(),
          isError: true,
        );
      }
    }

    if (allNodes.isEmpty) return (results: out, mutated: false);
    final request = tools.buildCreateCategoriesApprovalRequest(allNodes);
    final decision = await approval.request(request);
    if (!decision.approved) {
      for (final call in calls) {
        out.putIfAbsent(
          call.toolCallId,
          () => ToolResultPart(
            toolCallId: call.toolCallId,
            result: {'ok': false, 'error': '用户取消了这次操作'},
            isError: true,
          ),
        );
      }
      return (results: out, mutated: false);
    }
    signal.throwIfCancelled();

    var anyMutated = false;
    for (final call in calls) {
      if (out.containsKey(call.toolCallId)) continue;
      final slice = nodesByCall[call.toolCallId] ?? const [];
      try {
        final result = await tools.commitCreatedCategories(slice);
        anyMutated = true;
        out[call.toolCallId] = ToolResultPart(
          toolCallId: call.toolCallId,
          result: result,
        );
      } on Object catch (error) {
        out[call.toolCallId] = ToolResultPart(
          toolCallId: call.toolCallId,
          result: error.toString(),
          isError: true,
        );
      }
    }
    return (results: out, mutated: anyMutated);
  }

  Future<Map<String, ToolResultPart>> _executeCoalescedSaves(
    List<ToolCallPart> saveCalls,
    AiToolCallSignal signal,
  ) async {
    final out = <String, ToolResultPart>{};
    final proposedByCall = <String, List<ToolApprovalBill>>{};
    final allProposed = <ToolApprovalBill>[];

    for (var callIdx = 0; callIdx < saveCalls.length; callIdx++) {
      final call = saveCalls[callIdx];
      final keyPrefix = call.toolCallId.isEmpty
          ? 'batch-$callIdx'
          : call.toolCallId;
      try {
        final parsed = await tools.readSaveBills(
          call.args,
          toolCallId: keyPrefix,
        );
        final tagged = [
          for (var i = 0; i < parsed.length; i++)
            parsed[i].copyWith(sourceKey: '$keyPrefix:$i'),
        ];
        proposedByCall[call.toolCallId] = tagged;
        allProposed.addAll(tagged);
      } on Object catch (error) {
        out[call.toolCallId] = ToolResultPart(
          toolCallId: call.toolCallId,
          result: error.toString(),
          isError: true,
        );
      }
    }

    if (allProposed.isEmpty) return out;
    final request = tools.buildSaveApprovalRequest(allProposed);
    final decision = await approval.request(request);
    if (!decision.approved) {
      for (final call in saveCalls) {
        out.putIfAbsent(
          call.toolCallId,
          () => ToolResultPart(
            toolCallId: call.toolCallId,
            result: {'ok': false, 'error': '用户取消了这次操作'},
            isError: true,
          ),
        );
      }
      return out;
    }
    signal.throwIfCancelled();

    final confirmedList = decision.bills.isEmpty ? allProposed : decision.bills;
    for (var callIdx = 0; callIdx < saveCalls.length; callIdx++) {
      final call = saveCalls[callIdx];
      if (out.containsKey(call.toolCallId)) continue;
      final keyPrefix = call.toolCallId.isEmpty
          ? 'batch-$callIdx'
          : call.toolCallId;
      final proposed = proposedByCall[call.toolCallId] ?? const [];
      final slice = [
        for (final b in confirmedList)
          if (b.sourceKey != null && b.sourceKey!.startsWith('$keyPrefix:')) b,
      ];
      try {
        final result = await tools.commitSavedBills(slice, proposed: proposed);
        out[call.toolCallId] = ToolResultPart(
          toolCallId: call.toolCallId,
          result: result,
        );
      } on Object catch (error) {
        out[call.toolCallId] = ToolResultPart(
          toolCallId: call.toolCallId,
          result: error.toString(),
          isError: true,
        );
      }
    }
    return out;
  }

  /// 系统提示词放在最前，后面是这条会话的全部消息。
  ///
  /// 从前面截掉或改写历史会让前缀变掉，上下文缓存从那一条开始失效。
  AiConversation _trimHistory(AiConversation conversation) {
    return AiConversation(
      id: conversation.id,
      messages: messagesForRequest(
        conversation.messages,
        systemPrompt: _promptFor(conversation.messages),
        acceptsImages: modelAcceptsImages(_model),
      ),
    );
  }

  static Future<AiSystemPrompt> _buildSystemPrompt(
    AppDatabase database, {
    required Set<String> statsExcludedIds,
  }) async => AiSystemPrompt(
    categories: await database.exportCategories(),
    statsExcludedIds: statsExcludedIds,
    memory: await AiMemoryStore().read(),
  );

  Future<ToolResultPart> _ask(
    ToolCallPart call,
    AiToolCallSignal signal,
  ) async {
    final List<AiQuestionSpec> items;
    try {
      items = AiQuestionSpec.parse(call.args['questions']);
    } on FormatException catch (error) {
      return ToolResultPart(
        toolCallId: call.toolCallId,
        isError: true,
        result: {'ok': false, 'error': error.message},
      );
    }
    final request = AiQuestionRequest(items);
    questions.value = request;
    try {
      final answers = await Future.any([
        request.response,
        signal.whenCancelled.then<List<List<String>>?>((_) => null),
      ]);
      signal.throwIfCancelled();
      _questionsCancelled = answers == null;
      return ToolResultPart(
        toolCallId: call.toolCallId,
        result: answers == null
            ? {'cancelled': true, 'message': '用户取消回答，请停止本轮操作，不要再问。'}
            : {
                'answers': [
                  for (final (i, item) in items.indexed)
                    {'question': item.text, 'answers': answers[i]},
                ],
              },
      );
    } finally {
      if (!_closed && questions.value == request) questions.value = null;
    }
  }

  void dispose() {
    _closed = true;
    questions.value?.cancel();
    questions.dispose();
    chat.dispose();
    for (final retired in _retiredProviders) {
      retired.close();
    }
    provider.close();
  }

  void _beginTiming() {
    _questionsCancelled = false;
    _turnStartedAt = DateTime.now();
  }

  void _finishTiming() {
    final started = _turnStartedAt;
    _turnStartedAt = null;
    if (_closed || _stamping || started == null) return;
    final ms = DateTime.now().difference(started).inMilliseconds;
    // load() 会把错误清掉。失败的这一轮只记在内存里，成功和手动停止才写进消息。
    if (chat.status == ChatStatus.error) {
      final id = assistantTurnHeadId(chat.conversation);
      if (id != null) _elapsedOverrides[id] = ms < 0 ? 0 : ms;
      return;
    }
    final stamped = stampTurnDuration(chat.conversation, ms);
    if (identical(stamped, chat.conversation)) return;
    _stamping = true;
    chat.load(stamped);
    _stamping = false;
  }
}

class _TurnClock extends ChatObserver {
  const _TurnClock(this._session);

  final AiChatSession _session;

  @override
  void onTurnStart(AiConversation conversation) => _session._beginTiming();

  @override
  void onTurnEnd({AiUsage? totalUsage}) => _session._finishTiming();
}
