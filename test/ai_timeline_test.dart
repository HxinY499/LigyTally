import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_ai_client/flutter_ai_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ligy_tally/core/database/app_database.dart';
import 'package:ligy_tally/features/ai/application/ai_context.dart';
import 'package:ligy_tally/features/ai/application/ai_history_tool.dart';
import 'package:ligy_tally/features/ai/data/ai_chat_store.dart';
import 'package:ligy_tally/features/ai/data/ai_timeline_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late AppDatabase db;
  late Directory root;
  late AiTimelineStore store;
  late AiContextService service;
  final now = DateTime(2026, 12, 26, 9);
  final yesterday = DateTime(2026, 12, 25, 22);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    root = Directory.systemTemp.createTempSync('zhima-test-');
    db = AppDatabase.forTesting(NativeDatabase.memory());
    store = AiTimelineStore(db, directory: Directory('${root.path}/images'));
    service = AiContextService(store);
  });
  tearDown(() async {
    await db.close();
    root.deleteSync(recursive: true);
  });
  List<AiMessage> turn(
    int id, {
    DateTime? at,
    bool tool = false,
    bool photo = false,
    String question = '杭州预算',
    String answer = '三千元',
  }) {
    final time = at ?? now;
    return [
      AiMessage(
        id: 'u$id',
        role: AiRole.user,
        createdAt: time,
        parts: [
          TextPart('$question$id'),
          if (photo)
            FilePart(
              mediaType: 'image/jpeg',
              bytes: Uint8List.fromList([1, 2, 3]),
            ),
        ],
      ),
      if (tool) ...[
        AiMessage(
          id: 'c$id',
          role: AiRole.assistant,
          createdAt: time,
          parts: [
            ToolCallPart(
              toolName: 'save_transactions',
              toolCallId: 'c$id',
              args: const {},
            ),
          ],
        ),
        AiMessage(
          id: 't$id',
          role: AiRole.tool,
          createdAt: time,
          parts: [
            ToolResultPart(
              toolCallId: 'c$id',
              result: {
                'ok': true,
                'transactions': [
                  {'transactionId': 'tx$id', 'amountCents': 3500},
                ],
              },
            ),
          ],
        ),
      ],
      AiMessage.text(
        id: 'a$id',
        role: AiRole.assistant,
        createdAt: time,
        text: answer,
      ),
    ];
  }

  test('记录按游标连续翻页，新增聊天不会挤掉旧记录，筛选后也按匹配结果翻页', () async {
    for (var i = 1; i <= 49; i++) {
      await store.save(
        turn(i, question: i.isOdd ? '午饭' : '晚饭'),
        completed: true,
      );
    }
    final first = await store.historyPage(keyword: '');
    expect(first.entries, hasLength(24));
    expect(first.hasMore, isTrue);
    await store.save(turn(50), completed: true);
    final second = await store.historyPage(
      keyword: '',
      before: first.entries.last.seq,
    );
    expect(second.entries, hasLength(24));
    expect(second.hasMore, isTrue);
    final last = await store.historyPage(
      keyword: '',
      before: second.entries.last.seq,
    );
    expect(last.hasMore, isFalse);
    expect(
      [...first.entries, ...second.entries, ...last.entries].map((e) => e.seq),
      [for (var i = 49; i >= 1; i--) i],
    );

    final lunch = await store.historyPage(keyword: '午饭');
    expect(lunch.hasMore, isTrue);
    expect(lunch.entries.last.question, '午饭3');
    final earliest = await store.historyPage(
      keyword: '午饭',
      before: lunch.entries.last.seq,
    );
    expect(earliest.entries.single.question, '午饭1');
    expect(earliest.hasMore, isFalse);
    expect((await store.historyPage(keyword: '晚饭')).hasMore, isFalse);
    expect((await store.page(before: 25)).hasMore, isFalse);
  });

  test('同日超过六小时、跨日超过两小时切段，短间隔跨日不切', () {
    expect(timeBoundary(yesterday, DateTime(2026, 12, 26)), isFalse);
    expect(timeBoundary(yesterday, DateTime(2026, 12, 26, 0, 1)), isTrue);
    expect(timeBoundary(now, now.add(const Duration(hours: 6))), isFalse);
    expect(
      timeBoundary(now, now.add(const Duration(hours: 6, minutes: 1))),
      isTrue,
    );
  });
  test('页面只读不触发，输入、退出重进、立即发送共享同一个任务，完成后跨进程复用', () async {
    await store.save(turn(1, at: yesterday), completed: true);
    var calls = 0;
    final answer = Completer<String>();
    final started = Completer<void>();
    Future<String> summarize(String input) {
      calls++;
      expect(input, contains('杭州预算'));
      started.complete();
      return answer.future;
    }

    await service.page();
    expect(await store.recent(0), isEmpty);
    await service.typing(summarize, now: now);
    await started.future;
    await service.page();
    await service.typing(summarize, now: now);
    var sent = false;
    final ctx = service.prepare(summarize, now: now).then((c) {
      sent = true;
      return c;
    });
    await service.page();
    expect(sent, isFalse);
    expect(calls, 1);
    answer.complete('杭州旅行计划');
    final result = await ctx;
    expect(result.notes, contains('杭州旅行计划'));
    expect(result.history, isEmpty);
    expect(
      (await AiContextService(store).prepare(summarize, now: now)).notes,
      result.notes,
    );
    expect(calls, 1);
  });
  test('发送超时先用本地摘要，迟到的摘要仍可复用', () async {
    service = AiContextService(store, wait: const Duration(milliseconds: 100));
    await store.save(turn(1, at: yesterday), completed: true);
    final task = Completer<String>();
    var calls = 0;
    Future<String> summarize(String _) {
      calls++;
      return task.future;
    }

    final context = await service.prepare(summarize, now: now);
    expect(context.notes, contains('三千元'));
    task.complete('模型摘要');
    expect(
      (await service.prepare(summarize, now: now)).notes,
      contains('模型摘要'),
    );
    expect(calls, 1);
  });
  test('恢复上次未完成的摘要；失败不阻塞并有冷却期', () async {
    await store.save(turn(1, at: yesterday), completed: true);
    await store.seal(1, 1, 'time', '2026-12-25', '本地摘要', local: false);
    await store.mark(1, 'generating');
    var calls = 0;
    Future<String> summarize(String _) async {
      calls++;
      throw StateError('offline');
    }

    for (var i = 0; i < 2; i++) {
      final ctx = await service.prepare(summarize, now: DateTime.now());
      expect(ctx.notes, contains('本地摘要'));
    }
    expect(calls, 1);
    expect((await store.recent(0)).single.state, 'failed');
  });
  test('历史图仅留本地文件。简单操作不调用模型，中断操作保留已入账的线索，手动切断全部旧语境', () async {
    await store.save(
      turn(
        1,
        at: yesterday,
        tool: true,
        photo: true,
        question: '午饭',
        answer: '已记35元',
      ),
      completed: true,
    );
    await store.save(turn(2, tool: true, question: '未完成'), completed: false);
    var calls = 0;
    Future<String> summarize(String _) async {
      calls++;
      return '错误';
    }

    final ctx = await service.prepare(summarize, now: now);
    expect(calls, 0);
    expect(ctx.notes, contains('已记35元'));
    expect(ctx.notes, contains('tx1'));
    expect(ctx.notes, contains('tx2'));
    expect(ctx.notes, isNot(contains('未完成')));
    expect(
      (await store.turns()).first.messages.first.parts
          .whereType<FilePart>()
          .single
          .bytes,
      isNull,
    );
    final page = await store.page();
    expect(page.messages.first.parts.whereType<FilePart>().single.bytes, [
      1,
      2,
      3,
    ]);
    await service.newTopic();
    final next = await service.prepare(summarize, now: now);
    expect(next.notes, isEmpty);
    expect(next.history, isEmpty);
    expect((await store.page()).topics, {'u2'});
    await service.remove(seq: 1);
    expect(Directory('${root.path}/images').listSync(), isEmpty);
    await service.remove();
    expect(await store.turns(), isEmpty);
    expect(await store.actions(0), isEmpty);
  });
  List<AiMessage> cancelledSaveTurn({
    required String id,
    required String question,
    required String answer,
    String note = '模型笔',
    int amountCents = 544,
  }) {
    final time = now;
    return [
      AiMessage(
        id: 'u$id',
        role: AiRole.user,
        createdAt: time,
        parts: [
          TextPart(question),
          FilePart(
            mediaType: 'image/jpeg',
            bytes: Uint8List.fromList([1, 2, 3]),
          ),
        ],
      ),
      AiMessage(
        id: 'c$id',
        role: AiRole.assistant,
        createdAt: time,
        parts: [
          ToolCallPart(
            toolName: 'save_transactions',
            toolCallId: 'c$id',
            args: {
              'desc': '识别截图',
              'items': [
                {
                  'kind': 'expense',
                  'amountCents': amountCents,
                  'categoryId': 'expense_food',
                  'accountingDate': '2026-12-26',
                  'note': note,
                  'occurredAt': '2026-12-26T18:32:00',
                },
              ],
            },
          ),
        ],
      ),
      AiMessage(
        id: 't$id',
        role: AiRole.tool,
        createdAt: time,
        parts: [
          ToolResultPart(
            toolCallId: 'c$id',
            result: const {'ok': false, 'error': '用户取消了这次操作'},
            isError: true,
          ),
        ],
      ),
      AiMessage.text(
        id: 'a$id',
        role: AiRole.assistant,
        createdAt: time,
        text: answer,
      ),
    ];
  }

  test('用户取消记账后这一轮仍算完成，失败和中断轮继续排除', () {
    final cancelled = cancelledSaveTurn(
      id: '1',
      question: '请识别截图中的实际收付款并记账',
      answer: '老板，这笔您已取消，没有记账。模型笔 5.44 元。',
    );
    expect(completeChatTurn(cancelled), isTrue);

    final failed = [
      ...cancelled.take(2),
      AiMessage(
        id: 't-fail',
        role: AiRole.tool,
        createdAt: now,
        parts: const [
          ToolResultPart(toolCallId: 'c1', result: '记账失败', isError: true),
        ],
      ),
      cancelled.last,
    ];
    expect(completeChatTurn(failed), isFalse);

    final questionCancelled = [
      AiMessage.text(id: 'uq', role: AiRole.user, text: '午饭', createdAt: now),
      AiMessage(
        id: 'cq',
        role: AiRole.assistant,
        createdAt: now,
        parts: const [
          ToolCallPart(
            toolName: 'ask_user_question',
            toolCallId: 'cq',
            args: {},
          ),
        ],
      ),
      AiMessage(
        id: 'tq',
        role: AiRole.tool,
        createdAt: now,
        parts: const [
          ToolResultPart(
            toolCallId: 'cq',
            result: {'cancelled': true, 'message': '用户取消回答，请停止本轮操作，不要再问。'},
          ),
        ],
      ),
      AiMessage.text(
        id: 'aq',
        role: AiRole.assistant,
        createdAt: now,
        text: '已停止。',
      ),
    ];
    expect(completeChatTurn(questionCancelled), isFalse);
  });

  test('取消记账后的下一轮仍带上刚才那笔草稿、金额和取消结果', () async {
    await store.save(
      cancelledSaveTurn(
        id: '1',
        question: '请识别截图中的实际收付款并记账',
        answer: '老板，这笔您已取消，没有记账。截图里是模型笔，实付5.44元。',
      ),
      completed: true,
    );
    final ctx = await service.prepare((_) async => '摘要', now: now);
    expect(ctx.turns, 1);
    expect(ctx.history.map((m) => m.id), ['u1', 'c1', 't1', 'a1']);
    final encoded = ctx.history.map((m) => m.toJson()).toList().toString();
    expect(encoded, contains('模型笔'));
    expect(encoded, contains('544'));
    expect(encoded, contains('用户取消了这次操作'));
    expect(ctx.history.last.text, contains('模型笔'));
    expect(ctx.history.last.text, contains('5.44'));
    expect(ctx.history.first.text, contains('曾上传图片'));
    expect(
      (await store.search(
        keyword: '模型笔',
        validOnly: true,
      )).single.read<int>('seq'),
      1,
    );
  });

  test('20轮压缩至8轮，最近2轮保留调用对；旧图与失败消息均不进入模型', () async {
    for (var i = 0; i < 20; i++) {
      await store.save(turn(i, tool: true, photo: i == 19), completed: true);
    }
    await store.save(turn(21), completed: false);
    final ctx = await service.prepare((_) async => '摘要', now: now);
    expect(ctx.turns, 8);
    expect(ctx.history.first.id, 'u12');
    expect(ctx.history.last.id, 'a19');
    expect(ctx.history.first.text, contains('2026-12-26'));
    final parts = ctx.history.expand((m) => m.parts);
    expect(parts.whereType<ToolCallPart>().length, 2);
    expect(parts.whereType<ToolResultPart>().length, 2);
    expect(parts.whereType<FilePart>(), isEmpty);
    expect((await store.recent(0)).single.end, 12);
  });
  test('历史预算独立于总窗口，长消息可单独封存', () async {
    await store.save(turn(1, answer: '文' * 12000), completed: true);
    final ctx = await service.prepare((_) async => '压缩完成', now: now);
    expect(ctx.notes, contains('压缩完成'));
    expect(ctx.history, isEmpty);
  });
  test('迁移旧记录按轮次排序，保留边界和分页，中文检索不自动跨话题', () async {
    final prefs = PrefsChatThreadStore();
    for (final i in [2, 1]) {
      await prefs.save(
        '$i',
        AiConversation(
          id: '$i',
          messages: turn(i, at: i == 1 ? yesterday : now),
        ),
      );
    }
    await store.migrate();
    await store.migrate();
    final page = await store.page(size: 1);
    expect(page.hasMore, isTrue);
    expect(page.messages.first.text, '杭州预算2');
    expect(
      (await store.page(before: page.turns.first.seq)).messages.first.text,
      '杭州预算1',
    );
    final ctx = await service.prepare((_) async => '旧会话', now: now);
    expect(ctx.turns, 1);
    expect(ctx.notes, isEmpty);
    final search = historyTool(store).execute!;
    final hits =
        await search({'keyword': '杭州', 'to': '2026-12-25', 'contextTurns': 2})
            as Map;
    expect(hits['history'].toString(), contains('杭州预算1'));
    expect(hits['history'].toString(), isNot(contains('杭州预算2')));
    expect((await search({'from': '2026-02-31'}) as Map)['ok'], false);
    expect(await prefs.listThreads(), isEmpty);
  });
  test('近期只带三段，长回复检索返回关键词附近文字', () async {
    for (var i = 0; i < 4; i++) {
      await store.save(
        turn(i, at: yesterday, answer: '开头' * 150 + '报销分摊约定$i'),
        completed: true,
      );
      final context = await service.prepare((_) async => '第$i段', now: now);
      if (i == 3) {
        expect(context.notes, isNot(contains('第0段')));
        expect(context.notes, contains('第1段'));
        expect(context.notes, contains('第3段'));
      }
    }
    final result =
        await historyTool(store).execute!({
              'keyword': '报销分摊',
              'limit': 1,
              'contextTurns': 0,
            })
            as Map;
    expect(result['history'].toString(), contains('报销分摊约定3'));
  });

  test('在原 v5 账本上添加聊天表，关闭重开后保留历史并可清空', () async {
    final file = File('${root.path}/upgrade.sqlite');
    final old = AppDatabase.forTesting(NativeDatabase(file));
    final categories = await old.exportCategories();
    for (final name in [
      'messages',
      'actions',
      'segments',
      'turns',
      'imports',
    ]) {
      await old.customStatement('DROP TABLE ai_chat_$name');
    }
    await old.customStatement('PRAGMA user_version = 5');
    await old.close();
    final next = AppDatabase.forTesting(NativeDatabase(file));
    await AiTimelineStore(next).save(turn(1), completed: true);
    await next.close();
    final opened = AppDatabase.forTesting(NativeDatabase(file));
    addTearDown(opened.close);
    final migrated = AiTimelineStore(opened);
    expect((await migrated.page()).messages.first.text, '杭州预算1');
    await migrated.remove();
    expect((await migrated.page()).messages, isEmpty);
    expect(await opened.exportCategories(), categories);
  });

  test('删除后迟到的摘要无法写回', () async {
    await store.save(turn(1, at: yesterday), completed: true);
    final started = Completer<void>(), done = Completer<String>();
    Future<String> generate(String _) async {
      started.complete();
      return done.future;
    }

    await service.typing(generate, now: now);
    await started.future;
    await service.remove(seq: 1);
    done.complete('不应复活');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(await store.recent(0), isEmpty);
    expect((await service.prepare(generate, now: now)).notes, isEmpty);
  });
}
