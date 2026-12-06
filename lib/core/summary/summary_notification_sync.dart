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

  void onEnabledChanged(bool? previous, bool next) {
    if (next) {
      _watchLedger();
    } else if (previous == true) {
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
      if (_closed || !_ref.read(summaryNotificationsProvider)) return;
      _watchLedger();
      await _refreshSafely();
    } on StateError {
      return;
    }
  }

  /// 打开开关。没拿到通知权限时返回给界面展示的句子。
  Future<String?> turnOn() async {
    final client = _ref.read(summaryNotificationClientProvider);
    if (!await client.requestPermission()) {
      await client.openSettings();
      return '需要通知权限才能发送记账总结';
    }
    await _ref.read(summaryNotificationsProvider.notifier).setEnabled(true);
    try {
      await _ref.read(summaryNotificationSchedulerProvider).refresh();
    } catch (error) {
      await _ref.read(summaryNotificationsProvider.notifier).setEnabled(false);
      return '无法安排记账总结：$error';
    }
    return null;
  }

  Future<void> turnOff() {
    return _ref.read(summaryNotificationsProvider.notifier).setEnabled(false);
  }

  void onResumed() {
    if (_closed || !_ref.read(summaryNotificationsProvider)) return;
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
      await _ref.read(summaryNotificationSchedulerProvider).refresh();
    } catch (_) {}
  }
}

final summaryNotificationSyncProvider = Provider<SummaryNotificationSync>((
  ref,
) {
  final sync = SummaryNotificationSync(ref);
  ref.listen<bool>(summaryNotificationsProvider, sync.onEnabledChanged);
  ref.onDispose(sync.dispose);
  return sync;
});
