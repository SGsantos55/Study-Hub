import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_todo/data/database.dart';
import 'package:mobile_todo/features/alerts/alert_scheduler.dart';

void main() {
  const scheduler = AlertScheduler();
  final now = DateTime(2026, 12, 1, 12, 0);
  final future = now.add(const Duration(hours: 1));
  final past = now.subtract(const Duration(hours: 1));

  test('open todo with a future deadline schedules and resets to none', () {
    final decision = scheduler.decide(
      status: TodoStatus.open,
      deadline: future,
      previousAlertStatus: AlertStatus.pending,
      now: now,
    );

    expect(decision.schedule, isTrue);
    expect(decision.cancel, isTrue);
    expect(decision.when, future);
    expect(decision.alertStatus, AlertStatus.none);
  });

  test('marking done early cancels and keeps none', () {
    final decision = scheduler.decide(
      status: TodoStatus.done,
      deadline: future,
      previousAlertStatus: AlertStatus.none,
      now: now,
    );

    expect(decision.schedule, isFalse);
    expect(decision.cancel, isTrue);
    expect(decision.alertStatus, AlertStatus.none);
  });

  test('marking done late leaves a pending alert pending', () {
    final decision = scheduler.decide(
      status: TodoStatus.done,
      deadline: past,
      previousAlertStatus: AlertStatus.pending,
      now: now,
    );

    expect(decision.schedule, isFalse);
    expect(decision.alertStatus, AlertStatus.pending);
  });

  test('no deadline keeps pending or read and cancels scheduling', () {
    final pending = scheduler.decide(
      status: TodoStatus.open,
      deadline: null,
      previousAlertStatus: AlertStatus.pending,
      now: now,
    );
    expect(pending.alertStatus, AlertStatus.pending);
    expect(pending.cancel, isTrue);

    final read = scheduler.decide(
      status: TodoStatus.open,
      deadline: null,
      previousAlertStatus: AlertStatus.read,
      now: now,
    );
    expect(read.alertStatus, AlertStatus.read);
  });

  test('moving a deadline into the future clears pending', () {
    final decision = scheduler.decide(
      status: TodoStatus.open,
      deadline: future,
      previousAlertStatus: AlertStatus.pending,
      now: now,
    );

    expect(decision.alertStatus, AlertStatus.none);
    expect(decision.schedule, isTrue);
    expect(decision.when, future);
  });

  test('moving a deadline into the past becomes pending', () {
    final decision = scheduler.decide(
      status: TodoStatus.open,
      deadline: past,
      previousAlertStatus: AlertStatus.none,
      now: now,
    );

    expect(decision.alertStatus, AlertStatus.pending);
    expect(decision.schedule, isFalse);
    expect(decision.cancel, isTrue);
  });

  test('a deadline exactly now counts as past', () {
    final decision = scheduler.decide(
      status: TodoStatus.open,
      deadline: now,
      previousAlertStatus: AlertStatus.none,
      now: now,
    );

    expect(decision.alertStatus, AlertStatus.pending);
    expect(decision.schedule, isFalse);
  });

  test('catch-up pends an overdue open todo unless already read', () {
    final missed = scheduler.catchUp(
      status: TodoStatus.open,
      deadline: past,
      previousAlertStatus: AlertStatus.none,
      now: now,
    );
    expect(missed, isNotNull);
    expect(missed!.alertStatus, AlertStatus.pending);

    final onTime = scheduler.catchUp(
      status: TodoStatus.open,
      deadline: future,
      previousAlertStatus: AlertStatus.none,
      now: now,
    );
    expect(onTime, isNull);

    final alreadyRead = scheduler.catchUp(
      status: TodoStatus.open,
      deadline: past,
      previousAlertStatus: AlertStatus.read,
      now: now,
    );
    expect(alreadyRead, isNull);

    final done = scheduler.catchUp(
      status: TodoStatus.done,
      deadline: past,
      previousAlertStatus: AlertStatus.none,
      now: now,
    );
    expect(done, isNull);
  });

  test('mark read sets read and does not touch status', () {
    final decision = scheduler.markRead();

    expect(decision.alertStatus, AlertStatus.read);
    expect(decision.schedule, isFalse);
  });

  test('reopening follows the previous alert state', () {
    final reopenedFuture = scheduler.decide(
      status: TodoStatus.open,
      deadline: future,
      previousAlertStatus: AlertStatus.none,
      now: now,
    );
    expect(reopenedFuture.alertStatus, AlertStatus.none);
    expect(reopenedFuture.schedule, isTrue);

    final reopenedPastRead = scheduler.decide(
      status: TodoStatus.open,
      deadline: past,
      previousAlertStatus: AlertStatus.read,
      now: now,
    );
    expect(reopenedPastRead.alertStatus, AlertStatus.read);

    final reopenedPastNone = scheduler.decide(
      status: TodoStatus.open,
      deadline: past,
      previousAlertStatus: AlertStatus.none,
      now: now,
    );
    expect(reopenedPastNone.alertStatus, AlertStatus.pending);
  });

  test('the notifier interface can be faked', () async {
    final notifier = _FakeNotifier();
    final message = AlertMessage(
      todoId: 7,
      when: now,
      title: 'College',
      body: 'Task is due',
    );

    await notifier.schedule(message);
    await notifier.cancel(7);

    expect(notifier.scheduled, [message]);
    expect(notifier.cancelled, [7]);
  });
}

class _FakeNotifier implements AlertNotifier {
  final List<AlertMessage> scheduled = [];
  final List<int> cancelled = [];

  @override
  Future<void> schedule(AlertMessage message) async {
    scheduled.add(message);
  }

  @override
  Future<void> cancel(int todoId) async {
    cancelled.add(todoId);
  }

  @override
  Future<void> requestPermissions() async {}
}
