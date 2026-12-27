import '../../data/database.dart';
import '../../data/list_repository.dart';
import '../../data/repository_exception.dart';
import '../../data/todo_repository.dart';
import '../../utils/dates.dart';
import '../lock/life_goals_vault.dart';
import 'alert_scheduler.dart';

class AlertCoordinator {
  AlertCoordinator({
    required this.todos,
    required this.lists,
    required this.notifier,
    required this.onAlertsChanged,
    this.scheduler = const AlertScheduler(),
    this.vault,
  });

  final TodoRepository todos;
  final ListRepository lists;
  final AlertNotifier notifier;
  final void Function() onAlertsChanged;
  final AlertScheduler scheduler;
  final LifeGoalsVault? vault;

  bool _permissionsRequested = false;

  Future<int> addTodo({
    required int listId,
    required String title,
    required DateTime day,
    String? note,
    DateTime? deadline,
  }) async {
    final list = await lists.getList(listId);
    if (list == null) {
      throw const RepositoryException('List not found.');
    }
    final int id;
    if (list.isProtected) {
      id = await _vault.addTodo(
        listId: listId,
        title: title,
        day: day,
        note: note,
        deadline: deadline,
      );
    } else {
      id = await todos.addTodo(
        listId: listId,
        title: title,
        day: day,
        note: note,
        deadline: deadline,
      );
    }
    if (deadline != null) {
      await _requestPermissionsOnce();
    }
    await _apply(id);
    return id;
  }

  Future<void> updateTodo(
    int id, {
    required String title,
    required DateTime day,
    String? note,
    DateTime? deadline,
  }) async {
    final target = await _requireTarget(id);
    if (target.isProtected) {
      await _vault.updateTodo(
        id,
        title: title,
        day: day,
        note: note,
        deadline: deadline,
      );
    } else {
      await todos.updateTodo(
        id,
        title: title,
        day: day,
        note: note,
        deadline: deadline,
      );
    }
    if (deadline != null) {
      await _requestPermissionsOnce();
    }
    await _apply(id);
  }

  Future<void> setStatus(int id, TodoStatus status) async {
    final target = await _requireTarget(id);
    if (target.isProtected) {
      await _vault.setStatus(id, status);
    } else {
      await todos.setStatus(id, status);
    }
    await _apply(id);
  }

  Future<void> deleteTodo(int id) async {
    final target = await _requireTarget(id);
    if (target.isProtected) {
      await _vault.deleteTodo(id);
    } else {
      await todos.deleteTodo(id);
    }
    await notifier.cancel(id);
    onAlertsChanged();
  }

  Future<void> deleteList(int listId) async {
    final list = await lists.getList(listId);
    if (list == null) {
      throw const RepositoryException('List not found.');
    }
    final List<int> ids;
    if (list.isProtected) {
      ids = await _vault.deleteProtectedList(listId);
    } else {
      final listTodos = await todos.allTodosForList(listId);
      await lists.deleteList(listId);
      ids = [for (final todo in listTodos) todo.id];
    }
    for (final id in ids) {
      await notifier.cancel(id);
    }
    onAlertsChanged();
  }

  Future<void> resetForgottenList(int listId) async {
    final ids = await _vault.resetForgottenList(listId);
    for (final id in ids) {
      await notifier.cancel(id);
    }
    onAlertsChanged();
  }

  Future<void> markRead(int todoId) async {
    final target = await _requireTarget(todoId);
    if (target.isProtected) {
      await _vault.markAlertRead(todoId);
    } else {
      await todos.setAlertStatus(todoId, AlertStatus.read);
    }

    await notifier.cancel(todoId);
    onAlertsChanged();
  }

  Future<void> rebuildAfterRestore(List<int> previousIds) async {
    final current = await todos.allAlertTargets();
    for (final id in {...previousIds, ...current.map((t) => t.id)}) {
      await notifier.cancel(id);
    }
    for (final target in current) {
      await _apply(target.id);
    }
    await todos.clearRestoredAlertIds();
  }

  Future<void> runCatchUp({DateTime? now}) async {
    final restoredIds = await todos.restoredAlertIds();
    if (restoredIds != null) {
      await rebuildAfterRestore(restoredIds);
    }
    final moment = now ?? DateTime.now();
    final overdue = await todos.overdueAlertTargets(moment);
    var changed = false;
    for (final target in overdue) {
      final decision = scheduler.catchUp(
        status: target.status,
        deadline: target.deadline,
        previousAlertStatus: target.alertStatus,
        now: moment,
      );
      if (decision != null && decision.alertStatus != target.alertStatus) {
        await todos.setAlertStatusRaw(target.id, decision.alertStatus);
        changed = true;
      }
    }
    if (changed) {
      onAlertsChanged();
    }
  }

  Future<void> _apply(int id) async {
    final target = await todos.alertTarget(id);
    if (target == null) {
      return;
    }
    final decision = scheduler.decide(
      status: target.status,
      deadline: target.deadline,
      previousAlertStatus: target.alertStatus,
      now: DateTime.now(),
    );

    if (decision.cancel) {
      await notifier.cancel(id);
    }
    if (decision.alertStatus != target.alertStatus) {
      await todos.setAlertStatusRaw(id, decision.alertStatus);
    }
    if (decision.schedule && decision.when != null) {
      final text = _textFor(target, decision.when!);
      await notifier.schedule(
        AlertMessage(
          todoId: id,
          when: decision.when!,
          title: text.title,
          body: text.body,
        ),
      );
    }
    onAlertsChanged();
  }

  ({String title, String body}) _textFor(
    AlertTarget target,
    DateTime deadline,
  ) {
    if (target.isProtected) {
      return (
        title: target.listTitle,
        body: 'A protected list deadline was reached.',
      );
    }
    return (
      title: target.listTitle,
      body: '${target.todoTitle ?? ''} is due ${formatDeadline(deadline)}.',
    );
  }

  Future<AlertTarget> _requireTarget(int id) async {
    final target = await todos.alertTarget(id);
    if (target == null) {
      throw const RepositoryException('Todo not found.');
    }
    return target;
  }

  LifeGoalsVault get _vault {
    final vault = this.vault;
    if (vault == null) {
      throw const RepositoryException('Protected lists are not available.');
    }
    return vault;
  }

  Future<void> _requestPermissionsOnce() async {
    if (_permissionsRequested) {
      return;
    }
    _permissionsRequested = true;
    try {
      await notifier.requestPermissions();
    } catch (_) {
      return;
    }
  }
}
