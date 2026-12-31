import 'package:auto_split/app_controller.dart';
import 'package:auto_split/engine/enrich.dart';
import 'package:auto_split/engine/ingest.dart';
import 'package:auto_split/engine/insights.dart';
import 'package:auto_split/engine/month_start.dart';
import 'package:auto_split/model/category.dart';
import 'package:auto_split/model/transaction.dart';
import 'package:auto_split/sources/live_sms.dart';
import 'package:auto_split/storage/app_store.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter/foundation.dart' show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

var _n = 0;
RawMessage _sms(DateTime at, int rupees, {String account = 'XX4821'}) => RawMessage(
  source: Source.sms,
  sourceId: 'm${_n++}',
  sender: 'VM-HDFCBK',
  body: 'Rs.$rupees debited from A/c $account to VPA shop$_n@icici',
  at: at,
);

Txn _paid(DateTime at, int rupees, {bool moved = false, String account = 'XX4821'}) {
  final t = ingest(const [], [_sms(at, rupees, account: account)]).txns.single;
  return moved ? t.copyWith(countMonth: t.nextMonth) : t;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final dec = DateTime(2026, 12), jan = DateTime(2027, 1);

  group('early start', () {
    test('a move in the last ten days starts the next month, across the year', () {
      final txns = [
        _paid(DateTime(2026, 12, 28, 10), 900, moved: true),
        _paid(DateTime(2026, 12, 30, 9), 100, moved: true),
      ];
      expect(earlyStartOf(txns, jan), DateTime(2026, 12, 28, 10));
      expect(activeMonth(txns, DateTime(2026, 12, 28, 11)), jan);
      expect(activeMonth(txns, DateTime(2027, 1, 5)), jan);
      expect(activeMonth(txns, DateTime(2027, 2, 1)), DateTime(2027, 2));
      expect(firstDayOf(txns, jan), DateTime(2026, 12, 28));
    });

    test('the window is the last ten days, whatever the month length', () {
      expect(inEarlyWindow(DateTime(2026, 12, 21)), isFalse);
      expect(inEarlyWindow(DateTime(2026, 12, 22)), isTrue);
      expect(inEarlyWindow(DateTime(2027, 2, 18)), isFalse);
      expect(inEarlyWindow(DateTime(2027, 2, 19)), isTrue);
    });

    test('nothing moved, or a one-off from mid-month: the calendar decides', () {
      final now = DateTime(2026, 12, 29);
      expect(activeMonth([_paid(DateTime(2026, 12, 28), 900)], now), dec);
      expect(activeMonth([_paid(DateTime(2026, 12, 12), 900, moved: true)], now), dec);
    });

    test('only new payments since the start follow it', () {
      final salary = _paid(DateTime(2026, 12, 28, 10), 900, moved: true);
      final before = _paid(DateTime(2026, 12, 28, 9), 50);
      final after = _paid(DateTime(2026, 12, 29, 9), 60);
      final movedBack = _paid(DateTime(2026, 12, 30, 9), 70);
      final inJan = _paid(DateTime(2027, 1, 2), 80);
      final out = countNewInStartedMonth([salary, before, after, movedBack, inJan], [before.id, after.id, inJan.id]);
      expect([for (final t in out) t.countMonth], [jan, null, jan, null, null]);
    });

    test('a new payment stays put when no month started early', () {
      final t = _paid(DateTime(2026, 12, 30), 60);
      expect(countNewInStartedMonth([t], [t.id]).single.countMonth, isNull);
    });
  });

  group('insights of a month that started early', () {
    final txns = [
      _paid(DateTime(2026, 11, 1, 9), 1000),
      _paid(DateTime(2026, 12, 1, 9), 1000),
      _paid(DateTime(2026, 12, 3, 9), 500),
      _paid(DateTime(2026, 12, 4, 9), 250, account: 'XX7777'),
      _paid(DateTime(2026, 12, 29, 9), 300, moved: true),
      _paid(DateTime(2026, 12, 31, 9), 200, moved: true, account: 'XX7777'),
    ];
    final i = buildInsights(enrich(txns), jan, now: DateTime(2026, 12, 31, 20));

    test('days run from the start to the end of the month', () {
      expect(i.firstDay, DateTime(2026, 12, 29));
      expect(i.daily, hasLength(3 + 31));
      expect(i.daily.take(3), [30000, 0, 20000]);
      expect(i.daysElapsed, 3);
      expect(i.dayAt(3), jan);
    });

    test('running totals end on the total, and compare the same number of days', () {
      expect(i.running, [30000, 30000, 50000]);
      expect(i.lastRunning, hasLength(31));
      expect(i.lastRunning.last, 175000);
      expect(i.lastMonthToDate, 150000);
    });

    test('accounts add up to the month', () {
      expect(i.byAccount.fold(0, (sum, a) => sum + a.amountMinor), i.month.spentMinor);
      expect(i.byAccount.map((a) => a.amountMinor), [30000, 20000]);
    });

    test('a one-off moved from mid-month sits on the 1st', () {
      final one = buildInsights(
        enrich([_paid(DateTime(2026, 12, 12), 400, moved: true)]),
        jan,
        now: DateTime(2027, 1, 10),
      );
      expect(one.firstDay, jan);
      expect(one.daily.first, 40000);
      expect(one.daily, hasLength(31));
    });
  });

  group('usual week', () {
    test('averages each weekday over the weeks seen, one-offs left out', () {
      // Four weeks from Monday 2 Nov 2026: 100 every Monday, 50 every Friday, one laptop.
      final txns = [
        for (var w = 0; w < 4; w++) ...[
          _paid(DateTime(2026, 11, 2 + 7 * w, 9), 100),
          _paid(DateTime(2026, 11, 6 + 7 * w, 9), 50),
        ],
        _paid(DateTime(2026, 11, 10, 9), 90000),
      ];
      final i = buildInsights(enrich(txns), DateTime(2026, 11), now: DateTime(2026, 11, 29, 20));
      expect(i.byWeekday, [10000, 0, 0, 0, 5000, 0, 0]);
    });

    test('empty with under three weeks', () {
      final i = buildInsights(
        enrich([_paid(DateTime(2026, 11, 2), 100)]),
        DateTime(2026, 11),
        now: DateTime(2026, 11, 9),
      );
      expect(i.byWeekday, isEmpty);
    });
  });

  test('six months of a category or payee, by the month it counts in', () {
    final ledger = enrich([_paid(DateTime(2026, 10, 5), 100), _paid(DateTime(2026, 12, 30), 40, moved: true)]);
    final months = monthlyTotals(ledger, jan, (_) => true);
    expect(months.map((m) => m.month).first, DateTime(2026, 8));
    expect(months.map((m) => m.amountMinor), [0, 0, 10000, 0, 0, 4000]);
  });

  group('stored', () {
    late AppStore store;
    setUp(() {
      SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      store = AppStore();
      // The phone side (home screen widget) isn't here.
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('auto_spend/sms'),
        (_) async => null,
      );
    });
    tearDown(() => debugDefaultTargetPlatformOverride = null);

    test('an SMS while the app is closed counts in the started month', () async {
      await store.writeTxns([_paid(DateTime(2026, 12, 28, 10), 900, moved: true)]);
      await handleBackgroundMessage(_sms(DateTime(2026, 12, 29, 9), 120));
      final saved = await store.readTxns();
      expect(saved, hasLength(2));
      expect(saved.every((t) => t.countMonth == jan), isTrue);
    });

    test('added by hand, later ones offered, and moving all back ends it', () async {
      final app = AppController(store);
      Future<void> add(int day, String payee) =>
          app.addManual(amountMinor: 10000, payee: payee, category: Category.food, at: DateTime(2026, 12, day, 12));
      Txn named(String payee) => app.ledger.items.firstWhere((e) => e.payee == payee).txn;
      await add(28, 'Rent');
      await add(29, 'Lunch');
      expect(named('Lunch').countMonth, isNull);
      await app.moveToNextMonth(named('Rent').id);
      expect(app.leftBehind(jan).map((e) => e.payee), ['Lunch']);
      await add(30, 'Dinner');
      expect(named('Dinner').countMonth, jan);
      await add(27, 'Older');
      expect(named('Older').countMonth, isNull);

      await app.moveManyBack([named('Rent').id, named('Dinner').id]);
      await add(31, 'Late');
      expect(named('Late').countMonth, isNull);
    });
  });
}
