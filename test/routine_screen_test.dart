import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_todo/app.dart';
import 'package:mobile_todo/features/todos/todo_check.dart';
import 'package:mobile_todo/data/database.dart';
import 'package:mobile_todo/features/routine/routine_repository.dart';

Future<void> pumpRoutine(
  WidgetTester tester,
  AppDatabase db,
  RoutineRepository repository,
) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        routineRepositoryProvider.overrideWithValue(repository),
      ],
      child: const MobileTodoApp(),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(
    find.descendant(
      of: find.byType(NavigationBar),
      matching: find.text('Routine'),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  late AppDatabase db;
  late Directory directory;
  late RoutineRepository repository;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    directory = await Directory.systemTemp.createTemp('routine_screen_test');
    repository = RoutineRepository(
      db,
      directoryProvider: () async => directory,
    );
  });

  tearDown(() async {
    await db.close();
    await directory.delete(recursive: true);
  });

  testWidgets('empty routine shows the empty state', (tester) async {
    await pumpRoutine(tester, db, repository);

    expect(find.text('No routine yet.'), findsOneWidget);
    expect(find.text('Import image or PDF'), findsWidgets);
  });

  testWidgets('shows a stored image', (tester) async {
    final source = File('${directory.path}/routine.png');
    await tester.runAsync(
      () => source.writeAsBytes(
        base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8'
          '/x8AAwMCAO+ip1sAAAAASUVORK5CYII=',
        ),
      ),
    );
    await tester.runAsync(
      () => repository.saveDocument(
        sourcePath: source.path,
        kind: RoutineKind.image,
        originalName: 'routine.png',
      ),
    );

    await pumpRoutine(tester, db, repository);

    expect(find.text('No routine yet.'), findsNothing);
    expect(find.byType(Image), findsOneWidget);
    expect(find.byType(TodoCheck), findsNothing);
    expect(find.text('Add todo'), findsNothing);
  });
}
