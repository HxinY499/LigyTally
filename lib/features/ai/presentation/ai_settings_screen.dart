import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';

import '../../../core/theme/app_motion.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/app_widgets.dart';
import '../../settings/presentation/settings_widgets.dart';
import '../application/ai_settings.dart';
import '../data/ai_memory_store.dart';
import 'ai_assistant_mark.dart';
import 'ai_key_sheet.dart';
import 'ai_options_sheet.dart';
import 'ai_platform_logo.dart';

class AiSettingsScreen extends ConsumerStatefulWidget {
  const AiSettingsScreen({super.key});

  @override
  ConsumerState<AiSettingsScreen> createState() => _AiSettingsScreenState();
}

class _AiSettingsScreenState extends ConsumerState<AiSettingsScreen> {
  AiSettings? _settings;
  String _memoryParagraph = '';
  bool _loading = true;
  bool _writing = false;
  Object? _loadError;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final value = await ref.read(aiSettingsProvider.future);
      final memory = await AiMemoryStore().read();
      if (!mounted) return;
      setState(() {
        _settings = value;
        _memoryParagraph = memory.paragraph;
        _loading = false;
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = error;
      });
    }
  }

  Future<void> _retry() async {
    ref.invalidate(aiSettingsProvider);
    await _load();
  }

  Future<bool> _change(
    Future<void> Function(AiSettingsController) write, {
    bool fromSheet = false,
  }) async {
    if (!mounted || _writing) return false;
    _writing = true;
    try {
      // 上次密钥写入失败时，先从安全存储恢复其他平台的配置。
      if (ref.read(aiSettingsProvider).hasError) {
        ref.invalidate(aiSettingsProvider);
        await ref.read(aiSettingsProvider.future);
        if (!mounted) return false;
      }
      await write(ref.read(aiSettingsProvider.notifier));
      if (!mounted) return false;
      final settings = ref.read(aiSettingsProvider).requireValue;
      setState(() => _settings = settings);
      return true;
    } on Object {
      if (mounted && !fromSheet) {
        showAppToast(context, message: '保存设置失败', level: AppToastLevel.error);
      }
      return false;
    } finally {
      _writing = false;
    }
  }

  Future<void> _manageKey(AiPlatformSpec spec) async {
    final settings = _settings!;
    final message = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => AiKeySheet(
        spec: spec,
        settings: settings,
        onSave: (key) => _change(
          (controller) => controller.saveKey(platform: spec.id, apiKey: key),
          fromSheet: true,
        ),
        onClear: () => _change(
          (controller) => controller.clearKey(spec.id),
          fromSheet: true,
        ),
      ),
    );
    if (message != null && mounted) {
      showAppToast(context, message: message, level: AppToastLevel.success);
    }
  }

  Future<void> _pickModel() async {
    final settings = _settings!;
    final picked = await showAiModelSheet(
      context,
      selected: settings.model,
      models: settings.availableModels,
      showCapabilities: true,
    );
    if (!mounted || picked == null || picked == settings.model) return;
    await _change((controller) => controller.setModel(picked));
  }

  @override
  Widget build(BuildContext context) {
    final settings = _settings;
    return AppTopBar(
      title: 'AI 助手设置',
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            16,
            4,
            16,
            40 + MediaQuery.paddingOf(context).bottom,
          ),
          sliver: SliverList.list(
            children: [
              if (_loading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 80),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_loadError != null)
                _ErrorCard(message: '读取设置失败：$_loadError', onRetry: _retry)
              else if (settings != null)
                ..._content(settings),
            ],
          ),
        ),
      ],
    );
  }

  List<Widget> _content(AiSettings settings) {
    final model = settings.hasKey ? aiModelById(settings.model) : null;
    final platforms = [
      const SizedBox(height: 18),
      const SectionLabel('服务平台'),
      SettingsCard(
        children: [
          for (final spec in kAiPlatforms)
            SettingsItem(
              icon: FLucideIcons.keyRound,
              mark: AiPlatformLogo(spec.id, size: 23),
              title: spec.label,
              subtitle: settings.hasKeyFor(spec.id)
                  ? settings.maskedKeyFor(spec.id)
                  : '${kAiModels.where((model) => model.platform == spec.id).length} 个模型',
              trailing: Text(
                settings.hasKeyFor(spec.id) ? '管理' : '配置',
                style: TextStyle(
                  color: settings.hasKeyFor(spec.id)
                      ? context.colors.muted
                      : context.colors.action,
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                ),
              ),
              showChevron: true,
              onTap: () => _manageKey(spec),
            ),
        ],
      ),
    ];
    return [
      _ModelHeader(model: model, onPick: _pickModel),
      if (model == null) ...platforms,
      const SizedBox(height: 18),
      const SectionLabel('使用偏好'),
      SettingsCard(
        children: [
          _ReasoningControl(
            value: settings.reasoning,
            alwaysOn: model?.thinkingAlwaysOn ?? false,
            onSelect: (effort) => _change((c) => c.setReasoning(effort)),
          ),
          if (model != null)
            SettingsItem(
              icon: FLucideIcons.imagePlus,
              title: '分享后自动识别',
              subtitle: model.acceptsImages
                  ? '将分享的图片发给模型，确认后入账'
                  : '切换到支持图片的模型后才会自动发送',
              trailing: AppSwitch(
                value: settings.autoRecognizeShares,
                onChange: (enabled) =>
                    _change((c) => c.setAutoRecognizeShares(enabled)),
              ),
            ),
        ],
      ),
      if (model != null) ...platforms,
      if (_memoryParagraph.isNotEmpty) ...[
        const SizedBox(height: 18),
        const SectionLabel('记忆'),
        SettingsCard(
          children: [
            SizedBox(
              width: double.infinity,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 14,
                ),
                child: Text(
                  _memoryParagraph,
                  style: TextStyle(
                    fontSize: 15,
                    height: 1.5,
                    color: context.colors.ink,
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    ];
  }
}

/// 首次打开提示如何开始，配好 Key 后原位显示当前模型。
class _ModelHeader extends StatelessWidget {
  const _ModelHeader({required this.model, required this.onPick});

  final AiModelSpec? model;
  final VoidCallback onPick;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final current = model;
    final title = TextStyle(
      fontSize: 20,
      fontWeight: FontWeight.w600,
      height: 1.3,
      color: colors.ink,
    );
    final caption = TextStyle(fontSize: 13, height: 1.45, color: colors.muted);
    return Material(
      color: colors.surface,
      shape: context.radii.cardShape(),
      clipBehavior: Clip.antiAlias,
      child: Ink(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [colors.surface, colors.primarySoft],
          ),
        ),
        child: InkWell(
          onTap: current == null ? null : onPick,
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: current == null
                ? Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('连接 AI 助手', style: title),
                            const SizedBox(height: 6),
                            Text('任选一个平台，填入 API Key。', style: caption),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      const AiAssistantMark(),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(child: Text('当前模型', style: caption)),
                          Text(
                            '切换',
                            style: caption.copyWith(
                              color: colors.action,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(width: 4),
                          Icon(
                            FLucideIcons.chevronsUpDown,
                            size: 16,
                            color: colors.action,
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          AiPlatformLogo(current.platform, size: 26),
                          const SizedBox(width: 10),
                          Expanded(child: Text(current.id, style: title)),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Icon(
                            current.acceptsImages
                                ? FLucideIcons.image
                                : FLucideIcons.type,
                            size: 15,
                            color: colors.muted,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              current.acceptsImages ? '支持文字和图片' : '仅支持文字',
                              style: caption,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

class _ReasoningControl extends StatelessWidget {
  const _ReasoningControl({
    required this.value,
    required this.alwaysOn,
    required this.onSelect,
  });

  final AiReasoningEffort value;
  final bool alwaysOn;
  final ValueChanged<AiReasoningEffort> onSelect;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    const levels = AiReasoningEffort.values;
    final selectedColor = colors.isDark ? colors.onAction : colors.action;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsItem(
          icon: FLucideIcons.brain,
          title: '思考强度',
          subtitle: alwaysOn ? '当前模型选「关」时仍按「低」处理' : '从下一轮对话开始生效',
        ),
        Container(
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: colors.fill,
            borderRadius: context.radii.blockAll,
          ),
          child: Stack(
            children: [
              Positioned.fill(
                child: AnimatedAlign(
                  duration: context.motion(const Duration(milliseconds: 160)),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment(
                    -1 + 2 * value.index / (levels.length - 1),
                    0,
                  ),
                  child: FractionallySizedBox(
                    widthFactor: 1 / levels.length,
                    heightFactor: 1,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: colors.isDark ? colors.action : colors.surface,
                        borderRadius: context.radii.chipAll,
                        boxShadow: colors.shadowCard,
                      ),
                    ),
                  ),
                ),
              ),
              Row(
                children: [
                  for (final effort in levels)
                    Expanded(
                      child: Semantics(
                        selected: effort == value,
                        button: true,
                        child: InkWell(
                          borderRadius: context.radii.chipAll,
                          onTap: () => onSelect(effort),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            child: Text(
                              effort.label,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 14,
                                height: 1.25,
                                color: effort == value
                                    ? selectedColor
                                    : colors.muted,
                                fontWeight: effort == value
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ErrorCard extends StatelessWidget {
  const _ErrorCard({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return SettingsCard(
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(message, style: TextStyle(color: context.colors.danger)),
              const SizedBox(height: 12),
              AppButton(
                variant: AppButtonVariant.outline,
                onPress: onRetry,
                child: const Text('重试'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
