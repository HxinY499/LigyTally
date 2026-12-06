import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import '../platform/open_url.dart';
import 'summary_schedule.dart';

const _channelId = 'ledger_summary';
const _channelName = '记账总结';
const _channelDescription = '每日、每周、每月的收支总结';

class FlutterSummaryNotificationClient implements SummaryNotificationClient {
  FlutterSummaryNotificationClient({FlutterLocalNotificationsPlugin? plugin})
    : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  final FlutterLocalNotificationsPlugin _plugin;
  var _ready = false;

  AndroidFlutterLocalNotificationsPlugin? get _android => _plugin
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >();

  Future<void> _ensureReady() async {
    if (_ready) return;
    tz_data.initializeTimeZones();
    try {
      final info = await FlutterTimezone.getLocalTimezone();
      tz.setLocalLocation(tz.getLocation(info.identifier));
    } catch (_) {
      tz.setLocalLocation(tz.getLocation('Asia/Shanghai'));
    }
    await _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@drawable/ic_stat_summary'),
      ),
    );
    _ready = true;
  }

  @override
  Future<bool> hasPermission() async {
    await _ensureReady();
    return await _android?.areNotificationsEnabled() == true;
  }

  @override
  Future<bool> requestPermission() async {
    if (await hasPermission()) return true;
    return await _android?.requestNotificationsPermission() == true;
  }

  @override
  Future<void> openSettings() => openAppNotificationSettings();

  @override
  Future<void> replace(List<ScheduledSummary> items) async {
    await _ensureReady();
    await _plugin.cancelAllPendingNotifications();
    final mode = await _scheduleMode();
    final now = tz.TZDateTime.now(tz.local);
    for (final item in items) {
      final when = tz.TZDateTime.from(item.fireAt, tz.local);
      if (!when.isAfter(now)) continue;
      await _plugin.zonedSchedule(
        id: item.id,
        title: item.title,
        body: item.body,
        scheduledDate: when,
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            _channelId,
            _channelName,
            channelDescription: _channelDescription,
            importance: Importance.high,
            priority: Priority.high,
            styleInformation: BigTextStyleInformation(item.body),
          ),
        ),
        androidScheduleMode: mode,
      );
    }
  }

  @override
  Future<void> clearPending() async {
    await _ensureReady();
    await _plugin.cancelAllPendingNotifications();
  }

  Future<AndroidScheduleMode> _scheduleMode() async {
    final exact = await _android?.canScheduleExactNotifications();
    if (exact == true) return AndroidScheduleMode.exactAllowWhileIdle;
    return AndroidScheduleMode.inexactAllowWhileIdle;
  }
}
