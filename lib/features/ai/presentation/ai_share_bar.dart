import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;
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

enum _Format { text, image }

class AiShareBar extends StatefulWidget {
  const AiShareBar({super.key, required this.messages, required this.cards});

  final List<AiShareMessage> messages;
  final AiShareCards cards;

  @override
  State<AiShareBar> createState() => _AiShareBarState();
}

class _AiShareBarState extends State<AiShareBar> {
  _Export? _export;

  @override
  void didUpdateWidget(AiShareBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 改选时移除准备中的任务，避免旧内容加载完后仍弹出系统分享。
    if (_export != null && !listEquals(oldWidget.messages, widget.messages)) {
      _export = null;
    }
  }

  void _start(_Format format) {
    if (_export != null || widget.messages.isEmpty) return;
    // 固定本次分享的消息和卡片，生成期间的对话更新不进入导出。
    setState(() {
      _export = _Export(
        format: format,
        messages: widget.messages,
        cards: Map.of(widget.cards),
        onDone: () => setState(() => _export = null),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final canShareText = widget.messages.any(
      (item) => item.user == null || userShareText(item.user!) != null,
    );
    return Stack(
      children: [
        // 长图需要真实绘制才能截图。让它在不透明工具栏背后排版，不占用聊天高度。
        if (_export != null)
          Positioned.fill(
            child: ExcludeSemantics(child: IgnorePointer(child: _export!)),
          ),
        Material(
          color: colors.surface,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Divider(height: 1, color: colors.lineSoft),
              Row(
                children: [
                  _option(_Format.text, FLucideIcons.type, '文本', canShareText),
                  SizedBox(
                    height: 26,
                    child: VerticalDivider(width: 1, color: colors.line),
                  ),
                  _option(
                    _Format.image,
                    FLucideIcons.image,
                    '图片',
                    widget.messages.isNotEmpty,
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _option(_Format format, IconData icon, String label, bool enabled) {
    final colors = context.colors;
    final active = _export?.format == format;
    final color = enabled && (_export == null || active)
        ? colors.action
        : colors.inactive;
    return Expanded(
      child: InkWell(
        onTap: enabled && _export == null ? () => _start(format) : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (active)
                SizedBox.square(
                  dimension: 22,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: color,
                  ),
                )
              else
                Icon(icon, size: 22, color: color),
              const SizedBox(height: 4),
              Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.3,
                  fontWeight: FontWeight.w500,
                  color: enabled ? colors.ink : colors.inactive,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Export extends StatefulWidget {
  const _Export({
    required this.format,
    required this.messages,
    required this.cards,
    required this.onDone,
  });
  final _Format format;
  final List<AiShareMessage> messages;
  final AiShareCards cards;
  final VoidCallback onDone;

  @override
  State<_Export> createState() => _ExportState();
}

class _ExportState extends State<_Export> {
  final _posterKey = GlobalKey();
  final _broken = <ImageProvider>{};
  final _cardsReady = Completer<void>();
  bool _started = false;

  late final _requiredCards = {
    for (final message in widget.messages)
      for (final (index, block) in splitAnswerBlocks(
        message.answer ?? '',
      ).indexed)
        if (block is! AiAnswerTextBlock) cardKey(message.id, index, block),
  };

  bool get _image => widget.format == _Format.image;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _cardReady();
    unawaited(_run());
  }

  void _cardReady() {
    if (!_cardsReady.isCompleted &&
        _requiredCards.every(widget.cards.containsKey)) {
      _cardsReady.complete();
    }
  }

  @override
  void dispose() {
    if (!_cardsReady.isCompleted) _cardsReady.complete();
    super.dispose();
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
  }

  Future<void> _run() async {
    try {
      await Future.wait([
        _cardsReady.future,
        if (_image) _prepareImages(),
      ]).timeout(const Duration(seconds: 12));
      if (!mounted) return;
      final box = context.findRenderObject()! as RenderBox;
      final origin = box.localToGlobal(Offset.zero) & box.size;
      if (!_image) {
        await shareChatText(
          shareTranscriptText(widget.messages, widget.cards),
          origin,
        );
        return;
      }
      // 把刚查到的账单、图表换为静态卡片，再截取整张长图。
      setState(() {});
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      final boundary =
          _posterKey.currentContext!.findRenderObject()!
              as RenderRepaintBoundary;
      final ratio = math.min(3.0, 8192 / boundary.size.longestSide);
      if (ratio < 0.75) {
        showAppToast(context, message: '长图过长，请减少所选消息');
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
      await shareChatImage(bytes, origin);
    } on TimeoutException {
      if (mounted) showAppToast(context, message: '加载时间较长，请稍后重试');
    } on Object {
      if (!mounted) return;
      showAppToast(
        context,
        message: _image ? '分享图片失败' : '分享文本失败',
        level: AppToastLevel.error,
      );
    } finally {
      if (mounted) widget.onDone();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_image && _cardsReady.isCompleted) return const SizedBox.expand();
    final theme = Theme.of(context);
    return SingleChildScrollView(
      primary: false,
      physics: const NeverScrollableScrollPhysics(),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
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
                  if (item.answer case final answer?)
                    AiAnswerBlocks(
                      text: answer,
                      messageId: item.id,
                      cards: cards,
                      onCardReady: onCardReady,
                    ),
                  for (final receipt in item.receipts)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: AiReceiptCard(
                        receipt: receipt,
                        interactive: false,
                      ),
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
