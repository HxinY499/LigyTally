/// 长期记忆按行存。设置里把行接成一段话。
class AiMemory {
  const AiMemory({required this.lines, required this.nextId});

  static const empty = AiMemory(lines: [], nextId: 1);

  final List<MemoryLine> lines;

  /// 下一次新增使用的序号。删除不回收。
  final int nextId;

  String get paragraph {
    if (lines.isEmpty) return '';
    return lines.map((line) => '${line.text}。').join();
  }

  Map<String, Object?> toJson() => {
    'nextId': nextId,
    'lines': [
      for (final line in lines) {'id': line.id, 'text': line.text},
    ],
  };

  factory AiMemory.fromJson(Object? raw) {
    if (raw is! Map) return AiMemory.empty;
    final lines = <MemoryLine>[];
    final seen = <String>{};
    final list = raw['lines'];
    if (list is List) {
      for (final item in list) {
        if (item is! Map) continue;
        final id = item['id'];
        final text = item['text'];
        if (id is! String || text is! String) continue;
        if (!RegExp(r'^m[1-9][0-9]*$').hasMatch(id)) continue;
        if (!seen.add(id)) continue;
        final normalized = _tryNormalize(text);
        if (normalized == null) continue;
        lines.add(MemoryLine(id: id, text: normalized));
      }
    }
    var nextId = raw['nextId'] is int ? raw['nextId'] as int : 1;
    for (final line in lines) {
      final n = int.tryParse(line.id.substring(1));
      if (n != null && n >= nextId) nextId = n + 1;
    }
    if (nextId < 1) nextId = 1;
    return AiMemory(lines: lines, nextId: nextId);
  }

  /// 发给模型的快照。空记忆不占提示词。
  String get promptBlock {
    if (lines.isEmpty) return '';
    final body = lines.map((line) => '${line.id} | ${line.text}').join('\n');
    return '''

长期记忆（本会话开始时的快照。之后以 update_memory 的返回为准）：
$body
''';
  }

  Map<String, Object?> toToolResult() => {
    'paragraph': paragraph,
    'lines': [
      for (final line in lines) {'id': line.id, 'text': line.text},
    ],
  };
}

class MemoryLine {
  const MemoryLine({required this.id, required this.text});

  final String id;
  final String text;
}

sealed class MemoryOp {
  const MemoryOp();
}

class AddMemory extends MemoryOp {
  const AddMemory(this.text);

  final String text;
}

class ReplaceMemory extends MemoryOp {
  const ReplaceMemory({required this.id, required this.text});

  final String id;
  final String text;
}

class DeleteMemory extends MemoryOp {
  const DeleteMemory(this.id);

  final String id;
}

class MemoryUpdateException implements Exception {
  MemoryUpdateException(this.message);

  final String message;

  @override
  String toString() => message;
}

const kMemoryLineLimit = 32;
const kMemoryLineMaxChars = 80;

AiMemory applyMemoryOps(AiMemory memory, List<MemoryOp> ops) {
  if (ops.isEmpty) {
    throw MemoryUpdateException('没有要更新的内容');
  }
  final lines = [...memory.lines];
  var nextId = memory.nextId;
  for (final op in ops) {
    switch (op) {
      case AddMemory(:final text):
        final normalized = _requireText(text);
        if (lines.length >= kMemoryLineLimit) {
          throw MemoryUpdateException('记忆已有 $kMemoryLineLimit 行，先删除或替换一行');
        }
        if (lines.any((line) => line.text == normalized)) {
          throw MemoryUpdateException('这句话已经在记忆里');
        }
        lines.add(MemoryLine(id: 'm$nextId', text: normalized));
        nextId += 1;
      case ReplaceMemory(:final id, :final text):
        final index = lines.indexWhere((line) => line.id == id);
        if (index < 0) throw MemoryUpdateException('没有 $id 这一行');
        final normalized = _requireText(text);
        final duplicate = lines.indexWhere((line) => line.text == normalized);
        if (duplicate >= 0 && duplicate != index) {
          throw MemoryUpdateException('这句话已经在另一行');
        }
        lines[index] = MemoryLine(id: id, text: normalized);
      case DeleteMemory(:final id):
        final index = lines.indexWhere((line) => line.id == id);
        if (index < 0) throw MemoryUpdateException('没有 $id 这一行');
        lines.removeAt(index);
    }
  }
  return AiMemory(lines: lines, nextId: nextId);
}

List<MemoryOp> parseMemoryOps(Object? raw) {
  if (raw is! List || raw.isEmpty) {
    throw MemoryUpdateException('ops 必须是非空数组');
  }
  if (raw.length > 8) {
    throw MemoryUpdateException('一次最多改 8 行');
  }
  final ops = <MemoryOp>[];
  for (final item in raw) {
    if (item is! Map) throw MemoryUpdateException('每一行操作必须是对象');
    ops.add(_parseOp(item));
  }
  return ops;
}

MemoryOp _parseOp(Map raw) {
  final op = raw['op'];
  final id = raw['id'];
  final text = raw['text'];
  switch (op) {
    case 'add':
      if (text is! String) throw MemoryUpdateException('add 需要 text');
      return AddMemory(text);
    case 'replace':
      if (id is! String || id.isEmpty) {
        throw MemoryUpdateException('replace 需要 id');
      }
      if (text is! String) throw MemoryUpdateException('replace 需要 text');
      return ReplaceMemory(id: id, text: text);
    case 'delete':
      if (id is! String || id.isEmpty) {
        throw MemoryUpdateException('delete 需要 id');
      }
      return DeleteMemory(id);
    default:
      throw MemoryUpdateException('op 只能是 add、replace 或 delete');
  }
}

String _requireText(String raw) {
  var text = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
  while (text.endsWith('。') || text.endsWith('！') || text.endsWith('？')) {
    text = text.substring(0, text.length - 1).trimRight();
  }
  if (text.isEmpty) throw MemoryUpdateException('记忆不能是空的');
  if (text.length > kMemoryLineMaxChars) {
    throw MemoryUpdateException('这一行超过 $kMemoryLineMaxChars 字');
  }
  return text;
}

String? _tryNormalize(String raw) {
  var text = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
  while (text.endsWith('。') || text.endsWith('！') || text.endsWith('？')) {
    text = text.substring(0, text.length - 1).trimRight();
  }
  if (text.isEmpty || text.length > kMemoryLineMaxChars) return null;
  return text;
}
