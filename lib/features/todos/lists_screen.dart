import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/database.dart';
import '../../data/list_repository.dart';
import '../../data/repository_exception.dart';
import '../alerts/alert_providers.dart';
import '../lock/life_goals_gate.dart';
import '../lock/unlocked_lists.dart';
import 'todo_dialogs.dart';
import 'todos_providers.dart';

class ListsScreen extends ConsumerWidget {
  const ListsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lists = ref.watch(listsProvider);
    final unlocked = ref.watch(unlockedProtectedListIdsProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Lists'),
        actions: [
          IconButton(
            tooltip: 'Data & Backup',
            onPressed: () => context.go('/backup'),
            icon: const Icon(Icons.backup_outlined),
          ),
          IconButton(
            tooltip: 'Daily report',
            onPressed: () => context.go('/todos'),
            icon: const Icon(Icons.calendar_today_outlined),
          ),
          IconButton(
            tooltip: 'New list',
            onPressed: () => _createList(context, ref),
            icon: const Icon(Icons.add),
          ),
        ],
      ),
      body: lists.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => Center(child: Text('Failed: $error')),
        data: (items) {
          if (items.isEmpty) {
            return const Center(child: Text('No lists yet.'));
          }
          return ListView.builder(
            padding: const EdgeInsets.only(top: 8, bottom: 24),
            itemCount: items.length,
            itemBuilder: (context, index) {
              final list = items[index];
              final isUnlocked = unlocked.contains(list.id);
              return _ListTile(
                list: list,
                isUnlocked: isUnlocked,
                onOpen: () => _openList(context, ref, list),
                onRename: () => _renameList(context, ref, list),
                onDelete: () => _deleteList(context, ref, list),
                onChangePassword: () => _changePassword(context, ref, list),
                onLock: () => _lock(ref),
              );
            },
          );
        },
      ),
    );
  }

  Future<void> _createList(BuildContext context, WidgetRef ref) async {
    final draft = await showNewListDialog(context);
    if (draft == null) {
      return;
    }
    try {
      final id = await ref
          .read(listRepositoryProvider)
          .createList(draft.title, isProtected: draft.password != null);
      final password = draft.password;
      if (password != null) {
        await ref
            .read(lifeGoalsSessionProvider.notifier)
            .setPassword(id, password);
      }
      ref.invalidate(listsProvider);
      ref.invalidate(dailyReportQueryProvider);
    } on RepositoryException catch (error) {
      if (context.mounted) {
        _showMessage(context, error.message);
      }
    }
  }

  Future<void> _openList(
    BuildContext context,
    WidgetRef ref,
    TodoList list,
  ) async {
    if (list.isProtected) {
      final unlocked = await ensureListUnlocked(context, ref, list);
      if (!unlocked || !context.mounted) {
        return;
      }
    }
    context.push('/todos/lists/${list.id}');
  }

  Future<void> _renameList(
    BuildContext context,
    WidgetRef ref,
    TodoList list,
  ) async {
    if (list.isProtected) {
      final unlocked = await ensureListUnlocked(context, ref, list);
      if (!unlocked || !context.mounted) {
        return;
      }
    }
    final title = await showListNameDialog(
      context,
      title: 'Rename list',
      initialTitle: list.title,
    );
    if (title == null) {
      return;
    }
    try {
      await ref.read(listRepositoryProvider).renameList(list.id, title);
      ref.invalidate(listsProvider);
      ref.invalidate(dailyReportQueryProvider);
    } on RepositoryException catch (error) {
      if (context.mounted) {
        _showMessage(context, error.message);
      }
    }
  }

  Future<void> _deleteList(
    BuildContext context,
    WidgetRef ref,
    TodoList list,
  ) async {
    if (list.isProtected) {
      final unlocked = await ensureListUnlocked(context, ref, list);
      if (!unlocked || !context.mounted) {
        return;
      }
    }
    final confirmed = await confirmDeleteList(context, list.title);
    if (!confirmed) {
      return;
    }
    try {
      await ref.read(alertCoordinatorProvider).deleteList(list.id);
      ref.read(lifeGoalsSessionProvider.notifier).sync();
      ref.invalidate(listsProvider);
      ref.invalidate(dailyReportQueryProvider);
    } on RepositoryException catch (error) {
      if (context.mounted) {
        _showMessage(context, error.message);
      }
    }
  }

  Future<void> _changePassword(
    BuildContext context,
    WidgetRef ref,
    TodoList list,
  ) async {
    final changed = await showChangePasswordDialog(context, list);
    if (changed && context.mounted) {
      ref.invalidate(listsProvider);
      _showMessage(context, 'Password changed.');
    }
  }

  void _lock(WidgetRef ref) {
    ref.read(lifeGoalsSessionProvider.notifier).lock();
  }

  void _showMessage(BuildContext context, String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }
}

class _ListTile extends StatelessWidget {
  const _ListTile({
    required this.list,
    required this.isUnlocked,
    required this.onOpen,
    required this.onRename,
    required this.onDelete,
    required this.onChangePassword,
    required this.onLock,
  });

  final TodoList list;
  final bool isUnlocked;
  final VoidCallback onOpen;
  final VoidCallback onRename;
  final VoidCallback onDelete;
  final VoidCallback onChangePassword;
  final VoidCallback onLock;

  @override
  Widget build(BuildContext context) {
    final locked = list.isProtected;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        leading: Icon(
          locked
              ? (isUnlocked ? Icons.lock_open_outlined : Icons.lock_outline)
              : Icons.list_alt_outlined,
        ),
        title: Text(list.title),
        subtitle: Text(
          locked ? (isUnlocked ? 'Unlocked' : 'Locked') : 'Tap to open',
        ),
        onTap: onOpen,
        trailing: PopupMenuButton<String>(
          onSelected: (value) {
            if (value == 'rename') {
              onRename();
            } else if (value == 'delete') {
              onDelete();
            } else if (value == 'changePassword') {
              onChangePassword();
            } else if (value == 'lock') {
              onLock();
            }
          },
          itemBuilder: (context) => [
            const PopupMenuItem(value: 'rename', child: Text('Rename')),
            if (locked)
              const PopupMenuItem(
                value: 'changePassword',
                child: Text('Change password'),
              ),
            if (locked && isUnlocked)
              const PopupMenuItem(value: 'lock', child: Text('Lock now')),
            const PopupMenuItem(value: 'delete', child: Text('Delete')),
          ],
        ),
      ),
    );
  }
}
