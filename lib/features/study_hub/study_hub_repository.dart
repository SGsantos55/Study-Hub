import 'dart:io';

import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../data/database.dart';
import '../../data/repository_exception.dart';

class StudyHubRepository {
  StudyHubRepository(
    this._database, {
    Future<Directory> Function()? directoryProvider,
  }) : _directoryProvider =
           directoryProvider ?? getApplicationDocumentsDirectory;

  final AppDatabase _database;
  final Future<Directory> Function() _directoryProvider;

  Future<List<Subject>> subjects() {
    return (_database.select(_database.subjects)..orderBy([
          (t) => OrderingTerm(expression: t.name.collate(Collate.noCase)),
        ]))
        .get();
  }

  Future<Subject?> subject(int id) {
    return (_database.select(
      _database.subjects,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
  }

  Future<int> createSubject(String name, {bool locked = false}) async {
    final trimmed = _requireName(name);
    try {
      return await _database
          .into(_database.subjects)
          .insert(
            SubjectsCompanion.insert(name: trimmed, isLocked: Value(locked)),
          );
    } catch (_) {
      throw const RepositoryException('A subject with that name exists.');
    }
  }

  Future<void> renameSubject(int id, String name) async {
    final trimmed = _requireName(name);
    try {
      await (_database.update(_database.subjects)
            ..where((t) => t.id.equals(id)))
          .write(SubjectsCompanion(name: Value(trimmed)));
    } catch (_) {
      throw const RepositoryException('A subject with that name exists.');
    }
  }

  Future<void> setSubjectLocked(int id, bool locked) {
    return (_database.update(_database.subjects)..where((t) => t.id.equals(id)))
        .write(SubjectsCompanion(isLocked: Value(locked)));
  }

  Future<void> markPhotoSaved(int id) {
    return (_database.update(_database.subjectPhotos)
          ..where((t) => t.id.equals(id)))
        .write(const SubjectPhotosCompanion(savedToGallery: Value(true)));
  }

  Future<void> saveNotes(int id, String notes) {
    return (_database.update(_database.subjects)..where((t) => t.id.equals(id)))
        .write(SubjectsCompanion(notes: Value(notes)));
  }

  Future<void> deleteSubject(int id) async {
    final files = await filesFor(id);
    final photos = await photosFor(id);
    await (_database.delete(
      _database.subjects,
    )..where((t) => t.id.equals(id))).go();
    for (final file in files) {
      await _deleteFile(file.path);
    }
    for (final photo in photos) {
      await _deleteFile(photo.path);
    }
  }

  Future<List<SubjectPhoto>> photosFor(int subjectId) {
    return (_database.select(_database.subjectPhotos)
          ..where((t) => t.subjectId.equals(subjectId))
          ..orderBy([(t) => OrderingTerm.desc(t.id)]))
        .get();
  }

  Future<void> addPhoto(int subjectId, {required String sourcePath}) async {
    final base = await _directoryProvider();
    final directory = Directory(p.join(base.path, 'subject_photos'));
    await directory.create(recursive: true);
    final now = DateTime.now();
    final target = File(
      p.join(
        directory.path,
        '${subjectId}_${now.microsecondsSinceEpoch}${p.extension(sourcePath)}',
      ),
    );
    await File(sourcePath).copy(target.path);
    await _database
        .into(_database.subjectPhotos)
        .insert(
          SubjectPhotosCompanion.insert(
            subjectId: subjectId,
            path: target.path,
            takenAt: now.toIso8601String(),
          ),
        );
  }

  Future<void> renamePhoto(int id, String name) {
    final trimmed = name.trim();
    return (_database.update(
      _database.subjectPhotos,
    )..where((t) => t.id.equals(id))).write(
      SubjectPhotosCompanion(name: Value(trimmed.isEmpty ? null : trimmed)),
    );
  }

  Future<void> deletePhoto(SubjectPhoto photo) async {
    await (_database.delete(
      _database.subjectPhotos,
    )..where((t) => t.id.equals(photo.id))).go();
    await _deleteFile(photo.path);
  }

  Future<List<SubjectLink>> linksFor(int subjectId) {
    return (_database.select(_database.subjectLinks)
          ..where((t) => t.subjectId.equals(subjectId))
          ..orderBy([(t) => OrderingTerm.asc(t.id)]))
        .get();
  }

  Future<void> addLink(int subjectId, String title, String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null ||
        !(uri.scheme == 'http' || uri.scheme == 'https') ||
        uri.host.isEmpty) {
      throw const RepositoryException('Enter a valid http or https link.');
    }
    final cleanTitle = title.trim().isEmpty ? uri.host : title.trim();
    return _database
        .into(_database.subjectLinks)
        .insert(
          SubjectLinksCompanion.insert(
            subjectId: subjectId,
            title: cleanTitle,
            url: uri.toString(),
          ),
        );
  }

  Future<void> deleteLink(int id) {
    return (_database.delete(
      _database.subjectLinks,
    )..where((t) => t.id.equals(id))).go();
  }

  Future<List<SubjectFile>> filesFor(int subjectId) {
    return (_database.select(_database.subjectFiles)
          ..where((t) => t.subjectId.equals(subjectId))
          ..orderBy([(t) => OrderingTerm.asc(t.id)]))
        .get();
  }

  Future<void> attachFile(
    int subjectId, {
    required String sourcePath,
    required String name,
  }) async {
    final base = await _directoryProvider();
    final directory = Directory(p.join(base.path, 'subjects'));
    await directory.create(recursive: true);
    final target = File(
      p.join(
        directory.path,
        '${subjectId}_${DateTime.now().microsecondsSinceEpoch}.pdf',
      ),
    );
    await File(sourcePath).copy(target.path);
    await _database
        .into(_database.subjectFiles)
        .insert(
          SubjectFilesCompanion.insert(
            subjectId: subjectId,
            name: name,
            path: target.path,
          ),
        );
  }

  Future<void> deleteFile(SubjectFile file) async {
    await (_database.delete(
      _database.subjectFiles,
    )..where((t) => t.id.equals(file.id))).go();
    await _deleteFile(file.path);
  }

  String _requireName(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      throw const RepositoryException('Subject name cannot be empty.');
    }
    return trimmed;
  }

  Future<void> _deleteFile(String path) async {
    final file = File(path);
    if (await file.exists()) {
      await file.delete();
    }
  }
}

final studyHubRepositoryProvider = Provider<StudyHubRepository>((ref) {
  return StudyHubRepository(ref.watch(databaseProvider));
});

final subjectsProvider = FutureProvider<List<Subject>>((ref) {
  return ref.watch(studyHubRepositoryProvider).subjects();
});

final subjectProvider = FutureProvider.family<Subject?, int>((ref, id) {
  return ref.watch(studyHubRepositoryProvider).subject(id);
});

final subjectLinksProvider = FutureProvider.family<List<SubjectLink>, int>((
  ref,
  id,
) {
  return ref.watch(studyHubRepositoryProvider).linksFor(id);
});

final subjectFilesProvider = FutureProvider.family<List<SubjectFile>, int>((
  ref,
  id,
) {
  return ref.watch(studyHubRepositoryProvider).filesFor(id);
});

final subjectPhotosProvider = FutureProvider.family<List<SubjectPhoto>, int>((
  ref,
  id,
) {
  return ref.watch(studyHubRepositoryProvider).photosFor(id);
});
