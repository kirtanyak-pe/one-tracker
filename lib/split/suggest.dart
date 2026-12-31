import '../engine/enrich.dart';
import 'split_models.dart';

/// Payments worth offering to split: real spending above the minimum,
/// not already split or skipped. Newest first.
List<Enriched> splitCandidates(
  Iterable<Enriched> items, {
  required Set<String> handled,
  required SplitSettings settings,
  DateTime? since,
}) =>
    items
        .where((e) =>
            e.countsAsSpend &&
            e.txn.amountMinor > settings.minMinor &&
            !handled.contains(e.txn.id) &&
            (since == null || !e.txn.at.isBefore(since)))
        .toList()
      ..sort((a, b) => b.txn.at.compareTo(a.txn.at));

/// The one payment to offer a split for right now, from those just detected.
/// Only fresh ones (≤ 30 min old), so a backfill scan never triggers it.
Enriched? notifyFor(
  Iterable<Enriched> justAdded, {
  required Set<String> handled,
  required SplitSettings settings,
  required DateTime now,
}) {
  if (!settings.notify) return null;
  return splitCandidates(
    justAdded,
    handled: handled,
    settings: settings,
    since: now.subtract(const Duration(minutes: 30)),
  ).firstOrNull;
}

/// Which of the payments just detected to announce, newest first. With
/// [everyExpense] that is all fresh spending; without it, only the one worth
/// splitting. [offerSplit] says whether the notification has a Split button.
List<({Enriched payment, bool offerSplit})> expenseAlerts(
  Iterable<Enriched> justAdded, {
  required Set<String> handled,
  required SplitSettings settings,
  required bool everyExpense,
  required DateTime now,
}) {
  final items = justAdded.toList();
  final split = notifyFor(items, handled: handled, settings: settings, now: now);
  final since = now.subtract(const Duration(minutes: 30));
  final fresh = everyExpense
      ? (items.where((e) => e.countsAsSpend && !e.txn.at.isBefore(since)).toList()
          ..sort((a, b) => b.txn.at.compareTo(a.txn.at)))
      : [?split];
  return [for (final e in fresh) (payment: e, offerSplit: e.txn.id == split?.txn.id)];
}
