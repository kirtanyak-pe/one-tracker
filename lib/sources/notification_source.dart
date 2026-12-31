import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:notification_listener_service/notification_event.dart';
import 'package:notification_listener_service/notification_listener_service.dart';

import '../engine/ingest.dart';
import '../model/transaction.dart';

/// Live payment notifications from UPI and bank apps (Android only). Also
/// catches bank SMS the moment they arrive, via the SMS app's notification.
class NotificationSource {
  NotificationSource(this.onMessage);

  final void Function(RawMessage message) onMessage;
  StreamSubscription<ServiceNotificationEvent>? _subscription;

  /// This app's own ids: the sideloaded one and the Play one.
  static const _ownPackages = {'com.autosplit.auto_split', 'zero.one.two.tracker'};

  static bool get isSupported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<bool> hasPermission() async => isSupported && await NotificationListenerService.isPermissionGranted();

  /// Opens Android's "Notification access" settings page.
  static Future<bool> requestPermission() async => isSupported && await NotificationListenerService.requestPermission();

  void start() {
    if (!isSupported || _subscription != null) return;
    _subscription = NotificationListenerService.notificationsStream.listen((event) {
      if (event.hasRemoved || _ownPackages.contains(event.packageName)) return;
      onMessage(
        message(
          package: event.packageName,
          id: event.id,
          body: '${event.title}\n${event.content}',
          at: event.timestamp > 0 ? event.humanTime : DateTime.now(),
        ),
      );
    });
  }

  /// The same notification gets the same id whether the app heard it live or
  /// PaymentNotificationReceiver.kt did while it was closed.
  static RawMessage message({required String package, required int id, required String body, required DateTime at}) =>
      RawMessage(
        source: Source.notification,
        sourceId: '$package:$id:${at.millisecondsSinceEpoch ~/ 60000}',
        sender: package,
        body: body,
        at: at,
      );

  void stop() {
    _subscription?.cancel();
    _subscription = null;
  }
}
