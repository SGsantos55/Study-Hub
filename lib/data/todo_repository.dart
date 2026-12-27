import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../utils/dates.dart';
import 'database.dart';
import 'repository_exception.dart';

class PendingAlert {
  const PendingAlert({
    required this.todoId,
    required this.listId,
    required this.listTitle,
    required this.deadline,
    this.todoTitle,
    this.note,
    this.isProtected = false,
  });

  final int todoId;
  final int listId;
  final String listTitle;
  final String? todoTitle;
  final String? note;
  final DateTime? deadline;
  final bool isProtected;

  PendingAlert copyWith({String? todoTitle, String? note}) {
    return PendingAlert(
      todoId: todoId,
      listId: listId,
      listTitle: listTitle,
      deadline: deadline,
      todoTitle: todoTitle ?? this.todoTitle,
      note: note ?? this.note,
      isProtected: isProtected,
    );
  }
}

class AlertTarget {
  const AlertTarget({
    required this.id,
    required this.listId,
    required this.listTitle,
    required this.status,
    required this.alertStatus,
    required this.isProtected,
    this.todoTitle,
    this.deadline,
  });

  final int id;
  final int listId;
  final String listTitle;
  final String? todoTitle;
  final TodoStatus status;
  final DateTime? deadline;
  final AlertStatus alertStatus;
  final bool isProtected;
}

class TodoRepository {
  TodoRepository(this._database);

  final AppDatabase _database;

  Future<List<Todo>> todosForListOnDay(int listId, DateTime day) async {
    await _requireUnprotectedList(listId);
    return (_database.select(_database.todos)
          ..where((t) => t.listId.equals(listId) & t.day.equals(formatDay(day)))
          ..orderBy([(t) => OrderingTerm.asc(t.title)]))
        .get();
  }

  Future<Todo?> getTodo(int id) async {
    final todo = await (_database.select(
      _database.todos,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
    if (todo == null) {
      return null;
    }
    await _requireUnprotectedList(todo.listId);
    return todo;
  }

  Future<List<Todo>> allTodosForList(int listId) async {
    await _requireUnprotectedList(listId);
    return (_database.select(
      _database.todos,
    )..where((t) => t.listId.equals(listId))).get();
  }

  Future<List<Todo>> overdueOpenTodos(DateTime now) async {
    final todoTable = _database.todos;
    final listTable = _database.todoLists;
    final rows =
        await (_database.select(todoTable).join([
              innerJoin(listTable, listTable.id.equalsExp(todoTable.listId)),
            ])..where(
              todoTable.status.equalsValue(TodoStatus.open) &
                  todoTable.deadline.isNotNull() &
                  listTable.isProtected.equals(false),
            ))
            .get();
    final overdue = <Todo>[];
    for (final row in rows) {
      final todo = row.readTable(todoTable);
      final deadline = _parseDeadline(todo.deadline);
      if (deadline != null && !deadline.isAfter(now)) {
        overdue.add(todo);
      }
    }
    return overdue;
  }

  Future<AlertTarget?> alertTarget(int id) async {
    final todoTable = _database.todos;
    final listTable = _database.todoLists;
    final row = await (_database.select(todoTable).join([
      innerJoin(listTable, listTable.id.equalsExp(todoTable.listId)),
    ])..where(todoTable.id.equals(id))).getSingleOrNull();
    if (row == null) {
      return null;
    }

    return _targetFromRow(row);
  }

  Future<List<AlertTarget>> allAlertTargets() async {
    final rows = await _database.select(_database.todos).join([
      innerJoin(
        _database.todoLists,
        _database.todoLists.id.equalsExp(_database.todos.listId),
      ),
    ]).get();
    return rows.map(_targetFromRow).toList();
  }

  Future<List<int>?> restoredAlertIds() => _database.restoredAlertIds();

  Future<void> clearRestoredAlertIds() => _database.clearRestoredAlertIds();

  Future<List<AlertTarget>> overdueAlertTargets(DateTime now) async {
    final todoTable = _database.todos;
    final listTable = _database.todoLists;
    final rows =
        await (_database.select(todoTable).join([
              innerJoin(listTable, listTable.id.equalsExp(todoTable.listId)),
            ])..where(
              todoTable.status.equalsValue(TodoStatus.open) &
                  todoTable.deadline.isNotNull(),
            ))
            .get();
    final overdue = <AlertTarget>[];
    for (final row in rows) {
      final target = _targetFromRow(row);
      final deadline = target.deadline;
      if (deadline != null && !deadline.isAfter(now)) {
        overdue.add(target);
      }
    }
    return overdue;
  }

  Future<List<PendingAlert>> pendingAlerts() async {
    final todoTable = _database.todos;
    final listTable = _database.todoLists;
    final rows = await (_database.select(todoTable).join([
      innerJoin(listTable, listTable.id.equalsExp(todoTable.listId)),
    ])..where(todoTable.alertStatus.equalsValue(AlertStatus.pending))).get();
    return [
      for (final row in rows)
        PendingAlert(
          todoId: row.readTable(todoTable).id,
          listId: row.readTable(listTable).id,
          listTitle: row.readTable(listTable).title,
          todoTitle: row.readTable(listTable).isProtected
              ? null
              : row.readTable(todoTable).title,
          note: row.readTable(listTable).isProtected
              ? null
              : row.readTable(todoTable).note,
          deadline: _parseDeadline(row.readTable(todoTable).deadline),
          isProtected: row.readTable(listTable).isProtected,
        ),
    ];
  }

  AlertTarget _targetFromRow(TypedResult row) {
    final todo = row.readTable(_database.todos);
    final list = row.readTable(_database.todoLists);
    return AlertTarget(
      id: todo.id,
      listId: list.id,
      listTitle: list.title,
      todoTitle: list.isProtected ? null : todo.title,
      status: todo.status,
      deadline: _parseDeadline(todo.deadline),
      alertStatus: todo.alertStatus,
      isProtected: list.isProtected,
    );
  }

  Future<void> setAlertStatus(int id, AlertStatus status) async {
    final todo = await _requireEditableTodo(id);
    await (_database.update(_database.todos)
          ..where((t) => t.id.equals(todo.id)))
        .write(TodosCompanion(alertStatus: Value(status)));
  }

  Future<void> setAlertStatusRaw(int id, AlertStatus status) async {
    await (_database.update(_database.todos)..where((t) => t.id.equals(id)))
        .write(TodosCompanion(alertStatus: Value(status)));
  }

  Future<int> addTodo({
    required int listId,
    required String title,
    required DateTime day,
    String? note,
    DateTime? deadline,
  }) async {
    await _requireUnprotectedList(listId);
    final normalized = _normalizeTitle(title);
    return _database
        .into(_database.todos)
        .insert(
          TodosCompanion.insert(
            listId: listId,
            title: normalized,
            day: formatDay(day),
            note: Value(_normalizeNote(note)),
            deadline: Value(deadline?.toIso8601String()),
            status: TodoStatus.open,
            alertStatus: AlertStatus.none,
          ),
        );
  }

  Future<void> updateTodo(
    int id, {
    required String title,
    required DateTime day,
    String? note,
    DateTime? deadline,
  }) async {
    final todo = await _requireEditableTodo(id);
    await (_database.update(
      _database.todos,
    )..where((t) => t.id.equals(todo.id))).write(
      TodosCompanion(
        title: Value(_normalizeTitle(title)),
        day: Value(formatDay(day)),
        note: Value(_normalizeNote(note)),
        deadline: Value(deadline?.toIso8601String()),
      ),
    );
  }

  Future<void> deleteTodo(int id) async {
    final todo = await _requireEditableTodo(id);
    await (_database.delete(
      _database.todos,
    )..where((t) => t.id.equals(todo.id))).go();
  }

  Future<void> setStatus(int id, TodoStatus status) async {
    final todo = await _requireEditableTodo(id);
    await (_database.update(_database.todos)
          ..where((t) => t.id.equals(todo.id)))
        .write(TodosCompanion(status: Value(status)));
  }

  Future<Todo> _requireEditableTodo(int id) async {
    final todo = await (_database.select(
      _database.todos,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
    if (todo == null) {
      throw const RepositoryException('Todo not found.');
    }
    await _requireUnprotectedList(todo.listId);
    return todo;
  }

  Future<void> _requireUnprotectedList(int listId) async {
    final list = await (_database.select(
      _database.todoLists,
    )..where((t) => t.id.equals(listId))).getSingleOrNull();
    if (list == null) {
      throw const RepositoryException('List not found.');
    }
    if (list.isProtected) {
      throw const RepositoryException('This list is locked. Unlock it first.');
    }
  }

  String _normalizeTitle(String title) {
    final normalized = title.trim();
    if (normalized.isEmpty) {
      throw const RepositoryException('Todo title cannot be empty.');
    }
    return normalized;
  }

  DateTime? _parseDeadline(String? raw) {
    if (raw == null) {
      return null;
    }
    return DateTime.tryParse(raw);
  }

  String? _normalizeNote(String? note) {
    final normalized = note?.trim();
    return (normalized == null || normalized.isEmpty) ? null : normalized;
  }
}

final todoRepositoryProvider = Provider<TodoRepository>((ref) {
  return TodoRepository(ref.watch(databaseProvider));
});
