import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:workmanager/workmanager.dart';

import 'package:mobile_todo/data/database.dart';
import 'package:mobile_todo/features/backup/backup_runtime.dart';
import 'package:mobile_todo/features/backup/backup_service.dart';

// Build only with -PstudyhubTestId=com.example.mobile_todo.backupacceptance.
// This disposable app verifies real SAF storage across uninstall/reinstall.
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MaterialApp(home: _Acceptance()));
}

class _Acceptance extends StatefulWidget {
  const _Acceptance();

  @override
  State<_Acceptance> createState() => _AcceptanceState();
}

class _AcceptanceState extends State<_Acceptance> {
  String _status = 'Select an empty, disposable acceptance-test folder.';

  Future<void> _run() async {
    final database = AppDatabase();
    final service = platformBackupService(database);
    try {
      final tree = await service.storage.pickFolder();
      if (tree == null) throw StateError('Folder selection cancelled');
      final files = (await service.storage.list(tree))
          .where((file) => BackupService.documentDate(file) != null)
          .toList();
      if (files.isEmpty) {
        final documents = await getApplicationDocumentsDirectory();
        final attachment = File(p.join(documents.path, 'acceptance.pdf'));
        await attachment.writeAsString('Disposable attachment');
        final id = await database
            .into(database.subjects)
            .insert(SubjectsCompanion.insert(name: 'Backup acceptance'));
        await database.customStatement(
          'UPDATE subjects SET notes = ? WHERE id = ?',
          ['नमस्ते\nSaved note after reinstall', id],
        );
        await database
            .into(database.subjectFiles)
            .insert(
              SubjectFilesCompanion.insert(
                subjectId: id,
                name: 'Test PDF',
                path: attachment.path,
              ),
            );
        await service.configure(tree, 'acceptance-password');
        if (service.lastSuccess == null) {
          throw StateError(service.error ?? 'No backup');
        }
        await initializeBackups();
        await database.customStatement(
          "UPDATE subjects SET notes = notes || '\nBackground worker verified'",
        );
        await Workmanager().registerOneOffTask(
          'acceptance-worker',
          'studyhub.backup',
        );
        setState(
          () => _status =
              'BACKUP_ACCEPTANCE_CREATED\n'
              'Wait for the background copy, then uninstall this test app only.',
        );
      } else {
        files.sort((a, b) => b.name.compareTo(a.name));
        final snapshot = await service.preview(
          files.first.uri,
          'acceptance-password',
        );
        try {
          await service.restore(snapshot);
          final subject = await database.select(database.subjects).getSingle();
          final pdf = await database.select(database.subjectFiles).getSingle();
          if (subject.name != 'Backup acceptance' ||
              subject.notes !=
                  'नमस्ते\nSaved note after reinstall\n'
                      'Background worker verified' ||
              await File(pdf.path).readAsString() != 'Disposable attachment') {
            throw StateError('Restored data mismatch');
          }
          setState(
            () => _status =
                'BACKUP_ACCEPTANCE_RESTORED\n'
                'Notes and attachment restored without the old cached key.',
          );
        } finally {
          await snapshot.directory.delete(recursive: true);
        }
      }
    } catch (error) {
      setState(() => _status = 'BACKUP_ACCEPTANCE_FAILED: $error');
    } finally {
      service.dispose();
      await database.close();
    }
    debugPrint(_status);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Disposable backup acceptance')),
    body: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        children: [
          Text(_status),
          const SizedBox(height: 24),
          FilledButton(
            onPressed: _run,
            child: const Text('Select acceptance folder'),
          ),
        ],
      ),
    ),
  );
}
