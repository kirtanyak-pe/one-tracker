import 'package:auto_split/engine/enrich.dart';
import 'package:auto_split/engine/ingest.dart';
import 'package:auto_split/engine/insights.dart';
import 'package:auto_split/engine/parser.dart';
import 'package:auto_split/engine/summary.dart';
import 'package:auto_split/model/transaction.dart';
import 'package:auto_split/sources/sms_source.dart';
import 'package:auto_split/split/split_models.dart';
import 'package:auto_split/split/suggest.dart';
import 'package:flutter_test/flutter_test.dart';

final _now = DateTime(2026, 12, 20, 12);

RawMessage _sms(String body, {DateTime? at}) => SmsSource.liveMessage(sender: 'VM-HDFCBK', body: body, at: at ?? _now);

RawMessage _note(String body, {DateTime? at, int id = 1}) => SmsSource.incoming(
  kind: 'notification',
  sender: 'com.google.android.apps.nbu.paisa.user',
  body: body,
  at: at ?? _now,
  notificationId: id,
);

Ledger _enrich(List<RawMessage> messages) => enrich(ingest(const [], messages).txns);

void main() {
  group('real payments that used to be skipped', () {
    final cases = {
      'Rs 450.00 debited from A/c XX4821 to SWIGGY on 05-12-26. Not you? Raise a request in the app': 45000,
      'Rs 899 spent on HDFC Bank Card XX1234 at THE OFFER STORE on 05-12-26': 89900,
      'EMI of Rs 12,500 for loan XX9911 has been debited from A/c XX4821 on 05-12-26': 1250000,
      'Rs 649 debited from A/c XX4821 towards E-mandate for NETFLIX': 64900,
      'Rs 120 debited from A/c XX4821 to CHAI POINT. View statement in the app': 12000,
      'Rs 120 debited from A/c XX4821 to CHAI POINT. Never share your OTP with anyone': 12000,
    };
    cases.forEach((text, amount) {
      test(text, () {
        final p = parseMessage(text)!;
        expect(p.amountMinor, amount);
        expect(p.direction, Direction.debit);
      });
    });
  });

  group('still ignored', () {
    for (final text in [
      '482913 is OTP for Rs 1,999 spent at AMAZON on card XX1234',
      'Rs 500 credited to your store wallet. Shop now',
      'Rs 199 will be debited on 12 Dec for Netflix e-mandate',
      'Your refund of Rs 499 has been initiated',
      'Payment of Rs 500 to ZOMATO failed. Amount debited will be reversed',
      'Personal loan offer: Rs 5,00,000 credited in minutes. You are eligible',
    ]) {
      test(text, () => expect(parseMessage(text), isNull));
    }
  });

  group('who and which way', () {
    test('a friend paying you is money received', () {
      final p = parseMessage('Asha paid you ₹200')!;
      expect(p.direction, Direction.credit);
      expect(p.counterparty, 'Asha');
    });
    test('a shop confirming your payment is a payment', () {
      expect(parseMessage('We have received your payment of Rs 649')!.direction, Direction.debit);
    });
    test('the name ends at the line break', () {
      expect(parseMessage('Paid ₹60 to Chai Point\nTap to view')!.counterparty, 'Chai Point');
    });
    test('the name ends at a date', () {
      expect(parseMessage('UPI Mandate: Sent Rs.199 from HDFC Bank A/c 4821 To NETFLIX 05/12/26')!.counterparty, 'Netflix');
    });
  });

  group('ingest', () {
    test('a stored "paid you" payment turns into money received', () {
      final wrong = ingest(const [], [_note('Asha paid you ₹200')]).txns.single;
      final stored = Txn.fromJson({...wrong.toJson(), 'direction': 'debit'});
      expect(stored.direction, Direction.debit);
      expect(reparseAll([stored]).single.direction, Direction.credit);
    });
    test('SMS and notification of one payment are saved once', () {
      final r = ingest(const [], [
        _note('Paid ₹60 to Chai Point'),
        _sms('Rs 60.00 debited from A/c XX4821 to VPA chai@ybl on 20-12-26', at: _now.add(const Duration(seconds: 20))),
      ]);
      expect(r.txns, hasLength(1));
      expect(r.changed, isTrue);
    });
    test('the same notification heard twice is saved once', () {
      final once = ingest(const [], [_note('Paid ₹60 to Chai Point')]);
      final twice = ingest(once.txns, [_note('Paid ₹60 to Chai Point')]);
      expect(twice.txns, hasLength(1));
      expect(twice.changed, isFalse);
    });
    test('a message without a payment changes nothing', () {
      expect(ingest(const [], [_note('Your order is on the way')]).changed, isFalse);
    });
  });

  group('refunds', () {
    final items = _enrich([
      _sms('Rs 999 spent on HDFC Bank Card XX1234 at AMAZON on 10-12-26', at: DateTime(2026, 12, 10)),
      _sms('Rs 300 spent on HDFC Bank Card XX1234 at ZOMATO on 12-12-26', at: DateTime(2026, 12, 12)),
      _sms('Refund of Rs 499 credited to your A/c XX1234 from AMAZON', at: DateTime(2026, 12, 15)),
    ]);
    test('come off spending, in the same category, and are not income', () {
      final m = summarize(items, DateTime(2026, 12));
      expect(m.spentMinor, 99900 + 30000 - 49900);
      expect(m.incomeMinor, 0);
      final refund = items.items.singleWhere((e) => e.isRefund);
      expect(refund.category, items.items.firstWhere((e) => e.txn.amountMinor == 99900).category);
      expect(m.spendCount, 2);
    });
    test('plain money received stays income', () {
      final m = summarize(_enrich([_sms('Rs 5000 credited to A/c XX4821 by NEFT from ACME')]), DateTime(2026, 12));
      expect(m.incomeMinor, 500000);
      expect(m.spentMinor, 0);
    });
  });

  test('one big payment does not inflate the month-end estimate', () {
    final items = _enrich([
      for (var d = 1; d <= 10; d++)
        _sms('Rs ${200 + d} spent on HDFC Bank Card XX1234 at CAFE $d', at: DateTime(2026, 12, d, 9)),
      _sms('Rs 40000 debited from A/c XX4821 to LANDLORD', at: DateTime(2026, 12, 2)),
    ]);
    final i = buildInsights(items, DateTime(2026, 12), now: DateTime(2026, 12, 10, 20));
    expect(i.projectedMinor, lessThan(5000000));
  });

  group('expense alerts', () {
    final items = _enrich([
      _note('Paid ₹60 to Chai Point', at: _now.subtract(const Duration(minutes: 2))),
      _note('Paid ₹900 to Pizza Place', at: _now.subtract(const Duration(minutes: 1)), id: 2),
      _note('Asha paid you ₹200', id: 3),
      _note('Paid ₹75 to Old Shop', at: _now.subtract(const Duration(hours: 3)), id: 4),
    ]);
    List<({Enriched payment, bool offerSplit})> alerts({required bool every}) => expenseAlerts(
      items.items,
      handled: const {},
      settings: const SplitSettings(),
      everyExpense: every,
      now: _now,
    );
    test('every fresh expense, newest first, and never money received', () {
      expect(alerts(every: true).map((a) => a.payment.txn.amountMinor), [90000, 6000]);
    });
    test('small ones have no Split button', () {
      expect(alerts(every: true).map((a) => a.offerSplit).last, isFalse);
    });
    test('switched off, only one worth splitting is left', () {
      expect(alerts(every: false).length, lessThanOrEqualTo(1));
    });
  });
}
