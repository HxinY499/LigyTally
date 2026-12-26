import 'dart:convert';

import 'package:flutter_ai_client/flutter_ai_client.dart';

import 'ai_message_share.dart';
import 'ai_turn_format.dart';

String _clip(String text, int limit) => text.length <= limit
    ? text
    : '${String.fromCharCodes(text.runes.take(limit))}…';

/// 用户消息上附着的引用。展示、落库和发给模型都读这一份。
const kMessageQuoteType = 'message-quote';

class AiQuote {
  const AiQuote({
    required this.messageId,
    required this.role,
    required this.preview,
    required this.text,
    this.seq,
  });

  final String messageId;
  final int? seq;
  final String role;
  final String preview;
  final String text;

  bool get assistant => role == 'assistant';
  String get speaker => assistant ? '芝麻' : '你';

  DataPart get part => DataPart(dataType: kMessageQuoteType, data: toJson());

  Map<String, Object?> toJson() => {
    'messageId': messageId,
    if (seq != null) 'seq': seq,
    'role': role,
    'preview': preview,
    'text': text,
  };

  String encode() => jsonEncode(toJson());

  static AiQuote? of(AiMessage message) {
    for (final part in message.parts) {
      if (part is DataPart && part.dataType == kMessageQuoteType) {
        return fromMap(part.data);
      }
    }
    return null;
  }

  static AiQuote? decode(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      return fromMap(decoded.cast<String, Object?>());
    } on Object {
      return null;
    }
  }

  static AiQuote? fromMap(Map<String, Object?> data) {
    final messageId = data['messageId'];
    final role = data['role'];
    final preview = data['preview'];
    final text = data['text'];
    if (messageId is! String ||
        messageId.isEmpty ||
        role is! String ||
        preview is! String ||
        text is! String) {
      return null;
    }
    final seq = data['seq'];
    return AiQuote(
      messageId: messageId,
      seq: seq is int ? seq : (seq is num ? seq.round() : null),
      role: role == 'assistant' ? 'assistant' : 'user',
      preview: preview,
      text: text,
    );
  }

  static AiMessage attach(AiMessage message, AiQuote quote) {
    if (of(message) != null) return message;
    return message.copyWith(parts: [...message.parts, quote.part]);
  }

  /// 发给模型的显式引用，避免原消息滑出窗口后指代落空。
  String get requestNote => '引用 · $speaker：$text';

  static AiQuote? fromUser(AiMessage message, {int? seq}) {
    if (message.role != AiRole.user) return null;
    final text = userShareText(message);
    final images = message.parts.any(
      (part) => part is FilePart && part.mediaType.startsWith('image/'),
    );
    final body = (text ?? (images ? '图片' : message.text)).trim();
    if (body.isEmpty) return null;
    return AiQuote(
      messageId: message.id,
      seq: seq,
      role: 'user',
      preview: _clip(body.replaceAll(RegExp(r'\s+'), ' '), 42),
      text: _clip(body, 1200),
    );
  }

  static AiQuote? fromAssistant(List<AiMessage> turn, {int? seq}) {
    if (turn.isEmpty) return null;
    final answer = splitAssistantTurn(turn).answer?.text.trim() ?? '';
    final plain = (plainAnswerText(answer) ?? answer).trim();
    if (plain.isEmpty) return null;
    return AiQuote(
      messageId: turn.first.id,
      seq: seq,
      role: 'assistant',
      preview: _clip(plain.replaceAll(RegExp(r'\s+'), ' '), 42),
      text: _clip(plain, 1200),
    );
  }
}
