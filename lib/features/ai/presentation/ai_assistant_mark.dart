import 'package:flutter/material.dart';
import 'package:forui/forui.dart';

import '../../../core/theme/app_theme.dart';

/// AI 设置页的双页账本。
class AiAssistantMark extends StatelessWidget {
  const AiAssistantMark({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return ExcludeSemantics(
      child: SizedBox(
        width: 88,
        height: 78,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Transform.translate(
              offset: const Offset(-7, -3),
              child: Transform.rotate(
                angle: -0.21,
                child: Container(
                  width: 49,
                  height: 60,
                  decoration: ShapeDecoration(
                    color: Color.lerp(colors.primarySoft, colors.primary, 0.32),
                    shape: context.radii.blockShape(),
                  ),
                ),
              ),
            ),
            Transform.translate(
              offset: const Offset(6, 3),
              child: Transform.rotate(
                angle: 0.12,
                child: Container(
                  width: 51,
                  height: 62,
                  decoration: ShapeDecoration(
                    color: colors.surface,
                    shape: context.radii.blockShape(
                      side: BorderSide(color: colors.lineSoft),
                    ),
                    shadows: colors.shadowCard,
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        FLucideIcons.sparkles,
                        size: 24,
                        color: colors.action,
                      ),
                      const SizedBox(height: 8),
                      SizedBox(
                        width: 24,
                        child: Divider(
                          height: 2,
                          thickness: 2,
                          color: colors.line,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
