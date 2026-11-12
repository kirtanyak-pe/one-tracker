// Play Store screenshots: the real app with made-up, brand-free payments (no real
// banks, shops or people). Dates follow today, so it only runs when asked:
//   STORE_SHOTS=1 flutter test --update-goldens test/store_shots_test.dart
// then `python3 tool/store_assets.py` frames them into store/screenshots/.
import 'dart:io';

import 'package:auto_split/app_controller.dart';
import 'package:auto_split/engine/ingest.dart';
import 'package:auto_split/model/transaction.dart';
import 'package:auto_split/screens/shell.dart';
import 'package:auto_split/storage/app_store.dart';
import 'package:auto_split/ui/app_lock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:onyx/onyx.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

Future<void> _font(String family, List<String> files) async {
  final loader = FontLoader(family);
  for (final f in files) {
    loader.addFont(Future.value(ByteData.view(File(f).readAsBytesSync().buffer)));
  }
  await loader.load();
}

Future<void> _loadFonts() async {
  const onyx = 'packages/onyx/fonts';
  await _font('packages/onyx/Inter', [
    for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold']) '$onyx/Inter-$w.ttf',
  ]);
  await _font('packages/onyx/InterDisplay', ['$onyx/InterDisplay-SemiBold.ttf', '$onyx/InterDisplay-Bold.ttf']);
  final lucide = '${Platform.environment['HOME']}/.pub-cache/hosted/pub.dev/lucide_icons_flutter-3.1.25/assets';
  await _font('packages/lucide_icons_flutter/Lucide', ['$lucide/lucide.ttf']);
}

/// A month of made-up spending: generic shops, made-up people, one bank.
List<RawMessage> _storeMessages(DateTime now) {
  var n = 0;
  RawMessage sms(int daysAgo, int hour, String body) => RawMessage(
    source: Source.sample,
    sourceId: 'store-${n++}',
    sender: 'VM-HDFCBK',
    body: body,
    at: DateTime(now.year, now.month, now.day, hour).subtract(Duration(days: daysAgo)),
  );
  String debit(int amount, String vpa, int ref) =>
      'Rs.$amount.00 debited from A/c XX4821 to VPA $vpa UPI Ref 5281930$ref';
  return [
    sms(0, 13, debit(240, 'corner.cafe@okaxis', 10001)),
    sms(0, 9, debit(60, 'city.metro@okaxis', 10002)),
    sms(1, 20, debit(1200, 'aisha.k@okaxis', 10003)),
    sms(1, 19, debit(860, 'green.basket.supermarket@okaxis', 10004)),
    sms(2, 12, debit(380, 'daily.kitchen@okaxis', 10005)),
    sms(3, 18, debit(2499, 'style.store@okaxis', 10006)),
    sms(4, 8, debit(799, 'home.broadband.bill@okaxis', 10007)),
    sms(5, 21, debit(650, 'rohan.m@okaxis', 10008)),
    sms(6, 10, debit(1500, 'fit.gym@okaxis', 10009)),
    sms(7, 9, 'Your A/c XX4821 is credited with INR 85,000.00 by NEFT from ACME WORKS PVT LTD. Ref N2810040017'),
    sms(8, 14, debit(320, 'brew.coffee@okaxis', 10010)),
    sms(9, 19, debit(540, 'city.cinema@okaxis', 10011)),
    sms(10, 8, debit(1800, 'city.fuel.petrol@okaxis', 10012)),
    sms(11, 13, debit(420, 'fresh.farm.supermarket@okaxis', 10013)),
    sms(12, 17, debit(980, 'care.pharmacy@okaxis', 10014)),
    for (final m in [1, 2, 3, 4, 5]) ...[
      sms(4 + 30 * m, 8, debit(799, 'home.broadband.bill@okaxis', 21000 + m)),
      sms(6 + 30 * m, 10, debit(1500, 'fit.gym@okaxis', 22000 + m)),
      sms(3 + 30 * m, 13, debit(300 + m * 60, 'corner.cafe@okaxis', 23000 + m)),
      sms(11 + 30 * m, 19, debit(900 + m * 280, 'green.basket.supermarket@okaxis', 24000 + m)),
      sms(20 + 30 * m, 18, debit(m.isEven ? 2100 : 4300, 'style.store@okaxis', 25000 + m)),
      sms(24 + 30 * m, 9, debit(1200 + m * 90, 'city.fuel.petrol@okaxis', 26000 + m)),
      sms(1 + 30 * m, 18, debit(2400, 'style.store@okaxis', 27000 + m)),
      sms(8 + 30 * m, 13, debit(1600, 'daily.kitchen@okaxis', 28000 + m)),
      sms(5 + 30 * m, 11, debit(3400, 'fresh.farm.supermarket@okaxis', 29000 + m)),
    ],
  ];
}

void main() {
  testWidgets('store screenshots', skip: Platform.environment['STORE_SHOTS'] != '1', (tester) async {
    await _loadFonts();
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS; // no SMS plugins: samples load instead
    tester.view.physicalSize = const Size(1080, 2160); // Play: long side at most 2× the short
    tester.view.devicePixelRatio = 2.88;
    addTearDown(tester.view.reset);

    AppLock.open.value = true; // no lock in the shots
    final controller = AppController(AppStore(), samples: _storeMessages);
    await tester.runAsync(controller.init);
    await tester.pumpWidget(
      AppScope(
        controller: controller,
        child: const OApp(title: 'One Tracker', mode: OThemeMode.light, home: AppShell()),
      ),
    );
    Future<void> settle() async {
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> shot(String name) async {
      await settle();
      await expectLater(find.byType(OApp), matchesGoldenFile('../store/raw/$name.png'));
    }

    await settle();
    // The welcome sheet waits on the app lock check (real async).
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 500)));
    await shot('1_private');
    await tester.tap(find.text('Continue'));
    await shot('2_access');
    await tester.tap(find.text('Not now'));
    await shot('3_home');
    await tester.tap(find.byIcon(LucideIcons.chartNoAxesColumn));
    await shot('4_insights');
    await tester.tap(find.byIcon(LucideIcons.receiptText));
    await shot('5_activity');
    await tester.tap(find.byIcon(LucideIcons.split));
    await shot('6_split');
    debugDefaultTargetPlatformOverride = null;
  });
}
