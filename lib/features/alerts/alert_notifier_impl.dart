import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import 'alert_scheduler.dart';

final alertNotifierProvider = Provider<AlertNotifier>((ref) {
  return const NoopAlertNotifier();
});

class NoopAlertNotifier implements AlertNotifier {
  const NoopAlertNotifier();

  @override
  Future<void> schedule(AlertMessage message) async {}

  @override
  Future<void> cancel(int todoId) async {}

  @override
  Future<void> requestPermissions() async {}
}

class AndroidAlertNotifier implements AlertNotifier {
  AndroidAlertNotifier({FlutterLocalNotificationsPlugin? plugin})
    : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  static const AndroidNotificationDetails _channel = AndroidNotificationDetails(
    'deadline_alerts',
    'Deadline alerts',
    channelDescription: 'Alerts when a todo deadline is reached.',
    importance: Importance.max,
    priority: Priority.high,
  );

  final FlutterLocalNotificationsPlugin _plugin;
  void Function(int todoId)? _onTap;
  bool _initialized = false;

  Future<void> initialize({void Function(int todoId)? onTap}) async {
    _onTap = onTap;
    if (_initialized) {
      return;
    }
    tzdata.initializeTimeZones();
    const settings = InitializationSettings(
      android: AndroidInitializationSettings('@mipmap/ic_launcher'),
    );
    await _plugin.initialize(
      settings: settings,
      onDidReceiveNotificationResponse: (response) {
        final todoId = int.tryParse(response.payload ?? '');
        if (todoId != null) {
          _onTap?.call(todoId);
        }
      },
    );
    _initialized = true;

    final launch = await _plugin.getNotificationAppLaunchDetails();
    if (launch?.didNotificationLaunchApp ?? false) {
      final todoId = int.tryParse(launch?.notificationResponse?.payload ?? '');
      if (todoId != null) {
        _onTap?.call(todoId);
      }
    }
  }

  AndroidFlutterLocalNotificationsPlugin? get _android => _plugin
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >();

  @override
  Future<void> requestPermissions() async {
    await _android?.requestNotificationsPermission();
    await _android?.requestExactAlarmsPermission();
  }

  @override
  Future<void> schedule(AlertMessage message) async {
    final scheduled = tz.TZDateTime.from(message.when, tz.local);
    if (!scheduled.isAfter(tz.TZDateTime.now(tz.local))) {
      return;
    }
    final details = NotificationDetails(android: _channel);
    try {
      await _plugin.zonedSchedule(
        id: message.todoId,
        scheduledDate: scheduled,
        notificationDetails: details,
        androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
        title: message.title,
        body: message.body,
        payload: '${message.todoId}',
      );
    } on PlatformException {
      await _plugin.zonedSchedule(
        id: message.todoId,
        scheduledDate: scheduled,
        notificationDetails: details,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        title: message.title,
        body: message.body,
        payload: '${message.todoId}',
      );
    }
  }

  @override
  Future<void> cancel(int todoId) async {
    await _plugin.cancel(id: todoId);
  }
}
