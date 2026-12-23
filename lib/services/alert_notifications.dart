// Pop-up (heads-up) notifications for new safety alerts and family
// invitations on Android: a high-importance channel, so Android shows a
// banner over whatever is on screen, with sound and vibration -- also with
// the app in the background (while Sound Guardian keeps it alive) and for
// alerts that arrive from another device through live sync.
//
// Other platforms: no-op (the web app shows its own in-app banner).

import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import 'ui_prefs.dart';

class AlertNotifications {
  static final _plugin = FlutterLocalNotificationsPlugin();
  static bool _ready = false;
  static final _shown = <String>{};
  static int _nextId = 1000;

  static bool get _android => !kIsWeb && Platform.isAndroid && UiPrefs.motionAllowed;

  static const _alerts = AndroidNotificationDetails(
    'hg_alerts_popup',
    'Safety alerts',
    channelDescription: 'Pops up when Home Safety Inspection System raises a safety alert.',
    importance: Importance.max,
    priority: Priority.high,
    category: AndroidNotificationCategory.alarm,
    visibility: NotificationVisibility.public,
    ticker: 'Home Safety Inspection System alert',
  );

  static const _invites = AndroidNotificationDetails(
    'hg_family_invites',
    'Family invitations',
    channelDescription: 'Pops up when someone invites you to their household.',
    importance: Importance.high,
    priority: Priority.high,
  );

  static const _maintenance = AndroidNotificationDetails(
    'hg_maintenance',
    'Maintenance reminders',
    channelDescription:
        'Reminds you when an appliance is due for a maintenance / safety check.',
    importance: Importance.high,
    priority: Priority.high,
  );

  static Future<void> init() async {
    if (!_android || _ready) return;
    try {
      await _plugin.initialize(
        const InitializationSettings(
          android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        ),
      );
      await _plugin
          .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
          ?.requestNotificationsPermission();
      tzdata.initializeTimeZones();
      _ready = true;
    } catch (e) {
      debugPrint('Notifications unavailable: $e');
    }
  }

  /// A stable, positive notification id for a reminder, so it can be
  /// rescheduled or cancelled later.
  static int _maintId(String reminderId) => reminderId.hashCode & 0x7fffffff;

  /// Schedules (or reschedules) a phone notification for an appliance's
  /// maintenance reminder, firing at 9 a.m. on the due date. If the due date
  /// has already arrived, it notifies immediately.
  static Future<void> scheduleMaintenance({
    required String reminderId,
    required String title,
    required String body,
    required DateTime dueDate,
  }) async {
    if (!_android) return;
    await init();
    if (!_ready) return;
    final id = _maintId(reminderId);
    try {
      await _plugin.cancel(id);
      final at = DateTime(dueDate.year, dueDate.month, dueDate.day, 9);
      if (at.isAfter(DateTime.now())) {
        await _plugin.zonedSchedule(
          id,
          title,
          body,
          tz.TZDateTime.from(at, tz.UTC),
          const NotificationDetails(android: _maintenance),
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
          payload: '/appliances',
        );
      } else {
        await _plugin.show(id, title, body,
            const NotificationDetails(android: _maintenance), payload: '/appliances');
      }
    } catch (e) {
      debugPrint('Maintenance reminder scheduling failed: $e');
    }
  }

  /// Cancels a previously scheduled maintenance reminder (e.g. the appliance
  /// was removed).
  static Future<void> cancelMaintenance(String reminderId) async {
    if (!_android) return;
    await init();
    if (!_ready) return;
    try {
      await _plugin.cancel(_maintId(reminderId));
    } catch (_) {}
  }

  /// Marks alerts that already existed (e.g. at sign-in) as seen, so only
  /// new ones pop up.
  static void markSeen(Iterable<String> alertIds) => _shown.addAll(alertIds);

  /// Pops up [message] for alert [alertId], once per alert.
  static Future<void> alert(String alertId, String title, String message) async {
    if (!_shown.add(alertId)) return;
    if (!_android) return;
    await init();
    if (!_ready) return;
    try {
      await _plugin.show(
        _nextId++,
        title,
        message,
        const NotificationDetails(android: _alerts),
        payload: '/alerts',
      );
    } catch (e) {
      debugPrint('Alert notification failed: $e');
    }
  }

  static Future<void> invitation(String memberId, String fromName) async {
    if (!_shown.add('invite-$memberId')) return;
    if (!_android) return;
    await init();
    if (!_ready) return;
    try {
      await _plugin.show(
        _nextId++,
        'Family invitation',
        '$fromName invited you to join their Home Safety Inspection System household. Open the app to accept.',
        const NotificationDetails(android: _invites),
        payload: '/family',
      );
    } catch (e) {
      debugPrint('Invitation notification failed: $e');
    }
  }
}
