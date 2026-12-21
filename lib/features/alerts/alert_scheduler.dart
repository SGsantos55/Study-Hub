import '../../data/database.dart';

class AlertDecision {
  const AlertDecision({
    required this.alertStatus,
    this.schedule = false,
    this.cancel = false,
    this.when,
  });

  final AlertStatus alertStatus;
  final bool schedule;
  final bool cancel;
  final DateTime? when;
}

class AlertMessage {
  const AlertMessage({
    required this.todoId,
    required this.when,
    required this.title,
    required this.body,
  });

  final int todoId;
  final DateTime when;
  final String title;
  final String body;
}

abstract interface class AlertNotifier {
  Future<void> schedule(AlertMessage message);

  Future<void> cancel(int todoId);

  Future<void> requestPermissions();
}

class AlertScheduler {
  const AlertScheduler();

  AlertDecision decide({
    required TodoStatus status,
    required DateTime? deadline,
    required AlertStatus previousAlertStatus,
    required DateTime now,
  }) {
    final keepPendingOrRead =
        previousAlertStatus == AlertStatus.pending ||
        previousAlertStatus == AlertStatus.read;

    if (status == TodoStatus.done) {
      return AlertDecision(
        alertStatus: keepPendingOrRead ? previousAlertStatus : AlertStatus.none,
        cancel: true,
      );
    }

    if (deadline == null) {
      return AlertDecision(
        alertStatus: keepPendingOrRead ? previousAlertStatus : AlertStatus.none,
        cancel: true,
      );
    }

    if (deadline.isAfter(now)) {
      return AlertDecision(
        alertStatus: AlertStatus.none,
        schedule: true,
        cancel: true,
        when: deadline,
      );
    }

    return AlertDecision(
      alertStatus: previousAlertStatus == AlertStatus.read
          ? AlertStatus.read
          : AlertStatus.pending,
      cancel: true,
    );
  }

  AlertDecision? catchUp({
    required TodoStatus status,
    required DateTime? deadline,
    required AlertStatus previousAlertStatus,
    required DateTime now,
  }) {
    if (status != TodoStatus.open || deadline == null) {
      return null;
    }
    if (deadline.isAfter(now)) {
      return null;
    }
    if (previousAlertStatus == AlertStatus.read) {
      return null;
    }
    return const AlertDecision(alertStatus: AlertStatus.pending, cancel: true);
  }

  AlertDecision markRead() {
    return const AlertDecision(alertStatus: AlertStatus.read, cancel: true);
  }
}
