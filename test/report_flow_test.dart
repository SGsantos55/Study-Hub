import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_todo/app.dart';
import 'package:mobile_todo/features/todos/todo_check.dart';
import 'package:mobile_todo/data/database.dart';
import 'package:mobile_todo/data/list_repository.dart';
import 'package:mobile_todo/features/lock/life_goals_vault.dart';

Future<void> pumpApp(WidgetTester tester, AppDatabase db) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [databaseProvider.overrideWithValue(db)],
      child: const MobileTodoApp(),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byTooltip('Daily report'));
  await tester.pumpAndSettle();
}

Future<void> addTodoFromList(
  WidgetTester tester, {
  required String list,
  required String title,
}) async {
  await tester.tap(find.byTooltip('Manage lists'));
  await tester.pumpAndSettle();
  await tester.tap(find.text(list));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Add todo'));
  await tester.pumpAndSettle();
  await tester.enterText(find.byType(TextField).first, title);
  await tester.tap(find.text('Save'));
  await tester.pumpAndSettle();
  await tester.pageBack();
  await tester.pumpAndSettle();
  await tester.pageBack();
  await tester.pumpAndSettle();
}

void main() {
  late AppDatabase db;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    final lists = ListRepository(db);
    final id = await lists.createList('Private', isProtected: true);
    await LifeGoalsVault(db).setPassword(id, 'secret');
  });

  tearDown(() async {
    await db.close();
  });

  testWidgets('report shows today, splits done, filters, and locks', (
    tester,
  ) async {
    await pumpApp(tester, db);
    expect(find.text('No todos for this day.'), findsOneWidget);

    await addTodoFromList(tester, list: 'College', title: 'Report task');

    expect(find.text('Report task'), findsOneWidget);
    expect(find.text('College'), findsWidgets);
    expect(find.text('Open'), findsOneWidget);
    expect(find.text('Done'), findsNothing);

    await tester.tap(find.byType(TodoCheck).first);
    await tester.pumpAndSettle();

    expect(find.text('Report task'), findsOneWidget);
    expect(find.text('Done'), findsOneWidget);

    await tester.tap(find.text('All lists'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Portfolio').last);
    await tester.pumpAndSettle();

    expect(find.text('No todos for this day.'), findsOneWidget);
    expect(find.text('Locked'), findsNothing);

    await tester.tap(find.text('Portfolio'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('All lists'));
    await tester.pumpAndSettle();

    expect(find.text('Report task'), findsOneWidget);
    expect(find.text('Private'), findsOneWidget);
    expect(find.text('Locked'), findsOneWidget);

    await tester.tap(find.text('Private'));
    await tester.pumpAndSettle();
    expect(find.text('Unlock Private'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Next day'));
    await tester.pumpAndSettle();
    expect(find.text('No todos for this day.'), findsOneWidget);
  });

  testWidgets('report rows can be edited and deleted', (tester) async {
    await pumpApp(tester, db);
    await addTodoFromList(tester, list: 'College', title: 'Editable');

    await tester.tap(
      find.descendant(
        of: find.widgetWithText(ListTile, 'Editable'),
        matching: find.byType(PopupMenuButton<String>),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'Edited');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(find.text('Edited'), findsOneWidget);
    expect(find.text('Editable'), findsNothing);

    await tester.tap(
      find.descendant(
        of: find.widgetWithText(ListTile, 'Edited'),
        matching: find.byType(PopupMenuButton<String>),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete').last);
    await tester.pumpAndSettle();

    expect(find.text('Edited'), findsNothing);
    expect(find.text('No todos for this day.'), findsOneWidget);
  });
}
