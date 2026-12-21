import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_todo/data/database.dart';
import 'package:mobile_todo/data/list_repository.dart';
import 'package:mobile_todo/data/todo_repository.dart';
import 'package:mobile_todo/services/daily_report.dart';

void main() {
  late AppDatabase db;
  late ListRepository lists;
  late TodoRepository todos;
  late DailyReportService report;

  final day = DateTime(2026, 12, 1);
  final otherDay = DateTime(2026, 12, 2);

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    lists = ListRepository(db);
    todos = TodoRepository(db);
    report = DailyReportService(db);
  });

  tearDown(() async {
    await db.close();
  });

  Future<TodoList> seededList(String title) async {
    final all = await lists.getLists();
    return all.firstWhere((list) => list.title == title);
  }

  Future<TodoList> protectedList() async {
    final id = await lists.createList('Private', isProtected: true);
    return (await lists.getList(id))!;
  }

  test('splits open and done todos for the selected day', () async {
    final college = await seededList('College');
    final portfolio = await seededList('Portfolio');
    final private = await protectedList();

    await todos.addTodo(listId: college.id, title: 'College open', day: day);
    final doneId = await todos.addTodo(
      listId: portfolio.id,
      title: 'Portfolio done',
      day: day,
    );
    await todos.setStatus(doneId, TodoStatus.done);
    await todos.addTodo(
      listId: college.id,
      title: 'Another day',
      day: otherDay,
    );

    final result = await report.buildReport(
      day: day,
      unlockedProtectedListIds: {private.id},
    );

    expect(result.open.length, 1);
    expect(result.open.single.title, 'College open');
    expect(result.open.single.listTitle, 'College');

    expect(result.done.length, 1);
    expect(result.done.single.title, 'Portfolio done');
    expect(result.done.single.listTitle, 'Portfolio');

    expect(result.lockedLists, isEmpty);
    expect(result.isEmpty, isFalse);
  });

  test('locked protected list leaks no title, note, or count', () async {
    final college = await seededList('College');
    final private = await protectedList();

    await todos.addTodo(listId: college.id, title: 'Visible', day: day);
    await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            listId: private.id,
            title: 'Secret plan',
            day: '2026-12-01',
            note: const Value('Secret note'),
            status: TodoStatus.open,
            alertStatus: AlertStatus.none,
          ),
        );

    final result = await report.buildReport(day: day);

    expect(result.lockedLists.length, 1);
    expect(result.lockedLists.single.listTitle, 'Private');
    expect(result.lockedLists.single.listId, private.id);

    final visible = [...result.open, ...result.done];
    expect(visible.length, 1);
    expect(visible.single.title, 'Visible');
    expect(
      visible.any((t) => t.title.contains('Secret') || t.note == 'Secret note'),
      isFalse,
    );
  });

  test('unlocked protected list contributes only that day\'s todos', () async {
    final private = await protectedList();

    await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            listId: private.id,
            title: 'Today secret',
            day: '2026-12-01',
            status: TodoStatus.open,
            alertStatus: AlertStatus.none,
          ),
        );
    await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            listId: private.id,
            title: 'Tomorrow secret',
            day: '2026-12-02',
            status: TodoStatus.open,
            alertStatus: AlertStatus.none,
          ),
        );

    final result = await report.buildReport(
      day: day,
      unlockedProtectedListIds: {private.id},
    );

    expect(result.lockedLists, isEmpty);
    expect(result.open.length, 1);
    expect(result.open.single.title, 'Today secret');
    expect(result.open.single.isProtected, isTrue);
  });

  test('single-list filter excludes other lists', () async {
    final college = await seededList('College');
    final portfolio = await seededList('Portfolio');

    await todos.addTodo(listId: college.id, title: 'College', day: day);
    await todos.addTodo(listId: portfolio.id, title: 'Portfolio', day: day);

    final result = await report.buildReport(day: day, listId: college.id);

    expect(result.open.length, 1);
    expect(result.open.single.listTitle, 'College');
    expect(result.lockedLists, isEmpty);
  });

  test('a day with nothing is an empty report', () async {
    final college = await seededList('College');

    final result = await report.buildReport(day: day, listId: college.id);

    expect(result.isEmpty, isTrue);
  });
}
