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

  group('lockout', () {
    late DateTime now;
    late LifeGoalsVault timed;

    setUp(() async {
      now = DateTime(2026, 12, 1, 10);
      timed = LifeGoalsVault(db, clock: () => now);
      await timed.setPassword(lifeGoalsId, 'right');
      timed.lock();
    });

    Future<void> failTimes(int n) async {
      for (var i = 0; i < n; i++) {
        expect(await timed.unlock(lifeGoalsId, 'bad'), isFalse);
      }
    }

    test(
      'locks on the 4th wrong attempt and rejects the right password',
      () async {
        await failTimes(3);
        expect(await timed.attemptsBeforeLockout(lifeGoalsId), 1);
        await expectLater(
          timed.unlock(lifeGoalsId, 'bad'),
          throwsA(
            isA<LockedOutException>().having(
              (e) => e.remaining,
              'remaining',
              const Duration(seconds: 30),
            ),
          ),
        );
        await expectLater(
          timed.unlock(lifeGoalsId, 'right'),
          throwsA(isA<LockedOutException>()),
        );
        expect(timed.isUnlocked, isFalse);
      },
    );

    test('lockout persists across vault instances and expires', () async {
      await failTimes(3);
      await expectLater(
        timed.unlock(lifeGoalsId, 'bad'),
        throwsA(isA<LockedOutException>()),
      );
      final reopened = LifeGoalsVault(db, clock: () => now);
      expect(await reopened.lockoutRemaining(lifeGoalsId), isNotNull);
      now = now.add(const Duration(seconds: 31));
      expect(await reopened.unlock(lifeGoalsId, 'right'), isTrue);
      expect(await reopened.attemptsBeforeLockout(lifeGoalsId), 4);
    });

    test('delay escalates and is capped at one hour', () async {
      final expected = [
        const Duration(minutes: 1),
        const Duration(minutes: 5),
        const Duration(minutes: 15),
        const Duration(hours: 1),
        const Duration(hours: 1),
      ];
      await failTimes(3);
      await expectLater(
        timed.unlock(lifeGoalsId, 'bad'),
        throwsA(isA<LockedOutException>()),
      );
      for (final delay in expected) {
        now = now.add(const Duration(hours: 2));
        await expectLater(
          timed.unlock(lifeGoalsId, 'bad'),
          throwsA(
            isA<LockedOutException>().having(
              (e) => e.remaining,
              'remaining',
              delay,
            ),
          ),
        );
      }
    });

    test(
      'wrong current password in changePassword counts as an attempt',
      () async {
        for (var i = 0; i < 3; i++) {
          await expectLater(
            timed.changePassword(lifeGoalsId, current: 'bad', next: 'new'),
            throwsA(isA<RepositoryException>()),
          );
        }
        await expectLater(
          timed.changePassword(lifeGoalsId, current: 'bad', next: 'new'),
          throwsA(isA<LockedOutException>()),
        );
      },
    );
  });
}
