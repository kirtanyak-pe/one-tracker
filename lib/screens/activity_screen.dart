import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../app_controller.dart';
import '../engine/enrich.dart';
import '../model/category.dart';
import '../model/transaction.dart';
import '../money.dart';
import '../ui/format.dart';

import 'package:onyx/onyx.dart';

import 'accounts.dart';
import 'shell.dart';
import 'widgets/txn_list.dart';

/// Which kind of payments to show; [quick] ones are in the pill row, the rest
/// in the Filters sheet.
enum _Show {
  spent('Spent', quick: true),
  income('Income', quick: true),
  toSplit('To split', quick: true),
  big('Big'),
  excluded('Not counted');

  const _Show(this.label, {this.quick = false});

  final String label;
  final bool quick;
}

enum _When {
  thisMonth('This month'),
  lastMonth('Last month'),
  threeMonths('Last 3 months');

  const _When(this.label);

  final String label;

  /// By the month a payment counts in; [month] is the current one.
  bool has(DateTime countAt, DateTime month) => switch (this) {
    thisMonth => !countAt.isBefore(month),
    lastMonth => countAt.isBefore(month) && !countAt.isBefore(DateTime(month.year, month.month - 1)),
    threeMonths => !countAt.isBefore(DateTime(month.year, month.month - 2)),
  };
}

enum _Sort {
  newest('Newest first'),
  oldest('Oldest first'),
  highest('Highest amount'),
  lowest('Lowest amount');

  const _Sort(this.label);

  final String label;

  bool get byAmount => this == highest || this == lowest;

  /// [items] come newest first.
  List<Enriched> apply(List<Enriched> items) => switch (this) {
    newest => items,
    oldest => items.reversed.toList(),
    highest => [...items]..sort((a, b) => b.txn.amountMinor.compareTo(a.txn.amountMinor)),
    lowest => [...items]..sort((a, b) => a.txn.amountMinor.compareTo(b.txn.amountMinor)),
  };
}

/// One month of results, in the order picked.
typedef _MonthSection = ({DateTime month, List<Enriched> items, int totalMinor});

/// What Activity is narrowed to; null means everything.
typedef _Filters = ({_Show? show, String? account, Category? category, _When? when});

const _Filters _none = (show: null, account: null, category: null, when: null);

/// Every transaction, all months, searchable.
class ActivityTab extends StatefulWidget {
  const ActivityTab({super.key});

  static final _searchRequests = ValueNotifier<int>(0);

  /// Puts the cursor in the search box (Home's Search shortcut).
  static void focusSearch() => _searchRequests.value++;

  @override
  State<ActivityTab> createState() => _ActivityTabState();
}

class _ActivityTabState extends State<ActivityTab> {
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  var _filters = _none;
  var _sort = _Sort.newest;

  @override
  void initState() {
    super.initState();
    ActivityTab._searchRequests.addListener(_focus);
    // Opened via Search before this tab was ever built.
    if (ActivityTab._searchRequests.value > 0) WidgetsBinding.instance.addPostFrameCallback((_) => _focus());
  }

  void _focus() {
    if (mounted) _searchFocus.requestFocus();
  }

  bool _matches(Enriched e, _Filters f, String q, AppController app, Set<String> toSplit) {
    final ok = switch (f.show) {
      null => true,
      _Show.spent => e.countsAsSpend || e.isRefund,
      _Show.income => e.kind == TxnKind.income,
      _Show.toSplit => toSplit.contains(e.txn.id),
      _Show.big => e.countsAsSpend && e.txn.amountMinor > (app.profile.reviewAboveMinor ?? 500000),
      _Show.excluded => e.kind.excluded,
    };
    if (!ok) return false;
    if (f.account != null && e.txn.account != f.account) return false;
    if (f.category != null && (e.spendMinor == 0 || e.category != f.category)) return false;
    if (f.when != null && !f.when!.has(e.countAt, app.currentMonth)) return false;
    if (q.isEmpty) return true;
    final amount = (e.txn.amountMinor / 100).toStringAsFixed(0);
    return e.payee.toLowerCase().contains(q) ||
        e.originalPayee.toLowerCase().contains(q) ||
        e.category.label.toLowerCase().contains(q) ||
        e.tags.any((tag) => tag.toLowerCase().contains(q)) ||
        amount.contains(q) ||
        (e.txn.raw?.toLowerCase().contains(q) ?? false);
  }

  @override
  void dispose() {
    ActivityTab._searchRequests.removeListener(_focus);
    _searchFocus.dispose();
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final t = context.colors;
    final text = context.type;
    final q = _search.text.trim().toLowerCase().replaceAll('#', '');
    final accounts = accountsOf(app);
    // An account that dropped out (marked "not yours") stops filtering.
    if (_filters.account != null && !accounts.any((a) => a.digits == _filters.account)) {
      _filters = (show: _filters.show, account: null, category: _filters.category, when: _filters.when);
    }
    final f = _filters;
    final toSplit = {for (final e in app.splitTodo) e.txn.id};
    List<Enriched> find(_Filters f) => app.ledger.items.where((e) => _matches(e, f, q, app, toSplit)).toList();
    final results = find(f);
    // Received or not counted: the amounts themselves. Otherwise what was spent.
    int sum(Iterable<Enriched> items) => items.fold(
      0,
      (sum, e) => sum + (f.show == _Show.income || f.show == _Show.excluded ? e.txn.amountMinor : e.spendMinor),
    );
    final total = sum(results);
    final months = _sections(results, sum);
    // Filters with no pill of their own in the row.
    final hidden = [f.show != null && !f.show!.quick, f.category != null, f.when != null].where((on) => on).length;

    void openSort() => showOSheet<void>(
      context,
      builder: (_) => _SortSheet(initial: _sort, onChanged: (v) => setState(() => _sort = v)),
    );

    Future<void> openFilters() async {
      final next = await showOSheet<_Filters>(
        context,
        builder: (_) => _FiltersSheet(
          initial: f,
          accounts: accounts,
          bigLabel: app.profile.reviewAboveMinor == null
              ? _Show.big.label
              : 'Over ${formatCompact(app.profile.reviewAboveMinor!)}',
          countOf: (f) => find(f).length,
        ),
      );
      if (next != null && mounted) setState(() => _filters = next);
    }

    return OTabPage(
      title: 'Activity',
      divider: false, // the pinned month draws it
      // Header widgets, then day cards built lazily as you scroll (a year
      // of payments would otherwise build hundreds of rows up front).
      body: CustomScrollView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(OSpace.gutter, OSpace.md, OSpace.gutter, 0),
            sliver: SliverList.list(
              children: [
                OField(
                  controller: _search,
                  focusNode: _searchFocus,
                  textInputAction: TextInputAction.search,
                  placeholder: 'Search payee, #tag or amount',
                  prefixIcon: LucideIcons.search,
                  suffix: _search.text.isEmpty
                      ? null
                      : OIconButton(
                          label: 'Clear',
                          icon: LucideIcons.x,
                          size: 32,
                          iconSize: 18,
                          onPressed: () => setState(_search.clear),
                        ),
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: OSpace.md),
                // One row: the sheet first, then the pills used most. Tap a
                // chosen pill again to clear it.
                SizedBox(
                  height: 44,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    clipBehavior: Clip.none,
                    children: [
                      for (final chip in [
                        OChip(
                          icon: LucideIcons.listFilter,
                          label: hidden == 0 ? 'Filters' : 'Filters, $hidden on',
                          selected: hidden > 0,
                          onTap: openFilters,
                        ),
                        if (accounts.length > 1)
                          for (final a in accounts)
                            OChip(
                              label: a.label,
                              selected: f.account == a.digits,
                              onTap: () => setState(
                                () => _filters = (
                                  show: f.show,
                                  account: f.account == a.digits ? null : a.digits,
                                  category: f.category,
                                  when: f.when,
                                ),
                              ),
                            ),
                        for (final show in _Show.values.where((v) => v.quick))
                          OChip(
                            label: show.label,
                            selected: f.show == show,
                            onTap: () => setState(
                              () => _filters = (
                                show: f.show == show ? null : show,
                                account: f.account,
                                category: f.category,
                                when: f.when,
                              ),
                            ),
                          ),
                      ])
                        Padding(
                          padding: const EdgeInsets.only(right: OSpace.sm),
                          child: Center(child: chip),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: OSpace.xs),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        results.isEmpty
                            ? 'Nothing matches'
                            : [
                                '${results.length} transaction${results.length == 1 ? '' : 's'}',
                                // A total across spending, income and transfers means nothing.
                                if ((f != _none || q.isNotEmpty) && total > 0)
                                  formatMoney(total, appCurrency, round: true),
                              ].join(', '),
                        style: text.small.copyWith(color: t.inkSoft),
                      ),
                    ),
                    if (results.length > 1)
                      OTextButton(label: _sort.label, icon: LucideIcons.arrowUpDown, onPressed: openSort)
                    else
                      const SizedBox(height: 44),
                  ],
                ),
                if (results.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: OSpace.lg),
                    child: OInset(
                      padding: const EdgeInsets.all(OSpace.xl),
                      radius: ORadius.lg,
                      child: Text(
                        q.isEmpty ? 'No transactions here yet.' : 'Try a payee name, #tag or an amount like 450.',
                        textAlign: TextAlign.center,
                        style: text.body.copyWith(color: t.inkSoft),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          for (final m in months)
            SliverMainAxisGroup(
              key: ValueKey(m.month),
              slivers: [
                SliverLayoutBuilder(
                  builder: (_, box) => PinnedHeaderSliver(
                    child: _MonthHeader(month: m.month, totalMinor: m.totalMinor, pinned: box.scrollOffset > 0),
                  ),
                ),
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(OSpace.gutter, 0, OSpace.gutter, OSpace.xl),
                  sliver: _sort.byAmount ? _rows(m.items) : _days(groupByDay(m.items)),
                ),
              ],
            ),
          const SliverPadding(padding: EdgeInsets.only(bottom: navClearance)),
        ],
      ),
    );
  }

  /// [results] (newest first) split by the month they count in.
  List<_MonthSection> _sections(List<Enriched> results, int Function(Iterable<Enriched>) sum) {
    final byMonth = <DateTime, List<Enriched>>{};
    for (final e in results) {
      (byMonth[DateTime(e.countAt.year, e.countAt.month)] ??= []).add(e);
    }
    final months = byMonth.keys.toList()..sort((a, b) => _sort == _Sort.oldest ? a.compareTo(b) : b.compareTo(a));
    return [for (final m in months) (month: m, items: _sort.apply(byMonth[m]!), totalMinor: sum(byMonth[m]!))];
  }

  Widget _days(List<({String label, List<Enriched> items})> days) => SliverList.builder(
    itemCount: days.length,
    itemBuilder: (context, i) => TxnDayCard(
      label: days[i].label,
      items: days[i].items,
      currency: appCurrency,
      index: i,
      showTotal: true,
      inMonth: true,
      tight: i == 0,
    ),
  );

  /// Sorted by amount there are no days to head, so it's one card.
  Widget _rows(List<Enriched> items) => OSliverCard(
    sliver: SliverList.separated(
      itemCount: items.length,
      separatorBuilder: (_, _) => const ODivider(indent: 72),
      itemBuilder: (_, i) => TxnRow(e: items[i], currency: appCurrency, inMonth: true, showDate: true),
    ),
  );
}

/// "December 2026  ₹42,310": stays under the title while its month scrolls.
class _MonthHeader extends StatelessWidget {
  const _MonthHeader({required this.month, required this.totalMinor, required this.pinned});

  final DateTime month;
  final int totalMinor;
  final bool pinned;

  @override
  Widget build(BuildContext context) {
    final text = context.type;
    return Semantics(
      header: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: context.colors.canvas,
          border: Border(bottom: BorderSide(color: pinned ? context.colors.line : context.colors.canvas)),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            OSpace.gutter + OSpace.xs,
            OSpace.md,
            OSpace.gutter + OSpace.xs,
            OSpace.md,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Expanded(child: Text(monthLabel(month), style: text.title2)),
              if (totalMinor > 0) Text(formatMoney(totalMinor, appCurrency, round: true), style: text.title3.tabular),
            ],
          ),
        ),
      ),
    );
  }
}

/// How the list is ordered. A choice shows in the list behind straight away.
class _SortSheet extends StatefulWidget {
  const _SortSheet({required this.initial, required this.onChanged});

  final _Sort initial;
  final ValueChanged<_Sort> onChanged;

  @override
  State<_SortSheet> createState() => _SortSheetState();
}

class _SortSheetState extends State<_SortSheet> {
  late var _picked = widget.initial;

  @override
  Widget build(BuildContext context) => OSheetBody(
    title: 'Sort by',
    subtitle: 'Applies inside each month.',
    actions: [OButton(label: 'Done', expand: true, onPressed: () => Navigator.pop(context))],
    child: OGroup(
      children: [
        for (final v in _Sort.values)
          Semantics(
            selected: v == _picked,
            child: ORow(
              title: Text(v.label),
              onTap: () {
                setState(() => _picked = v);
                widget.onChanged(v);
              },
              trailing: v == _picked ? Icon(LucideIcons.check, size: 20, color: context.colors.ink) : null,
            ),
          ),
      ],
    ),
  );
}

/// Everything Activity can be narrowed by, applied together on the button.
class _FiltersSheet extends StatefulWidget {
  const _FiltersSheet({required this.initial, required this.accounts, required this.bigLabel, required this.countOf});

  final _Filters initial;
  final List<Account> accounts;
  final String bigLabel;
  final int Function(_Filters filters) countOf;

  @override
  State<_FiltersSheet> createState() => _FiltersSheetState();
}

class _FiltersSheetState extends State<_FiltersSheet> {
  late var _f = widget.initial;

  @override
  Widget build(BuildContext context) {
    final f = _f;
    final count = widget.countOf(f);
    return OSheetBody(
      title: 'Filters',
      actions: [
        OButton(
          label: count == 0 ? 'Nothing matches' : 'Show $count payment${count == 1 ? '' : 's'}',
          expand: true,
          onPressed: count == 0 ? null : () => Navigator.pop(context, f),
        ),
        if (f != _none) OButton.ghost(label: 'Clear all', expand: true, onPressed: () => Navigator.pop(context, _none)),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _Choices(
            title: 'Show',
            first: true,
            options: {for (final v in _Show.values) v: v == _Show.big ? widget.bigLabel : v.label},
            selected: f.show,
            onChanged: (v) => setState(() => _f = (show: v, account: f.account, category: f.category, when: f.when)),
          ),
          _Choices(
            title: 'Date',
            options: {for (final v in _When.values) v: v.label},
            selected: f.when,
            onChanged: (v) => setState(() => _f = (show: f.show, account: f.account, category: f.category, when: v)),
          ),
          if (widget.accounts.length > 1)
            _Choices(
              title: 'Account',
              options: {for (final a in widget.accounts) a.digits: a.label},
              selected: f.account,
              onChanged: (v) => setState(() => _f = (show: f.show, account: v, category: f.category, when: f.when)),
            ),
          _Choices(
            title: 'Category',
            options: {for (final c in Category.spending) c: c.label},
            selected: f.category,
            onChanged: (v) => setState(() => _f = (show: f.show, account: f.account, category: v, when: f.when)),
          ),
        ],
      ),
    );
  }
}

/// One group of pills; tapping the chosen one clears it.
class _Choices<T extends Object> extends StatelessWidget {
  const _Choices({
    required this.title,
    required this.options,
    required this.selected,
    required this.onChanged,
    this.first = false,
  });

  final String title;
  final Map<T, String> options;
  final T? selected;
  final ValueChanged<T?> onChanged;
  final bool first;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      OSectionHeader(title, top: first ? 0 : OSpace.xl),
      Wrap(
        spacing: OSpace.sm,
        runSpacing: OSpace.sm,
        children: [
          for (final o in options.entries)
            OChip(
              label: o.value,
              selected: o.key == selected,
              onTap: () => onChanged(o.key == selected ? null : o.key),
            ),
        ],
      ),
    ],
  );
}
