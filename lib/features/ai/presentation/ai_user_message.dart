import 'package:flutter/material.dart';
import 'package:flutter_ai_elements/flutter_ai_elements.dart';
import 'package:forui/forui.dart';

import '../../../core/theme/app_theme.dart';
import '../application/ai_quote.dart';
import 'ai_chat_images.dart';
import 'ai_quote_pill.dart';

/// 用户消息。没有图片时仍走原来的气泡。
///
/// 图片不放进文字气泡里：气泡的浅底和内边距是给字的。照片自己成一块，
/// 圆角跟气泡同一档，边上收一条细线。多张排成对齐的格子，单张按原比例，
/// 不裁切。
class AiUserMessage extends StatelessWidget {
  const AiUserMessage({
    super.key,
    required this.message,
    this.quote,
    this.onQuoteTap,
  });

  final AiMessage message;
  final AiQuote? quote;
  final VoidCallback? onQuoteTap;

  Widget _withQuote(Widget child) {
    if (quote == null) return child;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      mainAxisSize: MainAxisSize.min,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 280),
          child: AiQuotePill(
            text: quote!.preview,
            icon: FLucideIcons.quote,
            onTap: onQuoteTap,
          ),
        ),
        const SizedBox(height: 6),
        child,
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final images = <FilePart>[];
    final texts = <String>[];
    for (final part in message.parts) {
      if (part is FilePart && part.mediaType.startsWith('image/')) {
        images.add(part);
      } else if (part is TextPart) {
        final text = part.text.trim();
        if (text.isNotEmpty) texts.add(text);
      } else {
        return _withQuote(AiMessageBubble(message: message));
      }
    }
    if (images.isEmpty) {
      return Align(
        alignment: AlignmentDirectional.centerEnd,
        child: _withQuote(AiMessageBubble(message: message)),
      );
    }

    final theme = AiThemeExtension.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final available = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width;
        final maxWidth = available * theme.maxBubbleWidthFraction;
        return Align(
          alignment: AlignmentDirectional.centerEnd,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxWidth),
            child: _withQuote(
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisSize: MainAxisSize.min,
                children: [
                  _UserPhotos(files: images),
                  if (texts.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    _UserTextBubble(text: texts.join('\n')),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _UserTextBubble extends StatelessWidget {
  const _UserTextBubble({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = AiThemeExtension.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.userBubbleColor,
        borderRadius: theme.bubbleRadius,
      ),
      child: Padding(
        padding: theme.bubblePadding,
        child: DefaultTextStyle.merge(
          style: theme.textStyle.copyWith(color: theme.userTextColor),
          child: const MarkdownTextRenderer().render(text, isStreaming: false),
        ),
      ),
    );
  }
}

class _UserPhotos extends StatelessWidget {
  const _UserPhotos({required this.files});

  final List<FilePart> files;

  Widget _photo(int index) => AiPhotoPreview(
    files: files,
    index: index,
    child: _UserPhoto(file: files[index], tile: files.length > 1),
  );

  @override
  Widget build(BuildContext context) {
    if (files.length == 1) return _photo(0);
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 4.0;
        final cell = (constraints.maxWidth - gap) / 2;
        return Wrap(
          alignment: WrapAlignment.end,
          spacing: gap,
          runSpacing: gap,
          children: [
            for (var i = 0; i < files.length; i++)
              SizedBox(width: cell, height: cell, child: _photo(i)),
          ],
        );
      },
    );
  }
}

class _UserPhoto extends StatelessWidget {
  const _UserPhoto({required this.file, required this.tile});

  final FilePart file;
  final bool tile;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final radius = AiThemeExtension.of(context).bubbleRadius;
    final bytes = file.bytes;
    final child = bytes == null || bytes.isEmpty
        ? _broken(colors, tile)
        : Image.memory(
            bytes,
            fit: tile ? BoxFit.cover : BoxFit.contain,
            width: tile ? double.infinity : null,
            height: tile ? double.infinity : null,
            gaplessPlayback: true,
            frameBuilder: (context, child, frame, sync) {
              if (sync || frame != null) return child;
              return _waiting(colors, tile);
            },
            errorBuilder: (context, error, stack) => _broken(colors, tile),
          );
    return Container(
      foregroundDecoration: BoxDecoration(
        borderRadius: radius,
        border: Border.all(color: colors.lineSoft),
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: ColoredBox(
          color: colors.fill,
          child: tile
              ? SizedBox.expand(child: child)
              : ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 300),
                  child: child,
                ),
        ),
      ),
    );
  }

  Widget _waiting(AppColors colors, bool tile) {
    return SizedBox(
      width: double.infinity,
      height: tile ? double.infinity : 168,
      child: Center(
        child: SizedBox.square(
          dimension: 18,
          child: CircularProgressIndicator(
            strokeWidth: 1.6,
            color: colors.inactive,
          ),
        ),
      ),
    );
  }

  Widget _broken(AppColors colors, bool tile) {
    return SizedBox(
      width: double.infinity,
      height: tile ? double.infinity : 132,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(FLucideIcons.imageOff, size: 18, color: colors.inactive),
          const SizedBox(height: 6),
          Text(
            '无法显示',
            style: TextStyle(fontSize: 12, height: 1.3, color: colors.muted),
          ),
        ],
      ),
    );
  }
}
