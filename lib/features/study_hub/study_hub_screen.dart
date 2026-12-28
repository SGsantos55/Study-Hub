import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/database.dart';
import '../../data/repository_exception.dart';
import '../lock/device_auth.dart';
import 'study_hub_repository.dart';

Future<String?> askText(
  BuildContext context, {
  required String title,
  String? initial,
  String label = 'Name',
}) {
  final controller = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: controller,
        autofocus: true,
        decoration: InputDecoration(labelText: label),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(controller.text),
          child: const Text('Save'),
        ),
      ],
    ),
  );
}

Future<bool> authenticateWithFingerprint(
  BuildContext context,
  WidgetRef ref,
  String reason,
) async {
  final result = await ref
      .read(deviceAuthenticatorProvider)
      .authenticate(reason, biometricOnly: true);
  if (result != DeviceAuthResult.success && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          result == DeviceAuthResult.unavailable
              ? 'Set up a fingerprint in phone settings first.'
              : 'Fingerprint not recognised.',
        ),
      ),
    );
  }
  return result == DeviceAuthResult.success;
}

class _NewSubject {
  const _NewSubject(this.name, this.locked);

  final String name;
  final bool locked;
}

class StudyHubScreen extends ConsumerWidget {
  const StudyHubScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final subjects = ref.watch(subjectsProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Study Hub')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _create(context, ref),
        icon: const Icon(Icons.add),
        label: const Text('New subject'),
      ),
      body: subjects.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => Center(child: Text('Failed: $error')),
        data: (items) {
          if (items.isEmpty) {
            return const _EmptyHub();
          }
          return ListView(
            padding: const EdgeInsets.only(top: 8, bottom: 96),
            children: [
              for (final subject in items)
                Card(
                  clipBehavior: Clip.antiAlias,
                  child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 6,
                    ),
                    leading: CircleAvatar(
                      backgroundColor: Theme.of(context)
                          .colorScheme
                          .primaryContainer,
                      child: Text(subject.name.characters.first.toUpperCase()),
                    ),
                    title: Text(subject.name),
                    trailing: Icon(
                      subject.isLocked
                          ? Icons.lock_outline
                          : Icons.chevron_right,
                    ),
                    onTap: () => _open(context, ref, subject),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _open(
    BuildContext context,
    WidgetRef ref,
    Subject subject,
  ) async {
    if (subject.isLocked &&
        !await authenticateWithFingerprint(
          context,
          ref,
          'Unlock ${subject.name}',
        )) {
      return;
    }
    if (context.mounted) {
      context.go('/study/${subject.id}');
    }
  }

  Future<void> _create(BuildContext context, WidgetRef ref) async {
    final controller = TextEditingController();
    var locked = false;
    final created = await showDialog<_NewSubject>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: const Text('New subject'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: controller,
                autofocus: true,
                decoration: const InputDecoration(labelText: 'Name'),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Lock with fingerprint'),
                value: locked,
                onChanged: (value) => setState(() => locked = value),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.of(context)
                      .pop(_NewSubject(controller.text, locked)),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    if (created == null || !context.mounted) {
      return;
    }
    try {
      await ref
          .read(studyHubRepositoryProvider)
          .createSubject(created.name, locked: created.locked);
      ref.invalidate(subjectsProvider);
    } on RepositoryException catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.message)));
      }
    }
  }
}

class _EmptyHub extends StatelessWidget {
  const _EmptyHub();

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.outline;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.school_outlined, size: 72, color: color),
            const SizedBox(height: 16),
            Text(
              'No subjects yet',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Text(
              'Add a subject to keep its links, PDFs, and notes together.',
              textAlign: TextAlign.center,
              style: TextStyle(color: color),
            ),
          ],
        ),
      ),
    );
  }
}
