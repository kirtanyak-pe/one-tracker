import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

import '../engine/ingest.dart';
import '../model/transaction.dart';
import 'notification_source.dart';
import 'sms_id.dart';

/// Reads bank SMS from the Android inbox. Catches up on anything that
/// arrived while the app wasn't running.
abstract final class SmsSource {
  static const _channel = MethodChannel('auto_spend/sms');

  static bool get isSupported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<bool> hasPermission() async => isSupported && await Permission.sms.isGranted;

  static Future<bool> requestPermission() async =>
      isSupported && (await Permission.sms.request()).isGranted;

  /// READ_SMS and RECEIVE_SMS separately (both are in the SMS group).
  static Future<({bool read, bool receive})> permissions() async {
    if (!isSupported) return (read: false, receive: false);
    final m = await _channel.invokeMapMethod<String, bool>('smsPermissions') ?? const {};
    return (read: m['read'] ?? false, receive: m['receive'] ?? false);
  }

  /// Already allowed to read SMS? Then receiving is the same permission
  /// group, and Android grants it without asking again.
  static Future<void> upgradeToLive() async {
    final p = await permissions();
    if (p.read && !p.receive) await Permission.sms.request();
  }

  /// Payments handed over by the native receivers while the app is running,
  /// and taps on a new-expense notification.
  static void listenLive(void Function(RawMessage message) onMessage, {required void Function() onOpenPayment}) {
    if (!isSupported) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'openPayment') return onOpenPayment();
      if (call.method != 'incoming') return;
      final args = Map<String, Object?>.from(call.arguments as Map);
      onMessage(
        incoming(
          kind: args['kind'] as String? ?? 'sms',
          sender: args['sender']! as String,
          body: args['body']! as String,
          at: DateTime.fromMillisecondsSinceEpoch(args['at']! as int),
          notificationId: args['id'] as int? ?? 0,
        ),
      );
    });
  }

  /// A message from the native side: a bank SMS, or a payment app's
  /// notification ([kind] "notification", [sender] its package).
  static RawMessage incoming({
    required String kind,
    required String sender,
    required String body,
    required DateTime at,
    int notificationId = 0,
  }) => kind == 'notification'
      ? NotificationSource.message(package: sender, id: notificationId, body: body, at: at)
      : liveMessage(sender: sender, body: body, at: at);

  static RawMessage liveMessage({required String sender, required String body, required DateTime at}) =>
      RawMessage(source: Source.sms, sourceId: smsContentId(sender, body), sender: sender, body: body, at: at);

  /// Messages from bank-style senders newer than [since].
  static Future<List<RawMessage>> read({required DateTime since}) async {
    if (!await hasPermission()) return const [];
    final rows = await _channel.invokeListMethod<Map<dynamic, dynamic>>(
      'inbox',
      {'since': since.millisecondsSinceEpoch},
    );
    return [
      for (final r in rows ?? const <Map<dynamic, dynamic>>[])
        RawMessage(
          source: Source.sms,
          // By content, not inbox row: matches the copy that arrived live.
          sourceId: smsContentId(r['sender'] as String, (r['body'] as String?) ?? ''),
          sender: r['sender'] as String,
          body: (r['body'] as String?) ?? '',
          at: DateTime.fromMillisecondsSinceEpoch(r['date'] as int),
        ),
    ];
  }
}
