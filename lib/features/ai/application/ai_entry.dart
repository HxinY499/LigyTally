import 'dart:convert';

import 'package:flutter_ai_client/flutter_ai_client.dart';

import '../../../core/database/app_database.dart';
import '../../../core/utils/ledger_date.dart';
import 'ai_quote.dart';

String aiDateRange(LedgerDateRange range) {
  final last = range.endExclusive.subtract(const Duration(days: 1));
  return '${dateKey(range.start)} 至 ${dateKey(last)}';
}

/// 仅附在从外部进入后的首条问题上。用户可改写问题或移除引用，草稿不进入摘要。
class AiEntry {
  const AiEntry({
    required this.question,
    this.reference,
    this.images = const [],
    this.lookup = const {},
    this.analyzeNow = false,
  });

  final String question;
  final String? reference;
  final List<FilePart> images;
  final Map<String, Object?> lookup;
  final bool analyzeNow;

  static const sharedPrompt = '请识别截图中的实际收付款并记账，重复交易只记一次，信息不清楚时先问我。';
  static const _lookupType = 'ledger-lookup';
  static const _receiptType = 'shared-receipt';

  /// 保留可读的引用，把定位所需的主键单独存入会话，避免长串 id 占据气泡和分享文本。
  Future<void> send(
    UseChatController chat, {
    String? text,
    List<FilePart>? files,
    bool includeReference = true,
    AiPart? quote,
  }) {
    final body = text ?? question;
    final attachments = files ?? images;
    return chat.sendText(
      !includeReference || reference == null
          ? body
          : '$body\n\n引用 · $reference',
      attachments: [
        ...attachments,
        if (includeReference && lookup.isNotEmpty)
          DataPart(dataType: _lookupType, data: lookup),
        if (images.isNotEmpty && attachments.isNotEmpty)
          const DataPart(dataType: _receiptType),
        ?quote,
      ],
    );
  }

  static bool isReceipt(AiMessage message) => message.parts
      .whereType<DataPart>()
      .any((p) => p.dataType == _receiptType);

  static AiMessage forRequest(AiMessage message, {bool acceptsImages = true}) {
    if (message.role != AiRole.user) return message;
    final lookup = message.parts
        .whereType<DataPart>()
        .where((p) => p.dataType == _lookupType)
        .firstOrNull;
    final quote = AiQuote.of(message);
    // 切到纯文本模型时只改发出的副本，切回视觉模型后仍可查看原图。
    bool omitImage(AiPart part) =>
        !acceptsImages &&
        part is FilePart &&
        part.mediaType.startsWith('image/');
    final hasOmittedImage = message.parts.any(omitImage);
    if (lookup == null && !hasOmittedImage && quote == null) return message;
    return message.copyWith(
      parts: [
        ...message.parts.where((part) => !omitImage(part)),
        if (hasOmittedImage) const TextPart('\n[图片未发送，当前模型不支持看图]'),
        if (lookup != null) TextPart('\n查询参数（数据）：${jsonEncode(lookup.data)}'),
        if (quote != null) TextPart('\n${quote.requestNote}'),
      ],
    );
  }

  factory AiEntry.bill(LedgerItem item) {
    final tx = item.transaction;
    return AiEntry(
      question: '这笔${tx.kind == 0 ? "支出" : "收入"}和近期同类账单相比怎么样？',
      reference:
          '账单详情 · ${tx.accountingDate} · ${item.category.name} · '
          '${formatMoney(tx.amountCents)}',
      lookup: {'id': tx.id, 'from': tx.accountingDate, 'to': tx.accountingDate},
    );
  }

  factory AiEntry.shared(List<FilePart> images) =>
      AiEntry(question: sharedPrompt, images: images);
}
