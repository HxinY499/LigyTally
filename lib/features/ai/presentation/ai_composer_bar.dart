import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_ai_client/flutter_ai_client.dart';
import 'package:forui/forui.dart';

import '../../../core/theme/app_motion.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/app_widgets.dart';
import '../application/ai_context_usage.dart';
import '../application/ai_entry.dart';
import '../application/ai_platform.dart';
import '../application/ai_quote.dart';
import 'ai_chat_images.dart';
import 'ai_context_usage_button.dart';
import 'ai_platform_logo.dart';
import 'ai_quote_pill.dart';

/// 底部输入条。
///
/// 新会话直接展示工具栏。进入对话后收成一行，聚焦、带附件或长草稿时展开。
class AiComposerBar extends StatefulWidget {
  const AiComposerBar({
    super.key,
    required this.controller,
    this.entry,
    this.onDraftChanged,
    this.onTyping,
    this.contextTurns,
    this.hintText = '问问账本',
    this.onPickAttachment,
    this.model,
    this.onPickModel,
    this.reasoningLabel,
    this.onPickReasoning,
  });

  final UseChatController controller;
  final AiEntry? entry;
  final ValueChanged<bool>? onDraftChanged;
  final VoidCallback? onTyping;
  final int? Function()? contextTurns;
  final String hintText;
  final Future<List<FilePart>> Function()? onPickAttachment;
  final String? model;
  final VoidCallback? onPickModel;
  final String? reasoningLabel;
  final VoidCallback? onPickReasoning;

  @override
  State<AiComposerBar> createState() => AiComposerBarState();
}

class AiComposerBarState extends State<AiComposerBar> {
  final TextEditingController _text = TextEditingController();
  final FocusNode _focus = FocusNode();
  final GlobalKey _fieldKey = GlobalKey();
  final List<FilePart> _attachments = [];
  String? _reference;
  AiQuote? _quote;
  bool _typed = false;
  bool _entrySent = false;

  void attachQuote(AiQuote quote) {
    _quote = quote;
    _focus.requestFocus();
    _rebuild();
  }

  @override
  void initState() {
    super.initState();
    _text.text = widget.entry?.question ?? '';
    _reference = widget.entry?.reference;
    _attachments.addAll(widget.entry?.images ?? const []);
    _focus.addListener(_rebuild);
    _text.addListener(_rebuild);
  }

  @override
  void dispose() {
    _focus.removeListener(_rebuild);
    _text.removeListener(_rebuild);
    _focus.dispose();
    _text.dispose();
    super.dispose();
  }

  void _rebuild() {
    if (!mounted) return;
    widget.onDraftChanged?.call(
      _reference != null ||
          _quote != null ||
          _attachments.isNotEmpty ||
          _text.text.isNotEmpty,
    );
    setState(() {});
  }

  bool get _expanded {
    if (_focus.hasFocus ||
        _attachments.isNotEmpty ||
        _reference != null ||
        _quote != null) {
      return true;
    }
    if (widget.controller.messages.isEmpty && widget.onPickModel != null) {
      return true;
    }
    final text = _text.text;
    return text.contains('\n') || text.trim().length > 48;
  }

  void _send() {
    final question = _text.text.trim();

    if (_attachments.isNotEmpty &&
        widget.model != null &&
        !modelAcceptsImages(widget.model!)) {
      showAppToast(context, message: '请先切换到支持图片的模型');
      return;
    }
    if (question.isEmpty && _attachments.isEmpty) return;
    if (widget.controller.status.isBusy) return;
    unawaited(HapticFeedback.lightImpact());
    final staged = List<FilePart>.of(_attachments);
    final referenced = _reference != null;
    final quoted = _quote;
    final entry = _entrySent ? null : widget.entry;
    _entrySent = true;
    _typed = false;
    _attachments.clear();
    _reference = null;
    _quote = null;
    _rebuild();
    _text.clear();
    unawaited(
      entry == null
          ? widget.controller.sendText(
              question,
              attachments: [...staged, if (quoted != null) quoted.part],
            )
          : entry.send(
              widget.controller,
              text: question,
              files: staged,
              includeReference: referenced,
              quote: quoted?.part,
            ),
    );
  }

  void _stop() {
    unawaited(HapticFeedback.mediumImpact());
    widget.controller.stop();
  }

  Future<void> _pick() async {
    final picked = await widget.onPickAttachment?.call();
    if (picked == null || picked.isEmpty || !mounted) return;
    _attachments.addAll(picked);
    _rebuild();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final busy = widget.controller.status.isBusy;
        final expanded = _expanded;
        final usage = latestTurnUsage(widget.controller.messages);
        final usageButton = usage == null
            ? null
            : AiContextUsageButton(
                usage: usage,
                contextTurns: widget.contextTurns?.call(),
                contextTokens: aiModelById(widget.model ?? '')?.contextTokens,
              );
        final sharing =
            widget.entry?.images.isNotEmpty == true &&
            !_entrySent &&
            _attachments.isNotEmpty;
        final canSend =
            !busy && (_text.text.trim().isNotEmpty || _attachments.isNotEmpty);
        return Padding(
          padding: const EdgeInsets.fromLTRB(14, 6, 14, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_attachments.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _AttachmentStrip(
                    files: _attachments,
                    onRemove: (index) {
                      _attachments.removeAt(index);
                      _rebuild();
                    },
                  ),
                ),
              Flexible(
                child: AnimatedSize(
                  duration: context.motion(const Duration(milliseconds: 180)),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.bottomCenter,
                  child: AnimatedContainer(
                    duration: context.motion(const Duration(milliseconds: 180)),
                    curve: Curves.easeOutCubic,
                    decoration: BoxDecoration(
                      color: colors.surface,
                      borderRadius: context.radii.sheetAll,
                      boxShadow: colors.shadowCard,
                      border: Border.all(
                        color: _focus.hasFocus
                            ? Color.lerp(colors.line, colors.primary, 0.58)!
                            : colors.lineSoft,
                      ),
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 6,
                    ),
                    child: expanded
                        ? Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              ..._contextPills(),
                              Flexible(
                                child: Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    10,
                                    4,
                                    10,
                                    4,
                                  ),
                                  child: _field(expanded: true),
                                ),
                              ),
                              Row(
                                children: [
                                  _attachButton(),
                                  Expanded(
                                    child: Row(
                                      children: [
                                        if (widget.model != null &&
                                            widget.onPickModel != null)
                                          Flexible(
                                            child: _ModelChip(
                                              model: widget.model!,
                                              onTap: widget.onPickModel!,
                                            ),
                                          ),
                                        if (widget.reasoningLabel != null &&
                                            widget.onPickReasoning != null)
                                          _ReasoningChip(
                                            label: widget.reasoningLabel!,
                                            onTap: widget.onPickReasoning!,
                                          ),
                                      ],
                                    ),
                                  ),
                                  ?usageButton,
                                  if (sharing && !busy)
                                    AppButton(
                                      compact: true,
                                      onPress:
                                          modelAcceptsImages(widget.model ?? '')
                                          ? _send
                                          : widget.onPickModel,
                                      child: Text(
                                        modelAcceptsImages(widget.model ?? '')
                                            ? '识别记账'
                                            : '选择识图模型',
                                      ),
                                    )
                                  else
                                    _SendButton(
                                      busy: busy,
                                      enabled: busy || canSend,
                                      onSend: _send,
                                      onStop: _stop,
                                    ),
                                ],
                              ),
                            ],
                          )
                        : Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              ..._contextPills(),
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: [
                                  _attachButton(),
                                  Expanded(
                                    child: Padding(
                                      padding: const EdgeInsetsDirectional.only(
                                        start: 6,
                                      ),
                                      child: _field(expanded: false),
                                    ),
                                  ),
                                  ?usageButton,
                                  _SendButton(
                                    busy: busy,
                                    enabled: busy || canSend,
                                    onSend: _send,
                                    onStop: _stop,
                                  ),
                                ],
                              ),
                            ],
                          ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  List<Widget> _contextPills() {
    if (_reference == null && _quote == null) return const [];
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 4, 6),
        child: Column(
          children: [
            if (_reference != null)
              AiContextPill(
                text: _reference!,
                onDismiss: () {
                  _reference = null;
                  _rebuild();
                },
              ),
            if (_reference != null && _quote != null) const SizedBox(height: 6),
            if (_quote != null)
              AiQuotePill(
                text: _quote!.preview,
                icon: FLucideIcons.quote,
                dismissTooltip: '取消引用',
                onDismiss: () {
                  _quote = null;
                  _rebuild();
                },
              ),
          ],
        ),
      ),
    ];
  }

  Widget _field({required bool expanded}) {
    final colors = context.colors;
    return TextField(
      key: _fieldKey,
      controller: _text,
      onChanged: (value) {
        final nonempty = value.trim().isNotEmpty;
        if (nonempty && !_typed) widget.onTyping?.call();
        _typed = nonempty;
      },
      focusNode: _focus,
      minLines: 1,
      maxLines: expanded ? 8 : 1,
      textInputAction: expanded
          ? TextInputAction.newline
          : TextInputAction.send,
      onSubmitted: expanded ? null : (_) => _send(),
      cursorColor: colors.primary,
      style: TextStyle(fontSize: 16, height: 1.45, color: colors.ink),
      decoration: InputDecoration(
        hintText: widget.hintText,
        hintStyle: TextStyle(fontSize: 16, height: 1.45, color: colors.muted),
        filled: false,
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
        isDense: true,
        contentPadding: EdgeInsets.symmetric(vertical: expanded ? 6 : 10),
      ),
    );
  }

  Widget _attachButton() {
    if (widget.onPickAttachment == null) return const SizedBox.shrink();
    final colors = context.colors;
    return IconButton(
      onPressed: () => unawaited(_pick()),
      tooltip: '上传图片',
      visualDensity: VisualDensity.compact,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 40, height: 40),
      icon: Icon(FLucideIcons.imagePlus, size: 20, color: colors.ink),
    );
  }
}

class _ModelChip extends StatelessWidget {
  const _ModelChip({required this.model, required this.onTap});

  final String model;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Tooltip(
      message: '切换模型',
      child: Material(
        color: colors.fill,
        borderRadius: context.radii.blockAll,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AiPlatformLogo(
                  aiModelById(model)?.platform ?? AiPlatform.deepseek,
                  size: 16,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    model,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: colors.ink,
                    ),
                  ),
                ),
                const SizedBox(width: 3),
                Icon(FLucideIcons.chevronDown, size: 13, color: colors.muted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ReasoningChip extends StatelessWidget {
  const _ReasoningChip({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final tone = label == '关' ? colors.muted : colors.action;
    return Tooltip(
      message: '思考强度',
      child: InkWell(
        onTap: onTap,
        borderRadius: context.radii.chipAll,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(FLucideIcons.brain, size: 16, color: tone),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: tone,
                ),
              ),
              Icon(FLucideIcons.chevronDown, size: 13, color: tone),
            ],
          ),
        ),
      ),
    );
  }
}

class _SendButton extends StatelessWidget {
  const _SendButton({
    required this.busy,
    required this.enabled,
    required this.onSend,
    required this.onStop,
  });

  final bool busy;
  final bool enabled;
  final VoidCallback onSend;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final iconColor = enabled ? colors.onAction : colors.inactive;
    return Tooltip(
      message: busy ? '停止' : '发送',
      child: Material(
        color: enabled ? colors.action : colors.fill,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: !enabled
              ? null
              : busy
              ? onStop
              : onSend,
          child: SizedBox.square(
            dimension: 40,
            child: AnimatedSwitcher(
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : context.motion(const Duration(milliseconds: 130)),
              child: Icon(
                busy ? Icons.stop_rounded : FLucideIcons.arrowUp,
                size: 20,
                key: ValueKey(busy),
                color: iconColor,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AttachmentStrip extends StatelessWidget {
  const _AttachmentStrip({required this.files, required this.onRemove});

  final List<FilePart> files;
  final ValueChanged<int> onRemove;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final (index, file) in files.indexed)
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 10),
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 6, right: 6),
                    child: AiPhotoPreview(
                      files: files,
                      index: index,
                      child: ClipRRect(
                        borderRadius: context.radii.blockAll,
                        child: SizedBox.square(
                          dimension: 52,
                          child: file.bytes?.isNotEmpty == true
                              ? Image.memory(
                                  file.bytes!,
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, _, _) => Icon(
                                    FLucideIcons.imageOff,
                                    color: colors.muted,
                                  ),
                                )
                              : ColoredBox(color: colors.primarySoft),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    top: 0,
                    right: 0,
                    child: Material(
                      color: colors.ink,
                      shape: const CircleBorder(),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () => onRemove(index),
                        customBorder: const CircleBorder(),
                        child: SizedBox.square(
                          dimension: 22,
                          child: Icon(
                            Icons.close,
                            size: 14,
                            color: colors.surface,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
