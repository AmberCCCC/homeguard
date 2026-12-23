// Keeps Sound Guardian listening when Home Safety Inspection System is in the background or
// the screen is off. Android only lets an app use the microphone from the
// background while it runs a "microphone" foreground service, which shows a
// persistent notification; this starts that service when Sound Guardian is
// turned on and stops it when it's turned off. The audio itself is still
// captured and classified by the app (LiveSoundGuardianService); the
// service just keeps the process and its microphone access alive, and its
// notification doubles as the place detections show up while the app is
// out of sight.
//
// The on/off choice is remembered per device, so listening resumes on the
// next launch. Elsewhere (web, desktop, tests) only that is used.

import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Runs inside the foreground service. Nothing to do there: listening
/// happens in the app itself.
@pragma('vm:entry-point')
void soundServiceCallback() => FlutterForegroundTask.setTaskHandler(_IdleHandler());

class _IdleHandler extends TaskHandler {
  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {}

  @override
  void onRepeatEvent(DateTime timestamp) {}

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {}
}

class BackgroundListening {
  static const _prefKey = 'hg-sound-guardian-on';
  static const _title = 'Sound Guardian is listening';
  static const _idleText = 'Listening for breaking glass, sirens, alarms, screams and crying.';
  static bool _initialised = false;

  static bool get _android => !kIsWeb && Platform.isAndroid;

  /// Whether Sound Guardian was on when the app last ran on this device.
  static Future<bool> wasOn() async {
    try {
      return (await SharedPreferences.getInstance()).getBool(_prefKey) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> remember(bool on) async {
    try {
      await (await SharedPreferences.getInstance()).setBool(_prefKey, on);
    } catch (_) {}
  }

  static void _init() {
    if (_initialised) return;
    _initialised = true;
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'sound_guardian',
        channelName: 'Sound Guardian',
        channelDescription: 'Shown while Sound Guardian listens in the background.',
        channelImportance: NotificationChannelImportance.DEFAULT,
        priority: NotificationPriority.DEFAULT,
        onlyAlertOnce: false,
      ),
      iosNotificationOptions: const IOSNotificationOptions(showNotification: false, playSound: false),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.nothing(),
        allowWakeLock: true,
      ),
    );
  }

  /// Starts the microphone foreground service (Android). Must be called
  /// while the app is in the foreground. Returns why it couldn't, or null.
  static Future<String?> start() async {
    if (!_android) return null;
    try {
      _init();
      if (await FlutterForegroundTask.checkNotificationPermission() !=
          NotificationPermission.granted) {
        await FlutterForegroundTask.requestNotificationPermission();
      }
      // Phones that aggressively kill background apps (vivo, Xiaomi, ...)
      // need Home Safety Inspection System exempted from battery optimisation.
      if (!await FlutterForegroundTask.isIgnoringBatteryOptimizations) {
        await FlutterForegroundTask.requestIgnoreBatteryOptimization();
      }
      final ServiceRequestResult r = await FlutterForegroundTask.isRunningService
          ? await FlutterForegroundTask.restartService()
          : await FlutterForegroundTask.startService(
              serviceId: 7101,
              serviceTypes: const [ForegroundServiceTypes.microphone],
              notificationTitle: _title,
              notificationText: _idleText,
              notificationInitialRoute: '/sound',
              callback: soundServiceCallback,
            );
      if (r is ServiceRequestFailure) return '${r.error}';
      return null;
    } catch (e) {
      debugPrint('Sound Guardian background service: $e');
      return '$e';
    }
  }

  static Future<void> stop() async {
    if (!_android) return;
    try {
      if (await FlutterForegroundTask.isRunningService) await FlutterForegroundTask.stopService();
    } catch (_) {}
  }

  /// Puts a detection in the notification, so it's seen with the app hidden.
  static Future<void> showDetection(String label, double confidence) async {
    if (!_android) return;
    try {
      if (!await FlutterForegroundTask.isRunningService) return;
      final t = DateTime.now();
      final hh = t.hour.toString().padLeft(2, '0'), mm = t.minute.toString().padLeft(2, '0');
      await FlutterForegroundTask.updateService(
        notificationTitle: '⚠ $label detected ($hh:$mm)',
        notificationText:
            '${(confidence * 100).round()}% confidence — alert sent to your Family Group. Still listening.',
      );
    } catch (_) {}
  }
}
