import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_todo/data/database.dart';
import 'package:mobile_todo/features/backup/backup_runtime.dart';
import 'package:mobile_todo/features/backup/backup_screen.dart';
import 'package:mobile_todo/features/backup/backup_service.dart';

import 'backup_test.dart' show LocalBackupStorage, MemoryBackupPreferences;

void main() {
  testWidgets('backup screen works at 320px and setup confirms password', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final directory = Directory.systemTemp.createTempSync('backup_screen_');
    final database = AppDatabase.forTesting(NativeDatabase.memory());
    final service = BackupService(
      database: database,
      storage: LocalBackupStorage(directory),
      preferences: MemoryBackupPreferences(),
      documents: () async => directory,
      temporary: () async => directory,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(database),
          backupServiceProvider.overrideWithValue(service),
        ],
        child: const MaterialApp(home: BackupScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Data & Backup'), findsOneWidget);
    expect(find.text('No completed backup yet'), findsOneWidget);
    final button = find.text('Set up automatic backup');
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.text('Set a backup password'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'short');
    await tester.tap(find.text('Enable backup'));
    await tester.pumpAndSettle();
    expect(find.text('Use at least 8 characters.'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'long-password');
    await tester.enterText(find.byType(TextField).last, 'different');
    await tester.tap(find.text('Enable backup'));
    await tester.pumpAndSettle();
    expect(find.text('Passwords do not match.'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    service.dispose();
    await tester.runAsync(database.close);
    directory.deleteSync(recursive: true);
  });
}
