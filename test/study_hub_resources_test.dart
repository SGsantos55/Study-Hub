import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_todo/data/database.dart';
import 'package:mobile_todo/features/study_hub/study_hub_repository.dart';
import 'package:mobile_todo/features/study_hub/subject_detail_screen.dart';

void main() {
  late AppDatabase database;
  late Directory directory;
  late StudyHubRepository repository;
  late int subjectId;

  setUp(() async {
    database = AppDatabase.forTesting(NativeDatabase.memory());
    directory = await Directory.systemTemp.createTemp('study_hub_resources');
    repository = StudyHubRepository(
      database,
      directoryProvider: () async => directory,
    );
    subjectId = await repository.createSubject('Biology');
  });

  tearDown(() async {
    await database.close();
    await directory.delete(recursive: true);
  });

  testWidgets('resource empty states and link form fit a narrow screen', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [studyHubRepositoryProvider.overrideWithValue(repository)],
        child: MaterialApp(home: SubjectDetailScreen(subjectId: subjectId)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('No links yet'), findsOneWidget);
    expect(find.text('No PDFs yet'), findsOneWidget);
    expect(find.text('Add link'), findsOneWidget);
    expect(find.text('Add PDF'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Add link'));
    await tester.pumpAndSettle();
    expect(find.text('Link'), findsOneWidget);
    expect(find.text('Title (optional)'), findsOneWidget);
    expect(find.textContaining('website'), findsNothing);
    expect(find.text('Add'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('photo viewer saves the photo file to the gallery', (
    tester,
  ) async {
    final file = File('${directory.path}/shot.jpg')..writeAsBytesSync([0]);
    await tester.runAsync(
      () => repository.addPhoto(subjectId, sourcePath: file.path),
    );
    final saved = <String>[];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          studyHubRepositoryProvider.overrideWithValue(repository),
          photoInGalleryProvider.overrideWithValue((path) async => false),
          photoGallerySaverProvider.overrideWithValue((path) async {
            saved.add(path);
          }),
        ],
        child: MaterialApp(home: SubjectDetailScreen(subjectId: subjectId)),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Photos'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(Image), findsWidgets);
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.byType(Image).first, warnIfMissed: true);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byTooltip('Save to phone'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.download_rounded));
    await tester.pump(const Duration(milliseconds: 300));

    final photo = (await tester.runAsync(
      () => repository.photosFor(subjectId),
    ))!.single;
    expect(saved, [photo.path]);
    expect(find.text('Saved to your gallery'), findsOneWidget);
  });

  testWidgets('photo viewer follows what is really in the gallery', (
    tester,
  ) async {
    final file = File('${directory.path}/shot.jpg')..writeAsBytesSync([0]);
    await tester.runAsync(
      () => repository.addPhoto(subjectId, sourcePath: file.path),
    );
    final saved = <String>[];
    final gallery = <String>{};

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          studyHubRepositoryProvider.overrideWithValue(repository),
          photoGallerySaverProvider.overrideWithValue((path) async {
            saved.add(path);
            gallery.add(path);
          }),
          photoInGalleryProvider.overrideWithValue(
            (path) async => gallery.contains(path),
          ),
        ],
        child: MaterialApp(home: SubjectDetailScreen(subjectId: subjectId)),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Photos'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(Image), findsWidgets);
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.byType(Image).first, warnIfMissed: true);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    Future<void> tapSave() async {
      await tester.tap(find.byTooltip('Save to phone'));
      await tester.pump(const Duration(milliseconds: 300));
    }

    await tapSave();
    expect(find.text('Saved to your gallery'), findsOneWidget);

    await tapSave();
    expect(find.text('Already saved'), findsOneWidget);
    expect(saved.length, 1);

    gallery.clear();
    await tapSave();
    expect(find.text('Saved to your gallery'), findsOneWidget);
    expect(saved.length, 2);
  });

  test('subjects can be created locked and toggled', () async {
    final id = await repository.createSubject('Chemistry', locked: true);
    expect((await repository.subject(id))!.isLocked, isTrue);
    expect((await repository.subject(subjectId))!.isLocked, isFalse);
    await repository.setSubjectLocked(id, false);
    expect((await repository.subject(id))!.isLocked, isFalse);
  });
}
