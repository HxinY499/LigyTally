import 'package:flutter/material.dart';
import '../../../core/theme/app_theme.dart';
import '../application/ai_turn_format.dart';
import 'ai_arrival.dart';

class AiReceiptCard extends StatelessWidget {
  const AiReceiptCard({super.key, required this.receipt});
  final AiReceipt receipt;

  @override
  Widget build(BuildContext context) {
    final saved = receipt.saved;
    final colors = context.colors;
    final card = Semantics(
      liveRegion: true,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 6),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: context.radii.chipAll,
        ),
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
          ],
        ),
      ),
    );
    return saved ? AiArrival(id: 'receipt-${receipt.id}', child: card) : card;
  }
}
