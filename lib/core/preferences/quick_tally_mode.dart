import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 打开 App 后进入的页面。
///
/// 默认 [LaunchPage.home]。旧版只有「快速记账」开关，`quick_tally_mode == true`
/// 在第一次读盘时迁成 [LaunchPage.tally]，并删掉旧 key。
enum LaunchPage {
  home,
  tally,
  ai;

  static const fallback = LaunchPage.home;

  String get label => switch (this) {
    LaunchPage.home => '首页',
    LaunchPage.tally => '记账页',
    LaunchPage.ai => 'AI页',
  };

  static LaunchPage parse(String? raw) {
    for (final value in values) {
      if (value.name == raw) return value;
    }
    return fallback;
  }
}

const launchPagePrefsKey = 'launch_page';
const _legacyQuickTallyKey = 'quick_tally_mode';

class LaunchPageController extends Notifier<LaunchPage> {
  final Completer<void> _ready = Completer<void>();

  /// 首次读盘结束。启动跳转必须等这个完成，否则会按默认首页漏掉已选过的用户。
  Future<void> get ready => _ready.future;

  @override
  LaunchPage build() {
    _load();
    return LaunchPage.fallback;
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final stored = prefs.getString(launchPagePrefsKey);
      final LaunchPage value;
      if (stored != null) {
        value = LaunchPage.parse(stored);
      } else if (prefs.getBool(_legacyQuickTallyKey) == true) {
        value = LaunchPage.tally;
        await prefs.setString(launchPagePrefsKey, value.name);
        await prefs.remove(_legacyQuickTallyKey);
      } else {
        value = LaunchPage.fallback;
      }
      if (value != state) state = value;
    } finally {
      if (!_ready.isCompleted) _ready.complete();
    }
  }

  Future<void> setPage(LaunchPage value) async {
    if (value == state) return;
    state = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(launchPagePrefsKey, value.name);
    await prefs.remove(_legacyQuickTallyKey);
  }
}

final launchPageProvider = NotifierProvider<LaunchPageController, LaunchPage>(
  LaunchPageController.new,
);
