import 'dart:convert';

import 'package:flutter_ai_client/flutter_ai_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ligy_tally/features/ai/data/ai_chat_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

AiConversation _conversation(String id, String title) => AiConversation(
  id: id,
  messages: [
    AiMessage.text(
      id: '$id-user',
      role: AiRole.user,
      text: title,
      createdAt: DateTime(2026, 10, 19, 12),
    ),
  ],
);

void main() {
  test('空草稿不落盘，自动保存也不会覆盖真实记录', () async {
    SharedPreferences.setMockInitialValues({});
    final store = PrefsChatThreadStore();
    await store.save('draft', const AiConversation.empty('draft'));
    expect(await store.load('draft'), isNull);
    expect(await store.listThreads(), isEmpty);
    expect((await SharedPreferences.getInstance()).getKeys(), isEmpty);

    await store.save('draft', _conversation('draft', '午餐'));
    await store.save('draft', const AiConversation.empty('draft'));
    expect((await store.load('draft'))!.messages.single.text, '午餐');
  });

  for (final indexed in [true, false]) {
    test('读取旧记录时过滤空会话，保留标题恰好叫新会话的真实消息（有索引 $indexed）', () async {
      SharedPreferences.setMockInitialValues({
        'ai_chat_active_thread_v1': 'empty',
        'ai_chat_thread_v1_empty': jsonEncode(
          const AiConversation.empty('empty').toJson(),
        ),
        'ai_chat_thread_v1_real': jsonEncode(
          _conversation('real', '新会话').toJson(),
        ),
        if (indexed)
          'ai_chat_threads_v1': jsonEncode([
            {'id': 'empty', 'title': '新会话'},
            {'id': 'real', 'title': '新会话'},
          ]),
      });
      final store = PrefsChatThreadStore();
      expect((await store.listThreads()).single.id, 'real');
      expect(await store.readActiveThreadId(), isNull);
      expect((await store.listThreads()).single.title, '新会话');
    });
  }

  test('多会话保存、排序、读取和删除', () async {
    SharedPreferences.setMockInitialValues({});
    final store = PrefsChatThreadStore();

    await store.save('first', _conversation('first', '这个月花了多少'));
    await Future<void>.delayed(const Duration(milliseconds: 2));
    await store.save('second', _conversation('second', '上个月餐饮'));

    final threads = await store.listThreads();
    expect(threads.map((thread) => thread.id), ['second', 'first']);
    expect(threads.first.title, '上个月餐饮');
    expect((await store.load('first'))!.messages, hasLength(1));

    await store.writeActiveThreadId('second');
    expect(await store.readActiveThreadId(), 'second');

    await store.deleteAll(['second', 'missing']);
    expect(await store.listThreads(), hasLength(1));
    expect(await store.load('second'), isNull);
    expect(await store.readActiveThreadId(), isNull);
  });

  test('旧版单会话会自动迁移成第一个历史会话', () async {
    final legacy = _conversation('legacy', '旧会话');
    SharedPreferences.setMockInitialValues({
      'ai_chat_conversation_v1': jsonEncode(legacy.toJson()),
    });
    final store = PrefsChatThreadStore();

    final threads = await store.listThreads();
    expect(threads, hasLength(1));
    expect(threads.single.id, 'ledger-ai-main');
    expect(threads.single.title, '旧会话');

    final loaded = await store.load('ledger-ai-main');
    expect(loaded, isNotNull);
    expect(loaded!.id, 'ledger-ai-main');
    expect(loaded.messages.single.text, '旧会话');

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('ai_chat_conversation_v1'), isNull);
  });

  test('会话数据损坏时备份原文，备份不被二次覆盖，删除会话时清掉', () async {
    SharedPreferences.setMockInitialValues({
      'ai_chat_thread_v1_broken': '{损坏的会话',
    });
    final store = PrefsChatThreadStore();

    expect(await store.load('broken'), isNull);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('ai_chat_thread_v1_broken.corrupted'), '{损坏的会话');

    // 备份只留第一份现场；损坏数据也不该混进会话索引。
    await prefs.setString('ai_chat_thread_v1_broken', '又一次损坏');
    expect(await store.load('broken'), isNull);
    expect(prefs.getString('ai_chat_thread_v1_broken.corrupted'), '{损坏的会话');
    expect(await store.listThreads(), isEmpty);

    await store.delete('broken');
    expect(prefs.getString('ai_chat_thread_v1_broken.corrupted'), isNull);
  });
}
