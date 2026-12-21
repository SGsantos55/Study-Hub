import 'dart:io';

import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../data/database.dart';
import 'routine_parser.dart';

class RoutineRepository {
  RoutineRepository(
    this._database, {
    Future<Directory> Function()? directoryProvider,
  }) : _directoryProvider =
           directoryProvider ?? getApplicationDocumentsDirectory;

  final AppDatabase _database;
  final Future<Directory> Function() _directoryProvider;

  Future<List<RoutineEntry>> entriesForWeekday(int weekday) {
    return (_database.select(_database.routineEntries)
          ..where((t) => t.weekday.equals(weekday))
          ..orderBy([
            (t) => OrderingTerm.asc(t.start),
            (t) => OrderingTerm.asc(t.title),
          ]))
        .get();
  }

  Future<void> replaceAll(List<ParsedRoutineEntry> entries) {
    return _database.transaction(() async {
      await _database.delete(_database.routineEntries).go();
      await _database.batch((batch) {
        batch.insertAll(
          _database.routineEntries,
          entries
              .map(
                (entry) => RoutineEntriesCompanion.insert(
                  weekday: entry.weekday,
                  start: entry.start,
                  end: entry.end,
                  title: entry.title,
                  note: Value(entry.note),
                ),
              )
              .toList(),
        );
      });
    });
  }

  Future<int> countEntries() async {
    final rows = await _database.select(_database.routineEntries).get();
    return rows.length;
  }

  Future<void> deleteAll() {
    return _database.delete(_database.routineEntries).go();
  }

  Future<RoutineDocument?> getDocument() {
    return (_database.select(_database.routineDocuments)
          ..orderBy([(t) => OrderingTerm.desc(t.id)])
          ..limit(1))
        .getSingleOrNull();
  }

  Future<RoutineDocument> saveDocument({
    required String sourcePath,
    required RoutineKind kind,
    required String originalName,
  }) async {
    final directory = await _routineDirectory();
    final extension = p.extension(sourcePath).toLowerCase();
    final fileName =
        'routine_${DateTime.now().microsecondsSinceEpoch}$extension';
    final target = File(p.join(directory.path, fileName));
    await File(sourcePath).copy(target.path);

    final old = await getDocument();
    final id = await _database.transaction(() async {
      await _database.delete(_database.routineDocuments).go();
      return _database
          .into(_database.routineDocuments)
          .insert(
            RoutineDocumentsCompanion.insert(
              path: target.path,
              kind: kind,
              originalName: originalName,
            ),
          );
    });

    if (old != null) {
      await _deleteFile(old.path);
    }
    await _deleteOtherFiles(directory, keep: target.path);

    return RoutineDocument(
      id: id,
      path: target.path,
      kind: kind,
      originalName: originalName,
    );
  }

  Future<void> deleteDocument() async {
    final document = await getDocument();
    await _database.delete(_database.routineDocuments).go();
    if (document != null) {
      await _deleteFile(document.path);
    }
    final directory = await _routineDirectory();
    await _deleteOtherFiles(directory, keep: null);
  }

  Future<Directory> _routineDirectory() async {
    final base = await _directoryProvider();
    final directory = Directory(p.join(base.path, 'routine'));
    if (!await directory.exists()) {
      await directory.create(recursive: true);
    }
    return directory;
  }

  Future<void> _deleteFile(String path) async {
    final file = File(path);
    if (await file.exists()) {
      await file.delete();
    }
  }

  Future<void> _deleteOtherFiles(
    Directory directory, {
    required String? keep,
  }) async {
    if (!await directory.exists()) {
      return;
    }
    await for (final entity in directory.list()) {
      if (entity is File && entity.path != keep) {
        await entity.delete();
      }
    }
  }
}

final routineRepositoryProvider = Provider<RoutineRepository>((ref) {
  return RoutineRepository(ref.watch(databaseProvider));
});

final routineDocumentProvider = FutureProvider<RoutineDocument?>((ref) {
  return ref.watch(routineRepositoryProvider).getDocument();
});
