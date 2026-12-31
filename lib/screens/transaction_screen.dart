import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';

import '../app_controller.dart';
import '../engine/enrich.dart';
import '../engine/month_start.dart';
import '../model/transaction.dart';
import '../money.dart';
import '../ui/format.dart';
import '../ui/payee_logo.dart';

import 'package:onyx/onyx.dart';

import 'widgets/category_pills.dart';
import 'widgets/payee_dialogs.dart';

/// One transaction: what it counts as, its category and tags. Changes save
/// immediately.
class TransactionScreen extends StatelessWidget {
  const TransactionScreen({super.key, required this.id});

  final String id;

  Future<void> _addTag(BuildContext context, Enriched e) async {
    final app = AppScope.of(context);
    final result = await showODialog<({String tag, bool forPayee})>(
      context,
      builder: (_) => AddTagDialog(
        payee: e.payee,
        canRemember: app.canRename(e.txn),
        suggestions: app.knownTags.where((tag) => !e.tags.contains(tag)).take(8).toList(),
      ),
    );
    if (result != null && context.mounted) {
      await app.addTag(e.txn, result.tag, forPayee: result.forPayee);
    }
  }

  /// Rename the payee for all its payments. Empty result = back to bank name.
  Future<void> _rename(BuildContext context, Enriched e) async {
    final app = AppScope.of(context);
    final name = await showODialog<String>(
      context,
      builder: (_) => RenameDialog(
        original: e.originalPayee,
        current: e.renamed ? e.payee : '',
        suggestions: {...app.knownNames, ...app.knownTags}.where((n) => n != e.payee).take(10).toList(),
      ),
    );
    if (name != null && context.mounted) await app.renamePayee(e, name);
  }

  Future<void> _removeTag(BuildContext context, Enriched e, String tag) async {
    final app = AppScope.of(context);
    if (!e.ruleTags.contains(tag)) return app.removeTag(e.txn, tag);
    final ok = await showOConfirm(
      context,
      title: 'Remove #$tag?',
      message: 'It will come off every payment to ${e.payee}, not just this one.',
      confirm: 'Remove',
    );
    if (ok && context.mounted) await app.removeTag(e.txn, tag);
  }

  /// Deletes straight away; Undo brings it back as it was.
  void _delete(BuildContext context, Txn txn) {
    final app = AppScope.of(context);
    OToast.show(context, 'Payment deleted', actionLabel: 'Undo', onAction: () => app.restore(txn), duration: _undoTime);
    Navigator.pop(context);
    app.delete(txn);
  }

  void _setKind(BuildContext context, Txn txn, TxnKind kind, String label) {
    final app = AppScope.of(context);
    app.setKind(txn, kind);
    OToast.show(
      context,
      'Counts as ${label.toLowerCase()}',
      actionLabel: 'Undo',
      onAction: () => app.restore(txn),
      duration: _undoTime,
    );
  }

  static const _undoTime = Duration(seconds: 5);

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final e = app.find(id);
    if (e == null) return const OScreen(body: SizedBox.shrink());
    final t = context.colors;
    final text = context.type;
    final txn = e.txn;
    final credit = txn.direction == Direction.credit;
    final rule = app.ruleFor(txn);

    final kindOptions = credit
        ? const {
            TxnKind.income: 'Income',
            TxnKind.expense: 'Refund',
            TxnKind.selfTransfer: 'Transfer',
            TxnKind.notExpense: 'Ignore',
          }
        : const {TxnKind.expense: 'Expense', TxnKind.selfTransfer: 'Self transfer', TxnKind.notExpense: 'Not expense'};

    return OScreen(
      title: e.isRefund
          ? 'Refund'
          : credit
          ? 'Money in'
          : 'Payment',
      trailing: OIconButton(
        icon: LucideIcons.trash2,
        label: 'Delete',
        filled: true,
        size: 44,
        onPressed: () => _delete(context, txn),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(OSpace.gutter, OSpace.lg, OSpace.gutter, OSpace.xxxl),
        children: [
          Center(child: PayeeAvatar(e, size: 56, background: t.surface)),
          const SizedBox(height: OSpace.md),
          Text(
            formatMoney(txn.amountMinor, appCurrency),
            textAlign: TextAlign.center,
            style: text.display.tabular.copyWith(
              color: e.kind.excluded ? t.inkSoft : null,
              decoration: e.kind.excluded ? TextDecoration.lineThrough : null,
              decorationColor: t.inkSoft,
            ),
          ),
          const SizedBox(height: OSpace.xs),
          PayeeHeader(
            prefix: credit ? 'from' : 'to',
            e: e,
            onRename: app.canRename(txn) ? () => _rename(context, e) : null,
          ),
          const SizedBox(height: 2),
          Text(
            [friendlyTime(txn.at), if (txn.account != null) '••${txn.account}'].join(' · '),
            textAlign: TextAlign.center,
            style: text.small.copyWith(color: t.inkSoft),
          ),
          if (e.countsAsSpend || e.isRefund) ...[
            const OSectionHeader('Category', top: OSpace.xxl),
            CategoryPills(selected: e.category, onSelected: (c) => app.setCategory(txn, c)),
          ],
          const OSectionHeader('Counts as', top: OSpace.xxl),
          OSegmented<TxnKind>(
            values: kindOptions.keys.toList(),
            selected: e.kind,
            labelOf: (v) => kindOptions[v]!,
            onChanged: (kind) => _setKind(context, txn, kind, kindOptions[kind]!),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(OSpace.xs, OSpace.sm, OSpace.xs, 0),
            child: Text(_kindNote(e), style: text.small.copyWith(color: t.inkSoft)),
          ),
          if (app.canRename(txn) && !e.isRefund) ...[const SizedBox(height: OSpace.xl), _SameForAll(e: e, rule: rule)],
          if (e.countsAsSpend || txn.countMonth != null) ...[
            const SizedBox(height: OSpace.md),
            _CountMonthRow(txn: txn),
          ],
          if (e.countsAsSpend) ...[const SizedBox(height: OSpace.md), _SplitRow(e: e)],
          const OSectionHeader('Tags', top: OSpace.xxl),
          Wrap(
            spacing: OSpace.sm,
            runSpacing: OSpace.sm,
            children: [
              for (final tag in e.tags)
                _Tag(label: tag, onRemove: e.userTags.contains(tag) ? () => _removeTag(context, e, tag) : null),
              OChip(icon: LucideIcons.plus, label: 'Add tag', onTap: () => _addTag(context, e)),
            ],
          ),
          if (e.ruleTags.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(OSpace.xs, OSpace.sm, OSpace.xs, 0),
              child: Text(
                '${e.ruleTags.map((tag) => '#$tag').join(' ')} '
                '${e.ruleTags.length == 1 ? 'is' : 'are'} on all payments to ${e.payee}.',
                style: text.small.copyWith(color: t.inkSoft),
              ),
            ),
          if (txn.raw != null) ...[
            const OSectionHeader('Original message', top: OSpace.xxl),
            OInset(
              padding: const EdgeInsets.all(OSpace.lg),
              radius: ORadius.lg,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(sourceLabel(txn), style: text.small.copyWith(fontWeight: FontWeight.w600)),
                  const SizedBox(height: OSpace.xs),
                  Text(txn.raw!, style: text.body),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  static String _kindNote(Enriched e) {
    if (e.txn.kindOverride != null) return 'You set this.';
    if (e.reason != null) return 'Auto-detected: ${e.reason}.';
    return switch (e.kind) {
      TxnKind.expense => e.isRefund ? 'Taken off your spending.' : 'Counts towards your spending.',
      TxnKind.income => 'Counts as money in.',
      _ => 'Not counted as spending.',
    };
  }
}

/// Remembers this payment's category and type for every payment to the payee,
/// past and future. On only while the remembered ones match this payment, so
/// after changing the category it offers to change the others too.
class _SameForAll extends StatelessWidget {
  const _SameForAll({required this.e, required this.rule});

  final Enriched e;
  final PayeeRule? rule;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final text = context.type;
    final r = rule != null && rule!.hasClassification ? rule : null;
    final counted = !e.kind.excluded;
    final on =
        r != null &&
        (r.kind == null ? counted : r.kind == e.kind) &&
        (!counted || r.category == null || r.category == e.category);
    final what = counted ? e.category.label : e.kind.label;
    final others = r == null ? null : [?r.category?.label, ?r.kind?.label].join(', ');
    final who = '${e.txn.direction == Direction.credit ? 'from' : 'to'} ${e.payee}';

    return OCard(
      padding: const EdgeInsets.fromLTRB(OSpace.lg, OSpace.md, OSpace.lg, OSpace.md),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Use for all payments', style: text.title3),
                Text(
                  on
                      ? 'Every payment $who is $what'
                      : others != null
                      ? 'Others $who are $others'
                      : 'Make every payment $who $what',
                  style: text.small,
                ),
              ],
            ),
          ),
          const SizedBox(width: OSpace.md),
          OToggle(
            value: on,
            label: 'Use for all ${e.payee}',
            onChanged: (v) => v ? app.rememberFor(e) : app.forgetClassification(rule!.key),
          ),
        ],
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag({required this.label, this.onRemove});

  final String label;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      hint: onRemove == null ? null : 'Remove tag',
      child: OChip(label: '#$label', trailingIcon: onRemove == null ? null : LucideIcons.x, onTap: onRemove),
    );
  }
}

/// Counts this payment in the next month (bills paid on salary day), or
/// shows that it is and offers to move it back.
class _CountMonthRow extends StatelessWidget {
  const _CountMonthRow({required this.txn});

  final Txn txn;

  Future<void> _move(BuildContext context) async {
    final app = AppScope.of(context);
    final next = monthName(txn.nextMonth);
    final starts = app.wouldStartNextMonth(txn);
    await app.moveToNextMonth(txn.id);
    if (!context.mounted) return;
    // Payments made since then were saved before the month started.
    final later = startsNextMonth(txn.copyWith(countMonth: txn.nextMonth))
        ? [for (final e in app.leftBehind(txn.nextMonth)) e.txn.id]
        : const <String>[];
    if (!starts && later.isEmpty) return; // the row itself shows the move
    OToast.show(
      context,
      starts ? '$next has started' : 'Counted in $next',
      actionLabel: later.isEmpty ? null : 'Move ${later.length} more',
      onAction: later.isEmpty ? null : () => app.moveManyToNextMonth(later),
      duration: const Duration(seconds: 6),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final t = context.colors;
    final text = context.type;
    final moved = txn.countMonth != null;
    final paid = DateTime(txn.at.year, txn.at.month);
    final next = monthName(txn.nextMonth);

    return OCard(
      onTap: moved ? null : () => _move(context),
      padding: const EdgeInsets.fromLTRB(OSpace.lg, OSpace.md, OSpace.md, OSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              OFinishBox(
                color: t.raised,
                depth: ODepth.surface,
                shape: const CircleBorder(),
                child: SizedBox.square(dimension: 40, child: Icon(LucideIcons.calendarSync, size: 20, color: t.ink)),
              ),
              const SizedBox(width: OSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      moved ? 'Counts in $next · paid ${DateFormat('d MMM').format(txn.at)}' : 'Count in $next',
                      style: text.title3,
                    ),
                    if (!moved)
                      Text(
                        app.wouldStartNextMonth(txn)
                            ? 'Starts $next now. New payments count there too.'
                            : 'Paid on salary day? It belongs to $next.',
                        style: text.small.copyWith(color: t.inkSoft),
                      ),
                  ],
                ),
              ),
              if (!moved) Icon(LucideIcons.chevronRight, size: 20, color: t.inkSoft),
            ],
          ),
          if (moved)
            Align(
              alignment: Alignment.centerRight,
              child: OTextButton(onPressed: () => app.moveBack(txn.id), label: 'Move back to ${monthName(paid)}'),
            ),
        ],
      ),
    );
  }
}

/// Open this payment in Splitwise (prefilled), or show that it already was.
class _SplitRow extends StatelessWidget {
  const _SplitRow({required this.e});

  final Enriched e;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final t = context.colors;
    final text = context.type;
    final record = app.splitRecords[e.txn.id];
    if (record != null) {
      return OInset(
        padding: const EdgeInsets.fromLTRB(OSpace.lg, OSpace.sm, OSpace.sm, OSpace.sm),
        radius: ORadius.lg,
        child: Row(
          children: [
            Icon(LucideIcons.circleCheck, size: 20, color: t.positive),
            const SizedBox(width: OSpace.md),
            Expanded(child: Text('Opened in Splitwise, ${friendlyTime(record.at)}', style: text.body)),
            OTextButton(onPressed: () => app.undoSplit(e.txn.id), label: 'Undo'),
          ],
        ),
      );
    }
    return OCard(
      onTap: () => app.openInSplitwise(e.txn.id),
      padding: const EdgeInsets.fromLTRB(OSpace.lg, OSpace.md, OSpace.md, OSpace.md),
      child: Row(
        children: [
          OFinishBox(
            color: t.raised,
            depth: ODepth.surface,
            shape: const CircleBorder(),
            child: SizedBox.square(dimension: 40, child: Icon(LucideIcons.split, size: 20, color: t.ink)),
          ),
          const SizedBox(width: OSpace.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Split in Splitwise', style: text.title3),
                Text(
                  'Opens it with ${formatMoney(e.txn.amountMinor, appCurrency)} filled in',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.small.copyWith(color: t.inkSoft),
                ),
              ],
            ),
          ),
          Icon(LucideIcons.chevronRight, size: 20, color: t.inkSoft),
        ],
      ),
    );
  }
}
