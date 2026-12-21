import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'database.dart';
import 'repository_exception.dart';

class ListRepository {
  ListRepository(this._database);

  final AppDatabase _database;

  Future<List<TodoList>> getLists() {
    return _database.select(_database.todoLists).get();
  }

  Future<TodoList?> getList(int id) {
    return (_database.select(
      _database.todoLists,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
  }

  Future<int> createList(String title, {bool isProtected = false}) async {
    final normalized = _normalizeTitle(title);
    final existing = await getLists();
    _rejectDuplicate(existing, normalized, excludingId: null);
    return _database
        .into(_database.todoLists)
        .insert(
          TodoListsCompanion.insert(
            title: normalized,
            isProtected: Value(isProtected),
          ),
        );
  }

  Future<void> renameList(int id, String title) async {
    final normalized = _normalizeTitle(title);
    final existing = await getLists();
    if (!existing.any((list) => list.id == id)) {
      throw const RepositoryException('List not found.');
    }
    _rejectDuplicate(existing, normalized, excludingId: id);
    await (_database.update(_database.todoLists)..where((t) => t.id.equals(id)))
        .write(TodoListsCompanion(title: Value(normalized)));
  }

  Future<void> deleteList(int id) async {
    final list = await getList(id);
    if (list == null) {
      throw const RepositoryException('List not found.');
    }
    if (list.isProtected) {
      throw const RepositoryException(
        'Protected lists cannot be deleted without the password.',
      );
    }
    await _database.transaction(() async {
      await (_database.delete(
        _database.todos,
      )..where((t) => t.listId.equals(id))).go();
      await (_database.delete(
        _database.todoLists,
      )..where((t) => t.id.equals(id))).go();
    });
  }

  String _normalizeTitle(String title) {
    final normalized = title.trim();
    if (normalized.isEmpty) {
      throw const RepositoryException('List title cannot be empty.');
    }
    return normalized;
  }

  void _rejectDuplicate(
    List<TodoList> lists,
    String title, {
    required int? excludingId,
  }) {
    final lower = title.toLowerCase();
    final clash = lists.any(
      (list) => list.id != excludingId && list.title.toLowerCase() == lower,
    );
    if (clash) {
      throw RepositoryException('A list named "$title" already exists.');
    }
  }
}

final listRepositoryProvider = Provider<ListRepository>((ref) {
  return ListRepository(ref.watch(databaseProvider));
});
