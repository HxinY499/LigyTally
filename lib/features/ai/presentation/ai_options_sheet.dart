import 'package:flutter/material.dart';
import 'package:forui/forui.dart';

import '../../../core/theme/app_theme.dart';
import '../application/ai_platform.dart';
import 'ai_platform_logo.dart';

Future<String?> showAiModelSheet(
  BuildContext context, {
  required String selected,
  required List<AiModelSpec> models,
  bool showCapabilities = false,
}) {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (context) => ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * .8,
      ),
      child: AiOptionsSheet<String>(
        title: '模型',
        selected: selected,
        subtitle: showCapabilities
            ? (id) => modelAcceptsImages(id) ? '支持图片' : '仅支持文字'
            : null,
        options: [
          for (final model in models)
            (
              value: model.id,
              label: model.id,
              leading: AiPlatformLogo(model.platform, size: 21),
            ),
        ],
      ),
    ),
  );
}

class AiOptionsSheet<T> extends StatelessWidget {
  const AiOptionsSheet({
    required this.title,
    required this.selected,
    required this.options,
    this.subtitle,
    super.key,
  });

  final String title;
  final T selected;
  final String Function(T)? subtitle;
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
                      subtitle: subtitle == null
                          ? null
                          : Text(
                              subtitle!(option.value),
                              style: TextStyle(
                                fontSize: 12,
                                color: colors.muted,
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
