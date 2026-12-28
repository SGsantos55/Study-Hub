import 'dart:io';
import 'dart:convert';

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
  BoolColumn get isLocked => boolean().withDefault(const Constant(false))();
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
  BoolColumn get savedToGallery =>
      boolean().withDefault(const Constant(false))();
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
  int get schemaVersion => 9;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
      await _seedDefaultLists();
      await _createBackupTracking();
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
      if (from < 8) {
        await _createBackupTracking();
      }
      if (from >= 4 && from < 9) {
        await m.addColumn(subjects, subjects.isLocked);
      }
      if (from >= 5 && from < 9) {
        await m.addColumn(subjectPhotos, subjectPhotos.savedToGallery);
      }
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
    },
  );

  Future<void> _createBackupTracking() async {
    await customStatement(
      'CREATE TABLE backup_revision '
      '(id INTEGER PRIMARY KEY CHECK(id = 1), revision INTEGER NOT NULL, '
      'restore_alert_ids TEXT)',
    );
    await customStatement(
      'INSERT INTO backup_revision (id, revision) VALUES (1, 1)',
    );
    for (final table in allTables) {
      for (final action in ['INSERT', 'UPDATE', 'DELETE']) {
        final name = table.actualTableName;
        await customStatement(
          'CREATE TRIGGER backup_${name}_${action.toLowerCase()} '
          'AFTER $action ON "$name" BEGIN '
          'UPDATE backup_revision SET revision = revision + 1 WHERE id = 1; END',
        );
      }
    }
  }

  Future<int> backupRevision() async {
    final row = await customSelect(
      'SELECT revision FROM backup_revision WHERE id = 1',
    ).getSingle();
    return row.read<int>('revision');
  }

  Future<List<int>?> restoredAlertIds() async {
    final row = await customSelect(
      'SELECT restore_alert_ids FROM backup_revision WHERE id = 1',
    ).getSingle();
    final value = row.readNullable<String>('restore_alert_ids');
    return value == null ? null : (jsonDecode(value) as List).cast<int>();
  }

  Future<void> clearRestoredAlertIds() => customStatement(
    'UPDATE backup_revision SET restore_alert_ids = NULL WHERE id = 1',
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
