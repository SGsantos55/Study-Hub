import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/database.dart';
import '../../data/list_repository.dart';
import '../../data/repository_exception.dart';
import '../../services/daily_report.dart';
import '../alerts/alert_providers.dart';
import '../lock/life_goals_gate.dart';
import '../lock/unlocked_lists.dart';
import '../../utils/dates.dart';
import 'day_selector.dart';
import 'completion_popup.dart';
import 'todo_dialogs.dart';
import 'todos_providers.dart';

const int _allLists = -1;

class TodosScreen extends ConsumerStatefulWidget {
  const TodosScreen({super.key});

  @override
  ConsumerState<TodosScreen> createState() => _TodosScreenState();
}

class _TodosScreenState extends ConsumerState<TodosScreen> {
  late DateTime _selectedDay;
  int _filterListId = _allLists;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _selectedDay = DateTime(now.year, now.month, now.day);
  }

  @override
  Widget build(BuildContext context) {
    final listsAsync = ref.watch(listsProvider);
    final lists = listsAsync.asData?.value ?? const <TodoList>[];
    final unlocked = ref.watch(unlockedProtectedListIdsProvider);
    final hasFilter = _filterListId != _allLists;
    final filterMissing =
        hasFilter && !lists.any((list) => list.id == _filterListId);
    final effectiveFilter = filterMissing ? _allLists : _filterListId;
    final pendingCount =
        ref.watch(pendingAlertsProvider).asData?.value.length ?? 0;
    final reportAsync = ref.watch(
      dailyReportQueryProvider((
        day: _selectedDay,
        listId: effectiveFilter == _allLists ? null : effectiveFilter,
      )),
    );

    return Scaffold(
      appBar: AppBar(
        title: const Text('Todos'),
        actions: [
          IconButton(
            tooltip: 'Pending alerts',
            onPressed: () => context.push('/alerts'),
            icon: Badge(
              smallSize: 8,
              isLabelVisible: pendingCount > 0,
              child: const Icon(Icons.notifications_outlined),
            ),
          ),
          IconButton(
            tooltip: 'Manage lists',
            onPressed: () => context.push('/todos/lists'),
            icon: const Icon(Icons.list_alt_outlined),
          ),
        ],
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
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: DropdownButton<int>(
              value: effectiveFilter,
              isExpanded: true,
              items: [
                const DropdownMenuItem(
                  value: _allLists,
                  child: Text('All lists'),
                ),
                ...lists.map(
                  (list) =>
                      DropdownMenuItem(value: list.id, child: Text(list.title)),
                ),
              ],
              onChanged: (value) async {
                if (value == null) {
                  return;
                }
                if (value != _allLists) {
                  final list = lists.firstWhere((item) => item.id == value);
                  if (list.isProtected && !unlocked.contains(list.id)) {
                    final ok = await ensureListUnlocked(context, ref, list);
                    if (!ok || !mounted) {
                      return;
                    }
                  }
                }
                setState(() => _filterListId = value);
              },
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: reportAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (error, _) => Center(child: Text('Failed: $error')),
              data: (report) {
                if (report.isEmpty) {
                  return const Center(child: Text('No todos for this day.'));
                }
                final noTodos = report.open.isEmpty && report.done.isEmpty;
                return ListView(
                  padding: const EdgeInsets.only(bottom: 24),
                  children: [
                    if (noTodos)
                      const Padding(
                        padding: EdgeInsets.all(24),
                        child: Center(child: Text('No todos for this day.')),
                      ),
                    if (report.open.isNotEmpty) const _SectionHeader('Open'),
                    ...report.open.map(_buildTodoTile),
                    if (report.done.isNotEmpty) const _SectionHeader('Done'),
                    ...report.done.map(_buildTodoTile),
                    ...report.lockedLists.map(_buildLockedTile),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTodoTile(ReportTodo todo) {
    final isDone = todo.status == TodoStatus.done;
    final parts = <String>[todo.listTitle];
    if (todo.note != null && todo.note!.isNotEmpty) {
      parts.add(todo.note!);
    }
    if (todo.deadline != null) {
      parts.add('Due ${formatDeadline(todo.deadline!)}');
    }

    return ListTile(
      leading: Checkbox(value: isDone, onChanged: (_) => _toggleStatus(todo)),
      title: Text(
        todo.title,
        style: isDone
            ? const TextStyle(decoration: TextDecoration.lineThrough)
            : null,
      ),
      subtitle: Text(parts.join('\n')),
      trailing: PopupMenuButton<String>(
        onSelected: (value) {
          if (value == 'status') {
            _toggleStatus(todo);
          } else if (value == 'edit') {
            _editTodo(todo);
          } else if (value == 'delete') {
            _deleteTodo(todo);
          }
        },
        itemBuilder: (context) => [
          PopupMenuItem(
            value: 'status',
            child: Text(isDone ? 'Mark open' : 'Mark done'),
          ),
          const PopupMenuItem(value: 'edit', child: Text('Edit')),
          const PopupMenuItem(value: 'delete', child: Text('Delete')),
        ],
      ),
    );
  }

  Widget _buildLockedTile(LockedListPlaceholder placeholder) {
    return ListTile(
      leading: const Icon(Icons.lock_outline),
      title: Text(placeholder.listTitle),
      subtitle: const Text('Locked'),
      onTap: () => _unlockPlaceholder(placeholder),
    );
  }

  Future<void> _unlockPlaceholder(LockedListPlaceholder placeholder) async {
    final list = await ref
        .read(listRepositoryProvider)
        .getList(placeholder.listId);
    if (list == null || !mounted) {
      return;
    }
    final unlocked = await ensureListUnlocked(context, ref, list);
    if (unlocked) {
      ref.invalidate(dailyReportQueryProvider);
    }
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

  Future<void> _toggleStatus(ReportTodo todo) async {
    final next = todo.status == TodoStatus.done
        ? TodoStatus.open
        : TodoStatus.done;
    try {
      await ref.read(alertCoordinatorProvider).setStatus(todo.id, next);
      _refresh(todo);
      if (next == TodoStatus.done && mounted) {
        final undo = await showCompletionPopup(context, todo.title);
        if (undo) {
          await ref
              .read(alertCoordinatorProvider)
              .setStatus(todo.id, TodoStatus.open);
          if (mounted) {
            _refresh(todo);
          }
        }
      }
    } on RepositoryException catch (error) {
      _showMessage(error.message);
    }
  }

  Future<void> _editTodo(ReportTodo todo) async {
    final draft = await showTodoForm(
      context,
      initial: TodoDraft(
        title: todo.title,
        note: todo.note,
        deadline: todo.deadline,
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
            day: DateTime.parse(todo.day),
            note: draft.note,
            deadline: draft.deadline,
          );
      _refresh(todo);
    } on RepositoryException catch (error) {
      _showMessage(error.message);
    }
  }

  Future<void> _deleteTodo(ReportTodo todo) async {
    final confirmed = await confirmDeleteTodo(context);
    if (!confirmed || !mounted) {
      return;
    }
    try {
      await ref.read(alertCoordinatorProvider).deleteTodo(todo.id);
      _refresh(todo);
    } on RepositoryException catch (error) {
      _showMessage(error.message);
    }
  }

  void _refresh(ReportTodo todo) {
    ref.invalidate(dailyReportQueryProvider);
    ref.invalidate(
      todosForDayProvider((listId: todo.listId, day: DateTime.parse(todo.day))),
    );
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
