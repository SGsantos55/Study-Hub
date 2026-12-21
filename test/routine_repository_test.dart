import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_todo/data/database.dart';
import 'package:mobile_todo/data/list_repository.dart';
import 'package:mobile_todo/data/todo_repository.dart';
import 'package:mobile_todo/features/routine/routine_parser.dart';
import 'package:mobile_todo/features/routine/routine_repository.dart';

ParsedRoutineEntry entry({
  required int weekday,
  required String start,
  required String end,
  required String title,
  String? note,
}) {
  return ParsedRoutineEntry(
    weekday: weekday,
    start: start,
    end: end,
    title: title,
    note: note,
  );
}

void main() {
  late AppDatabase db;
  late RoutineRepository routines;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    routines = RoutineRepository(db);
  });

  tearDown(() async {
    await db.close();
  });

  test('replaces the whole routine in one transaction', () async {
    await routines.replaceAll([
      entry(
        weekday: DateTime.sunday,
        start: '08:00',
        end: '09:00',
        title: 'Sunday study',
      ),
    ]);
    expect((await db.select(db.routineEntries).get()).length, 1);

    await routines.replaceAll([
      entry(
        weekday: DateTime.monday,
        start: '09:00',
        end: '10:00',
        title: 'Monday math',
      ),
    ]);

    final rows = await db.select(db.routineEntries).get();
    expect(rows.length, 1);
    expect(rows.single.title, 'Monday math');
    expect(rows.any((r) => r.weekday == DateTime.sunday), isFalse);
  });

  test('a parser failure leaves the existing routine intact', () async {
    await routines.replaceAll([
      entry(
        weekday: DateTime.friday,
        start: '11:00',
        end: '12:00',
        title: 'English',
      ),
    ]);

    const badCsv =
        'day,start,end,title,note\n'
        'Monday,09:00,10:00,,Room\n';
    expect(
      () => const RoutineParser().parse(badCsv),
      throwsA(isA<RoutineParseException>()),
    );

    final rows = await db.select(db.routineEntries).get();
    expect(rows.length, 1);
    expect(rows.single.title, 'English');
  });

  test('deleteAll clears the routine but leaves lists and todos', () async {
    final lists = ListRepository(db);
    final todos = TodoRepository(db);
    final college = (await lists.getLists()).firstWhere(
      (l) => l.title == 'College',
    );
    await todos.addTodo(
      listId: college.id,
      title: 'Keep me',
      day: DateTime(2026, 12, 1),
    );
    await routines.replaceAll([
      entry(
        weekday: DateTime.monday,
        start: '09:00',
        end: '10:00',
        title: 'Math',
      ),
    ]);

    await routines.deleteAll();

    expect((await db.select(db.routineEntries).get()).isEmpty, isTrue);
    expect((await lists.getLists()).length, 2);
    expect((await db.select(db.todos).get()).length, 1);
  });

  test('keeps only one routine document at a time', () async {
    final directory = await Directory.systemTemp.createTemp('routine_repo');
    final repo = RoutineRepository(
      db,
      directoryProvider: () async => directory,
    );
    final first = File('${directory.path}/first.png');
    await first.writeAsBytes([1, 2, 3]);
    final second = File('${directory.path}/second.pdf');
    await second.writeAsBytes([4, 5, 6]);

    await repo.saveDocument(
      sourcePath: first.path,
      kind: RoutineKind.image,
      originalName: 'first.png',
    );
    final firstDocument = await repo.getDocument();
    expect(firstDocument!.kind, RoutineKind.image);

    await repo.saveDocument(
      sourcePath: second.path,
      kind: RoutineKind.pdf,
      originalName: 'second.pdf',
    );
    final secondDocument = await repo.getDocument();
    expect(secondDocument!.kind, RoutineKind.pdf);
    expect(File(firstDocument.path).existsSync(), isFalse);

    final routineDirectory = Directory('${directory.path}/routine');
    expect(routineDirectory.listSync().whereType<File>().length, 1);

    await repo.deleteDocument();
    expect(await repo.getDocument(), isNull);
    expect(routineDirectory.listSync().whereType<File>(), isEmpty);

    await directory.delete(recursive: true);
  });

  test('queries a weekday ordered by start then title', () async {
    await routines.replaceAll([
      entry(
        weekday: DateTime.monday,
        start: '11:00',
        end: '12:00',
        title: 'Physics',
      ),
      entry(
        weekday: DateTime.monday,
        start: '09:00',
        end: '10:00',
        title: 'Math',
      ),
      entry(
        weekday: DateTime.monday,
        start: '11:00',
        end: '12:00',
        title: 'English',
      ),
      entry(
        weekday: DateTime.tuesday,
        start: '08:00',
        end: '09:00',
        title: 'Other day',
      ),
    ]);

    final monday = await routines.entriesForWeekday(DateTime.monday);

    expect(monday.length, 3);
    expect(monday.map((r) => r.title).toList(), ['Math', 'English', 'Physics']);
  });
}
