import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_todo/data/database.dart';
import 'package:mobile_todo/data/repository_exception.dart';
import 'package:mobile_todo/features/study_hub/study_hub_repository.dart';

void main() {
  late AppDatabase db;
  late Directory directory;
  late StudyHubRepository repo;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.customStatement('PRAGMA foreign_keys = ON');
    directory = await Directory.systemTemp.createTemp('study_hub_test');
    repo = StudyHubRepository(db, directoryProvider: () async => directory);
  });

  tearDown(() async {
    await db.close();
    await directory.delete(recursive: true);
  });

  test('rejects blank and duplicate subject names', () async {
    await repo.createSubject('Maths');
    expect(() => repo.createSubject('  '), throwsA(isA<RepositoryException>()));
    expect(
      () => repo.createSubject('maths'),
      throwsA(isA<RepositoryException>()),
    );
  });

  test('stores notes, links, and a PDF copy; delete removes them', () async {
    final id = await repo.createSubject('DSP');
    await repo.saveNotes(id, 'remember FFT');
    await repo.addLink(id, '', 'https://example.com/syllabus');
    expect(
      () => repo.addLink(id, 'x', 'not a link'),
      throwsA(isA<RepositoryException>()),
    );
    final source = File('${directory.path}/src.pdf')..writeAsStringSync('pdf');
    await repo.attachFile(id, sourcePath: source.path, name: 'syllabus.pdf');

    expect((await repo.subject(id))!.notes, 'remember FFT');
    expect((await repo.linksFor(id)).single.title, 'example.com');
    final file = (await repo.filesFor(id)).single;
    expect(File(file.path).existsSync(), isTrue);

    await repo.deleteSubject(id);
    expect(await repo.linksFor(id), isEmpty);
    expect(File(file.path).existsSync(), isFalse);
  });

  test(
    'stores whiteboard photos per subject and removes them with it',
    () async {
      final id = await repo.createSubject('Physics');
      final shot = File('${directory.path}/shot.jpg')..writeAsStringSync('img');
      await repo.addPhoto(id, sourcePath: shot.path);
      final photo = (await repo.photosFor(id)).single;
      expect(File(photo.path).existsSync(), isTrue);

      await repo.deleteSubject(id);
      expect(await repo.photosFor(id), isEmpty);
      expect(File(photo.path).existsSync(), isFalse);
    },
  );
}
