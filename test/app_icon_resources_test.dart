import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ligy_tally/core/preferences/app_icon.dart';

void main() {
  test('每个可选图标都有对应的 Android alias 和各密度资源', () {
    final manifest = File(
      'android/app/src/main/AndroidManifest.xml',
    ).readAsStringSync();
    final native = File(
      'android/app/src/main/kotlin/com/ligy/ligy_tally/MainActivity.kt',
    ).readAsStringSync();

    const aliases = {
      'dark': ('LauncherDark', 'ic_launcher'),
      'light': ('LauncherLight', 'ic_launcher_light'),
      'zhima': ('LauncherZhima', 'ic_launcher_zhima'),
      'zhima_round': ('LauncherZhimaRound', 'ic_launcher_zhima_round'),
    };
    expect(AppIconStyle.values.map((s) => s.key).toSet(), aliases.keys.toSet());

    for (final style in AppIconStyle.values) {
      final (alias, resource) = aliases[style.key]!;
      expect(File(style.asset).existsSync(), isTrue, reason: style.key);
      expect(native, contains('"${style.key}" to "$alias"'));
      final declaration = RegExp(r'<activity-alias\b[\s\S]*?</activity-alias>')
          .allMatches(manifest)
          .map((m) => m.group(0)!)
          .firstWhere((block) => block.contains('android:name=".$alias"'));
      expect(declaration, contains('android:icon="@mipmap/$resource"'));
      expect(
        declaration,
        contains('android:enabled="${style == AppIconStyle.dark}"'),
      );
      for (final density in ['mdpi', 'hdpi', 'xhdpi', 'xxhdpi', 'xxxhdpi']) {
        expect(
          File(
            'android/app/src/main/res/mipmap-$density/$resource.png',
          ).existsSync(),
          isTrue,
          reason: '$density/$resource',
        );
      }
      expect(
        File(
          'android/app/src/main/res/mipmap-anydpi-v26/$resource.xml',
        ).existsSync(),
        isTrue,
      );
    }
  });
}
