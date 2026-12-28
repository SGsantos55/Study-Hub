import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_todo/app.dart';
import 'package:mobile_todo/data/database.dart';
import 'package:mobile_todo/features/lock/device_auth.dart';

class _FakeAuth implements DeviceAuthenticator {
  _FakeAuth(this.result);

  final DeviceAuthResult result;

  @override
  Future<DeviceAuthResult> authenticate(
    String reason, {
    bool biometricOnly = false,
  }) async => result;
}

Future<void> pumpApp(
  WidgetTester tester,
  AppDatabase db, {
  DeviceAuthResult auth = DeviceAuthResult.success,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        deviceAuthenticatorProvider.overrideWithValue(_FakeAuth(auth)),
      ],
      child: const MobileTodoApp(),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> enterFirstField(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField).first, text);
}

Future<void> openLists(WidgetTester tester) async {
  if (find.byTooltip('Manage lists').evaluate().isEmpty) {
    return;
  }
  await tester.tap(find.byTooltip('Manage lists'));
  await tester.pumpAndSettle();
}

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  testWidgets('creates a list, adds todos on two dates, and renames it', (
    tester,
  ) async {
    await pumpApp(tester, db);
    await openLists(tester);

    await tester.tap(find.byTooltip('New list'));
    await tester.pumpAndSettle();
    await enterFirstField(tester, 'Fourth');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Fourth'), findsOneWidget);

    await tester.tap(find.text('Fourth'));
    await tester.pumpAndSettle();
    expect(find.text('Add todo'), findsOneWidget);

    await tester.tap(find.text('Add todo'));
    await tester.pumpAndSettle();
    await enterFirstField(tester, 'First day task');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('First day task'), findsOneWidget);

    await tester.tap(find.byTooltip('Next day'));
    await tester.pumpAndSettle();
    expect(find.text('First day task'), findsOneWidget);

    await tester.tap(find.text('Add todo'));
    await tester.pumpAndSettle();
    await enterFirstField(tester, 'Second day task');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Second day task'), findsOneWidget);

    await tester.tap(find.byTooltip('Previous day'));
    await tester.pumpAndSettle();
    expect(find.text('First day task'), findsOneWidget);
    expect(find.text('Second day task'), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();

    final fourthTile = find.widgetWithText(ListTile, 'Fourth');
    await tester.tap(
      find.descendant(
        of: fourthTile,
        matching: find.byType(PopupMenuButton<String>),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rename'));
    await tester.pumpAndSettle();
    await enterFirstField(tester, 'Renamed');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(find.text('Renamed'), findsOneWidget);
    expect(find.text('Fourth'), findsNothing);
  });

  testWidgets('deletes a list only after confirmation', (tester) async {
    await pumpApp(tester, db);
    await openLists(tester);

    final collegeTile = find.widgetWithText(ListTile, 'College');
    await tester.tap(
      find.descendant(
        of: collegeTile,
        matching: find.byType(PopupMenuButton<String>),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();

    expect(find.text('Delete "College"?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('College'), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.widgetWithText(ListTile, 'College'),
        matching: find.byType(PopupMenuButton<String>),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete').last);
    await tester.pumpAndSettle();

    expect(find.text('College'), findsNothing);
  });

  testWidgets('a created list can be password protected and locks', (
    tester,
  ) async {
    await pumpApp(tester, db);
    await openLists(tester);

    await tester.tap(find.byTooltip('New list'));
    await tester.pumpAndSettle();
    await enterFirstField(tester, 'Private');
    await tester.tap(find.text('Protect with password'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(1), 'secret');
    await tester.enterText(find.byType(TextField).at(2), 'secret');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(find.text('Private'), findsOneWidget);
    expect(find.text('Unlocked'), findsOneWidget);

    final tile = find.widgetWithText(ListTile, 'Private');
    await tester.tap(
      find.descendant(of: tile, matching: find.byType(PopupMenuButton<String>)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Lock now'));
    await tester.pumpAndSettle();
    expect(find.text('Locked'), findsOneWidget);

    await tester.tap(find.text('Private'));
    await tester.pumpAndSettle();
    expect(find.text('Unlock Private'), findsOneWidget);

    await tester.enterText(find.byType(TextField).first, 'wrong');
    await tester.tap(find.text('Unlock'));
    await tester.pumpAndSettle();
    expect(
      find.text('Incorrect password. 3 tries left before a delay.'),
      findsOneWidget,
    );

    await tester.tap(find.text('Forgot password?'));
    await tester.pumpAndSettle();
    expect(find.textContaining('cannot be recovered'), findsOneWidget);

    await tester.enterText(find.byType(TextField).first, 'secret');
    await tester.tap(find.text('Unlock'));
    await tester.pumpAndSettle();
    expect(find.text('Add todo'), findsOneWidget);
  });

  for (final auth in [DeviceAuthResult.failed, DeviceAuthResult.success]) {
    testWidgets('forgot password erase with phone auth ${auth.name}', (
      tester,
    ) async {
      final id = await db
          .into(db.todoLists)
          .insert(
            TodoListsCompanion.insert(
              title: 'Secret',
              isProtected: const Value(true),
              passwordSalt: const Value('AAAA'),
              passwordHash: const Value('AAAA'),
            ),
          );
      await db
          .into(db.todos)
          .insert(
            TodosCompanion.insert(
              listId: id,
              title: 'cipher',
              day: '2026-12-01',
              status: TodoStatus.open,
              alertStatus: AlertStatus.none,
            ),
          );
      await pumpApp(tester, db, auth: auth);
      await openLists(tester);
      await tester.tap(find.text('Secret'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Forgot password?'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Erase list and set new password'));
      await tester.pumpAndSettle();

      if (auth == DeviceAuthResult.failed) {
        expect(find.textContaining('Nothing was erased'), findsOneWidget);
        expect(await db.select(db.todos).get(), hasLength(1));
        return;
      }
      await tester.tap(find.text('Erase and reset'));
      await tester.pumpAndSettle();
      expect(find.text('Set a password for Secret'), findsOneWidget);
      expect(await db.select(db.todos).get(), isEmpty);
      final list = await (db.select(
        db.todoLists,
      )..where((t) => t.id.equals(id))).getSingle();
      expect(list.passwordHash, isNull);
    });
  }
}
