import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../application/ai_memory.dart';

const aiMemoryPrefsKey = 'ai_long_term_memory_v1';

class AiMemoryStore {
  Future<SharedPreferences> get _prefs => SharedPreferences.getInstance();

  Future<AiMemory> read() async {
    final raw = (await _prefs).getString(aiMemoryPrefsKey);
    if (raw == null || raw.isEmpty) return AiMemory.empty;
    try {
      final decoded = jsonDecode(raw);
      return AiMemory.fromJson(decoded);
    } on Object {
      return AiMemory.empty;
    }
  }

  Future<void> write(AiMemory memory) async {
    await (await _prefs).setString(
      aiMemoryPrefsKey,
      jsonEncode(memory.toJson()),
    );
  }

  /// 整组操作成功才落盘。中途不合法时记忆保持原样。
  Future<AiMemory> apply(List<MemoryOp> ops) async {
    final next = applyMemoryOps(await read(), ops);
    await write(next);
    return next;
  }
}
