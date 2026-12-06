import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ligy_tally/core/preferences/quick_tally_mode.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('启动页面', () {
    test('默认首页', () async {
      SharedPreferences.setMockInitialValues({});
      final container = ProviderContainer();
      addTearDown(container.dispose);

      await container.read(launchPageProvider.notifier).ready;
      expect(container.read(launchPageProvider), LaunchPage.home);
    });

    test('选定后写盘，冷启动能读回', () async {
      SharedPreferences.setMockInitialValues({});
      final container = ProviderContainer();
      addTearDown(container.dispose);

      await container.read(launchPageProvider.notifier).ready;
      await container.read(launchPageProvider.notifier).setPage(LaunchPage.ai);
      expect(container.read(launchPageProvider), LaunchPage.ai);

      final restarted = ProviderContainer();
      addTearDown(restarted.dispose);
      await restarted.read(launchPageProvider.notifier).ready;
      expect(restarted.read(launchPageProvider), LaunchPage.ai);
    });

    test('旧的快速记账开关迁成记账页，并清掉旧 key', () async {
      SharedPreferences.setMockInitialValues({'quick_tally_mode': true});
      final container = ProviderContainer();
      addTearDown(container.dispose);

      await container.read(launchPageProvider.notifier).ready;
      expect(container.read(launchPageProvider), LaunchPage.tally);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('quick_tally_mode'), isNull);
      expect(prefs.getString(launchPagePrefsKey), LaunchPage.tally.name);
    });

    test('不认识的档位名回落到首页', () async {
      SharedPreferences.setMockInitialValues({launchPagePrefsKey: 'gallery'});
      final container = ProviderContainer();
      addTearDown(container.dispose);

      await container.read(launchPageProvider.notifier).ready;
      expect(container.read(launchPageProvider), LaunchPage.home);
    });
  });
}
