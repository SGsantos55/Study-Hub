import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/database.dart';
import '../../data/repository_exception.dart';
import '../../utils/dates.dart';

class LockedOutException extends RepositoryException {
  LockedOutException(this.remaining)
    : super('Too many wrong attempts. Try again later.');

  final Duration remaining;
}

class LifeGoalsVault {
  LifeGoalsVault(this._database, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  static const lockoutThreshold = 4;
  static const _maxDelay = Duration(hours: 1);
  static const _delays = [
    Duration(seconds: 30),
    Duration(minutes: 1),
    Duration(minutes: 5),
    Duration(minutes: 15),
  ];

  final AppDatabase _database;
  final DateTime Function() _clock;
  final AesGcm _cipher = AesGcm.with256bits();
  final Pbkdf2 _kdf = Pbkdf2.hmacSha256(iterations: 600000, bits: 256);

  SecretKey? _key;
  int? _unlockedListId;

  bool get isUnlocked => _key != null;

  bool isUnlockedFor(int listId) => _key != null && _unlockedListId == listId;

  Set<int> get unlockedListIds {
    final listId = _unlockedListId;
    return listId == null ? const <int>{} : <int>{listId};
  }

  Future<bool> hasPassword(int listId) async {
    final list = await _requireList(listId);
    return list.passwordSalt != null && list.passwordHash != null;
  }

  Future<void> setPassword(int listId, String password) async {
    final list = await _requireList(listId);
    if (list.passwordSalt != null || list.passwordHash != null) {
      throw const RepositoryException(
        'A password is already set for this list.',
      );
    }
    _requirePassword(password);
    final salt = _newSalt();
    final key = await _derive(password, salt);
    final hash = await _hashOf(key);
    await _writeCredentials(listId, salt, hash);
    _key = key;
    _unlockedListId = listId;
  }

  Future<bool> unlock(int listId, String password) async {
    final key = await _verify(listId, password);
    if (key == null) {
      return false;
    }
    _key = key;
    _unlockedListId = listId;
    return true;
  }

  /// Wrong attempts before the next lockout, or null when already locked.
  Future<int?> attemptsBeforeLockout(int listId) async {
    final list = await _requireList(listId);
    if (_remaining(list) != null) {
      return null;
    }
    return (lockoutThreshold - list.failedAttempts).clamp(0, lockoutThreshold);
  }

  Future<Duration?> lockoutRemaining(int listId) async {
    return _remaining(await _requireList(listId));
  }

  Duration? _remaining(TodoList list) {
    final until = list.lockedUntil;
    if (until == null) {
      return null;
    }
    final left = DateTime.fromMillisecondsSinceEpoch(until)
        .difference(_clock());
    if (left <= Duration.zero) {
      return null;
    }
    // A clock set far back must not extend the wait beyond the maximum.
    return left > _maxDelay ? _maxDelay : left;
  }

  Future<SecretKey?> _verify(int listId, String password) async {
    final list = await _requireProtectedList(listId);
    final left = _remaining(list);
    if (left != null) {
      throw LockedOutException(left);
    }
    final salt = _decode(list.passwordSalt);
    final hash = _decode(list.passwordHash);
    if (salt == null || hash == null) {
      return null;
    }
    final key = await _derive(password, salt);
    if (_constantTimeEquals(await _hashOf(key), hash)) {
      if (list.failedAttempts != 0 || list.lockedUntil != null) {
        await _writeAttempts(listId, 0, null);
      }
      return key;
    }
    final failed = list.failedAttempts + 1;
    int? until;
    if (failed >= lockoutThreshold) {
      final index = failed - lockoutThreshold;
      final delay = index < _delays.length ? _delays[index] : _maxDelay;
      until = _clock().add(delay).millisecondsSinceEpoch;
    }
    await _writeAttempts(listId, failed, until);
    if (until != null) {
      throw LockedOutException(
        DateTime.fromMillisecondsSinceEpoch(until).difference(_clock()),
      );
    }
    return null;
  }

  Future<void> _writeAttempts(int listId, int failed, int? until) async {
    await (_database.update(
      _database.todoLists,
    )..where((t) => t.id.equals(listId))).write(
      TodoListsCompanion(
        failedAttempts: Value(failed),
        lockedUntil: Value(until),
      ),
    );
  }

  Future<void> changePassword(
    int listId, {
    required String current,
    required String next,
  }) async {
    final list = await _requireProtectedList(listId);
    if (_decode(list.passwordSalt) == null ||
        _decode(list.passwordHash) == null) {
      throw const RepositoryException('This list has no password yet.');
    }
    _requirePassword(next);
    final oldKey = await _verify(listId, current);
    if (oldKey == null) {
      throw const RepositoryException('The current password is incorrect.');
    }

    final newSalt = _newSalt();
    final newKey = await _derive(next, newSalt);
    final newHash = await _hashOf(newKey);

    final rows = await (_database.select(
      _database.todos,
    )..where((t) => t.listId.equals(listId))).get();

    await _database.transaction(() async {
      for (final todo in rows) {
        final title = await _decrypt(todo.title, oldKey);
        final note = todo.note == null
            ? null
            : await _decrypt(todo.note!, oldKey);
        await (_database.update(
          _database.todos,
        )..where((t) => t.id.equals(todo.id))).write(
          TodosCompanion(
            title: Value(await _encrypt(title, newKey)),
            note: Value(note == null ? null : await _encrypt(note, newKey)),
          ),
        );
      }
      await _writeCredentials(listId, newSalt, newHash);
    });

    _key = newKey;
    _unlockedListId = listId;
  }

  void lock() {
    _key = null;
    _unlockedListId = null;
  }

  void dispose() {
    lock();
  }

  Future<List<Todo>> allTodosForList(int listId) async {
    final key = _requireKey(listId);
    final rows = await (_database.select(
      _database.todos,
    )..where((t) => t.listId.equals(listId))).get();
    final todos = <Todo>[];
    for (final todo in rows) {
      todos.add(await _decryptTodo(todo, key));
    }
    return todos;
  }

  Future<List<Todo>> todosForListOnDay(int listId, DateTime day) async {
    final key = _requireKey(listId);
    final rows =
        await (_database.select(_database.todos)..where(
              (t) => t.listId.equals(listId) & t.day.equals(formatDay(day)),
            ))
            .get();
    final todos = <Todo>[];
    for (final todo in rows) {
      todos.add(await _decryptTodo(todo, key));
    }
    todos.sort(
      (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
    );
    return todos;
  }

  Future<int> addTodo({
    required int listId,
    required String title,
    required DateTime day,
    String? note,
    DateTime? deadline,
  }) async {
    final key = _requireKey(listId);
    final normalizedTitle = _normalizeTitle(title);
    final normalizedNote = _normalizeNote(note);
    return _database
        .into(_database.todos)
        .insert(
          TodosCompanion.insert(
            listId: listId,
            title: await _encrypt(normalizedTitle, key),
            day: formatDay(day),
            note: Value(
              normalizedNote == null
                  ? null
                  : await _encrypt(normalizedNote, key),
            ),
            deadline: Value(deadline?.toIso8601String()),
            status: TodoStatus.open,
            alertStatus: AlertStatus.none,
          ),
        );
  }

  Future<void> updateTodo(
    int id, {
    required String title,
    required DateTime day,
    String? note,
    DateTime? deadline,
  }) async {
    final todo = await _requireEditableTodo(id);
    final key = _requireKey(todo.listId);
    final normalizedNote = _normalizeNote(note);
    await (_database.update(
      _database.todos,
    )..where((t) => t.id.equals(todo.id))).write(
      TodosCompanion(
        title: Value(await _encrypt(_normalizeTitle(title), key)),
        day: Value(formatDay(day)),
        note: Value(
          normalizedNote == null ? null : await _encrypt(normalizedNote, key),
        ),
        deadline: Value(deadline?.toIso8601String()),
      ),
    );
  }

  Future<void> deleteTodo(int id) async {
    final todo = await _requireEditableTodo(id);
    await (_database.delete(
      _database.todos,
    )..where((t) => t.id.equals(todo.id))).go();
  }

  Future<void> setStatus(int id, TodoStatus status) async {
    final todo = await _requireEditableTodo(id);
    await (_database.update(_database.todos)
          ..where((t) => t.id.equals(todo.id)))
        .write(TodosCompanion(status: Value(status)));
  }

  Future<int> todoCount(int listId) async {
    _requireKey(listId);
    final count = _database.todos.id.count();
    final query = _database.selectOnly(_database.todos)
      ..addColumns([count])
      ..where(_database.todos.listId.equals(listId));
    final row = await query.getSingle();
    return row.read(count) ?? 0;
  }

  Future<Todo?> todoById(int id) async {
    final todo = await (_database.select(
      _database.todos,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
    if (todo == null) {
      return null;
    }
    final key = _requireKey(todo.listId);
    return _decryptTodo(todo, key);
  }

  Future<void> markAlertRead(int id) async {
    final todo = await (_database.select(
      _database.todos,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
    if (todo == null) {
      throw const RepositoryException('Todo not found.');
    }
    _requireKey(todo.listId);
    await (_database.update(_database.todos)..where((t) => t.id.equals(id)))
        .write(const TodosCompanion(alertStatus: Value(AlertStatus.read)));
  }

  Future<List<int>> deleteProtectedList(int listId) async {
    _requireKey(listId);
    final idColumn = _database.todos.id;
    final rows =
        await (_database.selectOnly(_database.todos)
              ..addColumns([idColumn])
              ..where(_database.todos.listId.equals(listId)))
            .get();
    final ids = [for (final row in rows) row.read(idColumn)!];
    await _database.transaction(() async {
      await (_database.delete(
        _database.todos,
      )..where((t) => t.listId.equals(listId))).go();
      await (_database.delete(
        _database.todoLists,
      )..where((t) => t.id.equals(listId))).go();
    });
    lock();
    return ids;
  }

  /// Erases a list whose password is lost. Its todos cannot be decrypted, so
  /// they are deleted and the list is left protected with no password set.
  Future<List<int>> resetForgottenList(int listId) async {
    await _requireProtectedList(listId);
    final idColumn = _database.todos.id;
    final rows =
        await (_database.selectOnly(_database.todos)
              ..addColumns([idColumn])
              ..where(_database.todos.listId.equals(listId)))
            .get();
    final ids = [for (final row in rows) row.read(idColumn)!];
    await _database.transaction(() async {
      await (_database.delete(
        _database.todos,
      )..where((t) => t.listId.equals(listId))).go();
      await (_database.update(
        _database.todoLists,
      )..where((t) => t.id.equals(listId))).write(
        const TodoListsCompanion(
          passwordSalt: Value(null),
          passwordHash: Value(null),
          failedAttempts: Value(0),
          lockedUntil: Value(null),
        ),
      );
    });
    lock();
    return ids;
  }

  Future<Todo> _requireEditableTodo(int id) async {
    final todo = await (_database.select(
      _database.todos,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
    if (todo == null) {
      throw const RepositoryException('Todo not found.');
    }
    _requireKey(todo.listId);
    return todo;
  }

  SecretKey _requireKey(int listId) {
    final key = _key;
    if (key == null || _unlockedListId != listId) {
      throw const RepositoryException(
        'Unlock this list before opening its todos.',
      );
    }
    return key;
  }

  Future<TodoList> _requireList(int listId) async {
    final list = await (_database.select(
      _database.todoLists,
    )..where((t) => t.id.equals(listId))).getSingleOrNull();
    if (list == null) {
      throw const RepositoryException('List not found.');
    }
    return list;
  }

  Future<TodoList> _requireProtectedList(int listId) async {
    final list = await _requireList(listId);
    if (!list.isProtected) {
      throw const RepositoryException('This list is not password protected.');
    }
    return list;
  }

  Future<void> _writeCredentials(
    int listId,
    List<int> salt,
    List<int> hash,
  ) async {
    await (_database.update(
      _database.todoLists,
    )..where((t) => t.id.equals(listId))).write(
      TodoListsCompanion(
        isProtected: const Value(true),
        passwordSalt: Value(base64.encode(salt)),
        passwordHash: Value(base64.encode(hash)),
      ),
    );
  }

  Future<Todo> _decryptTodo(Todo todo, SecretKey key) async {
    final note = todo.note == null ? null : await _decrypt(todo.note!, key);
    return todo.copyWith(
      title: await _decrypt(todo.title, key),
      note: Value(note),
    );
  }

  Future<SecretKey> _derive(String password, List<int> salt) {
    return _kdf.deriveKeyFromPassword(password: password, nonce: salt);
  }

  Future<List<int>> _hashOf(SecretKey key) {
    return key.extractBytes();
  }

  List<int> _newSalt() {
    return SecretKeyData.random(length: 16).bytes;
  }

  Future<String> _encrypt(String plaintext, SecretKey key) async {
    final box = await _cipher.encrypt(utf8.encode(plaintext), secretKey: key);
    return base64.encode(box.concatenation());
  }

  Future<String> _decrypt(String payload, SecretKey key) async {
    final bytes = base64.decode(payload);
    final box = SecretBox.fromConcatenation(
      bytes,
      nonceLength: _cipher.nonceLength,
      macLength: _cipher.macAlgorithm.macLength,
    );
    final clearText = await _cipher.decrypt(box, secretKey: key);
    return utf8.decode(clearText);
  }

  List<int>? _decode(String? value) {
    return value == null ? null : base64.decode(value);
  }

  bool _constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) {
      return false;
    }
    var difference = 0;
    for (var i = 0; i < a.length; i++) {
      difference |= a[i] ^ b[i];
    }
    return difference == 0;
  }

  void _requirePassword(String password) {
    if (password.isEmpty) {
      throw const RepositoryException('Password cannot be empty.');
    }
  }

  String _normalizeTitle(String title) {
    final normalized = title.trim();
    if (normalized.isEmpty) {
      throw const RepositoryException('Todo title cannot be empty.');
    }
    return normalized;
  }

  String? _normalizeNote(String? note) {
    final normalized = note?.trim();
    return (normalized == null || normalized.isEmpty) ? null : normalized;
  }
}

final lifeGoalsVaultProvider = Provider<LifeGoalsVault>((ref) {
  final vault = LifeGoalsVault(ref.watch(databaseProvider));
  ref.onDispose(vault.dispose);
  return vault;
});
