import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/list_repository.dart';
import '../../data/todo_repository.dart';
import '../lock/life_goals_vault.dart';
import '../lock/unlocked_lists.dart';
import '../todos/todos_providers.dart';
import 'alert_coordinator.dart';
import 'alert_notifier_impl.dart';

final pendingAlertsProvider = FutureProvider<List<PendingAlert>>((ref) async {
  final alerts = await ref.watch(todoRepositoryProvider).pendingAlerts();
  final unlocked = ref.watch(unlockedProtectedListIdsProvider);
  final vault = ref.watch(lifeGoalsVaultProvider);
  final result = <PendingAlert>[];
  for (final alert in alerts) {
    if (alert.isProtected && unlocked.contains(alert.listId)) {
      final todo = await vault.todoById(alert.todoId);
      result.add(alert.copyWith(todoTitle: todo?.title, note: todo?.note));
    } else {
      result.add(alert);
    }
  }
  return result;
});

final alertCoordinatorProvider = Provider<AlertCoordinator>((ref) {
  return AlertCoordinator(
    todos: ref.watch(todoRepositoryProvider),
    lists: ref.watch(listRepositoryProvider),
    notifier: ref.watch(alertNotifierProvider),
    vault: ref.watch(lifeGoalsVaultProvider),
    onAlertsChanged: () {
      ref.invalidate(pendingAlertsProvider);
      ref.invalidate(dailyReportQueryProvider);
    },
  );
});
