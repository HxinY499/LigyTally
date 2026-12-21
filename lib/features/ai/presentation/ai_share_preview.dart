import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_ai_elements/flutter_ai_elements.dart';
import 'package:forui/forui.dart';

import '../../../core/branding/app_brand.dart';
import '../../../core/theme/app_motion.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/app_widgets.dart';
import '../application/ai_message_share.dart';
import '../application/ai_turn_format.dart';
import '../data/ai_share_export.dart';
import 'ai_answer_blocks.dart';
import 'ai_receipt.dart';
import 'ai_share_cards.dart';
import 'zhima.dart';

enum _Action { save, share, copy }

class AiSharePreview extends StatefulWidget {
  const AiSharePreview({
    super.key,
    required this.messages,
    required this.cards,
  });
  final List<AiShareMessage> messages;
  final AiShareCards cards;

  @override
  State<AiSharePreview> createState() => _AiSharePreviewState();
}

class _AiSharePreviewState extends State<AiSharePreview> {
  final _posterKey = GlobalKey();
  final _broken = <ImageProvider>{};
  bool _started = false;
  bool _imagesReady = false;
  bool _refreshScheduled = false;
  _Action? _busy;
  Timer? _timeout;
  bool _slow = false;

  late final _requiredCards = {
    for (final message in widget.messages)
      for (final (index, block) in splitAnswerBlocks(
        message.answer ?? '',
      ).indexed)
        if (block is! AiAnswerTextBlock) cardKey(message.id, index, block),
  };

  bool get _ready =>
      _imagesReady && _requiredCards.every(widget.cards.containsKey);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _timeout = Timer(const Duration(seconds: 12), () {
      if (mounted && !_ready) setState(() => _slow = true);
    });
    unawaited(_prepareImages());
  }

  Future<void> _prepareImages() async {
    final images = <ImageProvider>{
      for (final message in widget.messages)
        if (message.user case final user?)
          for (final bytes in messageImageBytes(user)) MemoryImage(bytes)
        else
          AssetImage(_avatar(message).asset),
    };
    for (final image in images) {
      if (!mounted) return;
      await precacheImage(
        image,
        context,
        onError: (error, stack) => _broken.add(image),
      );
    }
    if (mounted) setState(() => _imagesReady = true);
  }

  // 卡片在 build 里交付数据。下一帧替换为静态卡片后才允许导出。
  void _cardReady() {
    if (_refreshScheduled) return;
    _refreshScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _refreshScheduled = false;
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timeout?.cancel();
    super.dispose();
  }

  Future<void> _run(_Action action) async {
    if (_busy != null || !_ready) return;
    setState(() => _busy = action);
    try {
      if (action == _Action.copy) {
        final text = shareTranscriptText(widget.messages, widget.cards);
        await Clipboard.setData(ClipboardData(text: text));
        if (mounted) showAppToast(context, message: '已复制');
        return;
      }
      // 直接导出预览页上的整张图，滚动条、页头和操作区都在边界外。
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      final boundary =
          _posterKey.currentContext!.findRenderObject()!
              as RenderRepaintBoundary;
      final ratio = math.min(3.0, 8192 / boundary.size.longestSide);
      if (ratio < 0.75) {
        showAppToast(context, message: '长图过长，请返回减少所选消息');
        return;
      }
      final image = await boundary.toImage(pixelRatio: ratio);
      final ByteData? data;
      try {
        data = await image.toByteData(format: ui.ImageByteFormat.png);
      } finally {
        image.dispose();
      }
      if (!mounted) return;
      if (data == null) throw StateError('PNG 编码失败');
      final bytes = Uint8List.sublistView(data);
      if (action == _Action.save) {
        final saved = await saveChatImage(bytes);
        if (mounted && saved) showAppToast(context, message: '图片已保存');
      } else {
        final size = MediaQuery.sizeOf(context);
        await shareChatImage(
          bytes,
          Rect.fromCenter(
            center: Offset(size.width / 2, size.height / 2),
            width: 2,
            height: 2,
          ),
        );
      }
    } on Object {
      if (!mounted) return;
      showAppToast(
        context,
        message: switch (action) {
          _Action.copy => '复制失败',
          _Action.share => '分享图片失败',
          _Action.save => '保存图片失败',
        },
        level: AppToastLevel.error,
      );
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final theme = Theme.of(context);
    final ready = _ready;
    final canCopy = widget.messages.any(
      (item) => item.user == null || userShareText(item.user!) != null,
    );
    return Scaffold(
      body: AppTopBar(
        title: '分享预览',
        backgroundColor: colors.canvasBase,
        body: Stack(
          fit: StackFit.expand,
          children: [
            SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Center(
                child: Container(
                  constraints: const BoxConstraints(maxWidth: 460),
                  decoration: BoxDecoration(
                    border: Border.all(color: colors.line),
                    borderRadius: context.radii.cardAll,
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: IgnorePointer(
                    child: Theme(
                      data: theme.copyWith(
                        extensions: [
                          ...theme.extensions.values.where(
                            (value) => value is! AppMotion,
                          ),
                          const AppMotion(scale: 0),
                        ],
                      ),
                      child: RepaintBoundary(
                        key: _posterKey,
                        child: AiSharePoster(
                          messages: widget.messages,
                          cards: widget.cards,
                          broken: _broken,
                          onCardReady: _cardReady,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (!ready)
              ColoredBox(
                color: colors.canvasBase,
                child: Center(
                  child: _slow
                      ? const Text('加载时间较长，请稍后重试')
                      : const CircularProgressIndicator(),
                ),
              ),
          ],
        ),
        bottom: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
            child: Row(
              children: [
                _action(_Action.save, FLucideIcons.download, '保存图片', ready),
                _action(
                  _Action.copy,
                  FLucideIcons.copy,
                  '复制文本',
                  ready && canCopy,
                ),
                _action(_Action.share, FLucideIcons.share, '分享图片', ready),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _action(_Action action, IconData icon, String label, bool enabled) {
    final colors = context.colors;
    final primary = action == _Action.share;
    final fg = !enabled
        ? colors.inactive
        : primary
        ? colors.onAction
        : colors.ink;
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: Material(
          color: primary && enabled ? colors.action : colors.surface,
          borderRadius: context.radii.blockAll,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: enabled && _busy == null ? () => _run(action) : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_busy == action)
                    SizedBox.square(
                      dimension: 19,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: fg,
                      ),
                    )
                  else
                    Icon(icon, size: 19, color: fg),
                  const SizedBox(height: 4),
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: fg,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

ZhimaAvatar _avatar(AiShareMessage item) =>
    item.saved ? ZhimaAvatar.saved : ZhimaAvatar.listening;

class AiSharePoster extends StatelessWidget {
  const AiSharePoster({
    super.key,
    required this.messages,
    required this.cards,
    required this.broken,
    required this.onCardReady,
  });
  final List<AiShareMessage> messages;
  final AiShareCards cards;
  final Set<ImageProvider> broken;
  final VoidCallback onCardReady;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final ai = AiThemeExtension.of(context);
    return ColoredBox(
      color: colors.canvasBase,
      child: DefaultTextStyle.merge(
        style: ai.textStyle.copyWith(color: ai.assistantTextColor),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (index, item) in messages.indexed) ...[
                if (index > 0) const SizedBox(height: 22),
                if (item.user case final user?) ...[
                  Text(
                    '我',
                    textAlign: TextAlign.end,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: colors.ink,
                    ),
                  ),
                  const SizedBox(height: 7),
                  for (final bytes in messageImageBytes(user))
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: ClipRRect(
                        borderRadius: context.radii.blockAll,
                        child: broken.contains(MemoryImage(bytes))
                            ? const Text('图片无法显示')
                            : Image.memory(
                                bytes,
                                fit: BoxFit.fitWidth,
                                errorBuilder: (_, _, _) => const Text('图片无法显示'),
                              ),
                      ),
                    ),
                  if (userShareText(user) case final text?)
                    AiMessageBubble(
                      message: AiMessage.text(
                        id: item.id,
                        role: AiRole.user,
                        text: text,
                      ),
                    ),
                ] else ...[
                  Row(
                    children: [
                      if (!broken.contains(
                        AssetImage(_avatar(item).asset),
                      )) ...[
                        ZhimaEntryIcon(size: 24, avatar: _avatar(item)),
                        const SizedBox(width: 7),
                      ],
                      Text(
                        kAiAssistantName,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: colors.ink,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  for (final receipt in item.receipts)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: AiReceiptCard(receipt: receipt),
                    ),
                  if (item.answer case final answer?)
                    AiAnswerBlocks(
                      text: answer,
                      messageId: item.id,
                      cards: cards,
                      onCardReady: onCardReady,
                    ),
                ],
              ],
              const SizedBox(height: 22),
              Divider(height: 1, color: colors.lineSoft),
              const SizedBox(height: 10),
              Text(
                kAppDisplayName,
                textAlign: TextAlign.end,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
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
