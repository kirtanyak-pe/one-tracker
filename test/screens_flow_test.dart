import 'package:auto_split/app_controller.dart';
import 'package:auto_split/model/category.dart';
import 'package:auto_split/screens/shell.dart';
import 'package:auto_split/screens/transaction_screen.dart';
import 'package:auto_split/screens/widgets/txn_list.dart';
import 'package:auto_split/storage/app_store.dart';
import 'package:auto_split/ui/format.dart';
import 'package:flutter/foundation.dart' show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:onyx/onyx.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  late AppController app;

  Future<void> start(WidgetTester tester, Widget home) async {
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    tester.view.physicalSize = const Size(360 * 3, 2400 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    app = AppController(AppStore());
    await tester.runAsync(app.init);
    await tester.pumpWidget(
      AppScope(
        controller: app,
        child: OApp(title: 'test', mode: OThemeMode.light, home: home),
      ),
    );
    await tester.pump(const Duration(seconds: 2));
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('category comes before "Counts as", and use for all follows a change', (tester) async {
    await start(tester, const SizedBox());
    final e = app.ledger.items.firstWhere((e) => e.countsAsSpend && app.canRename(e.txn));
    await tester.pumpWidget(
      AppScope(
        controller: app,
        child: OApp(
          title: 'test',
          mode: OThemeMode.light,
          home: TransactionScreen(id: e.txn.id),
        ),
      ),
    );
    await settle(tester);
    expect(tester.getTopLeft(find.text('Category')).dy, lessThan(tester.getTopLeft(find.text('Counts as')).dy));

    await tester.runAsync(() => app.rememberFor(app.find(e.txn.id)!));
    await settle(tester);
    expect(tester.widget<OToggle>(find.byType(OToggle).first).value, isTrue);
    final other = Category.spending.firstWhere((c) => c != e.category);
    await tester.runAsync(() => app.setCategory(app.find(e.txn.id)!.txn, other));
    await settle(tester);
    expect(tester.widget<OToggle>(find.byType(OToggle).first).value, isFalse, reason: 'the others differ now');
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a deleted payment comes back exactly as it was', (tester) async {
    await start(tester, const SizedBox());
    final before = app.ledger.items.first;
    final count = app.ledger.items.length;
    await tester.runAsync(() => app.delete(before.txn));
    expect(app.find(before.txn.id), isNull);
    await tester.runAsync(() => app.restore(before.txn));
    expect(app.ledger.items.length, count);
    expect(app.find(before.txn.id)!.category, before.category);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('three tabs; Activity filters by account and clears again', (tester) async {
    await start(tester, const AppShell());
    expect(find.text('Split'), findsNothing);
    await tester.tap(find.byIcon(LucideIcons.receiptText).last);
    await settle(tester);
    final all = app.ledger.items.length;
    expect(find.text('$all transactions'), findsOneWidget);
    await tester.tap(find.widgetWithText(OChip, 'HDFC ••4821'));
    await settle(tester);
    expect(find.text('$all transactions'), findsNothing);
    await tester.tap(find.widgetWithText(OChip, 'HDFC ••4821'));
    await settle(tester);
    expect(find.text('$all transactions'), findsOneWidget);

    await tester.tap(find.widgetWithText(OChip, 'Filters'));
    await settle(tester);
    await tester.tap(find.widgetWithText(OChip, 'Not counted'));
    await settle(tester);
    await tester.tap(find.textContaining('Show ').last);
    await settle(tester);
    expect(find.widgetWithText(OChip, 'Filters, 1 on'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('Activity heads each month, and sorts inside it', (tester) async {
    await start(tester, const AppShell());
    await tester.tap(find.byIcon(LucideIcons.receiptText).last);
    await settle(tester);
    final months = {for (final e in app.ledger.items) DateTime(e.countAt.year, e.countAt.month)}.toList()
      ..sort((a, b) => b.compareTo(a));
    final newest = monthLabel(months.first);
    expect(find.text(newest), findsOneWidget);

    Future<void> sortBy(String now, String next) async {
      await tester.tap(find.widgetWithText(OTextButton, now));
      await settle(tester);
      await tester.tap(find.widgetWithText(ORow, next));
      await settle(tester);
      await tester.tap(find.widgetWithText(OButton, 'Done'));
      await settle(tester);
    }

    List<int> shown() => [for (final r in tester.widgetList<TxnRow>(find.byType(TxnRow))) r.e.txn.amountMinor];
    await sortBy('Newest first', 'Highest amount');
    final inNewest = app.ledger.items.where((e) => DateTime(e.countAt.year, e.countAt.month) == months.first).length;
    final top = shown().take(inNewest).toList();
    expect(top, [...top]..sort((a, b) => b.compareTo(a)));
    expect(find.text(newest), findsOneWidget);

    await sortBy('Highest amount', 'Oldest first');
    expect(find.text(monthLabel(months.last)), findsOneWidget);
    final first = tester.widget<TxnRow>(find.byType(TxnRow).first).e;
    expect(first.txn.at, app.ledger.items.map((e) => e.txn.at).reduce((a, b) => a.isBefore(b) ? a : b));
    debugDefaultTargetPlatformOverride = null;
  });
}
