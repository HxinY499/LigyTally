import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../summary/summary_schedule.dart';

/// 日总结、周总结、月总结各自开关。没存过时三个都开。
const summaryNotificationPrefsKey = 'summary_notification_kinds';

@immutable
class SummaryNotificationPrefs {
  const SummaryNotificationPrefs({
    this.day = true,
    this.week = true,
    this.month = true,
  });

  final bool day;
  final bool week;
  final bool month;

  bool get any => day || week || month;

  Set<SummaryKind> get kinds => {
    if (day) SummaryKind.day,
    if (week) SummaryKind.week,
    if (month) SummaryKind.month,
  };

  /// 设置行右侧当前勾选。三个都关时显示「关闭」。
  String get label {
    final names = [
      if (day) '日',
      if (week) '周',
      if (month) '月',
    ];
    if (names.isEmpty) return '关闭';
    return names.join('、');
  }

  SummaryNotificationPrefs withKind(SummaryKind kind, bool enabled) {
    return switch (kind) {
      SummaryKind.day => SummaryNotificationPrefs(
        day: enabled,
        week: week,
        month: month,
      ),
      SummaryKind.week => SummaryNotificationPrefs(
        day: day,
        week: enabled,
        month: month,
      ),
      SummaryKind.month => SummaryNotificationPrefs(
        day: day,
        week: week,
        month: enabled,
      ),
    };
  }

  String encode() => [
    if (day) SummaryKind.day.name,
    if (week) SummaryKind.week.name,
    if (month) SummaryKind.month.name,
  ].join(',');

  static SummaryNotificationPrefs parse(String? raw) {
    if (raw == null) {
      return const SummaryNotificationPrefs();
    }
    final names = raw.split(',').where((part) => part.isNotEmpty).toSet();
    return SummaryNotificationPrefs(
      day: names.contains(SummaryKind.day.name),
      week: names.contains(SummaryKind.week.name),
      month: names.contains(SummaryKind.month.name),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is SummaryNotificationPrefs &&
        other.day == day &&
        other.week == week &&
        other.month == month;
  }

  @override
  int get hashCode => Object.hash(day, week, month);
}

class SummaryNotificationsController extends Notifier<SummaryNotificationPrefs> {
  final Completer<void> _ready = Completer<void>();

  /// 这次读盘才把默认「三个都开」写进去。启动时只在这一次主动要通知权限。
  bool appliedDefault = false;

  Future<void> get ready => _ready.future;

  @override
  SummaryNotificationPrefs build() {
    _load();
    return const SummaryNotificationPrefs();
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final stored = prefs.getString(summaryNotificationPrefsKey);
      if (stored == null) {
        appliedDefault = true;
        const value = SummaryNotificationPrefs();
        await prefs.setString(summaryNotificationPrefsKey, value.encode());
        await prefs.remove('summary_notifications');
        return;
      }
      final value = SummaryNotificationPrefs.parse(stored);
      if (value != state) state = value;
    } finally {
      if (!_ready.isCompleted) _ready.complete();
    }
  }

  Future<void> setPrefs(SummaryNotificationPrefs value) async {
    if (value == state) return;
    state = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(summaryNotificationPrefsKey, value.encode());
    await prefs.remove('summary_notifications');
  }
}

final summaryNotificationsProvider =
    NotifierProvider<SummaryNotificationsController, SummaryNotificationPrefs>(
      SummaryNotificationsController.new,
    );
