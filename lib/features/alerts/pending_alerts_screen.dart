import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/list_repository.dart';
import '../../data/repository_exception.dart';
import '../../data/todo_repository.dart';
import '../../utils/dates.dart';
import '../lock/life_goals_gate.dart';
import '../lock/unlocked_lists.dart';
import '../todos/todos_providers.dart';
import 'alert_providers.dart';

class PendingAlertsScreen extends ConsumerWidget {
  const PendingAlertsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final alerts = ref.watch(pendingAlertsProvider);
    final unlocked = ref.watch(unlockedProtectedListIdsProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Pending alerts')),
      body: alerts.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => Center(child: Text('Failed: $error')),
        data: (items) {
          if (items.isEmpty) {
            return const Center(child: Text('No pending alerts.'));
          }
          return ListView.builder(
            itemCount: items.length,
            itemBuilder: (context, index) {
              final alert = items[index];
              final deadline = alert.deadline;
              final isLocked =
                  alert.isProtected && !unlocked.contains(alert.listId);
              final title = isLocked
                  ? alert.listTitle
                  : (alert.todoTitle ?? alert.listTitle);
              final subtitle = isLocked
                  ? (deadline == null
                        ? 'Locked'
                        : 'Locked\nDue ${formatDeadline(deadline)}')
                  : (deadline == null
                        ? alert.listTitle
                        : '${alert.listTitle}\nDue ${formatDeadline(deadline)}');
              return ListTile(
                leading: Icon(
                  isLocked
                      ? Icons.lock_outline
                      : Icons.notification_important_outlined,
                ),
                title: Text(title),
                subtitle: Text(subtitle),
                trailing: isLocked
                    ? TextButton(
                        onPressed: () => _unlock(context, ref, alert),
                        child: const Text('Unlock'),
                      )
                    : TextButton(
                        onPressed: () => _markRead(context, ref, alert.todoId),
                        child: const Text('Mark as read'),
                      ),
              );
            },
          );
        },
      ),
    );
  }

  Future<void> _unlock(
    BuildContext context,
    WidgetRef ref,
    PendingAlert alert,
  ) async {
    final list = await ref.read(listRepositoryProvider).getList(alert.listId);
    if (list == null || !context.mounted) {
      return;
    }
    final unlocked = await ensureListUnlocked(context, ref, list);
    if (unlocked) {
      ref.invalidate(pendingAlertsProvider);
      ref.invalidate(dailyReportQueryProvider);
    }
  }

  Future<void> _markRead(
    BuildContext context,
    WidgetRef ref,
    int todoId,
  ) async {
    try {
      await ref.read(alertCoordinatorProvider).markRead(todoId);
    } on RepositoryException catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.message)));
      }
    }
  }
}
