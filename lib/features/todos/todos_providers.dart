import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/database.dart';
import '../../data/list_repository.dart';
import '../../data/todo_repository.dart';
import '../../services/daily_report.dart';
import '../lock/life_goals_vault.dart';
import '../lock/unlocked_lists.dart';

typedef DayQuery = ({int listId, DateTime day});

typedef ReportQuery = ({DateTime day, int? listId});

final listsProvider = FutureProvider<List<TodoList>>((ref) {
  return ref.watch(listRepositoryProvider).getLists();
});

final listByIdProvider = FutureProvider.family<TodoList?, int>((ref, id) async {
  final all = await ref.watch(listsProvider.future);
  for (final list in all) {
    if (list.id == id) {
      return list;
    }
  }
  return null;
});

final todosForDayProvider = FutureProvider.family<List<Todo>, DayQuery>((
  ref,
  query,
) {
  return ref
      .watch(todoRepositoryProvider)
      .todosForListOnDay(query.listId, query.day);
});

final protectedTodosForDayProvider =
    FutureProvider.family<List<Todo>, DayQuery>((ref, query) {
      ref.watch(unlockedProtectedListIdsProvider);
      return ref
          .watch(lifeGoalsVaultProvider)
          .todosForListOnDay(query.listId, query.day);
    });

final allTodosProvider = FutureProvider.family<List<Todo>, int>((ref, listId) {
  return ref.watch(todoRepositoryProvider).allTodosForList(listId);
});

final allProtectedTodosProvider = FutureProvider.family<List<Todo>, int>((
  ref,
  listId,
) {
  ref.watch(unlockedProtectedListIdsProvider);
  return ref.watch(lifeGoalsVaultProvider).allTodosForList(listId);
});

final dailyReportProvider = Provider<DailyReportService>((ref) {
  final vault = ref.watch(lifeGoalsVaultProvider);
  return DailyReportService(
    ref.watch(databaseProvider),
    protectedTodos: (listId, day) => vault.todosForListOnDay(listId, day),
  );
});

final dailyReportQueryProvider =
    FutureProvider.family<DailyReport, ReportQuery>((ref, query) {
      final unlocked = ref.watch(unlockedProtectedListIdsProvider);
      return ref
          .watch(dailyReportProvider)
          .buildReport(
            day: query.day,
            listId: query.listId,
            unlockedProtectedListIds: unlocked,
          );
    });
