import 'package:flutter/material.dart';
import 'package:forui/forui.dart';

import '../../../core/theme/app_theme.dart';
import '../application/ai_turn_format.dart';
import 'ai_arrival.dart';
import 'ai_saved_bills_sheet.dart';

class AiReceiptCard extends StatelessWidget {
  const AiReceiptCard({
    super.key,
    required this.receipt,
    this.interactive = true,
  });

  final AiReceipt receipt;

  /// 分享长图和多选态只做展示，不出现可点箭头。
  final bool interactive;

  @override
  Widget build(BuildContext context) {
    final saved = receipt.saved;
    final colors = context.colors;
    final canOpen = interactive && receiptCanOpen(receipt);
    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            saved ? Icons.check_circle_outline : Icons.info_outline,
            size: 17,
            color: saved
                ? colors.action
                : !receipt.warning
                ? colors.muted
                : colors.danger,
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              receipt.label,
              style: TextStyle(color: colors.ink, fontSize: 14),
            ),
          ),
          if (canOpen) ...[
            const SizedBox(width: 4),
            Icon(FLucideIcons.chevronRight, size: 14, color: colors.faint),
          ],
        ],
      ),
    );
    final card = Semantics(
      liveRegion: true,
      button: canOpen,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Material(
          color: colors.surface,
          borderRadius: context.radii.chipAll,
          clipBehavior: Clip.antiAlias,
          child: canOpen
              ? InkWell(
                  onTap: () => showAiSavedBillsSheet(
                    context,
                    transactionIds: receipt.transactionIds,
                  ),
                  borderRadius: context.radii.chipAll,
                  highlightColor: colors.pressed,
                  splashColor: colors.ripple,
                  hoverColor: colors.ripple,
                  child: content,
                )
              : content,
        ),
      ),
    );
    return saved ? AiArrival(id: 'receipt-${receipt.id}', child: card) : card;
  }
}
