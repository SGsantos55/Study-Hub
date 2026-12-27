import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_todo/data/database.dart';
import 'package:mobile_todo/data/list_repository.dart';
import 'package:mobile_todo/data/todo_repository.dart';
import 'package:mobile_todo/features/alerts/alert_coordinator.dart';
import 'package:mobile_todo/features/alerts/alert_scheduler.dart';

void main() {
  late AppDatabase db;
  late ListRepository lists;
  late TodoRepository todos;
  late _FakeNotifier notifier;
  late AlertCoordinator coordinator;
  late int collegeId;

  final future = DateTime.now().add(const Duration(minutes: 10));
  final past = DateTime.now().subtract(const Duration(minutes: 10));

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    lists = ListRepository(db);
    todos = TodoRepository(db);
    notifier = _FakeNotifier();
    coordinator = AlertCoordinator(
      todos: todos,
      lists: lists,
      notifier: notifier,
      onAlertsChanged: () {},
    );
    collegeId = (await lists.getLists())
        .firstWhere((l) => l.title == 'College')
        .id;
  });

  tearDown(() async {
    await db.close();
  });

  test('restore repair cancels old alerts and rebuilds protected deadlines', () async {
    final listId = await lists.createList('Private', isProtected: true);
    await db.customStatement(
      'INSERT INTO todos (list_id, title, day, deadline, status, alert_status) '
      'VALUES (?, ?, ?, ?, ?, ?)',
      [
        listId,
        'ciphertext',
        '2026-12-27',
        future.toIso8601String(),
        'open',
        'none',
      ],
    );
    await db.customStatement(
      "UPDATE backup_revision SET restore_alert_ids = '[999]' WHERE id = 1",
    );
    await coordinator.runCatchUp();
    expect(notifier.cancelled, contains(999));
    expect(notifier.scheduled.single.title, 'Private');
    expect(notifier.scheduled.single.body, isNot(contains('ciphertext')));
    expect(await db.restoredAlertIds(), isNull);
  });

  test(
    'a future deadline schedules and names list, todo, and deadline',
    () async {
      final id = await coordinator.addTodo(
        listId: collegeId,
        title: 'Essay',
        day: DateTime.now(),
        deadline: future,
      );

      final todo = await todos.getTodo(id);
      expect(todo!.alertStatus, AlertStatus.none);
      expect(notifier.scheduled, hasLength(1));
      final message = notifier.scheduled.single;
      expect(message.todoId, id);
      expect(message.when, future);
      expect(message.title, 'College');
      expect(message.body, contains('Essay'));
      expect(message.body, contains('is due'));
      expect(notifier.permissionRequests, 1);
    },
  );

  test('only the first deadline save asks for permissions', () async {
    await coordinator.addTodo(
      listId: collegeId,
      title: 'One',
      day: DateTime.now(),
      deadline: future,
    );
    await coordinator.addTodo(
      listId: collegeId,
      title: 'Two',
      day: DateTime.now(),
      deadline: future.add(const Duration(minutes: 5)),
    );

    expect(notifier.permissionRequests, 1);
    expect(notifier.scheduled, hasLength(2));
  });

  test('a past deadline is pending immediately', () async {
    final id = await coordinator.addTodo(
      listId: collegeId,
      title: 'Late',
      day: DateTime.now(),
      deadline: past,
    );

    final todo = await todos.getTodo(id);
    expect(todo!.alertStatus, AlertStatus.pending);
    expect(notifier.scheduled, isEmpty);
    final pending = await todos.pendingAlerts();
    expect(pending.single.todoTitle, 'Late');
  });

  test('done early cancels and leaves status none', () async {
    final id = await coordinator.addTodo(
      listId: collegeId,
      title: 'Early',
      day: DateTime.now(),
      deadline: future,
    );
    await coordinator.setStatus(id, TodoStatus.done);

    final todo = await todos.getTodo(id);
    expect(todo!.status, TodoStatus.done);
    expect(todo.alertStatus, AlertStatus.none);
    expect(notifier.cancelled, contains(id));
    expect(notifier.scheduled, hasLength(1));
  });

  test('done late leaves a pending alert pending', () async {
    final id = await coordinator.addTodo(
      listId: collegeId,
      title: 'Late done',
      day: DateTime.now(),
      deadline: past,
    );
    await coordinator.setStatus(id, TodoStatus.done);

    final todo = await todos.getTodo(id);
    expect(todo!.status, TodoStatus.done);
    expect(todo.alertStatus, AlertStatus.pending);
    expect(await todos.pendingAlerts(), hasLength(1));
  });

  test('mark read clears pending but keeps the todo open', () async {
    final id = await coordinator.addTodo(
      listId: collegeId,
      title: 'Read me',
      day: DateTime.now(),
      deadline: past,
    );
    await coordinator.markRead(id);

    final todo = await todos.getTodo(id);
    expect(todo!.status, TodoStatus.open);
    expect(todo.alertStatus, AlertStatus.read);
    expect(await todos.pendingAlerts(), isEmpty);
    expect(notifier.cancelled, contains(id));
  });

  test(
    'moving a deadline to the past and back updates status and time',
    () async {
      final id = await coordinator.addTodo(
        listId: collegeId,
        title: 'Move me',
        day: DateTime.now(),
        deadline: future,
      );

      await coordinator.updateTodo(
        id,
        title: 'Move me',
        day: DateTime.now(),
        deadline: past,
      );
      expect((await todos.getTodo(id))!.alertStatus, AlertStatus.pending);

      final later = future.add(const Duration(hours: 1));
      await coordinator.updateTodo(
        id,
        title: 'Move me',
        day: DateTime.now(),
        deadline: later,
      );
      final todo = await todos.getTodo(id);
      expect(todo!.alertStatus, AlertStatus.none);
      expect(notifier.scheduled.last.when, later);
    },
  );

  test('reopening a finished todo schedules again', () async {
    final id = await coordinator.addTodo(
      listId: collegeId,
      title: 'Again',
      day: DateTime.now(),
      deadline: future,
    );
    await coordinator.setStatus(id, TodoStatus.done);
    await coordinator.setStatus(id, TodoStatus.open);

    final todo = await todos.getTodo(id);
    expect(todo!.status, TodoStatus.open);
    expect(todo.alertStatus, AlertStatus.none);
    expect(notifier.scheduled.last.todoId, id);
  });

  test('deleting a todo cancels its notification', () async {
    final id = await coordinator.addTodo(
      listId: collegeId,
      title: 'Delete me',
      day: DateTime.now(),
      deadline: future,
    );
    await coordinator.deleteTodo(id);

    expect(notifier.cancelled, contains(id));
    expect(await todos.getTodo(id), isNull);
  });

  test('deleting a list cancels every todo in it', () async {
    final tempId = await lists.createList('Temp');
    final first = await coordinator.addTodo(
      listId: tempId,
      title: 'First',
      day: DateTime.now(),
      deadline: future,
    );
    final second = await coordinator.addTodo(
      listId: tempId,
      title: 'Second',
      day: DateTime.now(),
      deadline: future,
    );

    await coordinator.deleteList(tempId);

    expect(notifier.cancelled, containsAll([first, second]));
    expect(await todos.getTodo(first), isNull);
  });

  test('catch-up pends overdue open todos and leaves read alone', () async {
    final missed = await todos.addTodo(
      listId: collegeId,
      title: 'Missed',
      day: DateTime.now(),
      deadline: past,
    );
    final read = await todos.addTodo(
      listId: collegeId,
      title: 'Already read',
      day: DateTime.now(),
      deadline: past,
    );
    await todos.setAlertStatus(read, AlertStatus.read);

    await coordinator.runCatchUp(now: DateTime.now());

    expect((await todos.getTodo(missed))!.alertStatus, AlertStatus.pending);
    expect((await todos.getTodo(read))!.alertStatus, AlertStatus.read);
  });
}

class _FakeNotifier implements AlertNotifier {
  final List<AlertMessage> scheduled = [];
  final List<int> cancelled = [];
  int permissionRequests = 0;

  @override
  Future<void> schedule(AlertMessage message) async {
    scheduled.add(message);
  }

  @override
  Future<void> cancel(int todoId) async {
    cancelled.add(todoId);
  }

  @override
  Future<void> requestPermissions() async {
    permissionRequests++;
  }
}
