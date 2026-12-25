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
                  if (messageImageBytes(user) case final photos
                      when photos.isNotEmpty) ...[
                    AiShareUserPhotos(images: photos, broken: broken),
                    const SizedBox(height: 8),
                  ],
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

/// 分享长图里用户图片的最大宽度，接近聊天里用户气泡的克制比例。
const kShareUserPhotoMaxWidth = 248.0;

/// 分享长图里单张用户图片的最大高度。长图按此高度从顶部裁切。
const kShareUserPhotoMaxHeight = 240.0;

/// 用户图片靠右缩略展示：单张限制宽高，多张排成紧凑格子。
class AiShareUserPhotos extends StatelessWidget {
  const AiShareUserPhotos({
    super.key,
    required this.images,
    required this.broken,
  });

  final List<Uint8List> images;
  final Set<ImageProvider> broken;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerRight,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: kShareUserPhotoMaxWidth),
        child: images.length == 1
            ? _ShareUserPhoto(
                key: const ValueKey('share-user-photo-0'),
                bytes: images.first,
                broken: broken,
              )
            : LayoutBuilder(
                builder: (context, constraints) {
                  const gap = 4.0;
                  final cell = (constraints.maxWidth - gap) / 2;
                  return Wrap(
                    alignment: WrapAlignment.end,
                    spacing: gap,
                    runSpacing: gap,
                    children: [
                      for (var i = 0; i < images.length; i++)
                        SizedBox(
                          width: cell,
                          height: cell,
                          child: _ShareUserPhoto(
                            key: ValueKey('share-user-photo-$i'),
                            bytes: images[i],
                            broken: broken,
                            tile: true,
                          ),
                        ),
                    ],
                  );
                },
              ),
      ),
    );
  }
}

class _ShareUserPhoto extends StatefulWidget {
  const _ShareUserPhoto({
    super.key,
    required this.bytes,
    required this.broken,
    this.tile = false,
  });

  final Uint8List bytes;
  final Set<ImageProvider> broken;
  final bool tile;

  @override
  State<_ShareUserPhoto> createState() => _ShareUserPhotoState();
}

class _ShareUserPhotoState extends State<_ShareUserPhoto> {
  ImageStream? _stream;
  ImageStreamListener? _listener;
  Size? _size;
  var _failed = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolve();
  }

  @override
  void didUpdateWidget(_ShareUserPhoto oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.bytes != widget.bytes || oldWidget.broken != widget.broken) {
      _size = null;
      _failed = false;
      _resolve();
    }
  }

  @override
  void dispose() {
    _stopListening();
    super.dispose();
  }

  void _stopListening() {
    final listener = _listener;
    if (listener != null) _stream?.removeListener(listener);
    _stream = null;
    _listener = null;
  }

  void _resolve() {
    _stopListening();
    if (widget.broken.contains(MemoryImage(widget.bytes))) {
      _failed = true;
      return;
    }
    final stream = MemoryImage(
      widget.bytes,
    ).resolve(createLocalImageConfiguration(context));
    late final ImageStreamListener listener;
    listener = ImageStreamListener(
      (info, sync) {
        final size = Size(
          info.image.width.toDouble(),
          info.image.height.toDouble(),
        );
        if (!mounted || _listener != listener) return;
        if (sync) {
          _size = size;
          _failed = false;
          return;
        }
        setState(() {
          _size = size;
          _failed = false;
        });
      },
      onError: (_, _) {
        if (!mounted || _listener != listener) return;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || _listener != listener) return;
          setState(() => _failed = true);
        });
      },
    );
    _stream = stream;
    _listener = listener;
    stream.addListener(listener);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final radius = AiThemeExtension.of(context).bubbleRadius;
    final failed = _failed || widget.broken.contains(MemoryImage(widget.bytes));
    final child = failed
        ? _broken(colors)
        : _size == null
        ? _waiting(colors)
        : Image.memory(
            widget.bytes,
            fit: widget.tile ? BoxFit.cover : _fit(_size!),
            alignment: widget.tile ? Alignment.center : _alignment(_size!),
            width: double.infinity,
            height: double.infinity,
            gaplessPlayback: true,
            filterQuality: FilterQuality.medium,
            errorBuilder: (_, _, _) => _broken(colors),
          );
    final photo = Container(
      foregroundDecoration: BoxDecoration(
        borderRadius: radius,
        border: Border.all(color: colors.lineSoft),
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: ColoredBox(color: colors.fill, child: child),
      ),
    );
    if (widget.tile) return photo;
    return SizedBox.fromSize(size: _layoutSize(_size), child: photo);
  }

  Size _layoutSize(Size? intrinsic) {
    if (widget.tile) {
      return const Size.square(kShareUserPhotoMaxWidth);
    }
    if (intrinsic == null || intrinsic.width <= 0 || intrinsic.height <= 0) {
      return const Size(168, 168);
    }
    if (_cropsLongImage(intrinsic)) {
      return const Size(kShareUserPhotoMaxWidth, kShareUserPhotoMaxHeight);
    }
    final scale = math.min(
      1.0,
      math.min(
        kShareUserPhotoMaxWidth / intrinsic.width,
        kShareUserPhotoMaxHeight / intrinsic.height,
      ),
    );
    return Size(intrinsic.width * scale, intrinsic.height * scale);
  }

  bool _cropsLongImage(Size intrinsic) {
    if (intrinsic.height <= intrinsic.width * 1.6) return false;
    final containScale = math.min(
      kShareUserPhotoMaxWidth / intrinsic.width,
      kShareUserPhotoMaxHeight / intrinsic.height,
    );
    return intrinsic.width * containScale < kShareUserPhotoMaxWidth * 0.72;
  }

  BoxFit _fit(Size intrinsic) =>
      _cropsLongImage(intrinsic) ? BoxFit.cover : BoxFit.contain;

  Alignment _alignment(Size intrinsic) =>
      _cropsLongImage(intrinsic) ? Alignment.topCenter : Alignment.center;

  Widget _waiting(AppColors colors) {
    return Center(
      child: SizedBox.square(
        dimension: 18,
        child: CircularProgressIndicator(
          strokeWidth: 1.6,
          color: colors.inactive,
        ),
      ),
    );
  }

  Widget _broken(AppColors colors) {
    return Center(
      child: Text(
        '图片无法显示',
        style: TextStyle(fontSize: 12, height: 1.3, color: colors.muted),
      ),
    );
  }
}
