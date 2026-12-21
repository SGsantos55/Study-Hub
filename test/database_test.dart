import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_todo/data/database.dart';
import 'package:path/path.dart' as p;

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  test('seeds the two default lists once', () async {
    final lists = await db.select(db.todoLists).get();

    expect(lists.length, 2);
    expect(lists.map((l) => l.title), containsAll(['College', 'Portfolio']));
    expect(lists.any((l) => l.title == 'Life goals'), isFalse);

    final college = lists.firstWhere((l) => l.title == 'College');
    expect(college.isProtected, isFalse);

    final again = await db.select(db.todoLists).get();
    expect(again.length, 2);
  });

  test('rejects a second College ignoring case', () async {
    try {
      await db
          .into(db.todoLists)
          .insert(TodoListsCompanion.insert(title: 'college'));
      fail('duplicate title should be rejected');
    } catch (error) {
      expect(error.toString().toLowerCase(), contains('unique'));
    }
  });

  test('deleting a list removes its todos and keeps other lists', () async {
    final lists = await db.select(db.todoLists).get();
    final college = lists.firstWhere((l) => l.title == 'College');
    final portfolio = lists.firstWhere((l) => l.title == 'Portfolio');

    await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            listId: college.id,
            title: 'College task',
            day: '2026-12-01',
            status: TodoStatus.open,
            alertStatus: AlertStatus.none,
          ),
        );
    await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            listId: portfolio.id,
            title: 'Portfolio task',
            day: '2026-12-01',
            status: TodoStatus.open,
            alertStatus: AlertStatus.none,
          ),
        );

    await (db.delete(db.todoLists)..where((t) => t.id.equals(college.id))).go();

    final remainingTodos = await db.select(db.todos).get();
    expect(remainingTodos.length, 1);
    expect(remainingTodos.single.listId, portfolio.id);

    final remainingLists = await db.select(db.todoLists).get();
    expect(remainingLists.length, 1);
    expect(remainingLists.map((l) => l.title), isNot(contains('College')));
  });

  test('keeps rows when the database file is reopened', () async {
    final directory = await Directory.systemTemp.createTemp('mobile_todo_db');
    final file = File(p.join(directory.path, 'test.sqlite'));

    final first = AppDatabase.forTesting(NativeDatabase(file));
    final seeded = await first.select(first.todoLists).get();
    expect(seeded.length, 2);
    await first
        .into(first.routineEntries)
        .insert(
          RoutineEntriesCompanion.insert(
            weekday: 1,
            start: '09:00',
            end: '10:00',
            title: 'Math',
          ),
        );
    await first.close();

    final second = AppDatabase.forTesting(NativeDatabase(file));
    final lists = await second.select(second.todoLists).get();
    final routine = await second.select(second.routineEntries).get();
    expect(lists.length, 2);
    expect(routine.single.title, 'Math');
    await second.close();

    await directory.delete(recursive: true);
  });
}
