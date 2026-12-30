import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;

/// A notification at nine on the morning a volume comes out. The phone keeps them itself, so nothing has to be running.
class Reminders {
  final _phone = FlutterLocalNotificationsPlugin();
  bool _ready = false;
  String? _planned;

  static bool get possible => !kIsWeb && (defaultTargetPlatform == TargetPlatform.iOS || defaultTargetPlatform == TargetPlatform.android);

  Future<void> _start() async {
    if (_ready) return;
    await _phone.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        iOS: DarwinInitializationSettings(requestAlertPermission: false, requestSoundPermission: false, requestBadgePermission: false),
      ),
    );
    _ready = true;
  }

  /// Ask the phone whether this app may notify. It only shows its own question the first time.
  Future<bool> ask() async {
    await _start();
    final yes = defaultTargetPlatform == TargetPlatform.iOS
        ? await _phone.resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>()?.requestPermissions(alert: true, sound: true)
        : await _phone.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()?.requestNotificationsPermission();
    return yes ?? false;
  }

  /// Forget all of them.
  Future<void> off() async {
    await _start();
    await _phone.cancelAllPendingNotifications();
    _planned = null;
  }

  /// Replace what was planned before. An iPhone holds 64 at most, and the plan is made again each time the app is used.
  Future<void> plan(Map<DateTime, List<String>> days) async {
    final now = DateTime.now();
    final next = [
      for (final MapEntry(:key, :value) in days.entries)
        if (DateTime(key.year, key.month, key.day, 9) case final at when at.isAfter(now)) (at, value),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    final plan = '$next';
    if (plan == _planned || days.isEmpty && _planned == null) return;
    await _start();
    await _phone.cancelAllPendingNotifications();
    for (final (at, names) in next.take(60)) {
      await _phone.zonedSchedule(
        id: at.year * 10000 + at.month * 100 + at.day,
        title: names.length == 1 ? 'Out today' : '${names.length} volumes out today',
        body: names.join('\n'),
        scheduledDate: tz.TZDateTime.from(at, tz.UTC),
        notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails('releases', 'New volumes', channelDescription: 'The day a volume of one of your series comes out'),
          iOS: DarwinNotificationDetails(),
        ),
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      );
    }
    _planned = plan;
  }
}
