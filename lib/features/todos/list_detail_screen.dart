import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/database.dart';
import '../../data/repository_exception.dart';
import '../../utils/dates.dart';
import '../alerts/alert_providers.dart';
import '../lock/life_goals_gate.dart';
import '../lock/unlocked_lists.dart';
import 'day_selector.dart';
import 'completion_popup.dart';
import 'todo_check.dart';
import 'todo_dialogs.dart';
import 'todos_providers.dart';

class ListDetailScreen extends ConsumerStatefulWidget {
  const ListDetailScreen({super.key, required this.listId});

  final int listId;

  @override
  ConsumerState<ListDetailScreen> createState() => _ListDetailScreenState();
}

class _ListDetailScreenState extends ConsumerState<ListDetailScreen> {
  late DateTime _selectedDay;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _selectedDay = DateTime(now.year, now.month, now.day);
  }

  @override
  Widget build(BuildContext context) {
    final listAsync = ref.watch(listByIdProvider(widget.listId));

    return listAsync.when(
      loading: () =>
          const Scaffold(body: Center(child: CircularProgressIndicator())),
      error: (error, _) => Scaffold(
        appBar: AppBar(),
        body: Center(child: Text('Failed: $error')),
      ),
      data: (list) {
        if (list == null) {
          return Scaffold(
            appBar: AppBar(),
            body: const Center(child: Text('List not found.')),
          );
        }
        if (list.isProtected) {
          final unlocked = ref
              .watch(unlockedProtectedListIdsProvider)
              .contains(list.id);
          if (!unlocked) {
            return Scaffold(
              appBar: AppBar(title: Text(list.title)),
              body: Center(
                child: FilledButton.icon(
                  onPressed: () async {
                    final ok = await ensureListUnlocked(context, ref, list);
                    if (ok) {
                      ref.invalidate(dailyReportQueryProvider);
                    }
                  },
                  icon: const Icon(Icons.lock_open),
                  label: const Text('Unlock'),
                ),
              ),
            );
          }
        }
        return _buildList(context, list);
      },
    );
  }

  Widget _buildList(BuildContext context, TodoList list) {
    final todosAsync = list.isProtected
        ? ref.watch(allProtectedTodosProvider(list.id))
        : ref.watch(allTodosProvider(list.id));

    return Scaffold(
      appBar: AppBar(
        title: Text(list.title),
        actions: [
          if (list.isProtected)
            IconButton(
              tooltip: 'Lock now',
              onPressed: _lockNow,
              icon: const Icon(Icons.lock_outline),
            ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _addTodo(list.id),
        icon: const Icon(Icons.add),
        label: const Text('Add todo'),
      ),
      body: Column(
        children: [
          DaySelector(
            day: _selectedDay,
            onPrevious: () =>
                _setDay(_selectedDay.subtract(const Duration(days: 1))),
            onNext: () => _setDay(_selectedDay.add(const Duration(days: 1))),
            onPick: _pickDay,
          ),
          const Divider(height: 1),
          Expanded(
            child: todosAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (error, _) => Center(child: Text('Failed: $error')),
              data: (todos) {
                if (todos.isEmpty) {
                  return const Center(child: Text('No todos yet.'));
                }
                final byDay = <String, List<Todo>>{};
                for (final todo in todos) {
                  byDay.putIfAbsent(todo.day, () => []).add(todo);
                }
                final days = byDay.keys.toList()..sort();
                return ListView(
                  padding: const EdgeInsets.only(bottom: 96),
                  children: [
                    for (final day in days) ...[
                      _SectionHeader(day),
                      ...(byDay[day]!..sort(
                            (a, b) => (a.status == TodoStatus.done ? 1 : 0)
                                .compareTo(b.status == TodoStatus.done ? 1 : 0),
                          ))
                          .map(_buildTodoTile),
                    ],
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTodoTile(Todo todo) {
    final isDone = todo.status == TodoStatus.done;
    final subtitleParts = <String>[];
    if (todo.note != null && todo.note!.isNotEmpty) {
      subtitleParts.add(todo.note!);
    }
    if (todo.deadline != null) {
      final parsed = DateTime.tryParse(todo.deadline!);
      if (parsed != null) {
        subtitleParts.add('Due ${formatDeadline(parsed)}');
      }
    }

    return Card(
      clipBehavior: Clip.antiAlias,
      color: isDone
          ? Theme.of(context).colorScheme.primaryContainer
                .withValues(alpha: 0.35)
          : null,
      child: ListTile(
        leading: TodoCheck(done: isDone, onTap: () => _toggleStatus(todo)),
        title: Text(todo.title, style: doneTitleStyle(context, isDone)),
        subtitle: subtitleParts.isEmpty ? null : Text(subtitleParts.join('\n')),
        trailing: PopupMenuButton<String>(
          onSelected: (value) {
            if (value == 'edit') {
              _editTodo(todo);
            } else if (value == 'delete') {
              _deleteTodo(todo);
            }
          },
          itemBuilder: (context) => const [
            PopupMenuItem(value: 'edit', child: Text('Edit')),
            PopupMenuItem(value: 'delete', child: Text('Delete')),
          ],
        ),
      ),
    );
  }

  void _setDay(DateTime day) {
    setState(() {
      _selectedDay = DateTime(day.year, day.month, day.day);
    });
  }

  Future<void> _pickDay() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDay,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked != null) {
      _setDay(picked);
    }
  }

  Future<void> _addTodo(int listId) async {
    final draft = await showTodoForm(context);
    if (draft == null || !mounted) {
      return;
    }
    try {
      await ref
          .read(alertCoordinatorProvider)
          .addTodo(
            listId: listId,
            title: draft.title,
            note: draft.note,
            day: _selectedDay,
            deadline: draft.deadline,
          );
      _refreshTodos(listId);
    } on RepositoryException catch (error) {
      _showMessage(error.message);
    }
  }

  Future<void> _editTodo(Todo todo) async {
    final rawDeadline = todo.deadline;
    final draft = await showTodoForm(
      context,
      initial: TodoDraft(
        title: todo.title,
        note: todo.note,
        deadline: rawDeadline == null ? null : DateTime.tryParse(rawDeadline),
      ),
    );
    if (draft == null || !mounted) {
      return;
    }
    try {
      await ref
          .read(alertCoordinatorProvider)
          .updateTodo(
            todo.id,
            title: draft.title,
            day: _selectedDay,
            note: draft.note,
            deadline: draft.deadline,
          );
      _refreshTodos(todo.listId);
    } on RepositoryException catch (error) {
      _showMessage(error.message);
    }
  }

  Future<void> _toggleStatus(Todo todo) async {
    final next = todo.status == TodoStatus.done
        ? TodoStatus.open
        : TodoStatus.done;
    try {
      await ref.read(alertCoordinatorProvider).setStatus(todo.id, next);
      _refreshTodos(todo.listId);
      if (next == TodoStatus.done && mounted) {
        final undo = await showCompletionPopup(context, todo.title);
        if (undo) {
          await ref
              .read(alertCoordinatorProvider)
              .setStatus(todo.id, TodoStatus.open);
          if (mounted) {
            _refreshTodos(todo.listId);
          }
        }
      }
    } on RepositoryException catch (error) {
      _showMessage(error.message);
    }
  }

  Future<void> _deleteTodo(Todo todo) async {
    final confirmed = await confirmDeleteTodo(context);
    if (!confirmed || !mounted) {
      return;
    }
    try {
      await ref.read(alertCoordinatorProvider).deleteTodo(todo.id);
      _refreshTodos(todo.listId);
    } on RepositoryException catch (error) {
      _showMessage(error.message);
    }
  }

  void _refreshTodos(int listId) {
    ref.invalidate(allTodosProvider(listId));
    ref.invalidate(allProtectedTodosProvider(listId));
    ref.invalidate(dailyReportQueryProvider);
  }

  void _lockNow() {
    ref.read(lifeGoalsSessionProvider.notifier).lock();
    ref.invalidate(dailyReportQueryProvider);
  }

  void _showMessage(String message) {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: Text(label, style: Theme.of(context).textTheme.titleSmall),
    );
  }
}
