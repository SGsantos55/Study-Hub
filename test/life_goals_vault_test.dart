import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_todo/data/database.dart';
import 'package:mobile_todo/data/repository_exception.dart';
import 'package:mobile_todo/features/lock/life_goals_vault.dart';

void main() {
  late AppDatabase db;
  late LifeGoalsVault vault;
  late int lifeGoalsId;
  late int collegeId;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    vault = LifeGoalsVault(db);
    lifeGoalsId = await db
        .into(db.todoLists)
        .insert(
          TodoListsCompanion.insert(
            title: 'Private',
            isProtected: const Value(true),
          ),
        );
    final lists = await db.select(db.todoLists).get();
    collegeId = lists.firstWhere((l) => l.title == 'College').id;
  });

  tearDown(() async {
    await db.close();
  });

  test('a correct password decrypts titles and notes', () async {
    await vault.setPassword(lifeGoalsId, 'open-sesame');
    final day = DateTime(2026, 12, 1);
    final id = await vault.addTodo(
      listId: lifeGoalsId,
      title: 'Secret plan',
      day: day,
      note: 'Hidden note',
    );

    final row = await (db.select(
      db.todos,
    )..where((t) => t.id.equals(id))).getSingle();
    expect(row.title, isNot('Secret plan'));
    expect(row.title.contains('Secret plan'), isFalse);
    expect(row.note, isNotNull);
    expect(row.note!.contains('Hidden note'), isFalse);

    final todos = await vault.todosForListOnDay(lifeGoalsId, day);
    expect(todos.single.title, 'Secret plan');
    expect(todos.single.note, 'Hidden note');
  });

  test('a wrong password returns no todos and lock clears the key', () async {
    await vault.setPassword(lifeGoalsId, 'open-sesame');
    final day = DateTime(2026, 12, 1);
    await vault.addTodo(listId: lifeGoalsId, title: 'Secret plan', day: day);

    vault.lock();
    expect(vault.isUnlocked, isFalse);
    expect(await vault.unlock(lifeGoalsId, 'wrong'), isFalse);
    expect(vault.isUnlockedFor(lifeGoalsId), isFalse);
    expect(
      () => vault.todosForListOnDay(lifeGoalsId, day),
      throwsA(isA<RepositoryException>()),
    );

    expect(await vault.unlock(lifeGoalsId, 'open-sesame'), isTrue);
    final todos = await vault.todosForListOnDay(lifeGoalsId, day);
    expect(todos.single.title, 'Secret plan');
  });

  test('changing the password re-encrypts and retires the old one', () async {
    await vault.setPassword(lifeGoalsId, 'first-pass');
    final day = DateTime(2026, 12, 1);
    await vault.addTodo(
      listId: lifeGoalsId,
      title: 'Secret plan',
      day: day,
      note: 'Hidden note',
    );

    await vault.changePassword(
      lifeGoalsId,
      current: 'first-pass',
      next: 'second-pass',
    );
    final todos = await vault.todosForListOnDay(lifeGoalsId, day);
    expect(todos.single.title, 'Secret plan');
    expect(todos.single.note, 'Hidden note');

    vault.lock();
    expect(await vault.unlock(lifeGoalsId, 'first-pass'), isFalse);
    expect(await vault.unlock(lifeGoalsId, 'second-pass'), isTrue);
    expect(
      (await vault.todosForListOnDay(lifeGoalsId, day)).single.title,
      'Secret plan',
    );
  });

  test('rejects a wrong current password and a second setup', () async {
    await vault.setPassword(lifeGoalsId, 'first-pass');

    expect(
      () => vault.changePassword(
        lifeGoalsId,
        current: 'wrong',
        next: 'second-pass',
      ),
      throwsA(isA<RepositoryException>()),
    );
    expect(
      () => vault.setPassword(lifeGoalsId, 'again'),
      throwsA(isA<RepositoryException>()),
    );
  });

  test('adds a password to a plain list', () async {
    await vault.setPassword(collegeId, 'nope');
    final college = await (db.select(
      db.todoLists,
    )..where((t) => t.id.equals(collegeId))).getSingle();
    expect(college.isProtected, isTrue);
    expect(college.passwordSalt, isNotNull);

    final id = await vault.addTodo(
      listId: collegeId,
      title: 'Now private',
      day: DateTime(2026, 12, 1),
    );
    final row = await (db.select(
      db.todos,
    )..where((t) => t.id.equals(id))).getSingle();
    expect(row.title.contains('Now private'), isFalse);
  });

  test('the database file holds ciphertext, not the titles', () async {
    final directory = await Directory.systemTemp.createTemp('vault_test');
    final file = File('${directory.path}/mobile_todo.sqlite');
    final fileDb = AppDatabase.forTesting(NativeDatabase(file));
    final fileVault = LifeGoalsVault(fileDb);
    final protectedId = await fileDb
        .into(fileDb.todoLists)
        .insert(
          TodoListsCompanion.insert(
            title: 'Private',
            isProtected: const Value(true),
          ),
        );

    await fileVault.setPassword(protectedId, 'file-pass');
    await fileVault.addTodo(
      listId: protectedId,
      title: 'File secret title',
      day: DateTime(2026, 12, 1),
      note: 'File secret note',
    );
    await fileDb.close();

    final bytes = await file.readAsBytes();
    final text = latin1.decode(bytes, allowInvalid: true);
    expect(text.contains('File secret title'), isFalse);
    expect(text.contains('File secret note'), isFalse);

    await directory.delete(recursive: true);
  });
}
