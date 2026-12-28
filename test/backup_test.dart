import 'dart:convert';
import 'dart:io';
import 'dart:async';

import 'package:cryptography/cryptography.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_todo/data/database.dart';
import 'package:mobile_todo/data/repository_exception.dart';
import 'package:mobile_todo/features/backup/backup_service.dart';
import 'package:mobile_todo/features/backup/backup_storage.dart';
import 'package:path/path.dart' as p;

class MemoryBackupPreferences implements BackupPreferences {
  String? value;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String value) async => this.value = value;
}

class LocalBackupStorage implements BackupStorage {
  LocalBackupStorage(this.directory);
  final Directory directory;
  bool locked = false;
  bool failWrite = false;
  Future<void> Function()? onWrite;
  final deleted = <String>[];

  @override
  Future<bool> acquire() async {
    if (locked) return false;
    locked = true;
    return true;
  }

  @override
  Future<void> release() async => locked = false;

  @override
  Future<String?> pickFolder() async => directory.path;

  @override
  Future<List<BackupDocument>> list(String tree) async => [
    for (final file in directory.listSync().whereType<File>())
      BackupDocument(
        file.uri.toString(),
        p.basename(file.path),
        file.lengthSync(),
      ),
  ];

  @override
  Future<String> write(String tree, String name, File file) async {
    if (failWrite) throw const FileSystemException('full');
    final result = await file.copy(p.join(directory.path, name));
    await onWrite?.call();
    return result.uri.toString();
  }

  @override
  Future<void> read(String uri, File target) async {
    await File.fromUri(Uri.parse(uri)).copy(target.path);
  }

  @override
  Future<String> commit(String uri, String name) async =>
      (await File.fromUri(Uri.parse(uri)).rename(p.join(directory.path, name)))
          .uri
          .toString();

  @override
  Future<void> delete(String uri) async {
    deleted.add(uri);
    await File.fromUri(Uri.parse(uri)).delete();
  }
}

void main() {
  late Directory root;
  late Directory docs;
  late Directory external;
  late AppDatabase database;
  late LocalBackupStorage storage;
  late MemoryBackupPreferences preferences;
  late BackupService service;
  final key = SecretKey(List.generate(32, (i) => i));
  final salt = List.generate(32, (i) => 31 - i);

  setUp(() async {
    root = await Directory.systemTemp.createTemp('studyhub_backup_test_');
    docs = await Directory(p.join(root.path, 'documents')).create();
    external = await Directory(p.join(root.path, 'external')).create();
    database = AppDatabase.forTesting(NativeDatabase.memory());
    storage = LocalBackupStorage(external);
    preferences = MemoryBackupPreferences()
      ..value = jsonEncode({
        'enabled': true,
        'tree': external.path,
        'salt': base64Encode(salt),
        'key': base64Encode(await key.extractBytes()),
      });
    service = BackupService(
      database: database,
      storage: storage,
      preferences: preferences,
      documents: () async => docs,
      temporary: () async => root,
      debounce: const Duration(hours: 1),
      maxWait: const Duration(hours: 2),
    );
  });

  tearDown(() async {
    service.dispose();
    await database.close();
    await root.delete(recursive: true);
  });

  Future<int> populate() async {
    final id = await database
        .into(database.subjects)
        .insert(
          SubjectsCompanion.insert(
            name: 'Physics',
            notes: const Value('नमस्ते\nLine two: dictated notes 📝'),
          ),
        );
    await database
        .into(database.subjectLinks)
        .insert(
          SubjectLinksCompanion.insert(
            subjectId: id,
            title: 'Reference',
            url: 'https://example.com',
          ),
        );
    for (final type in ['pdf', 'photo', 'routine']) {
      final file = File(p.join(docs.path, type));
      await file.writeAsBytes(List.generate(300000, (i) => i % 256));
      if (type == 'pdf') {
        await database
            .into(database.subjectFiles)
            .insert(
              SubjectFilesCompanion.insert(
                subjectId: id,
                name: 'Syllabus',
                path: file.path,
              ),
            );
      } else if (type == 'photo') {
        await database
            .into(database.subjectPhotos)
            .insert(
              SubjectPhotosCompanion.insert(
                subjectId: id,
                path: file.path,
                takenAt: '2026-12-27',
                name: const Value('Board'),
              ),
            );
      } else {
        await database
            .into(database.routineDocuments)
            .insert(
              RoutineDocumentsCompanion.insert(
                path: file.path,
                kind: RoutineKind.image,
                originalName: 'routine.png',
              ),
            );
      }
    }
    final list = await database
        .into(database.todoLists)
        .insert(
          TodoListsCompanion.insert(
            title: 'Private',
            isProtected: const Value(true),
            passwordSalt: const Value('salt'),
            passwordHash: const Value('hash'),
          ),
        );
    await database
        .into(database.todos)
        .insert(
          TodosCompanion.insert(
            listId: list,
            title: 'encrypted-title',
            note: const Value('encrypted-note'),
            day: '2026-12-27',
            status: TodoStatus.open,
            alertStatus: AlertStatus.read,
          ),
        );
    return id;
  }

  test(
    'encrypted snapshot restores notes, links, files and protected payloads',
    () async {
      await populate();
      expect(await service.backup(), isTrue);
      final document = (await storage.list(external.path)).single;
      expect(document.name, endsWith('.studyhub-backup'));
      final bytes = await File.fromUri(Uri.parse(document.uri)).readAsBytes();
      expect(
        utf8.decode(bytes, allowMalformed: true),
        isNot(contains('Physics')),
      );
      final directory = await root.createTemp('decode_');
      final snapshot = await service.archive.decode(
        File.fromUri(Uri.parse(document.uri)),
        directory,
        key: key,
      );
      await database.delete(database.subjects).go();
      await service.restore(snapshot);
      final subject = await database.select(database.subjects).getSingle();
      expect(subject.notes, 'नमस्ते\nLine two: dictated notes 📝');
      expect(
        (await database.select(database.subjectLinks).getSingle()).title,
        'Reference',
      );
      final photo = await database.select(database.subjectPhotos).getSingle();
      expect(photo.name, 'Board');
      expect(photo.path, isNot(p.join(docs.path, 'photo')));
      expect(await File(photo.path).length(), 300000);
      expect(
        await File(
          (await database.select(database.subjectFiles).getSingle()).path,
        ).length(),
        300000,
      );
      expect(
        await File(
          (await database.select(database.routineDocuments).getSingle()).path,
        ).length(),
        300000,
      );
      final todo = await database.select(database.todos).getSingle();
      expect(todo.title, 'encrypted-title');
      expect(todo.note, 'encrypted-note');
      expect(todo.alertStatus, AlertStatus.read);
      final list = await (database.select(
        database.todoLists,
      )..where((t) => t.id.equals(todo.listId))).getSingle();
      expect(list.passwordHash, 'hash');
    },
  );

  test('wrong key, truncated and modified backups are rejected', () async {
    await populate();
    expect(await service.backup(), isTrue);
    final file = File.fromUri(Uri.parse((await storage.list('')).single.uri));
    final bytes = await file.readAsBytes();
    final directory = await root.createTemp('bad_');
    await expectLater(
      service.archive.decode(
        file,
        directory,
        key: SecretKey(List.filled(32, 99)),
      ),
      throwsA(isA<RepositoryException>()),
    );
    await file.writeAsBytes(bytes.sublist(0, bytes.length - 10));
    await expectLater(
      service.archive.decode(file, directory, key: key),
      throwsA(isA<RepositoryException>()),
    );
    bytes[bytes.length - 20] ^= 1;
    await file.writeAsBytes(bytes);
    await expectLater(
      service.archive.decode(file, directory, key: key),
      throwsA(isA<RepositoryException>()),
    );
    expect((await database.select(database.subjects).get()).length, 1);
  });

  test('failed write keeps older backup and pending revision', () async {
    await populate();
    expect(await service.backup(), isTrue);
    final original = (await storage.list('')).single.uri;
    storage.failWrite = true;
    await database.customStatement("UPDATE subjects SET notes = 'new'");
    expect(await service.backup(), isFalse);
    expect(service.pending, isTrue);
    expect(service.error, isNotNull);
    expect((await storage.list('')).single.uri, original);
    expect(storage.deleted, isEmpty);
  });

  test('changes during writing remain pending for another backup', () async {
    await populate();
    storage.onWrite = () => database.customStatement(
      "UPDATE subjects SET notes = 'edited during backup'",
    );
    expect(await service.backup(), isTrue);
    expect(service.pending, isTrue);
    storage.onWrite = null;
    expect(await service.backup(), isTrue);
    expect(service.pending, isFalse);
  });

  test('invalid restore references roll back existing data', () async {
    await populate();
    final directory = await root.createTemp('snapshot_');
    final snapshot = await service.archive.capture(database, directory, docs);
    (snapshot.manifest['tables']['todos'] as List).first['list_id'] = 999;
    await expectLater(service.restore(snapshot), throwsA(anything));
    expect(
      (await database.select(database.subjects).getSingle()).name,
      'Physics',
    );
    expect(
      (await database.select(database.todos).getSingle()).listId,
      isNot(999),
    );
  });

  test('untrusted file paths and schema versions are rejected', () async {
    await populate();
    final directory = await root.createTemp('snapshot_');
    final snapshot = await service.archive.capture(database, directory, docs);
    final photo = (snapshot.manifest['tables']['subject_photos'] as List).first;
    photo['path'] = '../../outside';
    await expectLater(
      service.archive.importRows(database, snapshot),
      throwsA(isA<RepositoryException>()),
    );
    expect(
      (await database.select(database.subjects).getSingle()).name,
      'Physics',
    );
    snapshot.manifest['schema'] = 999;
    final output = File(p.join(root.path, 'future'));
    await service.archive.encode(snapshot, output, key, salt);
    await expectLater(
      service.archive.decode(output, directory, key: key),
      throwsA(isA<RepositoryException>()),
    );
  });

  test('retention keeps five recent and seven daily copies, ignores partials', () {
    final documents = [
      for (var day = 0; day < 12; day++)
        for (var hour = 0; hour < 3; hour++)
          BackupDocument(
            '$day-$hour',
            'studyhub_${DateTime.utc(2026, 12, 27 - day, hour).microsecondsSinceEpoch}'
                '.studyhub-backup',
            100,
          ),
      const BackupDocument(
        'partial',
        'studyhub_100.studyhub-backup.pending',
        1,
      ),
      const BackupDocument('other', 'holiday.jpg', 1),
    ];
    final removed = BackupService.retention(documents)
        .map((d) => d.uri)
        .toSet();
    expect(removed, isNot(contains('partial')));
    expect(removed, isNot(contains('other')));
    for (final recent in ['0-2', '0-1', '0-0', '1-2', '1-1']) {
      expect(removed, isNot(contains(recent)));
    }
    for (var day = 0; day < 7; day++) {
      expect(removed, isNot(contains('$day-2')));
    }
    expect(removed, contains('11-2'));
  });

  test('exclusive backup lock rejects overlapping jobs', () async {
    storage.locked = true;
    expect(await service.backup(), isFalse);
    expect(await storage.list(''), isEmpty);
  });

  test('password restores on a fresh instance without cached key', () async {
    await populate();
    await service.configure(external.path, 'reinstall-password');
    final file = (await storage.list('')).single;
    final freshPreferences = MemoryBackupPreferences();
    final fresh = BackupService(
      database: database,
      storage: storage,
      preferences: freshPreferences,
      documents: () async => docs,
      temporary: () async => root,
    );
    try {
      final preview = await fresh.preview(file.uri, 'reinstall-password');
      expect(
        preview.manifest['tables']['subjects'].first['notes'],
        'नमस्ते\nLine two: dictated notes 📝',
      );
      await preview.directory.delete(recursive: true);
      await expectLater(
        fresh.preview(file.uri, 'wrong-password'),
        throwsA(isA<RepositoryException>()),
      );
      expect((await database.select(database.subjects).get()).length, 1);
    } finally {
      fresh.dispose();
    }
  });

  test('successful database edits schedule automatic backup', () async {
    final automatic = BackupService(
      database: database,
      storage: storage,
      preferences: preferences,
      documents: () async => docs,
      temporary: () async => root,
      debounce: const Duration(milliseconds: 5),
      maxWait: const Duration(milliseconds: 30),
    );
    final completed = Completer<void>();
    automatic.addListener(() {
      if (automatic.lastSuccess != null &&
          !automatic.busy &&
          !automatic.pending &&
          !completed.isCompleted) {
        completed.complete();
      }
    });
    try {
      await automatic.start();
      await database
          .into(database.subjects)
          .insert(SubjectsCompanion.insert(name: 'Automatic'));
      await completed.future.timeout(const Duration(seconds: 30));
      expect(automatic.lastSuccess, isNotNull);
      expect(await storage.list(''), isNotEmpty);
    } finally {
      automatic.dispose();
    }
  });

  test(
    'database revision persists across a v7 upgrade and reopening',
    () async {
      final file = File(p.join(root.path, 'old.sqlite'));
      var db = AppDatabase.forTesting(NativeDatabase(file));
      await db.select(db.subjects).get();
      final triggers = await db
          .customSelect("SELECT name FROM sqlite_master WHERE type = 'trigger'")
          .get();
      for (final trigger in triggers) {
        await db.customStatement(
          'DROP TRIGGER "${trigger.read<String>('name')}"',
        );
      }
      await db.customStatement('DROP TABLE backup_revision');
      await db.customStatement('ALTER TABLE subjects DROP COLUMN is_locked');
      await db.customStatement(
        'ALTER TABLE subject_photos DROP COLUMN saved_to_gallery',
      );
      await db.customStatement('PRAGMA user_version = 7');
      await db.close();
      db = AppDatabase.forTesting(NativeDatabase(file));
      final before = await db.backupRevision();
      await db.into(db.subjects).insert(SubjectsCompanion.insert(name: 'New'));
      final after = await db.backupRevision();
      expect(after, greaterThan(before));
      await db.close();
      db = AppDatabase.forTesting(NativeDatabase(file));
      expect(await db.backupRevision(), after);
      await db.close();
    },
  );
}
