import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

part 'database.g.dart';

enum TodoStatus { open, done }

enum AlertStatus { none, pending, read }

enum RoutineKind { image, pdf }

class RoutineEntries extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get weekday => integer()();
  TextColumn get start => text()();
  TextColumn get end => text()();
  TextColumn get title => text()();
  TextColumn get note => text().nullable()();
}

class RoutineDocuments extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get path => text()();
  TextColumn get kind => textEnum<RoutineKind>()();
  TextColumn get originalName => text()();
}

class TodoLists extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get title =>
      text().customConstraint('NOT NULL COLLATE NOCASE UNIQUE')();
  BoolColumn get isProtected => boolean().withDefault(const Constant(false))();
  TextColumn get passwordSalt => text().nullable()();
  TextColumn get passwordHash => text().nullable()();
  IntColumn get failedAttempts => integer().withDefault(const Constant(0))();
  IntColumn get lockedUntil => integer().nullable()();
}

class Todos extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get listId =>
      integer().references(TodoLists, #id, onDelete: KeyAction.cascade)();
  TextColumn get title => text()();
  TextColumn get note => text().nullable()();
  TextColumn get day => text()();
  TextColumn get deadline => text().nullable()();
  TextColumn get status => textEnum<TodoStatus>()();
  TextColumn get alertStatus => textEnum<AlertStatus>()();
}

class Subjects extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name =>
      text().customConstraint('NOT NULL COLLATE NOCASE UNIQUE')();
  TextColumn get notes => text().withDefault(const Constant(''))();
}

class SubjectLinks extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get subjectId =>
      integer().references(Subjects, #id, onDelete: KeyAction.cascade)();
  TextColumn get title => text()();
  TextColumn get url => text()();
}

class SubjectFiles extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get subjectId =>
      integer().references(Subjects, #id, onDelete: KeyAction.cascade)();
  TextColumn get name => text()();
  TextColumn get path => text()();
}

class SubjectPhotos extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get subjectId =>
      integer().references(Subjects, #id, onDelete: KeyAction.cascade)();
  TextColumn get path => text()();
  TextColumn get takenAt => text()();
  TextColumn get name => text().nullable()();
}

@DriftDatabase(
  tables: [
    RoutineEntries,
    RoutineDocuments,
    TodoLists,
    Todos,
    Subjects,
    SubjectLinks,
    SubjectFiles,
    SubjectPhotos,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase() : super(_openConnection());

  AppDatabase.forTesting(super.executor);

  @override
  int get schemaVersion => 7;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
      await _seedDefaultLists();
    },
    onUpgrade: (m, from, to) async {
      if (from < 3) {
        await _removeLegacyLifeGoals();
        await m.createTable(routineDocuments);
      }
      if (from < 4) {
        await m.createTable(subjects);
        await m.createTable(subjectLinks);
        await m.createTable(subjectFiles);
      }
      if (from < 5) {
        await m.createTable(subjectPhotos);
      }
      if (from == 5) {
        await m.addColumn(subjectPhotos, subjectPhotos.name);
      }
      if (from < 7) {
        await m.addColumn(todoLists, todoLists.failedAttempts);
        await m.addColumn(todoLists, todoLists.lockedUntil);
      }
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
    },
  );

  Future<void> _seedDefaultLists() async {
    await batch((b) {
      b.insertAll(todoLists, [
        TodoListsCompanion.insert(title: 'College'),
        TodoListsCompanion.insert(title: 'Portfolio'),
      ]);
    });
  }

  Future<void> _removeLegacyLifeGoals() async {
    final legacy =
        await (select(todoLists)..where(
              (t) => t.title.equals('Life goals') & t.isProtected.equals(true),
            ))
            .getSingleOrNull();
    if (legacy == null) {
      return;
    }
    await transaction(() async {
      await (delete(todos)..where((t) => t.listId.equals(legacy.id))).go();
      await (delete(todoLists)..where((t) => t.id.equals(legacy.id))).go();
    });
  }
}

LazyDatabase _openConnection() {
  return LazyDatabase(() async {
    final directory = await getApplicationDocumentsDirectory();
    final file = File(p.join(directory.path, 'mobile_todo.sqlite'));
    return NativeDatabase.createInBackground(file);
  });
}

final databaseProvider = Provider<AppDatabase>((ref) {
  final database = AppDatabase();
  ref.onDispose(database.close);
  return database;
});
