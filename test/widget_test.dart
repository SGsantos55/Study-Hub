import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_todo/app.dart';
import 'package:mobile_todo/data/database.dart';
import 'package:mobile_todo/data/shell_store.dart';

void main() {
  testWidgets('moves between Todo and Routine sections', (tester) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [databaseProvider.overrideWithValue(db)],
        child: const MobileTodoApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Lists'), findsWidgets);
    expect(find.text('College'), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Routine'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('No routine yet.'), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Todos'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Lists'), findsWidgets);
  });

  testWidgets('rows written before navigation survive switching sections', (
    tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [databaseProvider.overrideWithValue(db)],
        child: const MobileTodoApp(),
      ),
    );
    await tester.pumpAndSettle();

    final container = ProviderScope.containerOf(
      tester.element(find.byType(MobileTodoApp)),
      listen: false,
    );
    container.read(shellStoreProvider.notifier).add('row-1');

    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Routine'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Todos'),
      ),
    );
    await tester.pumpAndSettle();

    expect(container.read(shellStoreProvider), ['row-1']);
  });
}
