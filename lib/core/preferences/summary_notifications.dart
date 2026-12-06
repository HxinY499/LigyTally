import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 打开后，每天、每周日、每月最后一天 21:00 各发一条收支总结。默认关闭。
const _prefsKey = 'summary_notifications';

class SummaryNotificationsController extends Notifier<bool> {
  final Completer<void> _ready = Completer<void>();

  Future<void> get ready => _ready.future;

  @override
  bool build() {
    _load();
    return false;
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final value = prefs.getBool(_prefsKey);
      if (value != null && value != state) state = value;
    } finally {
      if (!_ready.isCompleted) _ready.complete();
    }
  }

  Future<void> setEnabled(bool value) async {
    if (value == state) return;
    state = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefsKey, value);
  }
}

final summaryNotificationsProvider =
    NotifierProvider<SummaryNotificationsController, bool>(
      SummaryNotificationsController.new,
    );
