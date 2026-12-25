import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/appearance/appearance.dart';
import '../../../core/database/app_database.dart';
import '../../../core/location/place_fix.dart';
import '../../../core/theme/app_density.dart';
import '../../../core/theme/app_text.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/ledger_date.dart';
import '../../../shared/widgets/app_widgets.dart';
import '../../ledger/application/providers.dart';
import '../../ledger/presentation/transaction_editor.dart';

/// 打开本次记账回执对应的账单列表。点某一笔进入现有编辑页。
Future<void> showAiSavedBillsSheet(
  BuildContext context, {
  required List<String> transactionIds,
}) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (_) => AiSavedBillsSheet(transactionIds: transactionIds),
  );
}

class AiSavedBillsSheet extends ConsumerWidget {
  const AiSavedBillsSheet({super.key, required this.transactionIds});

  final List<String> transactionIds;

  static const _maxHeightRatio = 0.72;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final grouped = ref.watch(moneyGroupedProvider);
    final database = ref.watch(databaseProvider);
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * _maxHeightRatio,
      ),
      child: Material(
        color: colors.surface,
        shape: context.radii.sheetTopShape,
        clipBehavior: Clip.antiAlias,
        child: SafeArea(
          top: false,
          child: StreamBuilder<List<LedgerItem>>(
            stream: database.watchTransactionsByIds(transactionIds),
            builder: (context, snapshot) {
              final loaded = snapshot.data;
              final byId = {
                for (final item in loaded ?? const <LedgerItem>[])
                  item.transaction.id: item,
              };
              final items = [
                for (final id in transactionIds)
                  if (byId[id] != null) byId[id]!,
              ];
              final missing = loaded == null
                  ? 0
                  : transactionIds.length - items.length;
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const _Grabber(),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 10, 20, 8),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        '本次记入的账单',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                          color: colors.ink,
                        ),
                      ),
                    ),
                  ),
                  if (snapshot.hasError)
                    const _SheetMessage('账单暂时无法读取')
                  else if (loaded == null)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 36),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else if (items.isEmpty)
                    const _SheetMessage('对应账单已删除')
                  else ...[
                    if (missing > 0)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            '有 $missing 笔已删除',
                            style: TextStyle(fontSize: 12, color: colors.muted),
                          ),
                        ),
                      ),
                    Flexible(
                      child: ListView.separated(
                        shrinkWrap: true,
                        padding: const EdgeInsets.only(bottom: 8),
                        itemCount: items.length,
                        separatorBuilder: (_, _) => Divider(
                          height: 1,
                          thickness: 0.6,
                          indent: 18 + CategoryIconBadge.large + 12,
                          endIndent: 18,
                          color: colors.lineSoft,
                        ),
                        itemBuilder: (context, index) =>
                            _BillRow(item: items[index], grouped: grouped),
                      ),
                    ),
                  ],
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _Grabber extends StatelessWidget {
  const _Grabber();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 4),
      child: Container(
        width: 36,
        height: 4,
        decoration: BoxDecoration(
          color: context.colors.line,
          borderRadius: BorderRadius.circular(2),
        ),
      ),
    );
  }
}

class _SheetMessage extends StatelessWidget {
  const _SheetMessage(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 36),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 14, color: context.colors.muted),
      ),
    );
  }
}

class _BillRow extends StatelessWidget {
  const _BillRow({required this.item, required this.grouped});

  final LedgerItem item;
  final bool grouped;

  Future<void> _openEditor(BuildContext context) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => TransactionEditor(existing: item)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final tx = item.transaction;
    final isExpense = tx.kind == 0;
    final extra = tx.locationAndNote;
    final occurredAt = DateTime.fromMillisecondsSinceEpoch(tx.occurredAt);
    final day = dateFromKey(tx.accountingDate);
    final meta = extra.isEmpty
        ? '${formatDay(day)} ${formatClock(occurredAt)}'
        : '${formatDay(day)} ${formatClock(occurredAt)} · $extra';
    return InkWell(
      onTap: () => _openEditor(context),
      highlightColor: colors.pressed,
      splashColor: colors.ripple,
      hoverColor: colors.ripple,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: 18,
          vertical: context.density.space(12),
        ),
        child: Row(
          children: [
            CategoryIconBadge.ledger(
              iconKey: item.category.iconKey,
              colors: colors,
              diameter: CategoryIconBadge.large,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    item.category.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: colors.ink,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    meta,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: colors.muted),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: MediaQuery.sizeOf(context).width * 0.42,
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  '${isExpense ? '-' : '+'}${formatMoney(tx.amountCents, grouped: grouped)}',
                  style: AppText.money(
                    16,
                    color: isExpense ? colors.expense : colors.income,
                    weight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
