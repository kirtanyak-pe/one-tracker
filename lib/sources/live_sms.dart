import '../engine/enrich.dart';
import '../engine/ingest.dart';
import '../engine/insights.dart';
import '../engine/month_start.dart';
import '../engine/summary.dart';
import '../engine/widget_data.dart';
import '../money.dart';
import '../split/suggest.dart';
import '../storage/app_store.dart';
import 'notifier.dart';
import 'splitwise_bridge.dart';
import 'widget_bridge.dart';

/// A bank SMS or payment notification arrived while One Tracker wasn't running
/// (see SmsReceiver.kt, `smsMain`). Saves it, refreshes the widget, checks
/// budgets, and posts the new-expense notification — all from storage, since
/// there's no app state in memory.
Future<void> handleBackgroundMessage(RawMessage message) async {
  final store = AppStore();
  final result = ingest(await store.readTxns(), [message]);
  if (!result.changed) return;
  final txns = countNewInStartedMonth(result.txns, result.addedIds);
  // Nothing new can still be the SMS that names the payee of a notification.
  await store.writeTxns(txns);
  if (result.added == 0) return;

  final ledger = enrich(
    txns,
    profile: await store.readProfile(),
    rules: await store.readRules(),
    autoRules: await store.readAutoRules(),
  );
  final budgets = await store.readBudgets();
  await WidgetBridge.push(widgetPeriods(ledger, budgets), last: lastPayment(ledger));

  // Budget alerts, once per threshold per month.
  if (!budgets.isEmpty) {
    final sent = await store.readSentAlerts();
    final alerts = budgetAlerts(
      summarize(ledger, activeMonth(txns, DateTime.now())),
      budgets,
      sent,
      money: (m) => formatMoney(m, appCurrency),
    );
    for (final a in alerts) {
      await Notifier.show(a.key.hashCode & 0x7fffffff, a.title, a.body);
      sent.add(a.key);
    }
    if (alerts.isNotEmpty) await store.writeSentAlerts(sent);
  }

  // The new-expense notification.
  final ids = result.addedIds.toSet();
  final settings = await store.readSplitSettings();
  final alerts = expenseAlerts(
    ledger.items.where((e) => ids.contains(e.txn.id)),
    handled: {...(await store.readSplitRecords()).keys, ...await store.readSplitSkipped()},
    settings: settings,
    everyExpense: await store.readExpenseAlerts(),
    now: DateTime.now(),
  );
  for (final a in alerts) {
    await SplitwiseBridge.showExpense(a.payment, offerSplit: a.offerSplit, groupId: settings.groupId);
  }
}
