import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_ai_elements/flutter_ai_elements.dart';
import 'package:forui/forui.dart';

import '../../../core/theme/app_motion.dart';
import '../../../core/theme/app_theme.dart';
import '../application/ai_message_share.dart';
import '../application/ai_entry.dart';
import '../application/ai_context_usage.dart';
import '../application/ai_platform.dart';
import '../application/ai_turn_format.dart';
import 'ai_arrival.dart';
import 'ai_chat_scroll.dart';
import 'ai_composer_bar.dart';
import 'ai_context_usage_button.dart';
import 'ai_message_share.dart';
import 'ai_turn_body.dart';
import 'ai_user_message.dart';

const _zh = AiLocalizations(
  send: '发送',
  stop: '停止',
  retry: '重试',
  dismiss: '关闭',
  thinking: '正在思考',
  reasoning: '思考',
  you: '你',
  assistant: '助手',
  toolArguments: '参数',
  toolResult: '结果',
  toolError: '错误',
  scrollToLatest: '回到最新',
  attach: '上传图片',
  removeAttachment: '移除图片',
);

/// 聊天记录 + 输入框。
///
/// 列表反向排：偏移 0 就是最新一条，贴在输入框上方。
/// 键盘把视口压矮时，最新内容仍留在输入框之上，不会整段被顶到标题后面。
///
/// 不用 [AiChat] 的自动滚动。那套把刚发出的问题钉在视口顶部，
/// 并在下面垫一块空白；手机上键盘开着时，输入框上方看到的就是这块空白。
class AiChatPane extends StatefulWidget {
  const AiChatPane({
    super.key,
    required this.controller,
    this.empty,
    this.entry,
    this.banner,
    this.hintText = '问问账本',
    this.onPickAttachment,
    this.model,
    this.onPickModel,
    this.reasoningLabel,
    this.onPickReasoning,
    this.turnStartedAt,
    this.elapsedOverride,
  });

  final UseChatController controller;
  final Widget? empty;
  final AiEntry? entry;

  /// 放在记录上方、输入框同一列里。错误条走这里，才能用到本页的中文文案。
  final Widget? banner;
  final String hintText;

  /// 非空时输入框左侧出现上传图片按钮。
  final Future<List<FilePart>> Function()? onPickAttachment;

  /// 新会话或展开输入区时显示在附件右侧。
  final String? model;
  final VoidCallback? onPickModel;

  /// 模型右边的思考档位，例如「高」。不传就不显示。
  final String? reasoningLabel;
  final VoidCallback? onPickReasoning;

  /// 当前这一轮的开始时刻。回复还在生成时用来走表。
  final DateTime? Function()? turnStartedAt;

  /// 没写进消息里的用时，例如这一轮失败了。
  final int? Function(String messageId)? elapsedOverride;

  @override
  State<AiChatPane> createState() => _AiChatPaneState();
}

class _AiChatPaneState extends State<AiChatPane> {
  final ScrollController _scroll = AiChatScrollController();
  late int _messageCount;
  String? _sentId;
  Set<String> _seen = {};
  ChatStatus? _status;

  /// 用户往上翻过这段距离后，才给出「回到最新」。
  bool _showJump = false;
  late bool _hasDraft = widget.entry != null;

  @override
  void initState() {
    super.initState();
    _messageCount = widget.controller.messages.length;
    _status = widget.controller.status;
    widget.controller.addListener(_onChat);
  }

  @override
  void didUpdateWidget(AiChatPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller == widget.controller) return;
    oldWidget.controller.removeListener(_onChat);
    widget.controller.addListener(_onChat);
    _messageCount = widget.controller.messages.length;
    _status = widget.controller.status;
    _showJump = false;
    _sentId = null;
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onChat);
    _scroll.dispose();
    super.dispose();
  }

  void _onChat() {
    final status = widget.controller.status;
    final wasBusy = _status?.isBusy ?? false;
    if (wasBusy && !status.isBusy && mounted) _haptic();
    _status = status;

    final messages = widget.controller.messages;
    final sentByUser =
        messages.length > _messageCount &&
        messages[_messageCount].role == AiRole.user;
    final sentId = sentByUser ? messages[_messageCount].id : null;
    _messageCount = messages.length;
    if (sentByUser) {
      _sentId = sentId;
      _seen = {};
      _revealLatest();
    }
  }

  void _haptic() {
    final theme = AiThemeExtension.of(context);
    if (!theme.enableHaptics || kIsWeb) return;
    final platform = defaultTargetPlatform;
    if (platform == TargetPlatform.iOS || platform == TargetPlatform.android) {
      unawaited(HapticFeedback.lightImpact());
    }
  }

  /// 用户在看历史时发出新消息，把视口拉回最新一条。
  /// 已经贴在底部时反向列表自己会把新内容留在输入框上方，不必再滚。
  void _revealLatest() {
    final controller = widget.controller;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || controller != widget.controller || !_scroll.hasClients) {
        return;
      }
      if (_scroll.position.pixels <= 1) return;
      _jumpToLatest();
    });
  }

  bool _onScroll(ScrollNotification notification) {
    if (notification.depth != 0 || notification.metrics.axis != Axis.vertical) {
      return false;
    }
    final show = notification.metrics.pixels > 1;
    if (show != _showJump) setState(() => _showJump = show);
    return false;
  }

  @override
  Widget build(BuildContext context) {
    return AiLocalizationsScope(
      strings: _zh,
      child: Column(
        children: [
          if (widget.banner != null) widget.banner!,
          Expanded(
            child: SafeArea(
              top: false,
              bottom: MediaQuery.viewInsetsOf(context).bottom == 0,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: LayoutBuilder(builder: _pane),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _pane(BuildContext context, BoxConstraints constraints) {
    return Column(
      children: [
        Expanded(
          child: ListenableBuilder(
            listenable: widget.controller,
            builder: (context, _) => _messages(context),
          ),
        ),
        // 把页头、错误条和系统键盘以外的实际空间传给输入区。
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: constraints.maxHeight),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListenableBuilder(
                listenable: widget.controller,
                builder: (context, _) {
                  final usage = latestTurnUsage(widget.controller.messages);
                  if (usage == null) return const SizedBox.shrink();
                  return AiContextUsageButton(
                    usage: usage,
                    contextTokens: aiModelById(
                      widget.model ?? '',
                    )?.contextTokens,
                  );
                },
              ),
              Flexible(
                child: AiComposerBar(
                  controller: widget.controller,
                  entry: widget.entry,
                  onDraftChanged: (value) {
                    if (_hasDraft != value) setState(() => _hasDraft = value);
                  },
                  hintText: widget.hintText,
                  onPickAttachment: widget.onPickAttachment,
                  model: widget.model,
                  onPickModel: widget.onPickModel,
                  reasoningLabel: widget.reasoningLabel,
                  onPickReasoning: widget.onPickReasoning,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _messages(BuildContext context) {
    final empty = widget.empty;
    if (empty == null) return _transcript();
    final welcome =
        widget.controller.messages.isEmpty && !widget.controller.status.isBusy;
    return AnimatedSwitcher(
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : context.motion(const Duration(milliseconds: 120)),
      child: welcome
          ? LayoutBuilder(
              key: const ValueKey('welcome'),
              builder: (context, room) {
                // 普通输入保留欢迎区。外部引用已有提问，或长草稿
                // 挤得放不下两条推荐时，把空间留给编辑器。
                if (_hasDraft &&
                    (widget.entry != null || room.maxHeight < 96)) {
                  return const SizedBox.shrink();
                }
                return empty;
              },
            )
          : _transcript(),
    );
  }

  Widget _transcript() {
    final messages = widget.controller.messages;
    final busy = widget.controller.status.isBusy;
    // Keep one slot per assistant turn, including the submitted placeholder.
    // Tool messages and subsequent assistant chunks belong to that same slot.
    final rows = <({String key, AiMessage? message, String? userId})>[];
    String? userId;
    var hasReply = false;
    for (final message in messages) {
      if (message.role == AiRole.tool) continue;
      if (message.role == AiRole.assistant) {
        if (hasReply) continue;
        hasReply = true;
        rows.add((key: 'reply-$userId', message: message, userId: userId));
      } else {
        if (message.role == AiRole.user) {
          userId = message.id;
          hasReply = false;
        }
        rows.add((
          key: 'message-${message.id}',
          message: message,
          userId: message.id,
        ));
      }
    }
    if (busy && !hasReply) {
      rows.add((key: 'reply-$userId', message: null, userId: userId));
    }
    final list = ListView.builder(
      key: ObjectKey(widget.controller),
      controller: _scroll,
      reverse: true,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      physics: AlwaysScrollableScrollPhysics(
        parent: ScrollConfiguration.of(context).getScrollPhysics(context),
      ),
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 2),
      itemCount: rows.length,
      findChildIndexCallback: (key) {
        final index = rows.indexWhere((row) => ValueKey(row.key) == key);
        return index < 0 ? null : rows.length - 1 - index;
      },
      itemBuilder: (context, index) {
        final row = rows[rows.length - 1 - index];
        final message = row.message;
        final seen = _sentId != null && row.userId == _sentId ? _seen : null;
        if (message == null || message.role == AiRole.assistant) {
          final fixedMs = message == null
              ? null
              : turnTimingMs(message) ??
                    widget.elapsedOverride?.call(message.id);
          final working = busy && index == 0;
          final turn = message == null
              ? <AiMessage>[]
              : messagesInTurn(message, messages);
          final body = AiTurnBody(
            turn: turn,
            results: toolResultsIn(turn),
            working: working,
            fixedMs: fixedMs,
            startedAt: working && fixedMs == null
                ? widget.turnStartedAt?.call()
                : null,
          );
          return AiArrivalScope(
            key: ValueKey(row.key),
            seen: seen,
            child: index == 0 ? AiReplyAnchor(child: body) : body,
          );
        }
        final shareable =
            message.status != AiMessageStatus.streaming &&
            userMessageIsShareable(message);
        return AiArrivalScope(
          key: ValueKey(row.key),
          seen: seen,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              AiArrival(
                id: 'bubble',
                bubble: true,
                child: AiUserMessage(
                  key: ValueKey(message.id),
                  // 本地查询定位和分享来源属于请求元数据，不显示为消息标签。
                  message: message.copyWith(
                    parts: message.parts
                        .where((part) => part is! DataPart)
                        .toList(),
                  ),
                ),
              ),
              if (shareable)
                AiMessageShareButton.user(message: message)
              else
                const SizedBox(height: 12),
            ],
          ),
        );
      },
    );

    return NotificationListener<ScrollNotification>(
      onNotification: _onScroll,
      child: Stack(
        children: [
          // 把堆叠撑满视口。短对话若被收缩到内容高度，反向列表会贴着标题，
          // 而不是贴着输入框。
          const SizedBox.expand(),
          Padding(padding: const EdgeInsets.only(top: 8), child: list),
          if (_showJump && messages.isNotEmpty)
            Positioned(
              left: 0,
              right: 0,
              bottom: 10,
              child: Center(child: _JumpToLatest(onTap: _jumpToLatest)),
            ),
        ],
      ),
    );
  }

  void _jumpToLatest() {
    if (!_scroll.hasClients) return;
    final duration = context.motion(const Duration(milliseconds: 220));
    if (duration == Duration.zero || MediaQuery.disableAnimationsOf(context)) {
      _scroll.jumpTo(0);
      return;
    }
    unawaited(
      _scroll.animateTo(0, duration: duration, curve: Curves.easeOutCubic),
    );
  }
}

class _JumpToLatest extends StatelessWidget {
  const _JumpToLatest({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Tooltip(
      message: '回到最新',
      child: Material(
        color: colors.surface,
        shape: CircleBorder(side: BorderSide(color: colors.line)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: SizedBox.square(
            dimension: 40,
            child: Icon(FLucideIcons.arrowDown, size: 18, color: colors.ink),
          ),
        ),
      ),
    );
  }
}
