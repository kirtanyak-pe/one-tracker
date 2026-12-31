import '../app_controller.dart';
import '../ui/format.dart';

/// One of your accounts or cards.
typedef Account = ({String digits, String label});

/// Your accounts that have transactions, busiest first, named after the bank
/// that texts about them ("HDFC ••4821"). Accounts you said aren't yours are left out.
List<Account> accountsOf(AppController app) {
  final ignored = app.profile.ignoredAccounts;
  final count = <String, int>{};
  final senders = <String, Map<String, int>>{};
  for (final e in app.ledger.items) {
    final a = e.txn.account;
    if (a == null || ignored.contains(a)) continue;
    count[a] = (count[a] ?? 0) + 1;
    final bank = bankOfSender(e.txn.sender);
    if (bank != null) (senders[a] ??= {}).update(bank, (n) => n + 1, ifAbsent: () => 1);
  }
  final digits = count.keys.toList()..sort((a, b) => count[b]!.compareTo(count[a]!));
  return [
    for (final a in digits)
      (
        digits: a,
        label: switch (senders[a]) {
          final s? => '${(s.entries.toList()..sort((x, y) => y.value.compareTo(x.value))).first.key} ••$a',
          null => '••$a',
        },
      ),
  ];
}
