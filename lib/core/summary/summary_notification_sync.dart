import 'dart:async';

import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/ledger/application/providers.dart';
import '../preferences/summary_notifications.dart';
import 'summary_notification_client.dart';
import 'summary_schedule.dart';

final summaryNotificationClientProvider = Provider<SummaryNotificationClient>(
  (ref) => FlutterSummaryNotificationClient(),
);

final summaryNotificationSchedulerProvider =
    Provider<SummaryNotificationScheduler>((ref) {
      return SummaryNotificationScheduler(
        database: ref.watch(databaseProvider),
        client: ref.watch(summaryNotificationClientProvider),
      );
    });

/// 开关、前台和账本变动都汇到这里，避免每条写入路径各自去排通知。
class SummaryNotificationSync {
  SummaryNotificationSync(this._ref);

  final Ref _ref;
  StreamSubscription<List<QueryRow>>? _dbSub;
  Timer? _debounce;
  var _started = false;
  var _closed = false;

  void onEnabledChanged(
    SummaryNotificationPrefs? previous,
    SummaryNotificationPrefs next,
  ) {
    if (next.any) {
      _watchLedger();
    } else if (previous?.any == true) {
      _unwatchLedger();
      unawaited(_ref.read(summaryNotificationSchedulerProvider).clear());
    }
  }

  /// 偏好读完后补一次。监听注册前就已经是打开的，不会再收到变化。
  Future<void> start() async {
    if (_started || _closed) return;
    _started = true;
    try {
      await _ref.read(summaryNotificationsProvider.notifier).ready;
      final prefs = _ref.read(summaryNotificationsProvider);
      if (_closed || !prefs.any) return;
      _watchLedger();
      final client = _ref.read(summaryNotificationClientProvider);
      if (await client.hasPermission()) {
        await _refreshSafely();
        return;
      }
      final ask = _ref
          .read(summaryNotificationsProvider.notifier)
          .appliedDefault;
      if (!ask || !await client.requestPermission()) return;
      await _refreshSafely();
    } on StateError {
      return;
    }
  }

  /// 改某一个周期。打开时没拿到通知权限，返回给界面展示的句子。
  Future<String?> setKind(SummaryKind kind, bool enabled) async {
    final current = _ref.read(summaryNotificationsProvider);
    final next = current.withKind(kind, enabled);
    if (next == current) return null;
    if (enabled) {
      final client = _ref.read(summaryNotificationClientProvider);
      if (!await client.requestPermission()) {
        await client.openSettings();
        return '需要通知权限才能发送记账总结';
      }
    }
    final notifier = _ref.read(summaryNotificationsProvider.notifier);
    await notifier.setPrefs(next);
    try {
      final scheduler = _ref.read(summaryNotificationSchedulerProvider);
      if (next.any) {
        await scheduler.refresh(
          kinds: next.kinds,
          dailyHour: next.dailyHour,
          dailyMinute: next.dailyMinute,
        );
      } else {
        await scheduler.clear();
      }
    } catch (error) {
      await notifier.setPrefs(current);
      return '无法安排记账总结：$error';
    }
    return null;
  }

  Future<String?> setDailyFire(int hour, int minute) async {
    final current = _ref.read(summaryNotificationsProvider);
    if (current.dailyHour == hour && current.dailyMinute == minute) {
      return null;
    }
    final notifier = _ref.read(summaryNotificationsProvider.notifier);
    await notifier.setDailyFire(hour, minute);
    if (!current.any) return null;
    try {
      await _ref
          .read(summaryNotificationSchedulerProvider)
          .refresh(kinds: current.kinds, dailyHour: hour, dailyMinute: minute);
    } catch (error) {
      await notifier.setDailyFire(current.dailyHour, current.dailyMinute);
      return '无法安排记账总结：$error';
    }
    return null;
  }

  void onResumed() {
    if (_closed || !_ref.read(summaryNotificationsProvider).any) return;
    unawaited(_refreshSafely());
  }

  void dispose() {
    _closed = true;
    _unwatchLedger();
  }

  void _watchLedger() {
    if (_dbSub != null) return;
    final database = _ref.read(databaseProvider);
    var skipFirst = true;
    _dbSub = database
        .customSelect(
          'SELECT COUNT(*) AS c FROM transactions',
          readsFrom: {database.transactions},
        )
        .watch()
        .listen((_) {
          if (skipFirst) {
            skipFirst = false;
            return;
          }
          _debounce?.cancel();
          _debounce = Timer(const Duration(milliseconds: 400), () {
            unawaited(_refreshSafely());
          });
        });
  }

  void _unwatchLedger() {
    _debounce?.cancel();
    _debounce = null;
    unawaited(_dbSub?.cancel());
    _dbSub = null;
  }

  Future<void> _refreshSafely() async {
    try {
      final prefs = _ref.read(summaryNotificationsProvider);
      await _ref
          .read(summaryNotificationSchedulerProvider)
          .refresh(
            kinds: prefs.kinds,
            dailyHour: prefs.dailyHour,
            dailyMinute: prefs.dailyMinute,
          );
    } catch (_) {}
  }
}

final summaryNotificationSyncProvider = Provider<SummaryNotificationSync>((
  ref,
) {
  final sync = SummaryNotificationSync(ref);
  ref.listen<SummaryNotificationPrefs>(
    summaryNotificationsProvider,
    sync.onEnabledChanged,
  );
  ref.onDispose(sync.dispose);
  return sync;
});
