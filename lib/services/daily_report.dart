import 'package:drift/drift.dart';

import '../data/database.dart';
import '../utils/dates.dart';

class ReportTodo {
  const ReportTodo({
    required this.id,
    required this.listId,
    required this.listTitle,
    required this.title,
    required this.note,
    required this.day,
    required this.deadline,
    required this.status,
    required this.alertStatus,
    required this.isProtected,
  });

  final int id;
  final int listId;
  final String listTitle;
  final String title;
  final String? note;
  final String day;
  final DateTime? deadline;
  final TodoStatus status;
  final AlertStatus alertStatus;
  final bool isProtected;
}

class LockedListPlaceholder {
  const LockedListPlaceholder({required this.listId, required this.listTitle});

  final int listId;
  final String listTitle;
}

class DailyReport {
  const DailyReport({
    required this.open,
    required this.done,
    required this.lockedLists,
  });

  final List<ReportTodo> open;
  final List<ReportTodo> done;
  final List<LockedListPlaceholder> lockedLists;

  bool get isEmpty => open.isEmpty && done.isEmpty && lockedLists.isEmpty;
}

class DailyReportService {
  DailyReportService(this._database, {this.protectedTodos});

  final AppDatabase _database;
  final Future<List<Todo>> Function(int listId, DateTime day)? protectedTodos;

  Future<DailyReport> buildReport({
    required DateTime day,
    int? listId,
    Set<int> unlockedProtectedListIds = const <int>{},
  }) async {
    final dayKey = formatDay(day);
    final allLists = await (_database.select(
      _database.todoLists,
    )..orderBy([(t) => OrderingTerm.asc(t.id)])).get();

    final targetLists = listId == null
        ? allLists
        : allLists.where((list) => list.id == listId).toList();

    final open = <ReportTodo>[];
    final done = <ReportTodo>[];
    final locked = <LockedListPlaceholder>[];

    for (final list in targetLists) {
      final isLocked =
          list.isProtected && !unlockedProtectedListIds.contains(list.id);
      if (isLocked) {
        locked.add(
          LockedListPlaceholder(listId: list.id, listTitle: list.title),
        );
        continue;
      }

      if (list.isProtected && protectedTodos != null) {
        final todos = await protectedTodos!(list.id, day);
        for (final todo in todos) {
          final reportTodo = ReportTodo(
            id: todo.id,
            listId: list.id,
            listTitle: list.title,
            title: todo.title,
            note: todo.note,
            day: todo.day,
            deadline: todo.deadline == null
                ? null
                : DateTime.tryParse(todo.deadline!),
            status: todo.status,
            alertStatus: todo.alertStatus,
            isProtected: true,
          );
          if (todo.status == TodoStatus.done) {
            done.add(reportTodo);
          } else {
            open.add(reportTodo);
          }
        }
        continue;
      }

      final rows =
          await (_database.select(_database.todos)
                ..where((t) => t.listId.equals(list.id) & t.day.equals(dayKey))
                ..orderBy([(t) => OrderingTerm.asc(t.title)]))
              .get();

      for (final row in rows) {
        final reportTodo = ReportTodo(
          id: row.id,
          listId: list.id,
          listTitle: list.title,
          title: row.title,
          note: row.note,
          day: row.day,
          deadline: row.deadline == null
              ? null
              : DateTime.tryParse(row.deadline!),
          status: row.status,
          alertStatus: row.alertStatus,
          isProtected: list.isProtected,
        );
        if (row.status == TodoStatus.done) {
          done.add(reportTodo);
        } else {
          open.add(reportTodo);
        }
      }
    }

    return DailyReport(open: open, done: done, lockedLists: locked);
  }
}
