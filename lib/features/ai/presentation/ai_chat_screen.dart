import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_ai_elements/flutter_ai_elements.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';

import '../../../core/branding/app_brand.dart';
import '../../../core/database/app_database.dart';
import '../../../core/theme/app_density.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/app_widgets.dart';
import '../../ledger/application/providers.dart';
import '../application/ai_approval.dart';
import '../application/ai_chat_session.dart';
import '../application/ai_entry.dart';
import '../application/ai_insights.dart';
import '../application/ai_settings.dart';
import '../application/ai_context.dart';
import 'ai_history_sheet.dart';
import 'ai_bill_confirm_dialog.dart';
import 'ai_category_confirm_content.dart';
import 'ai_chat_images.dart';
import 'ai_chat_pane.dart';
import 'ai_options_sheet.dart';
import 'ai_platform_logo.dart';
import 'ai_reasoning_slider.dart';
import 'ai_settings_screen.dart';
import 'zhima.dart';

/// 编辑器和分类面板在独立路由上，通过同一 ProviderScope 找到主页。
final aiTabNavigationProvider = Provider((ref) => AiTabNavigation());

class AiTabNavigation {
  ValueChanged<AiEntry>? open;

  Future<void> show(BuildContext context, AiEntry entry) async {
    final select = open;
    if (select != null) {
      select(entry);
      return;
    }
    // 独立挂载的页面没有底栏。
    await Navigator.of(
      context,
    ).push<void>(MaterialPageRoute(builder: (_) => AiChatScreen(entry: entry)));
  }
}

/// AI 助手的唯一页面。
///
/// 气泡和 Markdown 来自 flutter_ai_elements。
/// [AiChatPane] 中的记录贴着输入框，页头只按会话状态折叠。
class AiChatScreen extends ConsumerStatefulWidget {
  const AiChatScreen({
    super.key,
    this.entry,
    this.active = true,
    this.onSelectingChanged,
  });

  final AiEntry? entry;
  final bool active;
  final ValueChanged<bool>? onSelectingChanged;

  @override
  ConsumerState<AiChatScreen> createState() => _AiChatScreenState();
}

class _AiChatScreenState extends ConsumerState<AiChatScreen> {
  final ToolApprovalCoordinator _approval = ToolApprovalCoordinator();
  AiChatSession? _session;
  AiSettings? _settings;
  bool _empty = true;
  final Set<String> _topics = {};
  int? _before;
  Future<void>? _paging;
  final List<AiMessage> _older = [];

  bool _loading = true;
  Object? _error;
  int _generation = 0;
  String _model = kDeepSeekDefaultModel;
  AiReasoningEffort _reasoning = AiReasoningEffort.fallback;
  late AiEntry? _entry = widget.entry;
  bool _firstOpen = true;
  bool _selecting = false;
  final _paneKey = GlobalKey<AiChatPaneState>();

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
    _paging = null;
    final session = _session;
    if (session != null) {
      if (session.chat.status.isBusy) session.chat.stop();
      session.chat.removeListener(_onChat);
      session.dispose();
      _session = null;
    }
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
      final AiSettings settings =
          ref.read(aiSettingsProvider).valueOrNull ??
          await ref.read(aiSettingsProvider.future);
      if (!mounted || generation != _generation) return;
      final firstOpen = _firstOpen;
      _firstOpen = false;
      if (!settings.hasKey) {
        setState(() {
          _settings = settings;
          _model = settings.model;
          _reasoning = settings.reasoning;
          _empty = true;
          _loading = false;
        });
        return;
      }

      final timeline = ref.read(aiContextProvider);
      final page = await timeline.page();
      final initial = AiConversation(id: 'zhima', messages: page.messages);
      if (!mounted || generation != _generation) return;
      final session = await AiChatSession.create(
        database: ref.read(databaseProvider),
        ledgerService: ref.read(ledgerServiceProvider),
        settings: settings,
        initial: initial,
        approval: _approval,
        contextService: timeline,
      );
      if (!mounted || generation != _generation) {
        session.dispose();
        return;
      }
      _session = session;
      _empty = initial.messages.isEmpty;
      _older.clear();
      _topics
        ..clear()
        ..addAll(page.topics);
      _before = page.hasMore ? page.turns.first.seq : null;
      session.chat.addListener(_onChat);
      session.onSaveError = () {
        if (mounted) {
          showAppToast(
            context,
            message: '聊天记录保存失败，请检查可用空间',
            level: AppToastLevel.error,
          );
        }
      };
      final entry = _entry;
      final automaticImage =
          entry != null &&
          entry.images.isNotEmpty &&
          settings.autoRecognizeShares &&
          modelAcceptsImages(settings.model);
      if (firstOpen &&
          widget.active &&
          entry != null &&
          (entry.analyzeNow || automaticImage) &&
          ModalRoute.of(context)?.isCurrent == true) {
        // 只在点击「芝麻解读」或已选择自动识别时触发。返回设置和重试初始化不重发。
        _entry = null;
        unawaited(entry.send(session.chat));
      }
      setState(() {
        _settings = settings;
        _model = settings.model;
        _reasoning = settings.reasoning;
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

  void _onChat() {
    final chat = _session?.chat;
    if (!mounted || chat == null) return;
    if (chat.status.isBusy) _entry = null;
    if (_empty != chat.messages.isEmpty) {
      setState(() => _empty = chat.messages.isEmpty);
    }
  }

  Future<void> _loadEarlier() {
    final session = _session;
    final before = _before;
    if (session == null || before == null) return Future.value();
    // 快速来回滑动、加载指示器被回收重建时共享同一次读取。
    return _paging ??= _readPage(session, before).whenComplete(() {
      if (session == _session) _paging = null;
    });
  }

  Future<void> _readPage(AiChatSession session, int before) async {
    final page = await session.timeline.page(before: before);
    if (!mounted || _session != session || _before != before) return;
    setState(() {
      _older.insertAll(0, page.messages);
      _topics.addAll(page.topics);
      _before = page.hasMore ? page.turns.first.seq : null;
    });
  }

  Future<void> _newTopic() async {
    final session = _session;
    if (session == null || session.chat.status.isBusy) return;
    final user = session.chat.messages
        .where((m) => m.role == AiRole.user)
        .lastOrNull;
    if (user == null || _topics.contains(user.id)) return;
    try {
      await session.timeline.newTopic();
      if (!mounted || _session != session) return;
      setState(() {
        _topics.add(user.id);
        session.contextTurns = null;
        // 切换话题后不保留上一轮的重试入口。
        if (session.chat.error != null) {
          session.chat.load(session.chat.conversation);
        }
      });
    } on Object {
      if (mounted) showAppToast(context, message: '开启新话题失败');
    }
  }

  Future<void> _history() async {
    final session = _session;
    if (session == null) return;
    final result = await showModalBottomSheet<Object>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) =>
          AiHistorySheet(timeline: session.timeline, chat: session.chat),
    );
    if (!mounted || _session != session) return;
    if (result is int) {
      await _jumpToTurn(result);
      return;
    }
    if (result != true) return;
    final page = await session.timeline.page();
    if (!mounted || _session != session || session.chat.status.isBusy) return;
    setState(() {
      _older.clear();
      _topics
        ..clear()
        ..addAll(page.topics);
      _before = page.hasMore ? page.turns.first.seq : null;
      _empty = page.turns.isEmpty;
      session.contextTurns = null;
      session.chat.load(AiConversation(id: 'zhima', messages: page.messages));
    });
  }

  Future<void> _jumpToTurn(int seq) async {
    final session = _session;
    if (session == null) return;
    final turn = await session.timeline.turn(seq);
    if (!mounted || _session != session || turn == null) return;
    await _ensureSeqLoaded(seq);
    if (!mounted || _session != session) return;
    await WidgetsBinding.instance.endOfFrame;
    await _paneKey.currentState?.revealMessage(turn.messages.first.id);
  }

  Future<void> _ensureSeqLoaded(int seq) async {
    while (mounted && _before != null && seq < _before!) {
      final before = _before;
      await _loadEarlier();
      if (_before == before) break;
    }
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

  void _syncReasoning(AiSettings? settings) {
    if (settings == null || !mounted || _loading) return;
    if (settings.reasoning == _reasoning && identical(_settings, settings)) {
      return;
    }
    if (settings.reasoning != _reasoning) {
      _session?.useReasoning(settings.reasoning);
    }
    setState(() {
      _settings = settings;
      _reasoning = settings.reasoning;
    });
  }

  Future<void> _applyReasoning(AiReasoningEffort effort) async {
    if (effort != _reasoning) {
      setState(() => _reasoning = effort);
      _session?.useReasoning(effort);
    }
    await ref.read(aiSettingsProvider.notifier).setReasoning(effort);
  }

  Future<void> _openModelSheet() async {
    final picked = await showAiModelSheet(
      context,
      selected: _model,
      models: _settings?.availableModels ?? const [],
    );
    if (picked == null || !mounted) return;
    await _applyModel(picked);
  }

  Future<void> _openReasoningSheet() async {
    final picked = await showAiReasoningSheet(
      context,
      value: _reasoning,
      alwaysOn: aiModelById(_model)?.thinkingAlwaysOn ?? false,
      onSelect: (effort) => unawaited(_applyReasoning(effort)),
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

  @override
  Widget build(BuildContext context) {
    ref.listen(aiSettingsProvider, (previous, next) {
      _syncReasoning(next.valueOrNull);
    });
    // 冷启动恢复历史时直接显示紧凑态，避免先闪一下空会话的大标题。
    if (_loading && _settings == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final actions = <Widget>[
      AppHeaderAction(
        icon: FLucideIcons.settings2,
        tooltip: 'AI 设置',
        onTap: _openSettings,
      ),
      if (_settings?.hasKey == true) ...[
        AppHeaderAction(
          icon: FLucideIcons.search,
          tooltip: '聊天记录',
          onTap: _loading ? null : _history,
        ),
        if (!_empty && _session != null)
          ListenableBuilder(
            listenable: _session!.chat,
            builder: (context, _) => AppHeaderAction(
              icon: FLucideIcons.messageSquarePlus,
              tooltip: '开启新话题',
              onTap: _session!.chat.status.isBusy ? null : _newTopic,
            ),
          ),
      ],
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
        paneKey: _paneKey,
        session: _session!,
        older: _older,
        topics: _topics,
        loadEarlier: _before == null ? null : _loadEarlier,
        onSelectingChanged: (selecting) {
          setState(() => _selecting = selecting);
          widget.onSelectingChanged?.call(selecting);
        },
        entry: _entry,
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
        title: kAiAssistantName,
        showHeader: !_selecting,
        expanded: _empty,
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
      // 整轮间距由对话列表统一控制。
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
    required this.paneKey,
    required this.session,
    required this.older,
    required this.topics,
    required this.loadEarlier,
    required this.onSelectingChanged,
    required this.entry,
    required this.model,
    required this.reasoningLabel,
    required this.themed,
    required this.onPickAttachment,
    required this.onPickModel,
    required this.onPickReasoning,
  });

  final GlobalKey<AiChatPaneState> paneKey;
  final AiChatSession session;
  final List<AiMessage> older;
  final Set<String> topics;
  final Future<void> Function()? loadEarlier;
  final ValueChanged<bool> onSelectingChanged;
  final AiEntry? entry;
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
        key: paneKey,
        controller: session.chat,
        older: older,
        topics: topics,
        loadEarlier: loadEarlier,
        onTyping: session.typing,
        contextTurns: () => session.contextTurns,
        questions: session.questions,
        onSelectingChanged: onSelectingChanged,
        entry: entry,
        hintText: '问问收支，或记一笔…',
        onPickAttachment: onPickAttachment,
        model: model,
        onPickModel: onPickModel,
        reasoningLabel: reasoningLabel,
        onPickReasoning: onPickReasoning,
        turnStartedAt: () => session.turnStartedAt,
        elapsedOverride: session.elapsedOverrideFor,
        empty: _NewConversation(
          database: session.tools.database,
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
              const ZhimaHeading.setup(),
              const SizedBox(height: 10),
              Text(
                '告诉我今天花了多少钱，或发一张账单截图。\n我会先和你核对，再记到账本里。',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14,
                  height: 1.6,
                  color: colors.muted,
                ),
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
              AppButton(onPress: onSetup, child: const Text('配置 AI 服务')),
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
                    variant: AppButtonVariant.secondary,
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

class _NewConversation extends StatefulWidget {
  const _NewConversation({required this.database, required this.onSelected});

  final AppDatabase database;
  final ValueChanged<String> onSelected;

  @override
  State<_NewConversation> createState() => _NewConversationState();
}

class _NewConversationState extends State<_NewConversation> {
  late DateTime _now;
  late Stream<List<String>> _questions;
  late final AppLifecycleListener _lifecycle;
  Timer? _nextHour;

  @override
  void initState() {
    super.initState();
    _now = DateTime.now();
    _questions = watchRecentQuestions(widget.database, _now);
    _lifecycle = AppLifecycleListener(onResume: _refreshTime);
    _scheduleRefresh();
  }

  void _scheduleRefresh() {
    _nextHour?.cancel();
    final next = DateTime(_now.year, _now.month, _now.day, _now.hour + 1);
    _nextHour = Timer(next.difference(_now), _refreshTime);
  }

  void _refreshTime() {
    final now = DateTime.now();
    if (!DateUtils.isSameDay(now, _now)) {
      _questions = watchRecentQuestions(widget.database, now);
    }
    setState(() => _now = now);
    _scheduleRefresh();
  }

  @override
  void dispose() {
    _nextHour?.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<String>>(
      stream: _questions,
      // 问题贴着输入框，芝麻只占上方余下的空间。键盘打开时优先保留问题。
      builder: (context, snapshot) => CustomScrollView(
        primary: false,
        reverse: true,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 16, 4),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final text in snapshot.data ?? const <String>[])
                    Semantics(
                      button: true,
                      child: InkWell(
                        onTap: () => widget.onSelected(text),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 11),
                          child: Text(
                            text,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14,
                              color: context.colors.muted,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          SliverLayoutBuilder(
            builder: (context, constraints) {
              final room =
                  constraints.viewportMainAxisExtent -
                  constraints.precedingScrollExtent;
              if (room < 164) return const SliverToBoxAdapter();
              return SliverFillRemaining(
                hasScrollBody: false,
                child: Center(child: ZhimaHeading.forHour(_now.hour)),
              );
            },
          ),
        ],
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
