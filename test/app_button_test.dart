import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ligy_tally/core/theme/app_motion.dart';
import 'package:ligy_tally/core/theme/app_radius.dart';
import 'package:ligy_tally/core/theme/app_theme.dart';
import 'package:ligy_tally/shared/widgets/app_button.dart';

void main() {
  Widget host({
    VoidCallback? onPress,
    bool loading = false,
    bool motion = true,
    Brightness brightness = Brightness.light,
  }) {
    final theme = buildMaterialTheme(brightness);
    return MaterialApp(
      theme: theme.copyWith(
        extensions: [
          AppColors.resolve(brightness),
          const AppRadius(scale: .5),
          AppMotion(scale: motion ? 1 : 0),
        ],
      ),
      home: Scaffold(
        body: Center(
          child: AppButton(
            prefix: const Icon(Icons.add),
            loading: loading,
            onPress: onPress,
            child: const Text('新建模板'),
          ),
        ),
      ),
    );
  }

  testWidgets('按钮按压、松开及取消，关闭动效时不缩放', (tester) async {
    var taps = 0;
    final button = find.byType(AppButton);
    double scale() => tester
        .widget<AnimatedScale>(
          find.descendant(of: button, matching: find.byType(AnimatedScale)),
        )
        .scale;
    for (final motion in [true, false]) {
      await tester.pumpWidget(host(onPress: () => taps++, motion: motion));
      await tester.pumpAndSettle();
      final gesture = await tester.startGesture(tester.getCenter(button));
      await tester.pump(const Duration(milliseconds: 130));
      expect(scale(), motion ? 0.97 : 1);
      await gesture.cancel();
      await tester.pumpAndSettle();
      expect(scale(), 1);
    }
    expect(taps, 0);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(taps, 1);
  });

  testWidgets('加载和禁用时防止重复提交，原始宽高不变', (tester) async {
    var taps = 0;
    await tester.pumpWidget(host(onPress: () => taps++));
    final button = find.byType(AppButton);
    final size = tester.getSize(button);
    expect(size.height, 50);
    await tester.pumpWidget(host(loading: true, onPress: () => taps++));
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.getSize(button), size);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await tester.tap(button);
    await tester.pumpWidget(host());
    await tester.pumpAndSettle();
    await tester.tap(button);
    expect(tester.getSize(button), size);
    expect(taps, 0);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('基础按钮跟随圆角档位，亮暗主题均保持文字对比度', (tester) async {
    for (final brightness in Brightness.values) {
      await tester.pumpWidget(host(brightness: brightness, onPress: () {}));
      await tester.pumpAndSettle();
      final container = tester.widget<AnimatedContainer>(
        find
            .descendant(
              of: find.byType(AppButton),
              matching: find.byType(AnimatedContainer),
            )
            .first,
      );
      final decoration = container.decoration! as ShapeDecoration;
      final shape = decoration.shape as RoundedSuperellipseBorder;
      expect(shape.borderRadius, BorderRadius.circular(7.5));
      final ink =
          AppColors.resolve(brightness).onAction.computeLuminance() + .05;
      for (final color in decoration.gradient!.colors) {
        final bg = color.computeLuminance() + .05;
        expect(ink > bg ? ink / bg : bg / ink, greaterThanOrEqualTo(4.5));
      }
    }
  });
}
