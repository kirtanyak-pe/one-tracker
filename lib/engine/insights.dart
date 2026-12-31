import '../model/automation.dart';
import '../model/category.dart';
import 'enrich.dart';
import 'month_start.dart';
import 'summary.dart';

class CategoryChange {
  const CategoryChange(this.category, this.thisMonth, this.lastMonth);

  final Category category;
  final int thisMonth;
  final int lastMonth;

  int get delta => thisMonth - lastMonth;
}

class PayeeTotal {
  const PayeeTotal(this.payee, this.amountMinor, this.count);

  final String payee;
  final int amountMinor;
  final int count;
}

/// What was spent from one account; null is everything without one (cash, UPI
/// notifications that name no account).
typedef AccountTotal = ({String? account, int amountMinor});

/// Everything the Insights tab shows for one month.
class Insights {
  const Insights({
    required this.month,
    required this.daily,
    required this.trend,
    required this.lastMonthToDate,
    required this.projectedMinor,
    required this.changes,
    required this.topPayees,
    required this.biggest,
    required this.firstDay,
    required this.daysElapsed,
    required this.running,
    required this.lastRunning,
    required this.byWeekday,
    required this.byAccount,
  });

  final MonthSummary month;

  /// The 1st, or the day before it that the month started early.
  final DateTime firstDay;

  /// Spend per day, index 0 = [firstDay].
  final List<int> daily;

  /// Last six months' spend, oldest first (includes [month]).
  final List<MonthSummary> trend;

  /// Last month's spend up to the same day — a fair comparison mid-month.
  final int lastMonthToDate;

  /// Month-end estimate at the current pace, big one-offs left out of the pace; null for past months or too early.
  final int? projectedMinor;

  /// Biggest movers vs last month, largest absolute change first.
  final List<CategoryChange> changes;
  final List<PayeeTotal> topPayees;
  final List<Enriched> biggest;

  /// Days elapsed in [month] (all of them for past months).
  final int daysElapsed;

  /// Total spent by the end of each day so far, and of each day last month.
  final List<int> running;
  final List<int> lastRunning;

  /// Usual spend on a Monday to Sunday over the months in [trend], big
  /// one-offs left out. Empty until there are three weeks to average.
  final List<int> byWeekday;

  /// Biggest first; adds up to the month's spend.
  final List<AccountTotal> byAccount;

  int get averagePerDay => daysElapsed == 0 ? 0 : month.spentMinor ~/ daysElapsed;

  DateTime dayAt(int index) => DateTime(firstDay.year, firstDay.month, firstDay.day + index);
}

Insights buildInsights(Ledger ledger, DateTime monthStart, {DateTime? now}) {
  now ??= DateTime.now();
  final txns = [for (final e in ledger.items) e.txn];
  final month = summarize(ledger, monthStart);
  final firstDay = firstDayOf(txns, monthStart);
  final monthEnd = DateTime(monthStart.year, monthStart.month + 1);
  final days = daysBetween(firstDay, monthEnd);
  final isCurrent = activeMonth(txns, now) == month.month;
  final daysElapsed = isCurrent ? (daysBetween(firstDay, now) + 1).clamp(1, days) : days;

  final byDay = _byDay(month, firstDay, days);
  final daily = [for (final d in byDay) d < 0 ? 0 : d]; // a refund on a quiet day

  final trend = [
    for (var i = 5; i >= 0; i--) summarize(ledger, DateTime(monthStart.year, monthStart.month - i)),
  ];
  final previous = trend[4];

  final previousFirst = firstDayOf(txns, previous.month);
  final lastRunning = _running(_byDay(previous, previousFirst, daysBetween(previousFirst, month.month)));
  final lastMonthToDate = lastRunning[(daysElapsed < lastRunning.length ? daysElapsed : lastRunning.length) - 1];

  int? projected;
  if (isCurrent && daysElapsed >= 5 && daysElapsed < days) {
    projected = _projected(month, daysElapsed, days);
  }

  final thisByCat = {for (final c in month.byCategory) c.category: c.amountMinor};
  final lastByCat = {for (final c in previous.byCategory) c.category: c.amountMinor};
  final changes = [
    for (final c in {...thisByCat.keys, ...lastByCat.keys})
      CategoryChange(c, thisByCat[c] ?? 0, lastByCat[c] ?? 0),
  ].where((c) => c.delta != 0).toList()
    ..sort((a, b) => b.delta.abs().compareTo(a.delta.abs()));

  final payees = <String, (int, int)>{};
  for (final e in month.items.where((e) => e.countsAsSpend || e.isRefund)) {
    final (sum, n) = payees[e.payee] ?? (0, 0);
    payees[e.payee] = (sum + e.spendMinor, n + (e.countsAsSpend ? 1 : 0));
  }
  final topPayees = [
    for (final MapEntry(:key, :value) in payees.entries)
      if (value.$1 > 0) PayeeTotal(key, value.$1, value.$2),
  ]..sort((a, b) => b.amountMinor.compareTo(a.amountMinor));

  final biggest = month.items.where((e) => e.countsAsSpend).toList()
    ..sort((a, b) => b.txn.amountMinor.compareTo(a.txn.amountMinor));

  return Insights(
    month: month,
    daily: daily,
    trend: trend,
    lastMonthToDate: lastMonthToDate,
    projectedMinor: projected,
    changes: changes.take(4).toList(),
    topPayees: topPayees.take(5).toList(),
    biggest: biggest.take(3).toList(),
    firstDay: firstDay,
    daysElapsed: daysElapsed,
    running: _running(byDay.take(daysElapsed)),
    lastRunning: lastRunning,
    byWeekday: _byWeekday(trend, isCurrent ? now : monthEnd.subtract(const Duration(hours: 12))),
    byAccount: _byAccount(month),
  );
}

List<int> _byDay(MonthSummary month, DateTime firstDay, int days) {
  final byDay = List.filled(days, 0);
  for (final e in month.items) {
    final i = daysBetween(firstDay, countDayOf(e.txn));
    if (i >= 0 && i < days) byDay[i] += e.spendMinor;
  }
  return byDay;
}

List<int> _running(Iterable<int> byDay) {
  var sum = 0;
  return [for (final d in byDay) (sum += d) < 0 ? 0 : sum];
}

List<AccountTotal> _byAccount(MonthSummary month) {
  final totals = <String?, int>{};
  for (final e in month.items) {
    if (e.spendMinor != 0) totals[e.txn.account] = (totals[e.txn.account] ?? 0) + e.spendMinor;
  }
  return [
    for (final MapEntry(:key, :value) in totals.entries)
      if (value > 0) (account: key, amountMinor: value),
  ]..sort((a, b) => b.amountMinor.compareTo(a.amountMinor));
}

/// Average spend per weekday (Monday first) from the first payment in
/// [months] to [until], by the day it was really paid.
List<int> _byWeekday(List<MonthSummary> months, DateTime until) {
  final spends = [
    for (final m in months)
      for (final e in m.items)
        if (e.countsAsSpend) e.txn,
  ];
  if (spends.isEmpty) return const [];
  final first = spends.map((t) => t.at).reduce((a, b) => a.isBefore(b) ? a : b);
  final days = daysBetween(first, until) + 1;
  if (days < 21) return const [];

  final amounts = [for (final t in spends) t.amountMinor]..sort();
  final limit = _oneOffAbove(amounts);
  final sums = List.filled(7, 0);
  for (final t in spends) {
    if (limit == null || t.amountMinor <= limit) sums[t.at.weekday - 1] += t.amountMinor;
  }
  final counts = List.filled(7, days ~/ 7);
  for (var i = 0; i < days % 7; i++) {
    counts[(first.weekday - 1 + i) % 7]++;
  }
  return [for (var i = 0; i < 7; i++) sums[i] ~/ counts[i]];
}

/// The last six months' spend on what [test] picks (a category, a payee),
/// oldest first, ending with [month].
List<({DateTime month, int amountMinor})> monthlyTotals(
  Ledger ledger,
  DateTime month,
  bool Function(Enriched e) test,
) {
  final totals = <DateTime, int>{for (var i = 5; i >= 0; i--) DateTime(month.year, month.month - i): 0};
  for (final e in ledger.items.where(test)) {
    totals.update(DateTime(e.countAt.year, e.countAt.month), (sum) => sum + e.spendMinor, ifAbsent: () => 0);
  }
  return [
    for (final MapEntry(:key, :value) in totals.entries.take(6)) (month: key, amountMinor: value < 0 ? 0 : value),
  ];
}

/// Month-end estimate. Rent or a laptop is paid once, so payments far above
/// the usual size are added as they are; only the rest is carried forward.
int _projected(MonthSummary month, int day, int days) {
  final amounts = [
    for (final e in month.items)
      if (e.countsAsSpend) e.txn.amountMinor,
  ]..sort();
  if (amounts.isEmpty) return month.spentMinor;
  final limit = _oneOffAbove(amounts);
  final oneOff = limit == null ? 0 : amounts.where((a) => a > limit).fold(0, (sum, a) => sum + a);
  final regular = month.spentMinor - oneOff;
  return oneOff + (regular <= 0 ? 0 : (regular / day * days).round());
}

/// Payments above this are one-offs: ten times the usual size. Null while
/// there are too few of the [sorted] amounts to tell what is usual.
int? _oneOffAbove(List<int> sorted) => sorted.length < 5 ? null : sorted[sorted.length ~/ 2] * 10;

/// A budget threshold that was just crossed.
class BudgetAlert {
  const BudgetAlert({required this.key, required this.title, required this.body});

  /// "2026-10:monthly:80" — sent once per month per threshold.
  final String key;
  final String title;
  final String body;
}

/// Thresholds crossed this month that haven't been announced yet.
List<BudgetAlert> budgetAlerts(
  MonthSummary month,
  Budgets budgets,
  Set<String> alreadySent, {
  required String Function(int minor) money,
}) {
  final period = '${month.month.year}-${month.month.month.toString().padLeft(2, '0')}';
  final alerts = <BudgetAlert>[];

  void check(String id, String name, int spent, int? limit) {
    if (limit == null || limit <= 0) return;
    for (final pct in const [100, 80]) {
      if (spent * 100 < limit * pct) continue;
      final key = '$period:$id:$pct';
      if (!alreadySent.contains(key)) {
        alerts.add(BudgetAlert(
          key: key,
          title: pct == 100 ? '$name budget used up' : '$name budget at $pct%',
          body: '${money(spent)} of ${money(limit)} spent this month',
        ));
      }
      break; // only the highest threshold reached
    }
  }

  check('monthly', 'Monthly', month.spentMinor, budgets.monthlyMinor);
  for (final c in month.byCategory) {
    check(c.category.name, c.category.label, c.amountMinor, budgets.byCategory[c.category]);
  }
  return alerts;
}
