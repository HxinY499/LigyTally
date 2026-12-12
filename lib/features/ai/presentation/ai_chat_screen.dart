import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_ai_elements/flutter_ai_elements.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';

import '../../../core/theme/app_density.dart';
import '../../../core/theme/app_text.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/ledger_date.dart';
import '../../../shared/widgets/app_widgets.dart';
import '../../ledger/application/providers.dart';
import '../application/ai_approval.dart';
import '../application/ai_chat_session.dart';
import '../application/ai_settings.dart';
import '../data/ai_chat_store.dart';
import 'ai_bill_confirm_dialog.dart';
import 'ai_category_confirm_content.dart';
import 'ai_chat_images.dart';
import 'ai_chat_pane.dart';
import 'ai_platform_logo.dart';
import 'ai_settings_screen.dart';

/// AI 助手的唯一页面。
///
/// 气泡和 Markdown 来自 flutter_ai_elements。
/// 滚动和页头布局在 [AiChatPane]：记录贴着输入框，不跟页头一起滚。
class AiChatScreen extends ConsumerStatefulWidget {
  const AiChatScreen({super.key});

  @override
  ConsumerState<AiChatScreen> createState() => _AiChatScreenState();
}

class _AiChatScreenState extends ConsumerState<AiChatScreen> {
  final ToolApprovalCoordinator _approval = ToolApprovalCoordinator();
  final PrefsChatThreadStore _store = PrefsChatThreadStore();

  AiChatSession? _session;
  AiSettings? _settings;
  String? _threadId;
  List<ChatThread> _threads = const [];
  VoidCallback? _detachStore;
  bool _loading = true;
  Object? _error;
  int _generation = 0;
  String _model = kDeepSeekDefaultModel;
  AiReasoningEffort _reasoning = AiReasoningEffort.fallback;
  String _headerTitle = '新会话';

  @override
  void initState() {
    super.initState();
    _approval.handler = _showApproval;
    unawaited(_initialize());
  }

  @override
  void dispose() {
    _generation++;
    _approval.handler = null;
    _disposeSession();
    super.dispose();
  }

  void _disposeSession() {
    final session = _session;
    if (session != null) {
      // 切会话/退出页面时先把正在流的回复收尾，避免只存下一半消息。
      if (session.chat.status.isBusy) session.chat.stop();
      _detachStore?.call();
      _detachStore = null;
      session.dispose();
      _session = null;
      return;
    }
    _detachStore?.call();
    _detachStore = null;
  }

  Future<void> _initialize() async {
    final generation = ++_generation;
    _disposeSession();
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final settings = await ref.read(aiSettingsProvider.future);
      if (!mounted || generation != _generation) return;
      if (!settings.hasKey) {
        setState(() {
          _settings = settings;
          _model = settings.model;
          _reasoning = settings.reasoning;
          _threadId = null;
          _threads = const [];
          _loading = false;
        });
        return;
      }

      final threads = await _store.listThreads();
      final activeId = await _store.readActiveThreadId();
      final String threadId;
      if (activeId != null && threads.any((thread) => thread.id == activeId)) {
        threadId = activeId;
      } else if (threads.isNotEmpty) {
        threadId = threads.first.id;
      } else {
        threadId = _store.newThreadId();
      }
      var initial = await _store.load(threadId);
      if (initial == null) {
        initial = AiConversation.empty(threadId);
        await _store.save(threadId, initial);
      }
      await _store.writeActiveThreadId(threadId);
      final session = await AiChatSession.create(
        database: ref.read(databaseProvider),
        ledgerService: ref.read(ledgerServiceProvider),
        settings: settings,
        initial: initial,
        approval: _approval,
      );
      if (!mounted || generation != _generation) {
        session.dispose();
        return;
      }
      _session = session;
      _threadId = threadId;
      _detachStore = _attachAll(session.chat, threadId);
      final refreshed = await _store.listThreads();
      if (!mounted || generation != _generation) return;
      setState(() {
        _settings = settings;
        _model = settings.model;
        _reasoning = settings.reasoning;
        _threads = refreshed;
        _loading = false;
      });
    } on Object catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _loading = false;
        _error = error;
      });
    }
  }

  Future<void> _retryInitialize() async {
    ref.invalidate(aiSettingsProvider);
    await _initialize();
  }

  Future<ToolApprovalDecision> _showApproval(
    ToolApprovalRequest request,
  ) async {
    if (!mounted) return const ToolApprovalDecision.cancelled();
    if (request.bills.isEmpty) {
      final confirmed = await showAppConfirmDialog(
        context,
        message: request.message,
        confirmLabel: request.confirmLabel,
        accent: request.destructive ? null : context.colors.primary,
        content: request.categories.isEmpty
            ? null
            : AiCategoryConfirmContent(request: request),
      );
      if (!confirmed || !mounted) return const ToolApprovalDecision.cancelled();
      return const ToolApprovalDecision.approved();
    }
    final categories = await ref.read(databaseProvider).exportCategories();
    if (!mounted) return const ToolApprovalDecision.cancelled();
    final decision = await showAiBillConfirmDialog(
      context,
      request,
      categories: categories,
    );
    if (!mounted) return const ToolApprovalDecision.cancelled();
    return decision;
  }

  Future<void> _openSettings() async {
    await Navigator.of(
      context,
    ).push<void>(MaterialPageRoute(builder: (_) => const AiSettingsScreen()));
    if (mounted) await _initialize();
  }

  Future<void> _refreshThreads() async {
    final threads = await _store.listThreads();
    if (mounted) setState(() => _threads = threads);
  }

  Future<void> _openThread(String id, {AiConversation? initial}) async {
    final settings = _settings ?? ref.read(aiSettingsProvider).value;
    if (settings == null || !settings.hasKey) return;
    final generation = ++_generation;
    _disposeSession();
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      var conversation = initial ?? await _store.load(id);
      if (conversation == null) {
        conversation = AiConversation.empty(id);
        await _store.save(id, conversation);
      } else {
        await _store.ensureThread(id, conversation);
      }
      await _store.writeActiveThreadId(id);
      final session = await AiChatSession.create(
        database: ref.read(databaseProvider),
        ledgerService: ref.read(ledgerServiceProvider),
        settings: settings,
        initial: conversation,
        approval: _approval,
      );
      if (!mounted || generation != _generation) {
        session.dispose();
        return;
      }
      _session = session;
      _threadId = id;
      _detachStore = _attachAll(session.chat, id);
      final threads = await _store.listThreads();
      if (!mounted || generation != _generation) return;
      setState(() {
        _threads = threads;
        _loading = false;
      });
    } on Object catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _loading = false;
        _error = error;
      });
    }
  }

  Future<void> _newConversation() async {
    if (_session != null && _session!.chat.messages.isEmpty) {
      showAppToast(context, message: '当前已经是新会话');
      return;
    }
    // 列表里已有没说过话的空会话时直接复用，避免每点一次就多一个「新会话」。
    for (final thread in _threads) {
      if (thread.id == _threadId) continue;
      final conversation = await _store.load(thread.id);
      if (!mounted) return;
      if (conversation == null || conversation.messages.isNotEmpty) continue;
      await _openThread(thread.id, initial: conversation);
      return;
    }
    final id = _store.newThreadId();
    await _openThread(id, initial: AiConversation.empty(id));
  }

  /// attachStore 在流式期间不保存（等一轮结束才落盘），长思考/长回复中途
  /// App 被杀就会丢掉刚发出去的消息。这里在用户消息一提交就补一次保存，
  /// 把丢失窗口缩到「只有 AI 的半截回复」。
  VoidCallback _attachAll(UseChatController chat, String threadId) {
    final detachStore = attachStore(chat, _store, threadId);
    final savedUserIds = <String>{};
    void earlySave() {
      final messages = chat.messages;
      if (messages.isEmpty) return;
      final last = messages.last;
      if (last.role != AiRole.user) return;
      if (!savedUserIds.add(last.id)) return;
      unawaited(_store.save(threadId, chat.conversation));
    }

    chat.addListener(earlySave);
    return () {
      chat.removeListener(earlySave);
      detachStore();
    };
  }

  Future<void> _openConversationSheet() async {
    await _refreshThreads();
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => _ConversationSheet(
        threads: _threads,
        activeId: _threadId,
        onSelect: (thread) {
          Navigator.of(sheetContext).pop();
          if (thread.id != _threadId) unawaited(_openThread(thread.id));
        },
        onDelete: (thread) {
          Navigator.of(sheetContext).pop();
          unawaited(_deleteThreads([thread]));
        },
        onDeleteMany: _deleteThreads,
      ),
    );
  }

  /// 删掉这些会话。当前会话在其中时先卸掉 controller，避免删完又被写回。
  ///
  /// 返回是否真的删了，会话列表据此收起多选。
  Future<bool> _deleteThreads(List<ChatThread> threads) async {
    if (threads.isEmpty || !mounted) return false;
    final confirmed = await showAppConfirmDialog(
      context,
      message: threads.length == 1
          ? '删除会话「${threads.single.title}」？账单数据不会被删除。'
          : '删除这 ${threads.length} 个会话？账单数据不会被删除。',
      confirmLabel: '删除会话',
    );
    if (!confirmed || !mounted) return false;
    final ids = threads.map((thread) => thread.id).toSet();
    final deletingActive = _threadId != null && ids.contains(_threadId);
    if (deletingActive) {
      _disposeSession();
      if (mounted) setState(() => _loading = true);
    }
    try {
      await _store.deleteAll(ids);
    } on Object catch (error) {
      if (!mounted) return false;
      showAppToast(
        context,
        message: '删除会话失败：$error',
        level: AppToastLevel.error,
      );
      await _initialize();
      return false;
    }
    if (!mounted) return true;
    if (deletingActive) {
      final remaining = await _store.listThreads();
      if (remaining.isNotEmpty) {
        await _openThread(remaining.first.id);
      } else {
        await _newConversation();
      }
    } else {
      await _refreshThreads();
    }
    return true;
  }

  String _friendlyError(Object error) {
    if (error is LlmAuthException) {
      return '${_vendorName()} Key 无效，请到 AI 设置里检查。';
    }
    if (error is LlmRateLimitException) {
      return rateLimitText(error);
    }
    if (error is LlmException && error.statusCode == 402) {
      return '${_vendorName()} 余额不足，请先充值。';
    }
    if (error is TimeoutException) {
      return '连接超时，请检查网络后重试。';
    }
    final text = error.toString();
    if (text.contains('401')) return '${_vendorName()} Key 无效，请到 AI 设置里检查。';
    if (text.contains('402')) return '${_vendorName()} 余额不足，请先充值。';
    if (text.contains('429')) return '请求过于频繁，请稍后再试。';
    final short = text.length > 180 ? '${text.substring(0, 180)}…' : text;
    return 'AI 请求失败：$short';
  }

  String _vendorName() =>
      platformSpec(aiModelById(_model)?.platform ?? AiPlatform.deepseek).label;

  Future<void> _applyModel(String model) async {
    final spec = aiModelById(model);
    final key = spec == null ? null : _settings?.keyFor(spec.platform);
    if (spec == null || key == null || model == _model) return;
    setState(() => _model = model);
    _session?.useModel(model, apiKey: key);
    await ref.read(aiSettingsProvider.notifier).setModel(model);
  }

  Future<void> _applyReasoning(AiReasoningEffort effort) async {
    if (effort == _reasoning) return;
    setState(() => _reasoning = effort);
    _session?.useReasoning(effort);
    await ref.read(aiSettingsProvider.notifier).setReasoning(effort);
  }

  Future<void> _openModelSheet() async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => _ChatOptionsSheet<String>(
        title: '模型',
        selected: _model,
        options: [
          for (final model
              in _settings?.availableModels ?? const <AiModelSpec>[])
            (
              value: model.id,
              label: model.id,
              leading: AiPlatformLogo(model.platform, size: 21),
            ),
        ],
      ),
    );
    if (picked == null || !mounted) return;
    await _applyModel(picked);
  }

  Future<void> _openReasoningSheet() async {
    final picked = await showModalBottomSheet<AiReasoningEffort>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => _ChatOptionsSheet<AiReasoningEffort>(
        title: '思考强度',
        selected: _reasoning,
        options: [
          for (final effort in AiReasoningEffort.values)
            (value: effort, label: effort.label, leading: null),
        ],
      ),
    );
    if (picked == null || !mounted) return;
    await _applyReasoning(picked);
  }

  Future<List<FilePart>> _pickImages() async {
    if (!modelAcceptsImages(_model)) {
      showAppToast(context, message: '$_model 不能看图，请换一个带视觉的模型');
      return const [];
    }
    return pickChatImages(context);
  }

  String _titleFrom(UseChatController chat) {
    for (final message in chat.messages) {
      if (message.role != AiRole.user) continue;
      final text = message.text.trim().replaceAll(RegExp(r'\s+'), ' ');
      if (text.isNotEmpty) return text;
      if (message.parts.whereType<FilePart>().isNotEmpty) return '图片';
    }
    return '新会话';
  }

  Widget? _headerCenter() {
    final session = _session;
    if (session != null) {
      return ListenableBuilder(
        listenable: session.chat,
        builder: (context, _) {
          final title = _titleFrom(session.chat);
          _headerTitle = title;
          return _ConversationTitle(
            title: title,
            onTap: () => unawaited(_openConversationSheet()),
          );
        },
      );
    }
    if (_settings?.hasKey != true || _threadId == null) return null;
    return _ConversationTitle(
      title: _headerTitle,
      onTap: () => unawaited(_openConversationSheet()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final chatting = _settings?.hasKey == true && _threadId != null;
    final actions = <Widget>[
      AppHeaderAction(
        icon: FLucideIcons.settings2,
        tooltip: 'AI 设置',
        onTap: _openSettings,
      ),
      if (chatting)
        AppHeaderAction(
          icon: FLucideIcons.squarePen,
          tooltip: '新建会话',
          onTap: () => unawaited(_newConversation()),
        ),
    ];
    final Widget body;
    if (_loading) {
      body = const Center(child: CircularProgressIndicator());
    } else if (_error != null) {
      body = _ErrorView(
        message: _friendlyError(_error!),
        onRetry: _retryInitialize,
        onSettings: _openSettings,
      );
    } else if (_session == null) {
      body = _SetupView(onSetup: _openSettings);
    } else {
      body = _ChatBody(
        session: _session!,
        model: _model,
        reasoningLabel: _reasoning.label,
        themed: _themed,
        onPickAttachment: _pickImages,
        onPickModel: () => unawaited(_openModelSheet()),
        onPickReasoning: () => unawaited(_openReasoningSheet()),
      );
    }
    return Scaffold(
      body: AppTopBar(
        title: 'AI 助手',
        center: _headerCenter(),
        actions: actions,
        body: context.colors.hasWallpaper
            ? ColoredBox(
                color: context.colors.canvasBase.withValues(alpha: 0.87),
                child: body,
              )
            : body,
      ),
    );
  }

  Widget _themed(Widget child) {
    final base = Theme.of(context);
    final colors = context.colors;
    final baseAi = colors.isDark
        ? AiThemeExtension.dark()
        : AiThemeExtension.fallback();
    final aiTheme = baseAi.copyWith(
      userBubbleColor: colors.primarySoft,
      userTextColor: colors.ink,
      assistantBubbleColor: colors.surface,
      assistantTextColor: colors.ink,
      chipColor: colors.primarySoft,
      accentColor: colors.action,
      onAccentColor: colors.onAction,
      borderColor: colors.lineSoft,
      errorColor: colors.danger,
      successColor: colors.success,
      warningColor: colors.accent,
      linkColor: colors.action,
      bubbleRadius: context.radii.cardAll,
      bubblePadding: EdgeInsets.symmetric(
        horizontal: 16,
        vertical: context.density.space(13),
      ),
      // 用户气泡下方紧跟分享按钮，整轮间距由对话列表统一控制。
      messageSpacing: 0,
      textStyle: TextStyle(fontSize: 16, height: 1.6, color: colors.ink),
      loaderColor: colors.primary,
      orbColor: colors.primary,
      composerPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
    );
    return Theme(
      data: base.copyWith(
        extensions: [
          ...base.extensions.values.where(
            (extension) => extension is! AiThemeExtension,
          ),
          aiTheme,
        ],
      ),
      child: child,
    );
  }
}

class _ChatBody extends StatelessWidget {
  const _ChatBody({
    required this.session,
    required this.model,
    required this.reasoningLabel,
    required this.themed,
    required this.onPickAttachment,
    required this.onPickModel,
    required this.onPickReasoning,
  });

  final AiChatSession session;
  final String model;
  final String reasoningLabel;
  final Widget Function(Widget child) themed;
  final Future<List<FilePart>> Function() onPickAttachment;
  final VoidCallback onPickModel;
  final VoidCallback onPickReasoning;

  @override
  Widget build(BuildContext context) {
    return themed(
      AiChatPane(
        controller: session.chat,
        hintText: '问问收支，或记一笔…',
        onPickAttachment: onPickAttachment,
        model: model,
        onPickModel: onPickModel,
        reasoningLabel: reasoningLabel,
        onPickReasoning: onPickReasoning,
        turnStartedAt: () => session.turnStartedAt,
        elapsedOverride: session.elapsedOverrideFor,
        empty: _AiWelcome(
          onSelected: (text) => unawaited(session.chat.sendText(text)),
        ),
        banner: ListenableBuilder(
          listenable: session.chat,
          builder: (context, _) {
            final error = session.chat.error;
            if (error == null) return const SizedBox.shrink();
            return Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: AiErrorBanner(
                message: _errorText(error),
                onRetry: () => unawaited(session.chat.regenerate()),
              ),
            );
          },
        ),
      ),
    );
  }

  static String _errorText(Object error) {
    if (error is LlmAuthException) {
      return 'API Key 无效，请到 AI 设置里检查。';
    }
    if (error is LlmRateLimitException) {
      return rateLimitText(error);
    }
    if (error is LlmException && error.statusCode == 402) {
      return '账户余额不足，请先充值。';
    }
    final text = error.toString();
    if (text.contains('401')) return 'API Key 无效，请到 AI 设置里检查。';
    if (text.contains('402')) return '账户余额不足，请先充值。';
    if (text.contains('429')) return '请求过于频繁，请稍后再试。';
    return 'AI 请求失败，请稍后重试。';
  }
}

/// 新会话和配置引导共用的双页账本标记。
class _AssistantHeading extends StatelessWidget {
  const _AssistantHeading(this.title, this.description);

  final String title;
  final String description;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Column(
      children: [
        ExcludeSemantics(
          child: SizedBox(
            width: 88,
            height: 78,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Transform.translate(
                  offset: const Offset(-7, -3),
                  child: Transform.rotate(
                    angle: -0.21,
                    child: Container(
                      width: 49,
                      height: 60,
                      decoration: ShapeDecoration(
                        color: Color.lerp(
                          colors.primarySoft,
                          colors.primary,
                          0.32,
                        ),
                        shape: context.radii.blockShape(),
                      ),
                    ),
                  ),
                ),
                Transform.translate(
                  offset: const Offset(6, 3),
                  child: Transform.rotate(
                    angle: 0.12,
                    child: Container(
                      width: 51,
                      height: 62,
                      decoration: ShapeDecoration(
                        color: colors.surface,
                        shape: context.radii.blockShape(
                          side: BorderSide(color: colors.lineSoft),
                        ),
                        shadows: colors.shadowCard,
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            FLucideIcons.sparkles,
                            size: 24,
                            color: colors.action,
                          ),
                          const SizedBox(height: 8),
                          SizedBox(
                            width: 24,
                            child: Divider(
                              height: 2,
                              thickness: 2,
                              color: colors.line,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 18),
        Text(
          title,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 26,
            height: 1.3,
            letterSpacing: AppText.tracking(26),
            fontWeight: FontWeight.w600,
            color: colors.ink,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          description,
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 14, height: 1.55, color: colors.muted),
        ),
      ],
    );
  }
}

class _SetupView extends StatelessWidget {
  const _SetupView({required this.onSetup});

  final VoidCallback onSetup;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              const _AssistantHeading(
                '先配置 API Key',
                '选择一个平台，连接你的 AI 助手。\n你可以用一句话记账，也可以分析收支。',
              ),
              const SizedBox(height: 28),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 20,
                runSpacing: 12,
                children: [
                  for (final platform in kAiPlatforms)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        AiPlatformLogo(platform.id, size: 18),
                        const SizedBox(width: 6),
                        Text(
                          platform.label,
                          style: TextStyle(
                            fontSize: 14,
                            color: colors.ink,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                ],
              ),
              const SizedBox(height: 32),
              FilledButton(
                onPressed: onSetup,
                style: FilledButton.styleFrom(
                  foregroundColor: colors.onAction,
                  backgroundColor: colors.action,
                  textStyle: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                child: const Text('去配置'),
              ),
              const SizedBox(height: 16),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(FLucideIcons.shieldCheck, size: 16, color: colors.muted),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Key 仅保存在本机。提问和相关账单信息会直接发送至所选平台，记账或删除前会请你确认。',
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.55,
                        color: colors.muted,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ErrorView extends StatelessWidget {
  const _ErrorView({
    required this.message,
    required this.onRetry,
    required this.onSettings,
  });

  final String message;
  final VoidCallback onRetry;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(FLucideIcons.circleAlert, size: 34, color: colors.danger),
            const SizedBox(height: 12),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 14, color: colors.ink, height: 1.5),
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(
                  child: AppButton(
                    variant: AppButtonVariant.outline,
                    onPress: onSettings,
                    child: const Text('打开设置'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: AppButton(onPress: onRetry, child: const Text('重试')),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _AiWelcome extends StatelessWidget {
  const _AiWelcome({required this.onSelected});

  final ValueChanged<String> onSelected;

  static const _suggestions = [
    (FLucideIcons.calendarDays, '这个月花了多少？'),
    (FLucideIcons.chartPie, '本月哪类花得最多？'),
    (FLucideIcons.utensils, '上月餐饮花了多少？'),
    (FLucideIcons.receiptText, '记一笔午饭 28 元'),
  ];

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Align(
      alignment: const Alignment(0, -0.18),
      child: SingleChildScrollView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const _AssistantHeading('问问你的账本', '我会先查账单，记账或删除前请你确认。'),
              SizedBox(height: context.density.space(32)),
              LayoutBuilder(
                builder: (context, constraints) {
                  final width = constraints.maxWidth;
                  final single =
                      (width - 12) / 2 <
                      28 + MediaQuery.textScalerOf(context).scale(14) * 9;
                  return Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    children: [
                      for (final (icon, text) in _suggestions)
                        SizedBox(
                          width: single ? width : (width - 12) / 2,
                          child: _Suggestion(
                            icon: icon,
                            text: text,
                            single: single,
                            onTap: () => onSelected(text),
                          ),
                        ),
                    ],
                  );
                },
              ),
              const SizedBox(height: 18),
              Text(
                'AI 可能出错，请核对金额和分类',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.4,
                  color: colors.muted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Suggestion extends StatelessWidget {
  const _Suggestion({
    required this.icon,
    required this.text,
    required this.single,
    required this.onTap,
  });

  final IconData icon;
  final String text;
  final bool single;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final label = Text(
      text,
      style: TextStyle(
        fontSize: 14,
        height: 1.45,
        color: colors.ink,
        fontWeight: FontWeight.w500,
      ),
    );
    return Semantics(
      button: true,
      child: Material(
        color: colors.surface,
        shape: context.radii.cardShape(
          side: BorderSide(color: colors.lineSoft),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: 14,
              vertical: context.density.space(17),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(icon, size: 19, color: colors.action),
                    const SizedBox(width: 12),
                    if (single) Expanded(child: label) else const Spacer(),
                    Icon(
                      FLucideIcons.arrowUpRight,
                      size: 15,
                      color: colors.inactive,
                    ),
                  ],
                ),
                if (!single) ...[const SizedBox(height: 16), label],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 会话列表底部浮层。
///
/// 只负责展示和回调；删除确认、切换会话、创建会话都由页面状态层处理，
/// 避免浮层关闭后还在操作已经卸载的 context。
class _ConversationSheet extends StatefulWidget {
  const _ConversationSheet({
    required this.threads,
    required this.activeId,
    required this.onSelect,
    required this.onDelete,
    required this.onDeleteMany,
  });

  final List<ChatThread> threads;
  final String? activeId;
  final ValueChanged<ChatThread> onSelect;
  final ValueChanged<ChatThread> onDelete;
  final Future<bool> Function(List<ChatThread> threads) onDeleteMany;

  @override
  State<_ConversationSheet> createState() => _ConversationSheetState();
}

class _ConversationSheetState extends State<_ConversationSheet> {
  late final List<ChatThread> _threads = List.of(widget.threads);
  final _selected = <String>{};
  var _selecting = false;
  var _busy = false;

  bool get _allSelected =>
      _threads.isNotEmpty && _selected.length == _threads.length;

  void _toggle(ChatThread thread) {
    HapticFeedback.selectionClick();
    setState(() {
      if (!_selected.add(thread.id)) _selected.remove(thread.id);
    });
  }

  void _toggleAll() {
    HapticFeedback.selectionClick();
    setState(() {
      if (_allSelected) {
        _selected.clear();
      } else {
        _selected
          ..clear()
          ..addAll(_threads.map((thread) => thread.id));
      }
    });
  }

  Future<void> _deleteSelected() async {
    final chosen = [
      for (final thread in _threads)
        if (_selected.contains(thread.id)) thread,
    ];
    if (chosen.isEmpty || _busy) return;
    setState(() => _busy = true);
    final deleted = await widget.onDeleteMany(chosen);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (!deleted) return;
      final ids = chosen.map((thread) => thread.id).toSet();
      _threads.removeWhere((thread) => ids.contains(thread.id));
      _selected.clear();
      if (_threads.isEmpty) _selecting = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return SafeArea(
      top: false,
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.62,
        child: Material(
          color: colors.surface,
          borderRadius: context.radii.sheetTop,
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              const SizedBox(height: 8),
              Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: colors.line,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
                child: _selecting
                    ? Row(
                        children: [
                          _SheetTextButton(
                            label: _allSelected ? '取消全选' : '全选',
                            onTap: _busy ? null : _toggleAll,
                          ),
                          Expanded(
                            child: Text(
                              '已选择 ${_selected.length}',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                                color: colors.ink,
                              ),
                            ),
                          ),
                          _SheetTextButton(
                            label: '取消',
                            onTap: _busy
                                ? null
                                : () => setState(() {
                                    _selecting = false;
                                    _selected.clear();
                                  }),
                          ),
                        ],
                      )
                    : Row(
                        children: [
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              '会话',
                              style: TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w600,
                                color: colors.ink,
                              ),
                            ),
                          ),
                          if (_threads.isNotEmpty)
                            _SheetTextButton(
                              label: '选择',
                              onTap: () => setState(() => _selecting = true),
                            ),
                        ],
                      ),
              ),
              Divider(height: 1, thickness: 1, color: colors.lineSoft),
              Expanded(
                child: _threads.isEmpty
                    ? Center(
                        child: Text(
                          '还没有会话',
                          style: TextStyle(color: colors.muted),
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        itemCount: _threads.length,
                        separatorBuilder: (context, index) =>
                            const SizedBox(height: 4),
                        itemBuilder: (context, index) {
                          final thread = _threads[index];
                          final active = thread.id == widget.activeId;
                          final selected = _selected.contains(thread.id);
                          final highlighted = _selecting ? selected : active;
                          return InkWell(
                            borderRadius: context.radii.blockAll,
                            onTap: () {
                              if (_selecting) {
                                _toggle(thread);
                              } else {
                                widget.onSelect(thread);
                              }
                            },
                            onLongPress: _selecting
                                ? null
                                : () {
                                    HapticFeedback.selectionClick();
                                    setState(() {
                                      _selecting = true;
                                      _selected.add(thread.id);
                                    });
                                  },
                            child: Ink(
                              decoration: BoxDecoration(
                                color: highlighted ? colors.primarySoft : null,
                                borderRadius: context.radii.blockAll,
                              ),
                              padding: EdgeInsets.fromLTRB(
                                12,
                                context.density.space(12),
                                4,
                                context.density.space(12),
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    _selecting
                                        ? (selected
                                              ? FLucideIcons.squareCheck
                                              : FLucideIcons.square)
                                        : FLucideIcons.messageSquare,
                                    size: 20,
                                    color: highlighted
                                        ? colors.action
                                        : colors.muted,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          thread.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 15,
                                            fontWeight: active
                                                ? FontWeight.w600
                                                : FontWeight.w500,
                                            color: colors.ink,
                                          ),
                                        ),
                                        if (thread.updatedAt != null) ...[
                                          const SizedBox(height: 3),
                                          Text(
                                            _threadTime(thread.updatedAt!),
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: colors.muted,
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                  if (!_selecting && active)
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                      ),
                                      child: Icon(
                                        FLucideIcons.check,
                                        size: 17,
                                        color: colors.action,
                                      ),
                                    ),
                                  if (!_selecting)
                                    IconButton(
                                      onPressed: () => widget.onDelete(thread),
                                      tooltip: '删除会话',
                                      visualDensity: VisualDensity.compact,
                                      icon: Icon(
                                        FLucideIcons.trash2,
                                        size: 18,
                                        color: colors.inactive,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
              ),
              if (_selecting)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                  child: SizedBox(
                    width: double.infinity,
                    height: 44,
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: colors.danger,
                        disabledBackgroundColor: colors.line,
                        foregroundColor: colors.onAction,
                        shape: context.radii.blockShape(),
                      ),
                      onPressed: _selected.isEmpty || _busy
                          ? null
                          : () => unawaited(_deleteSelected()),
                      child: Text(
                        _selected.isEmpty ? '删除' : '删除 ${_selected.length}',
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SheetTextButton extends StatelessWidget {
  const _SheetTextButton({required this.label, required this.onTap});

  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 15.5,
            fontWeight: FontWeight.w600,
            color: onTap == null ? colors.inactive : colors.action,
          ),
        ),
      ),
    );
  }
}

class _ConversationTitle extends StatelessWidget {
  const _ConversationTitle({required this.title, required this.onTap});

  final String title;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Tooltip(
      message: '切换会话',
      child: InkWell(
        onTap: onTap,
        borderRadius: context.radii.chipAll,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
          child: Row(
            children: [
              Flexible(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                    height: 1.2,
                    color: colors.ink,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Icon(FLucideIcons.chevronDown, size: 16, color: colors.muted),
            ],
          ),
        ),
      ),
    );
  }
}

class _ChatOptionsSheet<T> extends StatelessWidget {
  const _ChatOptionsSheet({
    required this.title,
    required this.selected,
    required this.options,
  });

  final String title;
  final T selected;
  final List<({T value, String label, Widget? leading})> options;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Material(
      color: colors.surface,
      shape: context.radii.sheetTopShape,
      clipBehavior: Clip.antiAlias,
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: colors.line,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w600,
                    color: colors.ink,
                  ),
                ),
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                children: [
                  for (final option in options)
                    ListTile(
                      shape: context.radii.blockShape(),
                      selected: option.value == selected,
                      selectedTileColor: colors.primarySoft,
                      selectedColor: colors.action,
                      leading: option.leading,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                      ),
                      title: Text(
                        option.label,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      trailing: option.value == selected
                          ? Icon(
                              FLucideIcons.check,
                              size: 18,
                              color: colors.action,
                            )
                          : null,
                      onTap: () => Navigator.pop(context, option.value),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 限流错误的展示文案：带上服务端返回的具体原因，用户才能分清
/// 「并发超限，稍后再试」和「套餐额度已用完，几点重置」。
String rateLimitText(LlmRateLimitException error) {
  final detail = _serverMessage(error.body);
  if (detail == null) return '请求过于频繁，请稍后再试。';
  return '请求过于频繁：$detail';
}

/// body 是 provider 拼的「平台: 原始 JSON」，尽量取出里面的 error.message。
String? _serverMessage(String body) {
  final colon = body.indexOf(':');
  final raw = colon >= 0 ? body.substring(colon + 1).trim() : body;
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return null;
    final error = decoded['error'];
    if (error is! Map) return null;
    final message = error['message'];
    if (message is! String) return null;
    final text = message.trim();
    if (text.isEmpty) return null;
    return text.length > 120 ? '${text.substring(0, 120)}…' : text;
  } on Object {
    return null;
  }
}

String _threadTime(DateTime value) {
  final now = DateTime.now();
  final day = dateOnly(value);
  final today = dateOnly(now);
  if (day == today) return '今天 ${formatClock(value)}';
  if (day == today.subtract(const Duration(days: 1))) {
    return '昨天 ${formatClock(value)}';
  }
  if (value.year == now.year) return '${value.month} 月 ${value.day} 日';
  return '${value.year} 年 ${value.month} 月 ${value.day} 日';
}
