import '../data/ai_timeline_store.dart';
import 'ai_entry.dart';
import 'ai_turn_format.dart';

/// 聊天记录列表上这一轮该显示的标题。默认识图提示不直接铺在标题上。
({String title, bool image}) historyTitle(HistoryEntry row) {
  final question = row.question.trim();
  final imageTurn =
      row.images && (question.isEmpty || question == AiEntry.sharedPrompt);
  if (!imageTurn) {
    return (title: question.isEmpty ? '图片消息' : question, image: row.images);
  }
  final summary = _imageSummary(row.answer);
  return (title: summary ?? '图片记账', image: true);
}

String? _imageSummary(String answer) {
  final plain = plainAnswerText(answer)?.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (plain == null || plain.isEmpty) return null;
  final amount = RegExp(r'¥\s*\d+(?:\.\d+)?').firstMatch(plain);
  if (amount == null) return chatClip(plain, 22);
  final start = (amount.start - 10).clamp(0, plain.length);
  final slice = plain.substring(start, (amount.end + 4).clamp(0, plain.length));
  return chatClip(slice.trim(), 22);
}
