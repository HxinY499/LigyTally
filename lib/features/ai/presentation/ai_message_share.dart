import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_ai_elements/flutter_ai_elements.dart';
import 'package:forui/forui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/app_toast.dart';
import '../application/ai_message_share.dart';
import '../application/ai_turn_format.dart';
import 'ai_answer_blocks.dart';

const _chartPaintDelay = Duration(milliseconds: 560);

enum _ShareChoice { image, text }

/// 一条已经说完的消息旁边的分享按钮。
///
/// 图片是这条消息的可见内容。助手回复含正文、账单卡片和图表，不含思考过程。
/// 文本是去掉账单、图表标记后的正文。两种都走系统分享，不生成链接。
class AiMessageShareButton extends StatefulWidget {
  const AiMessageShareButton.answer({super.key, required this.answer})
    : message = null;

  const AiMessageShareButton.user({super.key, required this.message})
    : answer = null;

  final String? answer;
  final AiMessage? message;

  @override
  State<AiMessageShareButton> createState() => _AiMessageShareButtonState();
}

class _AiMessageShareButtonState extends State<AiMessageShareButton> {
  bool _busy = false;

  String? get _text {
    final answer = widget.answer;
    if (answer != null) return plainAnswerText(answer);
    final message = widget.message;
    if (message == null) return null;
    return userShareText(message);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Tooltip(
      message: '分享',
      child: InkWell(
        onTap: _busy ? null : () => unawaited(_share()),
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
          child: _busy
              ? SizedBox(
                  width: 15,
                  height: 15,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.6,
                    color: colors.inactive,
                  ),
                )
              : Icon(FLucideIcons.share, size: 15, color: colors.inactive),
        ),
      ),
    );
  }

  Future<void> _share() async {
    if (_busy) return;
    final text = _text;
    final choice = await showModalBottomSheet<_ShareChoice>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => _ShareSheet(hasText: text != null),
    );
    if (!mounted || choice == null) return;
    final origin = _shareOrigin(context);
    if (choice == _ShareChoice.text) {
      if (text == null) return;
      try {
        await SharePlus.instance.share(
          ShareParams(text: text, sharePositionOrigin: origin),
        );
      } on Object {
        if (!mounted) return;
        showAppToast(context, message: '分享失败', level: AppToastLevel.error);
      }
      return;
    }

    setState(() => _busy = true);
    try {
      await _shareImage(origin);
    } on _ShareTooLarge {
      if (!mounted) return;
      showAppToast(context, message: '这条消息太长，转不成图片');
    } on Object {
      if (!mounted) return;
      showAppToast(context, message: '图片生成失败', level: AppToastLevel.error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _shareImage(Rect origin) async {
    final images = await _readyImages();
    if (!mounted) return;
    final answer = widget.answer;
    final message = widget.message;
    if (answer == null && message == null) return;
    if (answer == null && images.isEmpty && _text == null) {
      throw StateError('nothing to draw');
    }

    final png = await _capturePoster(
      context,
      width: math.min(MediaQuery.sizeOf(context).width, 420),
      paintDelay: answer != null && answerHasChart(answer)
          ? _chartPaintDelay
          : Duration.zero,
      poster: answer != null
          ? AiSharePoster.answer(answer: answer)
          : AiSharePoster.user(message: message!, images: images),
    );
    final cache = await getTemporaryDirectory();
    final file = File(p.join(cache.path, 'ligy-tally-share.png'));
    await file.writeAsBytes(png, flush: true);
    await SharePlus.instance.share(
      ShareParams(
        files: [
          XFile(file.path, mimeType: 'image/png', name: 'ligy-tally.png'),
        ],
        sharePositionOrigin: origin,
      ),
    );
  }

  Future<List<Uint8List>> _readyImages() async {
    final message = widget.message;
    if (message == null) return const [];
    final ready = <Uint8List>[];
    for (final bytes in messageImageBytes(message)) {
      try {
        await precacheImage(MemoryImage(bytes), context);
        ready.add(bytes);
      } on Object {
        continue;
      }
    }
    return ready;
  }
}

class _ShareSheet extends StatelessWidget {
  const _ShareSheet({required this.hasText});

  final bool hasText;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return SafeArea(
      top: false,
      child: Material(
        color: colors.surface,
        borderRadius: context.radii.sheetTop,
        clipBehavior: Clip.antiAlias,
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
            const SizedBox(height: 8),
            ListTile(
              leading: Icon(FLucideIcons.image, color: colors.ink),
              title: const Text('转为图片'),
              onTap: () => Navigator.pop(context, _ShareChoice.image),
            ),
            if (hasText)
              ListTile(
                leading: Icon(FLucideIcons.type, color: colors.ink),
                title: const Text('分享文本'),
                onTap: () => Navigator.pop(context, _ShareChoice.text),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}

class AiSharePoster extends StatelessWidget {
  const AiSharePoster.answer({super.key, required this.answer})
    : message = null,
      images = const [];

  const AiSharePoster.user({
    super.key,
    required this.message,
    required this.images,
  }) : answer = null;

  final String? answer;
  final AiMessage? message;
  final List<Uint8List> images;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final answer = this.answer;
    return ColoredBox(
      color: colors.canvasBase,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 22, 20, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (answer != null) AiAnswerBlocks(text: answer),
            if (message != null)
              _UserShareBody(message: message!, images: images),
            const SizedBox(height: 16),
            Align(
              alignment: Alignment.centerRight,
              child: Text(
                '里格账',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: colors.muted,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _UserShareBody extends StatelessWidget {
  const _UserShareBody({required this.message, required this.images});

  final AiMessage message;
  final List<Uint8List> images;

  @override
  Widget build(BuildContext context) {
    final ready = images.toSet();
    final children = <Widget>[];
    for (final part in message.parts) {
      if (part is TextPart && part.text.trim().isNotEmpty) {
        children.add(
          const MarkdownTextRenderer().render(
            part.text.trim(),
            isStreaming: false,
          ),
        );
      } else if (part is FilePart &&
          part.bytes != null &&
          ready.contains(part.bytes)) {
        children.add(
          ClipRRect(
            borderRadius: context.radii.cardAll,
            child: Image(image: MemoryImage(part.bytes!), fit: BoxFit.fitWidth),
          ),
        );
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) const SizedBox(height: 12),
          children[i],
        ],
      ],
    );
  }
}

class _ShareTooLarge implements Exception {
  const _ShareTooLarge();
}

Rect _shareOrigin(BuildContext context) {
  final box = context.findRenderObject();
  if (box is RenderBox &&
      box.hasSize &&
      box.size.width > 0 &&
      box.size.height > 0) {
    return box.localToGlobal(Offset.zero) & box.size;
  }
  final size = MediaQuery.sizeOf(context);
  return Rect.fromCenter(
    center: Offset(size.width / 2, size.height / 2),
    width: 2,
    height: 2,
  );
}

Future<Uint8List> _capturePoster(
  BuildContext context, {
  required double width,
  required Duration paintDelay,
  required Widget poster,
}) async {
  final key = GlobalKey();
  final media = MediaQuery.of(context);
  final theme = Theme.of(context);
  final ai = AiThemeExtension.of(context);
  final entry = OverlayEntry(
    builder: (overlayContext) {
      return Positioned(
        left: -16000,
        top: 0,
        child: IgnorePointer(
          child: MediaQuery(
            data: media.copyWith(disableAnimations: true),
            child: Theme(
              data: theme,
              child: Directionality(
                textDirection: Directionality.of(context),
                child: DefaultTextStyle(
                  style: ai.textStyle.copyWith(color: ai.assistantTextColor),
                  child: RepaintBoundary(
                    key: key,
                    child: SizedBox(width: width, child: poster),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
  Overlay.of(context).insert(entry);
  try {
    final boundary = await _settledBoundary(key, paintDelay);
    final ratio = _pixelRatio(boundary.size);
    final image = await boundary.toImage(pixelRatio: ratio);
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null || data.lengthInBytes == 0) {
        throw StateError('empty image');
      }
      return data.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  } finally {
    entry.remove();
  }
}

double _pixelRatio(Size size) {
  const maxSide = 4096.0;
  final longest = math.max(size.width, size.height);
  if (longest <= 0) return 1;
  if (longest > maxSide) throw const _ShareTooLarge();
  return math.min(3.0, maxSide / longest);
}

Future<RenderRepaintBoundary> _settledBoundary(
  GlobalKey key,
  Duration paintDelay,
) async {
  for (var attempt = 0; attempt < 3; attempt++) {
    final size = await _stableSize(key);
    if (paintDelay > Duration.zero) {
      await Future<void>.delayed(paintDelay);
      await _waitFrame();
    }
    if (_sizeOf(key) == size) {
      final render = key.currentContext?.findRenderObject();
      if (render is RenderRepaintBoundary) return render;
    }
  }
  final render = key.currentContext?.findRenderObject();
  if (render is RenderRepaintBoundary && render.hasSize) return render;
  throw StateError('share poster did not lay out');
}

Future<Size> _stableSize(GlobalKey key) async {
  Size? last;
  var stable = 0;
  for (var i = 0; i < 90; i++) {
    await _waitFrame();
    final size = _sizeOf(key);
    if (size == null || size.height < 1) {
      last = null;
      stable = 0;
      continue;
    }
    if (last == size) {
      stable++;
      if (stable >= 2) return size;
    } else {
      last = size;
      stable = 0;
    }
  }
  final size = _sizeOf(key);
  if (size != null && size.height >= 1) return size;
  throw StateError('share poster did not lay out');
}

Future<void> _waitFrame() {
  final done = Completer<void>();
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!done.isCompleted) done.complete();
  });
  WidgetsBinding.instance.scheduleFrame();
  return done.future;
}

Size? _sizeOf(GlobalKey key) {
  final render = key.currentContext?.findRenderObject();
  if (render is! RenderBox || !render.hasSize) return null;
  return render.size;
}
