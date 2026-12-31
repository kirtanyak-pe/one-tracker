import '../model/transaction.dart';

/// Salary can land on the 28th, and what's paid after it belongs to the month
/// about to start. Moving one such payment to next month starts that month
/// early: the app shows it as the current one, and new payments count there
/// until the calendar catches up. Nothing extra is stored; the moved payments
/// themselves say so, so moving them all back ends it.

/// Days at the end of a month in which a move starts the next month. A single
/// payment moved from earlier on is only that: one payment moved.
const earlyStartDays = 10;

DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

/// Whether [t] was moved to the next month from the last days of its own.
bool startsNextMonth(Txn t) {
  if (t.countMonth != t.nextMonth) return false;
  return inEarlyWindow(t.at);
}

/// Whether [at] is in the last days of its month, where a move starts the next.
bool inEarlyWindow(DateTime at) => at.day > DateTime(at.year, at.month + 1, 0).day - earlyStartDays;

/// When [month] started early (the first payment moved into it), or null when
/// it starts on the 1st like any other.
DateTime? earlyStartOf(Iterable<Txn> txns, DateTime month) {
  final start = DateTime(month.year, month.month);
  DateTime? first;
  for (final t in txns) {
    if (t.countMonth != start || !startsNextMonth(t)) continue;
    if (first == null || t.at.isBefore(first)) first = t.at;
  }
  return first;
}

/// The first day of [month]: the 1st, or the day it started early.
DateTime firstDayOf(Iterable<Txn> txns, DateTime month) {
  final early = earlyStartOf(txns, month);
  return early == null ? DateTime(month.year, month.month) : _day(early);
}

/// The month to treat as the current one: next month once it started early.
DateTime activeMonth(Iterable<Txn> txns, DateTime now) {
  final next = DateTime(now.year, now.month + 1);
  final early = earlyStartOf(txns, next);
  return early != null && !early.isAfter(now) ? next : DateTime(now.year, now.month);
}

/// The day [t] falls on within the month it counts in: when it was paid, or
/// the 1st for a single payment moved from earlier in the month before.
DateTime countDayOf(Txn t) => t.countMonth == null || startsNextMonth(t) ? _day(t.at) : t.countMonth!;

/// Counts new payments in the month that already started. Only [newIds], so a
/// payment moved back by hand stays where it was put.
List<Txn> countNewInStartedMonth(List<Txn> txns, Iterable<String> newIds) {
  final ids = newIds.toSet();
  if (ids.isEmpty) return txns;
  final starts = <DateTime, DateTime?>{};
  return [
    for (final t in txns)
      if (ids.contains(t.id) &&
          t.countMonth == null &&
          switch (starts.putIfAbsent(t.nextMonth, () => earlyStartOf(txns, t.nextMonth))) {
            final start? => !t.at.isBefore(start),
            null => false,
          })
        t.copyWith(countMonth: t.nextMonth)
      else
        t,
  ];
}

/// Whole days from [a] to [b], whatever the clocks did in between.
int daysBetween(DateTime a, DateTime b) =>
    DateTime.utc(b.year, b.month, b.day).difference(DateTime.utc(a.year, a.month, a.day)).inDays;
