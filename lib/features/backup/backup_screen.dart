import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/database.dart';
import '../../data/repository_exception.dart';
import '../alerts/alert_providers.dart';
import '../lock/unlocked_lists.dart';
import '../routine/routine_repository.dart';
import '../study_hub/study_hub_repository.dart';
import '../todos/todos_providers.dart';
import 'backup_runtime.dart';

class BackupScreen extends ConsumerStatefulWidget {
  const BackupScreen({super.key});

  @override
  ConsumerState<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends ConsumerState<BackupScreen> {
  bool _working = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    ref.read(backupServiceProvider).refresh();
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _working = true;
      _message = null;
    });
    try {
      await action();
    } on RepositoryException catch (e) {
      if (mounted) setState(() => _message = e.message);
    } catch (_) {
      if (mounted) {
        setState(
          () => _message =
              'Could not complete this action. '
              'Check folder access and free storage.',
        );
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<String?> _password({required bool creating}) async {
    return showDialog<String>(
      context: context,
      builder: (context) => _BackupPasswordDialog(creating: creating),
    );
  }

  Future<void> _setup() async {
    final service = ref.read(backupServiceProvider);
    final tree = await service.storage.pickFolder();
    if (tree == null || !mounted) return;
    final password = await _password(creating: true);
    if (password == null) return;
    await service.configure(tree, password);
  }

  Future<void> _restore() async {
    final result = await FilePicker.pickFile(type: FileType.any);
    final path = result?.path;
    if (path == null || !mounted) return;
    final password = await _password(creating: false);
    if (password == null || !mounted) return;
    final service = ref.read(backupServiceProvider);
    // The picker has copied the selected document into private cache.
    final snapshot = await service.preview(Uri.file(path).toString(), password);
    try {
      if (!mounted) return;
      final tables = snapshot.manifest['tables'] as Map;
      final created = DateTime.parse(snapshot.manifest['created'] as String);
      final notes = (tables['subjects'] as List)
          .where((row) => (row['notes'] as String).isNotEmpty)
          .length;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Restore this backup?'),
          content: Text(
            '${_date(created)}\n\n'
            '${(tables['todo_lists'] as List).length} lists · '
            '${(tables['todos'] as List).length} todos\n'
            '${(tables['subjects'] as List).length} subjects · $notes notes\n'
            '${snapshot.files.length} attachments\n'
            '${_size(File(path).lengthSync())}\n\n'
            'This replaces all current app data. Protected lists still '
            'need their original passwords.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Replace and restore'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      final database = ref.read(databaseProvider);
      final previous = await database.select(database.todos).get();
      await service.restore(snapshot);
      if (!mounted) return;
      ref.read(lifeGoalsSessionProvider.notifier).lock();
      ref.invalidate(listsProvider);
      ref.invalidate(listByIdProvider);
      ref.invalidate(allTodosProvider);
      ref.invalidate(allProtectedTodosProvider);
      ref.invalidate(todosForDayProvider);
      ref.invalidate(protectedTodosForDayProvider);
      ref.invalidate(dailyReportQueryProvider);
      ref.invalidate(routineDocumentProvider);
      ref.invalidate(subjectsProvider);
      ref.invalidate(subjectProvider);
      ref.invalidate(subjectFilesProvider);
      ref.invalidate(subjectPhotosProvider);
      ref.invalidate(subjectLinksProvider);
      ref.invalidate(pendingAlertsProvider);
      try {
        await ref
            .read(alertCoordinatorProvider)
            .rebuildAfterRestore(previous.map((t) => t.id).toList());
      } catch (_) {
        if (mounted) {
          setState(
            () => _message =
                'Data restored. Notifications could not '
                'all be rebuilt; check Android notification permissions.',
          );
        }
        return;
      }
      if (mounted) setState(() => _message = 'Backup restored successfully.');
    } finally {
      await snapshot.directory.delete(recursive: true);
    }
  }

  String _date(DateTime date) {
    final local = date.toLocal();
    return '${local.year}-${local.month.toString().padLeft(2, '0')}-'
        '${local.day.toString().padLeft(2, '0')} '
        '${local.hour.toString().padLeft(2, '0')}:'
        '${local.minute.toString().padLeft(2, '0')}';
  }

  String _size(int bytes) => bytes < 1024 * 1024
      ? '${(bytes / 1024).toStringAsFixed(1)} KB'
      : '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';

  @override
  Widget build(BuildContext context) {
    final service = ref.watch(backupServiceProvider);
    return ListenableBuilder(
      listenable: service,
      builder: (context, _) {
        final disabled = _working || service.busy;
        final last = service.lastSuccess;
        return Scaffold(
          appBar: AppBar(
            title: const Text('Data & Backup'),
            leading: IconButton(
              tooltip: 'Back to lists',
              onPressed: disabled ? null : () => context.go('/todos/lists'),
              icon: const Icon(Icons.arrow_back),
            ),
          ),
          body: PopScope(
            canPop: !disabled,
            child: ListView(
              padding: const EdgeInsets.symmetric(vertical: 12),
              children: [
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.backup_outlined,
                          size: 32,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'Keep a copy outside the app',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'Encrypted local backups include todos, routine, '
                          'Study Hub notes, links, PDFs and photos. Copies in '
                          'your chosen folder survive uninstall. No cloud '
                          'upload or account.',
                        ),
                      ],
                    ),
                  ),
                ),
                Card(
                  child: Column(
                    children: [
                      SwitchListTile(
                        title: const Text('Automatic backup'),
                        subtitle: Text(service.enabled ? 'On' : 'Off'),
                        value: service.enabled,
                        onChanged: disabled
                            ? null
                            : (value) => _run(() async {
                                if (service.folder == null) {
                                  await _setup();
                                } else {
                                  await service.setEnabled(value);
                                }
                              }),
                      ),
                      ListTile(
                        leading: const Icon(Icons.folder_outlined),
                        title: const Text('Backup folder'),
                        subtitle: Text(
                          service.folder == null
                              ? 'Choose a local folder to get started'
                              : Uri.decodeFull(service.folder!),
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: disabled
                            ? null
                            : () => _run(() async {
                                if (service.folder == null) {
                                  await _setup();
                                } else {
                                  final tree = await service.storage
                                      .pickFolder();
                                  if (tree != null) {
                                    await service.changeFolder(tree);
                                  }
                                }
                              }),
                      ),
                      ListTile(
                        leading: const Icon(Icons.history),
                        title: const Text('Last successful backup'),
                        subtitle: Text(
                          last == null
                              ? 'No completed backup yet'
                              : '${_date(last)}'
                                    '${service.lastSize == null ? '' : ' · ${_size(service.lastSize!)}'}',
                        ),
                      ),
                      if (service.busy || service.pending)
                        ListTile(
                          leading: service.busy
                              ? const SizedBox(
                                  width: 22,
                                  height: 22,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.schedule),
                          title: Text(
                            service.busy
                                ? service.phase
                                : 'Changes waiting to be backed up',
                          ),
                        ),
                    ],
                  ),
                ),
                if (_message != null || service.error != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 12,
                    ),
                    child: Text(_message ?? service.error!),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
                  child: FilledButton.icon(
                    onPressed: disabled
                        ? null
                        : () => _run(() async {
                            if (service.folder == null) {
                              await _setup();
                            } else {
                              await service.backup(force: true);
                            }
                          }),
                    icon: const Icon(Icons.backup_outlined),
                    label: Text(
                      service.folder == null
                          ? 'Set up automatic backup'
                          : 'Back up now',
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: OutlinedButton.icon(
                    onPressed: disabled ? null : () => _run(_restore),
                    icon: const Icon(Icons.restore),
                    label: const Text('Restore backup'),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    'Backups start after saves settle; Android can delay '
                    'background work. Changes since the last completed backup '
                    'may be lost if you uninstall immediately.\n\n'
                    'Keep your backup password safe. Protected lists still '
                    'need their own passwords. After reinstalling, select '
                    'your backup file to restore, then enable backup again.\n\n'
                    'We keep 5 recent copies and one copy from each of the '
                    'latest 7 backup days. Older copies may contain deleted '
                    'todos and previous list passwords. Phone loss or factory '
                    'reset needs an off-phone copy.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _BackupPasswordDialog extends StatefulWidget {
  const _BackupPasswordDialog({required this.creating});
  final bool creating;

  @override
  State<_BackupPasswordDialog> createState() => _BackupPasswordDialogState();
}

class _BackupPasswordDialogState extends State<_BackupPasswordDialog> {
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  void _submit() {
    if (_password.text.isEmpty ||
        (widget.creating && _password.text.length < 8)) {
      setState(
        () => _error = widget.creating
            ? 'Use at least 8 characters.'
            : 'Enter the backup password.',
      );
    } else if (widget.creating && _password.text != _confirm.text) {
      setState(() => _error = 'Passwords do not match.');
    } else {
      Navigator.pop(context, _password.text);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      widget.creating ? 'Set a backup password' : 'Enter backup password',
    ),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'This is separate from list passwords. If you forget it, '
            'you cannot restore this backup.',
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _password,
            autofocus: true,
            obscureText: true,
            decoration: InputDecoration(
              labelText: 'Backup password',
              errorText: _error,
            ),
            onSubmitted: (_) => widget.creating ? null : _submit(),
          ),
          if (widget.creating)
            TextField(
              controller: _confirm,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'Confirm backup password',
              ),
              onSubmitted: (_) => _submit(),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _submit,
        child: Text(widget.creating ? 'Enable backup' : 'Continue'),
      ),
    ],
  );
}
