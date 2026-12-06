import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ligy_tally/core/preferences/summary_notifications.dart';
import 'package:ligy_tally/core/summary/summary_schedule.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('记账总结通知', () {
    test('没存过时三个都开，并写盘', () async {
      SharedPreferences.setMockInitialValues({'summary_notifications': false});
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final notifier = container.read(summaryNotificationsProvider.notifier);
      await notifier.ready;
      expect(notifier.appliedDefault, isTrue);
      expect(
        container.read(summaryNotificationsProvider),
        const SummaryNotificationPrefs(),
      );

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(summaryNotificationPrefsKey), 'day,week,month');
      expect(prefs.getBool('summary_notifications'), isNull);
    });

    test('已保存的组合会读回来', () async {
      SharedPreferences.setMockInitialValues({
        summaryNotificationPrefsKey: 'week',
      });
      final container = ProviderContainer();
      addTearDown(container.dispose);

      await container.read(summaryNotificationsProvider.notifier).ready;
      final value = container.read(summaryNotificationsProvider);
      expect(value.day, isFalse);
      expect(value.week, isTrue);
      expect(value.month, isFalse);
      expect(value.kinds, {SummaryKind.week});
      expect(value.label, '周');
      expect(value.dailyHour, 21);
      expect(value.dailyMinute, 0);
    });

    test('保存过的日报时刻会读回来', () async {
      SharedPreferences.setMockInitialValues({
        summaryNotificationPrefsKey: 'day,week,month',
        summaryDailyFireKey: '08:30',
      });
      final container = ProviderContainer();
      addTearDown(container.dispose);

      await container.read(summaryNotificationsProvider.notifier).ready;
      final value = container.read(summaryNotificationsProvider);
      expect(value.encodeDailyFire(), '08:30');
    });
  });
}
