import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_todo/data/database.dart';
import 'package:mobile_todo/data/list_repository.dart';
import 'package:mobile_todo/data/repository_exception.dart';
import 'package:mobile_todo/data/todo_repository.dart';

void main() {
  late AppDatabase db;
  late ListRepository lists;
  late TodoRepository todos;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    lists = ListRepository(db);
    todos = TodoRepository(db);
  });

  tearDown(() async {
    await db.close();
  });

  Future<TodoList> seededList(String title) async {
    final all = await lists.getLists();
    return all.firstWhere((list) => list.title == title);
  }

  Future<TodoList> protectedList([String title = 'Private']) async {
    final id = await lists.createList(title, isProtected: true);
    return (await lists.getList(id))!;
  }

  test('creates a list and rejects blank and duplicate titles', () async {
    final id = await lists.createList('Fourth');
    expect(id, greaterThan(0));

    await expectLater(
      lists.createList('   '),
      throwsA(isA<RepositoryException>()),
    );
    await expectLater(
      lists.createList('college'),
      throwsA(isA<RepositoryException>()),
    );
  });

  test('creates a protected list when asked', () async {
    final private = await protectedList();
    expect(private.isProtected, isTrue);
    expect(private.passwordSalt, isNull);
    expect(private.passwordHash, isNull);
  });

  test('rename rejects a collision and preserves protection fields', () async {
    final college = await seededList('College');
    final portfolio = await seededList('Portfolio');

    await expectLater(
      lists.renameList(college.id, portfolio.title),
      throwsA(isA<RepositoryException>()),
    );

    final private = await protectedList();
    await (db.update(
      db.todoLists,
    )..where((t) => t.id.equals(private.id))).write(
      const TodoListsCompanion(
        passwordSalt: Value('salt'),
        passwordHash: Value('hash'),
      ),
    );

    await lists.renameList(private.id, 'Personal goals');
    final renamed = await lists.getList(private.id);
    expect(renamed!.title, 'Personal goals');
    expect(renamed.isProtected, isTrue);
    expect(renamed.passwordSalt, 'salt');
    expect(renamed.passwordHash, 'hash');
  });

  test('deleting a list cascades only its todos', () async {
    final college = await seededList('College');
    final portfolio = await seededList('Portfolio');
    final day = DateTime(2026, 12, 1);

    await todos.addTodo(listId: college.id, title: 'A', day: day);
    await todos.addTodo(listId: portfolio.id, title: 'B', day: day);

    await lists.deleteList(college.id);

    final remaining = await db.select(db.todos).get();
    expect(remaining.length, 1);
    expect(remaining.single.listId, portfolio.id);

    final remainingLists = await lists.getLists();
    expect(remainingLists.length, 1);
  });

  test('marking done keeps the todo on its day', () async {
    final college = await seededList('College');
    final day = DateTime(2026, 12, 1);

    final id = await todos.addTodo(listId: college.id, title: 'Task', day: day);
    await todos.setStatus(id, TodoStatus.done);

    final todo = await todos.getTodo(id);
    expect(todo!.status, TodoStatus.done);
    expect(todo.day, '2026-12-01');
    expect(todo.alertStatus, AlertStatus.none);
  });

  test('College accepts todos while a protected list is refused', () async {
    final college = await seededList('College');
    final private = await protectedList();
    final day = DateTime(2026, 12, 1);

    final id = await todos.addTodo(
      listId: college.id,
      title: 'College task',
      day: day,
    );
    expect(id, greaterThan(0));

    await expectLater(
      todos.addTodo(listId: private.id, title: 'Secret', day: day),
      throwsA(isA<RepositoryException>()),
    );
    await expectLater(
      todos.todosForListOnDay(private.id, day),
      throwsA(isA<RepositoryException>()),
    );
  });

  test('protected list todos cannot be read, edited, or deleted', () async {
    final private = await protectedList();
    final day = DateTime(2026, 12, 1);

    final plantedId = await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            listId: private.id,
            title: 'Planted',
            day: '2026-12-01',
            status: TodoStatus.open,
            alertStatus: AlertStatus.none,
          ),
        );

    await expectLater(
      todos.getTodo(plantedId),
      throwsA(isA<RepositoryException>()),
    );
    await expectLater(
      todos.updateTodo(plantedId, title: 'Changed', day: day),
      throwsA(isA<RepositoryException>()),
    );
    await expectLater(
      todos.setStatus(plantedId, TodoStatus.done),
      throwsA(isA<RepositoryException>()),
    );
    await expectLater(
      todos.deleteTodo(plantedId),
      throwsA(isA<RepositoryException>()),
    );

    final stillThere = await db.select(db.todos).get();
    expect(stillThere.length, 1);
    expect(stillThere.single.title, 'Planted');
  });
}
