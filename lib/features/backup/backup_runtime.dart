import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:workmanager/workmanager.dart';

import '../../data/database.dart';
import 'backup_service.dart';
import 'backup_storage.dart';

import 'package:path_provider/path_provider.dart';

const _task = 'studyhub.backup';

@pragma('vm:entry-point')
void backupDispatcher() {
  Workmanager().executeTask((task, input) async {
    WidgetsFlutterBinding.ensureInitialized();
    final database = AppDatabase();
    final service = platformBackupService(database);
    try {
      return await service.backup();
    } finally {
      service.dispose();
      await database.close();
    }
  });
}

Future<void> initializeBackups() async {
  if (Platform.isAndroid) {
    await Workmanager().initialize(backupDispatcher);
  }
}

final backupServiceProvider = Provider<BackupService>((ref) {
  final service = BackupService(
    database: ref.watch(databaseProvider),
    storage: AndroidBackupStorage(),
    preferences: SecureBackupPreferences(),
    documents: getApplicationDocumentsDirectory,
    temporary: getTemporaryDirectory,
    scheduleRetry: () => Workmanager().registerOneOffTask(
      'studyhub.backup.retry',
      _task,
      tag: _task,
      initialDelay: const Duration(seconds: 30),
      existingWorkPolicy: ExistingWorkPolicy.keep,
      constraints: Constraints(requiresStorageNotLow: true),
    ),
    schedulePeriodic: () => Workmanager().registerPeriodicTask(
      'studyhub.backup.periodic',
      _task,
      tag: _task,
      frequency: const Duration(minutes: 15),
      constraints: Constraints(requiresStorageNotLow: true),
    ),
    cancelJobs: () => Workmanager().cancelByTag(_task),
  );
  ref.onDispose(service.dispose);
  return service;
});
