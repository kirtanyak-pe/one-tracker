import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';

import '../app_controller.dart';
import '../engine/enrich.dart';
import '../engine/insights.dart';
import '../model/category.dart';
import '../model/transaction.dart';
import '../money.dart';
import '../ui/bar_chart.dart';
import '../ui/format.dart';

import 'package:onyx/onyx.dart';

import 'widgets/txn_list.dart';

/// One slice of the selected month (a category, not counted, income), or all
/// payments to one payee.
class TransactionsScreen extends StatelessWidget {
  const TransactionsScreen.category(Category this.category, {super.key}) : payee = null, _mode = _Mode.category;
  const TransactionsScreen.excluded({super.key}) : category = null, payee = null, _mode = _Mode.excluded;
  const TransactionsScreen.income({super.key}) : category = null, payee = null, _mode = _Mode.income;

  /// Everything ever paid to one payee, not just this month.
  const TransactionsScreen.payee(String this.payee, {super.key}) : category = null, _mode = _Mode.payee;

  final Category? category;
  final String? payee;
  final _Mode _mode;

  bool _matches(Enriched e) => switch (_mode) {
    _Mode.category => e.spendMinor != 0 && e.category == category,
    _Mode.payee => e.spendMinor != 0 && e.payee == payee,
    _Mode.excluded => e.kind.excluded,
    _Mode.income => e.kind == TxnKind.income,
  };

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final t = context.colors;
    final text = context.type;
    final items = (_mode == _Mode.payee ? app.ledger.items : app.month.items).where(_matches).toList();
    final total = items.fold(
      0,
      (sum, e) => sum + (_mode == _Mode.category || _mode == _Mode.payee ? e.spendMinor : e.txn.amountMinor),
    );
    final months = _mode == _Mode.category || _mode == _Mode.payee
        ? monthlyTotals(app.ledger, _mode == _Mode.payee ? app.currentMonth : app.month.month, _matches)
        : const <({DateTime month, int amountMinor})>[];
    final title = switch (_mode) {
      _Mode.category => category!.label,
      _Mode.payee => payee!,
      _Mode.excluded => 'Not counted',
      _Mode.income => 'Income',
    };
    final note = switch (_mode) {
      _Mode.category || _Mode.payee => '${items.length} payment${items.length == 1 ? '' : 's'}',
      _Mode.excluded => 'Transfers, card bills and things you ignored',
      _Mode.income => 'Money in, excluding transfers between your accounts',
    };

    return OScreen(
      title: title,
      body: ListView(
        padding: const EdgeInsets.fromLTRB(OSpace.gutter, OSpace.lg, OSpace.gutter, OSpace.xxxl),
        children: [
          Text(formatMoney(total, appCurrency), textAlign: TextAlign.center, style: text.display.tabular),
          const SizedBox(height: OSpace.xs),
          Text(
            '${_mode == _Mode.payee ? 'All time' : monthLabel(app.month.month)} · $note',
            textAlign: TextAlign.center,
            style: text.small.copyWith(color: t.inkSoft),
          ),
          const SizedBox(height: OSpace.lg),
          if (months.where((m) => m.amountMinor > 0).length > 1) ...[
            OCard(
              child: BarChart(
                height: 120,
                values: [for (final m in months) m.amountMinor],
                highlight: months.length - 1,
                semanticLabel: '$title spending for the last six months',
                labelFor: (k) =>
                    '${monthLabel(months[k].month)} · ${formatMoney(months[k].amountMinor, appCurrency, round: true)}',
                axisLabels: {for (final (k, m) in months.indexed) k: DateFormat('MMM').format(m.month)},
              ),
            ),
            const SizedBox(height: OSpace.md),
          ],
          if (items.isEmpty)
            OInset(
              child: Text(
                'Nothing here this month.',
                textAlign: TextAlign.center,
                style: text.body.copyWith(color: t.inkSoft),
              ),
            )
          else
            TxnDayList(items: items, currency: appCurrency, inMonth: _mode != _Mode.payee),
        ],
      ),
    );
  }
}

enum _Mode { category, payee, excluded, income }
