import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'life_goals_vault.dart';

class LifeGoalsSession extends Notifier<Set<int>> {
  @override
  Set<int> build() => const <int>{};

  LifeGoalsVault get _vault => ref.read(lifeGoalsVaultProvider);

  Future<void> setPassword(int listId, String password) async {
    await _vault.setPassword(listId, password);
    state = _vault.unlockedListIds;
  }

  Future<bool> unlock(int listId, String password) async {
    final unlocked = await _vault.unlock(listId, password);
    state = _vault.unlockedListIds;
    return unlocked;
  }

  Future<void> changePassword(
    int listId, {
    required String current,
    required String next,
  }) async {
    await _vault.changePassword(listId, current: current, next: next);
    state = _vault.unlockedListIds;
  }

  void lock() {
    _vault.lock();
    state = const <int>{};
  }

  void sync() {
    state = _vault.unlockedListIds;
  }
}

final lifeGoalsSessionProvider = NotifierProvider<LifeGoalsSession, Set<int>>(
  LifeGoalsSession.new,
);

final unlockedProtectedListIdsProvider = Provider<Set<int>>((ref) {
  return ref.watch(lifeGoalsSessionProvider);
});

final lifeGoalsHasPasswordProvider = FutureProvider.family<bool, int>((
  ref,
  listId,
) {
  return ref.watch(lifeGoalsVaultProvider).hasPassword(listId);
});
