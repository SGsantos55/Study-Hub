import 'package:material_ui/material_ui.dart';

import '../../utils/dates.dart';

Future<String?> showListNameDialog(
  BuildContext context, {
  required String title,
  String? initialTitle,
}) {
  return showDialog<String>(
    context: context,
    builder: (context) =>
        _ListNameDialog(title: title, initialTitle: initialTitle),
  );
}

class NewListDraft {
  const NewListDraft({required this.title, this.password});

  final String title;
  final String? password;
}

Future<NewListDraft?> showNewListDialog(BuildContext context) {
  return showDialog<NewListDraft>(
    context: context,
    builder: (context) => const _NewListDialog(),
  );
}

class _NewListDialog extends StatefulWidget {
  const _NewListDialog();

  @override
  State<_NewListDialog> createState() => _NewListDialogState();
}

class _NewListDialogState extends State<_NewListDialog> {
  final _title = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _protect = false;
  String? _error;

  @override
  void dispose() {
    _title.dispose();
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  void _save() {
    final title = _title.text.trim();
    if (title.isEmpty) {
      setState(() => _error = 'Title cannot be empty.');
      return;
    }
    if (!_protect) {
      Navigator.of(context).pop(NewListDraft(title: title));
      return;
    }
    final password = _password.text;
    if (password.isEmpty) {
      setState(() => _error = 'Password cannot be empty.');
      return;
    }
    if (password != _confirm.text) {
      setState(() => _error = 'Passwords do not match.');
      return;
    }
    Navigator.of(context).pop(NewListDraft(title: title, password: password));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('New list'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _title,
              autofocus: true,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                labelText: 'List title',
                errorText: _error,
              ),
              onSubmitted: (_) => _save(),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Protect with password'),
              value: _protect,
              onChanged: (value) => setState(() {
                _protect = value;
                _error = null;
              }),
            ),
            if (_protect) ...[
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  'If you forget this password, the todos in this list '
                  'cannot be recovered.',
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
              TextField(
                controller: _password,
                obscureText: true,
                decoration: const InputDecoration(labelText: 'Password'),
              ),
              TextField(
                controller: _confirm,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Confirm password',
                ),
                onSubmitted: (_) => _save(),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }
}

class _ListNameDialog extends StatefulWidget {
  const _ListNameDialog({required this.title, this.initialTitle});

  final String title;
  final String? initialTitle;

  @override
  State<_ListNameDialog> createState() => _ListNameDialogState();
}

class _ListNameDialogState extends State<_ListNameDialog> {
  late final TextEditingController _controller;
  String? _error;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialTitle ?? '');
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _save() {
    final value = _controller.text.trim();
    if (value.isEmpty) {
      setState(() => _error = 'Title cannot be empty.');
      return;
    }
    Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _controller,
        autofocus: true,
        textCapitalization: TextCapitalization.sentences,
        decoration: InputDecoration(labelText: 'List title', errorText: _error),
        onSubmitted: (_) => _save(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }
}

Future<bool> confirmDeleteList(BuildContext context, String title) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (context) {
      return AlertDialog(
        title: Text('Delete "$title"?'),
        content: const Text(
          'The list and all of its todos will be deleted. This cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete'),
          ),
        ],
      );
    },
  );
  return result ?? false;
}

Future<bool> confirmDeleteTodo(BuildContext context) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (context) {
      return AlertDialog(
        title: const Text('Delete this todo?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete'),
          ),
        ],
      );
    },
  );
  return result ?? false;
}

class TodoDraft {
  const TodoDraft({required this.title, this.note, this.deadline});

  final String title;
  final String? note;
  final DateTime? deadline;
}

Future<TodoDraft?> showTodoForm(BuildContext context, {TodoDraft? initial}) {
  return showDialog<TodoDraft>(
    context: context,
    builder: (context) => _TodoFormDialog(initial: initial),
  );
}

class _TodoFormDialog extends StatefulWidget {
  const _TodoFormDialog({this.initial});

  final TodoDraft? initial;

  @override
  State<_TodoFormDialog> createState() => _TodoFormDialogState();
}

class _TodoFormDialogState extends State<_TodoFormDialog> {
  late final TextEditingController _title;
  late final TextEditingController _note;
  DateTime? _deadline;
  String? _error;

  @override
  void initState() {
    super.initState();
    _title = TextEditingController(text: widget.initial?.title ?? '');
    _note = TextEditingController(text: widget.initial?.note ?? '');
    _deadline = widget.initial?.deadline;
  }

  @override
  void dispose() {
    _title.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _pickDeadline() async {
    final now = DateTime.now();
    final initial = _deadline ?? now;
    final date = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (date == null || !mounted) {
      return;
    }
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initial),
    );
    if (time == null || !mounted) {
      return;
    }
    setState(() {
      _deadline = DateTime(
        date.year,
        date.month,
        date.day,
        time.hour,
        time.minute,
      );
    });
  }

  void _save() {
    final title = _title.text.trim();
    if (title.isEmpty) {
      setState(() => _error = 'Title cannot be empty.');
      return;
    }
    final note = _note.text.trim();
    Navigator.of(context).pop(
      TodoDraft(
        title: title,
        note: note.isEmpty ? null : note,
        deadline: _deadline,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.initial == null ? 'New todo' : 'Edit todo'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _title,
              autofocus: true,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                labelText: 'Title',
                errorText: _error,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _note,
              textCapitalization: TextCapitalization.sentences,
              minLines: 1,
              maxLines: 3,
              decoration: const InputDecoration(labelText: 'Note (optional)'),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: Text(
                    _deadline == null
                        ? 'No deadline'
                        : 'Deadline: ${formatDeadline(_deadline!)}',
                  ),
                ),
                if (_deadline != null)
                  IconButton(
                    tooltip: 'Clear deadline',
                    onPressed: () => setState(() => _deadline = null),
                    icon: const Icon(Icons.close),
                  ),
                TextButton(
                  onPressed: _pickDeadline,
                  child: Text(_deadline == null ? 'Set' : 'Change'),
                ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }
}
