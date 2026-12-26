import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_ai_client/flutter_ai_client.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/app_database.dart';
import '../../ledger/application/ledger_service.dart';
import '../../statistics/application/stats_exclusion.dart';
import '../data/ai_memory_store.dart';
import '../data/ai_timeline_store.dart';
import 'ai_approval.dart';
import 'ai_context.dart';
import 'ai_entry.dart';
import 'ai_history_tool.dart';
import 'ai_memory_tool.dart';
import 'ai_questions.dart';
import 'ai_settings.dart';
import 'ai_system_prompt.dart';
import 'ai_turn_format.dart';
import 'deepseek_provider.dart';
import 'ledger_tools.dart';

/// 只取本轮实时消息。历史来自数据库快照，不依赖页面已加载了几页。
List<AiMessage> messagesForRequest(
  List<AiMessage> messages, {
  required String systemPrompt,
  ChatContext context = const ChatContext(),
  bool acceptsImages = true,
}) {
  final start = messages.lastIndexWhere((m) => m.role == AiRole.user);
  return [
    AiMessage.text(
      id: 'ledger-ai-system',
      role: AiRole.system,
      text: [
        systemPrompt,
        if (context.notes.isNotEmpty) context.notes,
      ].join('\n\n'),
    ),
    ...context.history,
    if (start >= 0)
      for (final m in messages.skip(start))
        if (m.role != AiRole.system)
          AiEntry.forRequest(m, acceptsImages: acceptsImages),
  ];
}

class _TimelineController extends UseChatController {
  _TimelineController({
    required this.session,
    required super.initial,
    required super.tools,
    required super.options,
    required super.onToolCalls,
    required super.observer,
    required super.maxSteps,
    required super.maxIdenticalToolCalls,
    required super.validateToolArgs,
  }) : super(
         provider: _ContextProvider(session, session.provider),
         idGenerator: const Uuid().v4,
       );

  final AiChatSession session;

  @override
  void setProvider(LlmProvider provider) =>
      super.setProvider(_ContextProvider(session, provider));

  @override
  Future<void> submit(AiMessage message) => super.submit(
    message.copyWith(createdAt: message.createdAt ?? DateTime.now()),
  );
}

/// Controller 同步提交气泡。仅网络发送等待摘要，同一轮的工具续请求复用同一份快照。
class _ContextProvider implements LlmProvider {
  _ContextProvider(this.session, this.delegate);
  final AiChatSession session;
  final LlmProvider delegate;
  @override
  Stream<AiStreamEvent> send(
    AiConversation conversation, {
    List<ToolDefinition>? tools,
    AiRequestOptions? options,
  }) async* {
    final pending = session._pending;
    final context = await pending;
    if (session._closed ||
        pending != session._pending ||
        !session.chat.status.isBusy) {
      return;
    }
    session.contextTurns = context.turns;
    final outgoing = conversation.copyWith(
      messages: messagesForRequest(
        conversation.messages,
        systemPrompt: session._promptFor(conversation.messages),
        context: context,
        acceptsImages: modelAcceptsImages(options?.model ?? session._model),
      ),
    );
    // 个别兼容接口会在新请求重用 ID。阻止控制器把新回复合到旧气泡，
    // 或将上一轮已经回答的工具调用误认为本轮也已回答。
    final remap = <String, String>{};
    yield* delegate.send(outgoing, tools: tools, options: options).map((event) {
      if (event is MessageStarted &&
          conversation.messages.any((m) => m.id == event.messageId)) {
        remap['messageId:${event.messageId}'] = const Uuid().v4();
      }
      if (event is ToolCallStarted &&
          conversation.messages.any(
            (m) => m.parts.whereType<ToolCallPart>().any(
              (p) => p.toolCallId == event.toolCallId,
            ),
          )) {
        remap['toolCallId:${event.toolCallId}'] = const Uuid().v4();
      }
      if (remap.isEmpty || event is StreamErrorEvent) return event;
      final json = event.toJson();
      for (final key in ['messageId', 'toolCallId']) {
        final id = remap['$key:${json[key]}'];
        if (id != null) json[key] = id;
      }
      return AiStreamEvent.fromJson(json);
    });
  }
}

/// 一次 AI 聊天会话：官方平台的 provider、工具、流式 controller、系统提示词
/// 和本地账目查询的胶水层。
///
/// UI 只拿 [chat] 交给 AiChatView。DeepSeek、智谱、Kimi 都走同一套
/// OpenAI 兼容协议，差别在地址、Key 和思考参数。
class AiChatSession {
  AiChatSession._({
    required this.provider,
    required this.timeline,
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
    chat = _TimelineController(
      session: this,
      initial: initial,
      tools: tools.registry.definitions,
      options: requestOptions(_model, _reasoning),
      onToolCalls: _onToolCalls,
      observer: _TurnClock(this),
      maxSteps: 14,
      maxIdenticalToolCalls: 2,
      validateToolArgs: true,
    );
  }

  final AiContextService timeline;
  Future<ChatContext> _pending = Future.value(const ChatContext());
  int? contextTurns;
  Summarize get _summarize => modelSummarizer(_model, _apiKey, _baseUrl);
  void typing() {
    if (!_closed && !chat.status.isBusy) unawaited(timeline.typing(_summarize));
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

  /// 失败回复的用时只保留在内存，避免覆盖控制器错误状态。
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
    AiContextService? contextService,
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
    final timeline =
        contextService ?? AiContextService(AiTimelineStore(database));
    toolService.registry.register(historyTool(timeline.store));
    return AiChatSession._(
      timeline: timeline,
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
          if (!ran.isError &&
              (_isCategoryMutationCall(call.toolName) ||
                  call.toolName == "update_memory")) {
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

  void _persist(List<AiMessage> messages, {required bool completed}) {
    final index = messages.lastIndexWhere((m) => m.role == AiRole.user);
    if (index < 0) return;
    unawaited(
      timeline.save(messages.sublist(index), completed: completed).catchError((
        Object error,
      ) {
        if (!_closed) onSaveError?.call();
      }),
    );
  }

  VoidCallback? onSaveError;

  void _beginTiming(AiConversation conversation) {
    _questionsCancelled = false;
    _turnStartedAt = DateTime.now();
    _persist(conversation.messages, completed: false);
    _pending = timeline.prepare(_summarize);
  }

  void _finishTiming() {
    final started = _turnStartedAt;
    _turnStartedAt = null;
    if (_closed || _stamping || started == null) return;
    final ms = DateTime.now().difference(started).inMilliseconds;
    // load() 会把错误清掉。失败轮的用时只记在内存，消息仍在本地保留并标为不完整。
    if (chat.status == ChatStatus.error) {
      _persist(chat.messages, completed: false);
      final id = assistantTurnHeadId(chat.conversation);
      if (id != null) _elapsedOverrides[id] = ms < 0 ? 0 : ms;
      return;
    }
    final stamped = stampTurnDuration(chat.conversation, ms);
    _persist(
      stamped.messages,
      completed: chat.status == ChatStatus.idle && !_questionsCancelled,
    );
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
  void onTurnStart(AiConversation conversation) =>
      _session._beginTiming(conversation);

  @override
  void onToolResults(List<ToolResultPart> results) {
    // 在后续生成之前保存已执行的操作，回复失败也不丢账单 ID。
    _session._persist([
      ..._session.chat.messages,
      AiMessage(id: const Uuid().v4(), role: AiRole.tool, parts: results),
    ], completed: false);
  }

  @override
  void onTurnEnd({AiUsage? totalUsage}) => _session._finishTiming();
}
