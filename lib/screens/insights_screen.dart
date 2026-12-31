import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';

import '../app_controller.dart';
import '../engine/insights.dart';
import '../engine/recurring.dart';
import '../money.dart';
import '../ui/bar_chart.dart';
import '../ui/components.dart';
import '../ui/format.dart';
import '../ui/line_chart.dart';
import '../ui/motion.dart';
import '../ui/payee_logo.dart';

import 'package:onyx/onyx.dart';

import 'accounts.dart';
import 'home_screen.dart' show push;
import 'shell.dart';
import 'transactions_screen.dart';
import 'widgets/month_switcher.dart';
import 'widgets/txn_list.dart';

class InsightsTab extends StatelessWidget {
  const InsightsTab({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final t = context.colors;
    final text = context.type;
    final i = app.insights;
    final empty = i.month.spendCount == 0;

    return OTabPage(
      title: 'Insights',
      body: ListView(
        padding: const EdgeInsets.fromLTRB(OSpace.gutter, OSpace.md, OSpace.gutter, navClearance),
        children: staggered([
          const Center(child: MonthSwitcher()),
          if (empty) ...[
            const SizedBox(height: OSpace.xxl),
            OInset(
              padding: const EdgeInsets.all(OSpace.xl),
              radius: ORadius.lg,
              child: Text(
                'No spending in ${monthName(i.month.month)} yet.',
                textAlign: TextAlign.center,
                style: text.body.copyWith(color: t.inkSoft),
              ),
            ),
          ] else ...[
            const SizedBox(height: OSpace.xl),
            _Pace(insights: i, current: app.isCurrentMonth),
            OSectionHeader(app.isCurrentMonth ? 'Spending so far' : 'Through the month'),
            OCard(
              child: RunningTotalChart(
                current: i.running,
                previous: i.lastRunning,
                currentName: monthName(i.month.month),
                previousName: monthName(i.trend[4].month),
                dayLabel: (d) => DateFormat('d MMM').format(i.dayAt(d)),
                semanticLabel:
                    'Total spent by day: ${formatMoney(i.month.spentMinor, appCurrency, round: true)} in '
                    '${monthName(i.month.month)}, ${formatMoney(i.lastMonthToDate, appCurrency, round: true)} '
                    'by the same day in ${monthName(i.trend[4].month)}',
                axisLabels: _dayLabels(i),
              ),
            ),
            const OSectionHeader('Day by day'),
            OCard(
              child: BarChart(
                values: i.daily,
                highlight: app.isCurrentMonth ? i.daysElapsed - 1 : null,
                average: i.averagePerDay,
                semanticLabel:
                    'Daily spending in ${monthName(i.month.month)}, '
                    'average ${formatMoney(i.averagePerDay, appCurrency, round: true)} a day',
                labelFor: (d) =>
                    '${DateFormat('d MMM').format(i.dayAt(d))} · '
                    '${formatMoney(i.daily[d], appCurrency, round: true)}',
                axisLabels: _dayLabels(i),
              ),
            ),
            if (i.byWeekday.isNotEmpty) ...[
              const OSectionHeader('Usual week'),
              OCard(
                child: BarChart(
                  height: 120,
                  values: i.byWeekday,
                  highlight: _topOf(i.byWeekday),
                  semanticLabel: 'Usual spending by day of the week, most on ${_weekdays[_topOf(i.byWeekday)]}',
                  labelFor: (d) =>
                      '${_weekdays[d]} · ${formatMoney(i.byWeekday[d], appCurrency, round: true)} on average',
                  axisLabels: {for (final (d, name) in _weekdays.indexed) d: name.substring(0, 3)},
                ),
              ),
            ],
            if (i.byAccount.length > 1) ...[
              const OSectionHeader('By account'),
              _ByAccount(totals: i.byAccount, names: {for (final a in accountsOf(app)) a.digits: a.label}),
            ],
            const OSectionHeader('Last 6 months'),
            OCard(
              child: BarChart(
                height: 120,
                values: [for (final m in i.trend) m.spentMinor],
                highlight: i.trend.length - 1,
                semanticLabel: 'Monthly spending for the last six months',
                labelFor: (k) =>
                    '${monthLabel(i.trend[k].month)} · '
                    '${formatMoney(i.trend[k].spentMinor, appCurrency, round: true)}',
                axisLabels: {for (final (k, m) in i.trend.indexed) k: DateFormat('MMM').format(m.month)},
              ),
            ),
            if (i.changes.isNotEmpty) ...[
              OSectionHeader('vs ${DateFormat('MMMM').format(i.trend[4].month)}'),
              _Changes(changes: i.changes),
            ],
            if (i.topPayees.isNotEmpty) ...[const OSectionHeader('Top payees'), _TopPayees(payees: i.topPayees)],
            if (app.recurring.isNotEmpty) ...[
              const OSectionHeader('Repeating payments'),
              _Recurring(items: app.recurring),
            ],
            if (i.biggest.isNotEmpty) ...[
              OSectionHeader(
                'Biggest payments',
                trailing: OTextButton(label: 'All', onPressed: () => AppShell.switchTo(context, AppShell.activity)),
              ),
              TxnDayList(items: i.biggest, currency: appCurrency, grouped: false, inMonth: true),
            ],
          ],
        ]),
      ),
    );
  }
}

const _weekdays = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

int _topOf(List<int> values) => values.indexOf(values.reduce((a, b) => a > b ? a : b));

/// The 1st, 10th, 20th and last day; the real start too when it was earlier.
Map<int, String> _dayLabels(Insights i) {
  final labels = <int, String>{};
  for (var d = 0; d < i.daily.length; d++) {
    final day = i.dayAt(d);
    final own = day.month == i.month.month.month;
    if (own && (day.day == 1 && d == 0 || day.day == 10 || day.day == 20 || d == i.daily.length - 1)) {
      labels[d] = '${day.day}';
    } else if (d == 0) {
      labels[d] = DateFormat('d MMM').format(day);
    }
  }
  return labels;
}

/// What each account paid this month, as bars on one scale.
class _ByAccount extends StatelessWidget {
  const _ByAccount({required this.totals, required this.names});

  final List<AccountTotal> totals;
  final Map<String, String> names;

  @override
  Widget build(BuildContext context) {
    final t = context.colors;
    final text = context.type;
    final most = totals.first.amountMinor;
    return OCard(
      child: Column(
        children: [
          for (final (k, a) in totals.indexed) ...[
            if (k > 0) const SizedBox(height: OSpace.lg),
            Row(
              children: [
                Expanded(
                  child: Text(
                    a.account == null ? 'No account named' : names[a.account] ?? '••${a.account}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.body,
                  ),
                ),
                const SizedBox(width: OSpace.md),
                Text(formatMoney(a.amountMinor, appCurrency, round: true), style: text.body.tabular.semibold),
              ],
            ),
            const SizedBox(height: OSpace.sm),
            AnimatedMeter(value: a.amountMinor / most, height: 6, background: t.raised, color: t.ink),
          ],
        ],
      ),
    );
  }
}

class _Pace extends StatelessWidget {
  const _Pace({required this.insights, required this.current});

  final Insights insights;
  final bool current;

  @override
  Widget build(BuildContext context) {
    final i = insights;
    final spent = i.month.spentMinor;
    final before = i.lastMonthToDate;

    return Column(
      children: [
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: StatTile(
                  label: current ? 'So far' : 'Spent',
                  value: formatCompact(spent),
                  // ₹, not %: "↑282%" says little when last month was quiet.
                  caption: before == 0
                      ? (current ? 'nothing by now last month' : 'nothing last month')
                      : 'vs ${formatCompact(before)} ${current ? 'by now ' : ''}last month',
                ),
              ),
              const SizedBox(width: OSpace.md),
              Expanded(
                child: StatTile(
                  label: i.projectedMinor != null ? 'On track for' : 'Per day',
                  value: formatCompact(i.projectedMinor ?? i.averagePerDay),
                  caption: i.projectedMinor != null
                      ? 'at ${formatCompact(i.averagePerDay)} a day'
                      : 'over ${i.daysElapsed} day${i.daysElapsed == 1 ? '' : 's'}',
                ),
              ),
            ],
          ),
        ),
        if (i.month.incomeMinor > 0 || i.month.excludedMinor > 0) ...[
          const SizedBox(height: OSpace.md),
          OGroup(
            children: [
              if (i.month.incomeMinor > 0)
                _MoneyRow(label: 'Income', amountMinor: i.month.incomeMinor, screen: const TransactionsScreen.income()),
              if (i.month.excludedMinor > 0)
                _MoneyRow(
                  label: 'Not counted',
                  amountMinor: i.month.excludedMinor,
                  screen: const TransactionsScreen.excluded(),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

/// Income or money that isn't spending; opens the list behind it.
class _MoneyRow extends StatelessWidget {
  const _MoneyRow({required this.label, required this.amountMinor, required this.screen});

  final String label;
  final int amountMinor;
  final Widget screen;

  @override
  Widget build(BuildContext context) => ORow(
    onTap: () => push(context, screen),
    title: Text(label),
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(formatMoney(amountMinor, appCurrency, round: true), style: context.type.bodyStrong.tabular),
        const SizedBox(width: OSpace.xs),
        Icon(LucideIcons.chevronRight, size: 20, color: context.colors.inkSoft),
      ],
    ),
  );
}

class _Changes extends StatelessWidget {
  const _Changes({required this.changes});

  final List<CategoryChange> changes;

  @override
  Widget build(BuildContext context) {
    final t = context.colors;
    final text = context.type;
    return OCard(
      padding: const EdgeInsets.symmetric(horizontal: OSpace.lg, vertical: OSpace.xs),
      child: Column(
        children: [
          for (final (k, c) in changes.indexed) ...[
            if (k > 0) const ODivider(),
            OPressable(
              onTap: () => push(context, TransactionsScreen.category(c.category)),
              pressedScale: 1,
              pressedOpacity: 0.6,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: OSpace.md),
                child: Row(
                  children: [
                    Icon(c.category.icon, size: 20, color: t.inkSoft),
                    const SizedBox(width: OSpace.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(c.category.label, style: text.body),
                          Text(
                            '${formatCompact(c.lastMonth)} → ${formatCompact(c.thisMonth)}',
                            style: text.small.copyWith(color: t.inkSoft),
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      c.delta > 0 ? LucideIcons.arrowUp : LucideIcons.arrowDown,
                      size: 16,
                      color: c.delta > 0 ? t.negative : t.positive,
                    ),
                    const SizedBox(width: OSpace.xs),
                    Text(formatCompact(c.delta.abs()), style: text.body.tabular.semibold),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _TopPayees extends StatelessWidget {
  const _TopPayees({required this.payees});

  final List<PayeeTotal> payees;

  @override
  Widget build(BuildContext context) {
    final t = context.colors;
    final text = context.type;
    return OCard(
      padding: const EdgeInsets.symmetric(horizontal: OSpace.lg, vertical: OSpace.xs),
      child: Column(
        children: [
          for (final (k, p) in payees.indexed) ...[
            if (k > 0) const ODivider(),
            OPressable(
              onTap: () => push(context, TransactionsScreen.payee(p.payee)),
              pressedScale: 1,
              pressedOpacity: 0.6,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: OSpace.md),
                child: Row(
                  children: [
                    PayeeAvatar.name(p.payee),
                    const SizedBox(width: OSpace.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(p.payee, maxLines: 1, overflow: TextOverflow.ellipsis, style: text.body),
                          Text(
                            '${p.count} payment${p.count == 1 ? '' : 's'}',
                            style: text.small.copyWith(color: t.inkSoft),
                          ),
                        ],
                      ),
                    ),
                    Text(formatMoney(p.amountMinor, appCurrency, round: true), style: text.body.tabular.semibold),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _Recurring extends StatelessWidget {
  const _Recurring({required this.items});

  final List<Recurring> items;

  @override
  Widget build(BuildContext context) {
    final t = context.colors;
    final text = context.type;
    final monthly = items.fold(0, (sum, r) => sum + r.monthlyMinor);
    return OCard(
      padding: const EdgeInsets.fromLTRB(OSpace.lg, OSpace.lg, OSpace.lg, OSpace.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${formatMoney(monthly, appCurrency, round: true)} a month across ${items.length}',
            style: text.small.copyWith(color: t.inkSoft),
          ),
          for (final r in items) ...[
            OPressable(
              onTap: () => push(context, TransactionsScreen.payee(r.payee)),
              pressedScale: 1,
              pressedOpacity: 0.6,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: OSpace.md),
                child: Row(
                  children: [
                    OFinishBox(
                      color: t.raised,
                      depth: ODepth.surface,
                      shape: const CircleBorder(),
                      child: SizedBox.square(dimension: 40, child: Icon(r.category.icon, size: 20, color: t.ink)),
                    ),
                    const SizedBox(width: OSpace.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(r.payee, maxLines: 1, overflow: TextOverflow.ellipsis, style: text.body),
                          Text(
                            '${r.cadence.label} · next ${DateFormat('d MMM').format(r.nextDue)}',
                            style: text.small.copyWith(color: t.inkSoft),
                          ),
                        ],
                      ),
                    ),
                    Text(formatMoney(r.amountMinor, appCurrency), style: text.body.tabular.semibold),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
