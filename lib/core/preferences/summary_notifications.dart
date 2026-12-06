import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../summary/summary_schedule.dart';

/// 日总结、周总结、月总结各自开关。没存过时三个都开。
/// 日报时刻单独存，没存过时是 21:00。
const summaryNotificationPrefsKey = 'summary_notification_kinds';
const summaryDailyFireKey = 'summary_daily_fire';

@immutable
class SummaryNotificationPrefs {
  const SummaryNotificationPrefs({
    this.day = true,
    this.week = true,
    this.month = true,
    this.dailyHour = kDefaultDailyHour,
    this.dailyMinute = kDefaultDailyMinute,
  });

  final bool day;
  final bool week;
  final bool month;
  final int dailyHour;
  final int dailyMinute;

  bool get any => day || week || month;

  Set<SummaryKind> get kinds => {
    if (day) SummaryKind.day,
    if (week) SummaryKind.week,
    if (month) SummaryKind.month,
  };

  /// 设置行右侧当前勾选。三个都关时显示「关闭」。
  String get label {
    final names = [if (day) '日', if (week) '周', if (month) '月'];
    if (names.isEmpty) return '关闭';
    return names.join('、');
  }

  SummaryNotificationPrefs withKind(SummaryKind kind, bool enabled) {
    return switch (kind) {
      SummaryKind.day => SummaryNotificationPrefs(
        day: enabled,
        week: week,
        month: month,
        dailyHour: dailyHour,
        dailyMinute: dailyMinute,
      ),
      SummaryKind.week => SummaryNotificationPrefs(
        day: day,
        week: enabled,
        month: month,
        dailyHour: dailyHour,
        dailyMinute: dailyMinute,
      ),
      SummaryKind.month => SummaryNotificationPrefs(
        day: day,
        week: week,
        month: enabled,
        dailyHour: dailyHour,
        dailyMinute: dailyMinute,
      ),
    };
  }

  SummaryNotificationPrefs withDailyFire(int hour, int minute) {
    return SummaryNotificationPrefs(
      day: day,
      week: week,
      month: month,
      dailyHour: hour,
      dailyMinute: minute,
    );
  }

  String encodeDailyFire() =>
      '${dailyHour.toString().padLeft(2, '0')}:${dailyMinute.toString().padLeft(2, '0')}';

  static ({int hour, int minute}) parseDailyFire(String? raw) {
    final match = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(raw?.trim() ?? '');
    if (match == null) {
      return (hour: kDefaultDailyHour, minute: kDefaultDailyMinute);
    }
    final hour = int.parse(match.group(1)!);
    final minute = int.parse(match.group(2)!);
    if (hour > 23 || minute > 59) {
      return (hour: kDefaultDailyHour, minute: kDefaultDailyMinute);
    }
    return (hour: hour, minute: minute);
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
        other.month == month &&
        other.dailyHour == dailyHour &&
        other.dailyMinute == dailyMinute;
  }

  @override
  int get hashCode => Object.hash(day, week, month, dailyHour, dailyMinute);
}

class SummaryNotificationsController
    extends Notifier<SummaryNotificationPrefs> {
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
      final fire = SummaryNotificationPrefs.parseDailyFire(
        prefs.getString(summaryDailyFireKey),
      );
      if (stored == null) {
        appliedDefault = true;
        final value = SummaryNotificationPrefs(
          dailyHour: fire.hour,
          dailyMinute: fire.minute,
        );
        await prefs.setString(summaryNotificationPrefsKey, value.encode());
        await prefs.remove('summary_notifications');
        if (value != state) state = value;
        return;
      }
      final value = SummaryNotificationPrefs.parse(
        stored,
      ).withDailyFire(fire.hour, fire.minute);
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

  Future<void> setDailyFire(int hour, int minute) async {
    final value = state.withDailyFire(hour, minute);
    if (value == state) return;
    state = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(summaryDailyFireKey, value.encodeDailyFire());
  }
}

final summaryNotificationsProvider =
    NotifierProvider<SummaryNotificationsController, SummaryNotificationPrefs>(
      SummaryNotificationsController.new,
    );
