import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:flutter_ai_client/flutter_ai_client.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/app_database.dart';
import '../../../core/utils/ledger_date.dart';
import '../application/ai_quote.dart';
import 'ai_chat_store.dart';

String chatClip(String text, int limit) => text.length <= limit
    ? text
    : '${String.fromCharCodes(text.runes.take(limit))}…';

class ChatTurn {
  ChatTurn(this.seq, this.messages, this.ended);
  final int seq;
  final List<AiMessage> messages;
  final DateTime ended;
  String get day => dateKey(ended);
  String get question => messages.first.text;
  String get answer => messages.last.text;
}

/// 用户在确认框取消写操作。本轮已经结束，后续指代仍要能看到这笔草稿。
bool userCancelledWrite(Object? result) =>
    result is Map && result['error'] == '用户取消了这次操作';

bool completeChatTurn(List<AiMessage> messages) {
  if (messages.isEmpty ||
      messages.first.role != AiRole.user ||
      messages.last.role != AiRole.assistant ||
      messages.last.text.trim().isEmpty ||
      messages.last.finishReason == FinishReason.toolCalls) {
    return false;
  }
  final pending = <String>{};
  for (final m in messages) {
    if (m.status != AiMessageStatus.complete ||
        (m.finishReason != null &&
            m.finishReason != FinishReason.stop &&
            m.finishReason != FinishReason.toolCalls)) {
      return false;
    }
    for (final p in m.parts) {
      if (p is ToolCallPart) pending.add(p.toolCallId);
      if (p is ToolResultPart) {
        if (!pending.remove(p.toolCallId)) return false;
        if (userCancelledWrite(p.result)) continue;
        if (p.isError) return false;
        if (p.result case {'cancelled': true} || {'ok': false}) return false;
      }
    }
  }
  return pending.isEmpty;
}

typedef HistoryEntry = ({
  int seq,
  DateTime time,
  String question,
  String answer,
  bool images,
});

class ChatPage {
  static const size = 24;
  ChatPage(this.turns, this.topics, this.hasMore);
  final List<ChatTurn> turns;
  final Set<String> topics;
  final bool hasMore;
  List<AiMessage> get messages => [for (final turn in turns) ...turn.messages];
}

class ChatSegment {
  ChatSegment(QueryRow r)
    : id = r.read('id'),
      start = r.read('first_seq'),
      end = r.read('last_seq'),
      day = r.read('day'),
      state = r.read('state'),
      summary = r.read('summary'),
      retryAfter = r.read('retry_after');
  final int id, start, end, retryAfter;
  final String day, state, summary;
}

class AiTimelineStore {
  AiTimelineStore(this.db, {this.directory});
  final AppDatabase db;
  final Directory? directory;
  late final Future<Directory> _imageRoot = _resolveImages();
  Future<Directory> _resolveImages() async =>
      directory ??
      Directory(
        '${(await getApplicationSupportDirectory()).path}/ai_chat_images',
      );
  static const _uuid = Uuid();

  Future<List<QueryRow>> _rows(String sql, [List<Variable> args = const []]) =>
      db.customSelect(sql, variables: args).get();

  static String? _name(FilePart part) {
    final url = part.url;
    if (url == null ||
        url.scheme != 'zhima-image' ||
        !RegExp(r'^[a-f0-9-]{36}$').hasMatch(url.path)) {
      return null;
    }
    return url.path;
  }

  Future<AiMessage> _files(AiMessage m, {required bool writing}) async {
    if (!m.parts.any((p) => p is FilePart)) return m;
    final parts = <AiPart>[];
    for (final p in m.parts) {
      if (p is FilePart && writing && p.bytes != null) {
        final name = _uuid.v4();
        final dir = await (await _imageRoot).create(recursive: true);
        await File('${dir.path}/$name').writeAsBytes(p.bytes!, flush: true);
        parts.add(
          FilePart(
            mediaType: p.mediaType,
            name: p.name,
            url: Uri.parse('zhima-image:$name'),
          ),
        );
      } else if (p is FilePart && !writing && _name(p) != null) {
        try {
          final bytes = await File(
            '${(await _imageRoot).path}/${_name(p)}',
          ).readAsBytes();
          parts.add(
            FilePart(mediaType: p.mediaType, name: p.name, bytes: bytes),
          );
        } on FileSystemException {
          parts.add(const TextPart('[图片已丢失]'));
        }
      } else {
        parts.add(p);
      }
    }
    return m.copyWith(parts: parts);
  }

  /// 按整轮排序，避免工具和结果分离。旧客户端缺失的时间回退到会话更新时间。
  Future<void> migrate() async {
    final store = PrefsChatThreadStore();
    final threads = await store.migrationThreads();
    if (threads.isEmpty) return;
    final imported = (await _rows(
      'SELECT thread FROM ai_chat_imports',
    )).map((r) => r.read<String>('thread')).toSet();
    final entries =
        <
          ({String thread, int order, DateTime time, List<AiMessage> messages})
        >[];
    final done = <String>{};
    for (final thread in threads.reversed) {
      if (imported.contains(thread.id)) {
        done.add(thread.id);
        continue;
      }
      final old = await store.load(thread.id);
      if (old == null) continue;
      final groups = <List<AiMessage>>[];
      for (final m in old.messages) {
        if (m.role == AiRole.system) continue;
        if (m.role == AiRole.user || groups.isEmpty) groups.add([]);
        groups.last.add(m);
      }
      for (final group in groups) {
        final time =
            (group.map((m) => m.createdAt).nonNulls.firstOrNull ??
                    thread.updatedAt ??
                    DateTime.fromMillisecondsSinceEpoch(0))
                .toLocal();
        entries.add((
          thread: thread.id,
          order: entries.length,
          time: time,
          messages: [
            for (final m in group)
              m.copyWith(
                id: _uuid.v4(),
                createdAt: m.createdAt?.toLocal() ?? time,
              ),
          ],
        ));
      }
      done.add(thread.id);
    }
    entries.sort(
      (a, b) => a.time == b.time
          ? a.order.compareTo(b.order)
          : a.time.compareTo(b.time),
    );
    await db.transaction(() async {
      String? previous;
      for (final entry in entries) {
        if (previous != null && previous != entry.thread) {
          await newTopic(reason: 'legacy');
        }
        await save(entry.messages, completed: true);
        previous = entry.thread;
      }
      for (final id in done) {
        await db.customStatement(
          'INSERT OR IGNORE INTO ai_chat_imports(thread) VALUES(?)',
          [id],
        );
      }
    });
    // 提交后才清理旧数据。若此处中断，导入标记可以防止重复迁移。
    await store.deleteAll(done);
  }

  /// 提交时只存用户消息，工具完成、回复结束时只替换本轮的回复。
  Future<void> save(List<AiMessage> messages, {required bool completed}) async {
    if (messages.isEmpty) return;
    final user = messages.first;
    final started = user.createdAt ?? DateTime.now();
    final ended = messages.last.createdAt ?? DateTime.now();
    final valid = completed && completeChatTurn(messages);
    final answer = valid ? messages.last.text : '';
    final quoteJson = AiQuote.of(user)?.encode();
    await db.transaction(() async {
      final old = await _rows('SELECT seq FROM ai_chat_turns WHERE user_id=?', [
        Variable(user.id),
      ]);
      final int seq;
      if (old.isEmpty) {
        seq = await db.customInsert(
          'INSERT INTO ai_chat_turns(user_id,started,ended,day,complete,question,answer,quote_json) VALUES(?,?,?,?,?,?,?,?)',
          variables: [
            Variable(user.id),
            Variable(started.millisecondsSinceEpoch),
            Variable(ended.millisecondsSinceEpoch),
            Variable(dateKey(started)),
            Variable(valid ? 1 : 0),
            Variable(user.text),
            Variable(answer),
            Variable(quoteJson),
          ],
        );
      } else {
        seq = old.first.read('seq');
        await db.customStatement(
          'UPDATE ai_chat_turns SET ended=?,complete=?,answer=?,quote_json=COALESCE(?,quote_json) WHERE seq=?',
          [ended.millisecondsSinceEpoch, valid ? 1 : 0, answer, quoteJson, seq],
        );
        await db.customStatement(
          'DELETE FROM ai_chat_messages WHERE turn_seq=? AND position>0',
          [seq],
        );
      }
      final names = <String, String>{};
      for (final (index, original) in messages.indexed) {
        if (index == 0 && old.isNotEmpty) continue;
        final m = await _files(
          original.createdAt == null
              ? original.copyWith(createdAt: index == 0 ? started : ended)
              : original,
          writing: true,
        );
        await db.customStatement('INSERT INTO ai_chat_messages VALUES(?,?,?)', [
          seq,
          index,
          jsonEncode(m.toJson()),
        ]);
        for (final p in m.parts) {
          if (p is ToolCallPart) names[p.toolCallId] = p.toolName;
          if (p is ToolResultPart) {
            final actions = transactionActions(names[p.toolCallId], p);
            if (actions.isNotEmpty) {
              await db.customStatement(
                'INSERT OR REPLACE INTO ai_chat_actions VALUES(?,?,?)',
                [seq, p.toolCallId, jsonEncode(actions)],
              );
            }
          }
        }
      }
    });
  }

  Future<List<ChatTurn>> turns({
    int after = 0,
    int? before,
    int limit = 24,
    bool images = false,
    bool validOnly = false,
  }) async {
    final rows = await _rows(
      '''SELECT t.seq,t.ended,t.quote_json,m.payload,m.position FROM
      (SELECT seq,ended,quote_json FROM ai_chat_turns WHERE seq>?
       ${before == null ? '' : 'AND seq<?'} ${validOnly ? 'AND complete=1' : ''}
       ORDER BY seq DESC LIMIT ?) t JOIN ai_chat_messages m ON t.seq=m.turn_seq
       ORDER BY t.seq,m.position''',
      [Variable(after), if (before != null) Variable(before), Variable(limit)],
    );
    final result = <ChatTurn>[];
    for (final r in rows) {
      final seq = r.read<int>('seq');
      if (result.isEmpty || result.last.seq != seq) {
        result.add(
          ChatTurn(
            seq,
            [],
            DateTime.fromMillisecondsSinceEpoch(r.read('ended')),
          ),
        );
      }
      var m = AiMessage.fromJson(
        jsonDecode(r.read<String>('payload')) as Map<String, dynamic>,
      );
      if (r.read<int>('position') == 0) {
        final stored = AiQuote.decode(r.readNullable<String>('quote_json'));
        if (stored != null) m = AiQuote.attach(m, stored);
      }
      result.last.messages.add(images ? await _files(m, writing: false) : m);
    }
    return result;
  }

  Future<ChatTurn?> turn(int seq) async {
    final list = await turns(
      after: seq - 1,
      before: seq + 1,
      limit: 1,
      images: true,
    );
    return list.firstOrNull;
  }

  Future<int?> locate(String messageId) async {
    final byUser = await _rows(
      'SELECT seq FROM ai_chat_turns WHERE user_id=?',
      [Variable(messageId)],
    );
    if (byUser.isNotEmpty) return byUser.first.read<int>('seq');
    final rows = await _rows(
      'SELECT turn_seq FROM ai_chat_messages WHERE instr(payload,?)>0 LIMIT 1',
      [Variable('"id":"$messageId"')],
    );
    return rows.firstOrNull?.read<int>('turn_seq');
  }

  Future<ChatPage> page({int? before, int size = ChatPage.size}) async {
    final list = await turns(before: before, limit: size, images: true);
    // 探测上一页只查主键，不解码另一轮的消息、工具结果和图片。
    final more =
        list.isNotEmpty &&
        list.length == size &&
        (await _rows('SELECT seq FROM ai_chat_turns WHERE seq < ? LIMIT 1', [
          Variable(list.first.seq),
        ])).isNotEmpty;
    final topics = <String>{};
    if (list.isNotEmpty) {
      final rows = await _rows(
        "SELECT last_seq FROM ai_chat_segments WHERE reason='manual' AND last_seq BETWEEN ? AND ?",
        [Variable(list.first.seq), Variable(list.last.seq)],
      );
      final ends = rows.map((r) => r.read<int>('last_seq')).toSet();
      for (final turn in list) {
        if (ends.contains(turn.seq)) topics.add(turn.messages.first.id);
      }
    }
    return ChatPage(list, topics, more);
  }

  Future<int> boundary({bool hard = false}) async => (await _rows(
    "SELECT COALESCE(MAX(last_seq),0) AS edge FROM ai_chat_segments ${hard ? "WHERE reason IN ('manual','legacy')" : ''}",
  )).first.read<int>('edge');

  Future<void> newTopic({String reason = 'manual'}) async {
    await db.customStatement(
      '''INSERT OR IGNORE INTO ai_chat_segments(first_seq,last_seq,reason,day,state,summary)
      SELECT seq,seq,?,day,'skipped','' FROM ai_chat_turns ORDER BY seq DESC LIMIT 1''',
      [reason],
    );
  }

  Future<void> seal(
    int start,
    int end,
    String reason,
    String day,
    String fallback, {
    required bool local,
  }) => db.customStatement(
    '''INSERT OR IGNORE INTO ai_chat_segments(first_seq,last_seq,reason,day,state,summary)
      VALUES(?,?,?,?,?,?)''',
    [start, end, reason, day, local ? 'completed' : 'pending', fallback],
  );

  Future<List<ChatSegment>> recent(int edge) async => (await _rows(
    """SELECT * FROM ai_chat_segments WHERE last_seq>? AND state!='skipped'
       ORDER BY last_seq DESC LIMIT 3""",
    [Variable(edge)],
  )).map(ChatSegment.new).toList();

  Future<void> mark(
    int id,
    String state, {
    String? summary,
    int retryAfter = 0,
  }) => db.customStatement(
    """UPDATE ai_chat_segments SET state=?,summary=COALESCE(?,summary),retry_after=?
      WHERE id=? AND state NOT IN ('skipped','completed')""",
    [state, summary, retryAfter, id],
  );

  Future<List<Object?>> actions(int edge) async {
    final rows = await _rows(
      '''SELECT a.payload,t.day FROM ai_chat_actions a JOIN ai_chat_turns t ON a.turn_seq=t.seq
      WHERE a.turn_seq>? ORDER BY a.turn_seq DESC,a.rowid DESC LIMIT 8''',
      [Variable(edge)],
    );
    return [
      for (final row in rows)
        for (final item
            in (jsonDecode(row.read<String>('payload')) as List).reversed)
          {'day': row.read<String>('day'), ...item as Map},
    ].take(8).toList();
  }

  /// 记录面板只读文本索引。游标固定在上一页最早的一轮，新消息不会导致翻页重复。
  Future<({List<HistoryEntry> entries, bool hasMore})> historyPage({
    required String keyword,
    int? before,
  }) async {
    final rows = await search(
      keyword: keyword,
      before: before,
      limit: ChatPage.size + 1,
    );
    return (
      hasMore: rows.length > ChatPage.size,
      entries: [
        for (final row in rows.take(ChatPage.size))
          (
            seq: row.read<int>('seq'),
            time: DateTime.fromMillisecondsSinceEpoch(row.read<int>('started')),
            question: row.read<String>('question'),
            answer: row.read<String>('answer'),
            images: row.read<int>('images') == 1,
          ),
      ],
    );
  }

  // 中文短词匹配可见文本，不搜索工具 JSON 和思考过程。
  Future<List<QueryRow>> search({
    String keyword = '',
    String? from,
    String? to,
    int limit = 30,
    int? before,
    bool validOnly = false,
  }) => _rows(
    '''SELECT seq,day,question,answer,started,
      EXISTS(
        SELECT 1 FROM ai_chat_messages m
        WHERE m.turn_seq=ai_chat_turns.seq AND m.position=0
          AND instr(m.payload,'image/')>0
      ) AS images
      FROM ai_chat_turns WHERE 1=1
      ${validOnly ? 'AND complete=1' : ''}
      ${keyword.isEmpty ? '' : 'AND (instr(lower(question),lower(?))>0 OR instr(lower(answer),lower(?))>0)'}
      ${from == null ? '' : 'AND day>=?'} ${to == null ? '' : 'AND day<=?'} ${before == null ? '' : 'AND seq<?'}
      ORDER BY seq DESC LIMIT ?''',
    [
      if (keyword.isNotEmpty) ...[Variable(keyword), Variable(keyword)],
      if (from != null) Variable(from),
      if (to != null) Variable(to),
      if (before != null) Variable(before),
      Variable(limit),
    ],
  );

  Future<List<QueryRow>> neighbors(int seq, int radius) async {
    final rows = await _rows(
      """SELECT last_seq FROM ai_chat_segments
      WHERE reason IN ('manual','legacy') AND last_seq BETWEEN ? AND ?""",
      [Variable(seq - radius), Variable(seq + radius)],
    );
    var start = seq - radius, end = seq + radius;
    for (final row in rows) {
      final edge = row.read<int>('last_seq');
      if (edge < seq && edge >= start) start = edge + 1;
      if (edge >= seq && edge < end) end = edge;
    }
    return _rows(
      'SELECT day,question,answer,seq FROM ai_chat_turns WHERE complete=1 AND seq BETWEEN ? AND ? ORDER BY seq',
      [Variable(start), Variable(end)],
    );
  }

  Future<void> remove({int? seq}) async {
    final files = <String>[];
    var clearImages = false;
    await db.transaction(() async {
      if (seq != null) {
        final rows = await _rows(
          'SELECT payload FROM ai_chat_messages WHERE turn_seq=?',
          [Variable(seq)],
        );
        for (final row in rows) {
          final message = AiMessage.fromJson(
            jsonDecode(row.read<String>('payload')) as Map<String, dynamic>,
          );
          files.addAll(message.parts.whereType<FilePart>().map(_name).nonNulls);
        }
        // 使摘要及在途任务失效，同时保留历史边界。
        await db.customStatement(
          """UPDATE ai_chat_segments SET state='skipped',summary=''
          WHERE first_seq<=? AND last_seq>=? AND reason IN ('length','time')""",
          [seq, seq],
        );
        await db.customStatement('DELETE FROM ai_chat_turns WHERE seq=?', [
          seq,
        ]);
        await db.customStatement(
          """UPDATE OR IGNORE ai_chat_segments SET last_seq=
          (SELECT COALESCE(MAX(seq),0) FROM ai_chat_turns WHERE seq<?)
          WHERE last_seq=? AND reason='manual'""",
          [seq, seq],
        );
      } else {
        clearImages = (await _rows(
          "SELECT 1 AS present FROM ai_chat_messages WHERE instr(payload,'zhima-image:')>0 LIMIT 1",
        )).isNotEmpty;
        await db.customStatement('DELETE FROM ai_chat_segments');
        await db.customStatement('DELETE FROM ai_chat_turns');
      }
    });
    if (clearImages) {
      final directory = await _imageRoot;
      if (await directory.exists()) await directory.delete(recursive: true);
    } else {
      for (final name in files) {
        final file = File('${(await _imageRoot).path}/$name');
        if (await file.exists()) await file.delete();
      }
    }
  }
}

List<Map<String, Object?>> transactionActions(
  String? name,
  ToolResultPart result,
) {
  if (result.isError || result.result is! Map) return [];
  final data = result.result as Map;
  if (data['ok'] != true) return [];
  final operation = switch (name) {
    'save_transaction' || 'save_transactions' => '新增',
    'update_transaction' || 'update_transactions' => '修改',
    'delete_transactions' => '删除',
    _ => null,
  };
  if (operation == null) return [];
  final items = data['transactions'] is List
      ? data['transactions'] as List
      : [data];
  return [
    for (final item in items.whereType<Map>())
      if ((item['transactionId'] ?? item['id']) is String &&
          item['changed'] != false)
        {
          'action': operation,
          'transactionId': item['transactionId'] ?? item['id'],
          for (final key in [
            'amountCents',
            'accountingDate',
            'categoryName',
            'kind',
          ])
            if (item[key] != null) key: item[key],
          if (item['note'] is String)
            'note': chatClip(item['note'] as String, 60),
        },
  ];
}
