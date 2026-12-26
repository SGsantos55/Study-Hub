import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/database.dart';
import '../../data/repository_exception.dart';
import '../alerts/alert_providers.dart';
import 'device_auth.dart';
import 'life_goals_vault.dart';
import 'unlocked_lists.dart';

Future<bool> ensureListUnlocked(
  BuildContext context,
  WidgetRef ref,
  TodoList list,
) async {
  final vault = ref.read(lifeGoalsVaultProvider);
  if (vault.isUnlockedFor(list.id)) {
    return true;
  }
  final bool hasPassword;
  try {
    hasPassword = await vault.hasPassword(list.id);
  } on RepositoryException catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(error.message)));
    }
    return false;
  }
  if (!context.mounted) {
    return false;
  }
  if (!hasPassword) {
    return await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (context) => _SetPasswordDialog(list: list),
        ) ??
        false;
  }
  final result = await showDialog<_UnlockResult>(
    context: context,
    barrierDismissible: false,
    builder: (context) => _UnlockDialog(list: list),
  );
  if (result == _UnlockResult.reset && context.mounted) {
    return ensureListUnlocked(context, ref, list);
  }
  return result == _UnlockResult.unlocked;
}

enum _UnlockResult { unlocked, cancelled, reset }

Future<bool> showChangePasswordDialog(
  BuildContext context,
  TodoList list,
) async {
  return await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (context) => _ChangePasswordDialog(list: list),
      ) ??
      false;
}

class _SetPasswordDialog extends ConsumerStatefulWidget {
  const _SetPasswordDialog({required this.list});

  final TodoList list;

  @override
  ConsumerState<_SetPasswordDialog> createState() => _SetPasswordDialogState();
}

class _SetPasswordDialogState extends ConsumerState<_SetPasswordDialog> {
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final password = _password.text;
    if (password.isEmpty) {
      setState(() => _error = 'Password cannot be empty.');
      return;
    }
    if (password != _confirm.text) {
      setState(() => _error = 'Passwords do not match.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(lifeGoalsSessionProvider.notifier)
          .setPassword(widget.list.id, password);
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } on RepositoryException catch (error) {
      if (mounted) {
        setState(() {
          _error = error.message;
          _busy = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = 'Could not set the password.';
          _busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Set a password for ${widget.list.title}'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'If you forget this password, the todos in this list cannot be '
            'recovered.',
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _password,
            autofocus: true,
            obscureText: true,
            decoration: const InputDecoration(labelText: 'Password'),
          ),
          TextField(
            controller: _confirm,
            obscureText: true,
            decoration: InputDecoration(
              labelText: 'Confirm password',
              errorText: _error,
            ),
            onSubmitted: (_) => _busy ? null : _save(),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _busy ? null : _save,
          child: Text(_busy ? 'Working...' : 'Set password'),
        ),
      ],
    );
  }
}

class _UnlockDialog extends ConsumerStatefulWidget {
  const _UnlockDialog({required this.list});

  final TodoList list;

  @override
  ConsumerState<_UnlockDialog> createState() => _UnlockDialogState();
}

class _UnlockDialogState extends ConsumerState<_UnlockDialog> {
  final _password = TextEditingController();
  Timer? _ticker;
  String? _error;
  bool _busy = false;
  bool _showForgot = false;
  Duration? _lockedFor;

  @override
  void initState() {
    super.initState();
    _loadLockout();
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _password.dispose();
    super.dispose();
  }

  Future<void> _loadLockout() async {
    try {
      final left = await ref
          .read(lifeGoalsVaultProvider)
          .lockoutRemaining(widget.list.id);
      if (mounted && left != null) {
        _startLockout(left);
      }
    } on RepositoryException {
      // The unlock attempt reports the problem.
    }
  }

  void _startLockout(Duration remaining) {
    _ticker?.cancel();
    setState(() {
      _lockedFor = remaining;
      _error = null;
      _busy = false;
    });
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      final next = (_lockedFor ?? Duration.zero) - const Duration(seconds: 1);
      if (next <= Duration.zero) {
        _ticker?.cancel();
        setState(() => _lockedFor = null);
      } else {
        setState(() => _lockedFor = next);
      }
    });
  }

  Future<void> _unlock() async {
    final password = _password.text;
    if (password.isEmpty) {
      setState(() => _error = 'Enter the password.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final unlocked = await ref
          .read(lifeGoalsSessionProvider.notifier)
          .unlock(widget.list.id, password);
      if (!mounted) {
        return;
      }
      if (unlocked) {
        Navigator.of(context).pop(_UnlockResult.unlocked);
        return;
      }
      final left = await ref
          .read(lifeGoalsVaultProvider)
          .attemptsBeforeLockout(widget.list.id);
      if (!mounted) {
        return;
      }
      _password.clear();
      setState(() {
        _error = left == null
            ? 'Incorrect password.'
            : 'Incorrect password. $left ${left == 1 ? 'try' : 'tries'} '
                  'left before a delay.';
        _busy = false;
      });
    } on LockedOutException catch (error) {
      if (mounted) {
        _password.clear();
        _startLockout(error.remaining);
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = 'Could not unlock the list.';
          _busy = false;
        });
      }
    }
  }

  Future<void> _erase() async {
    final result = await ref
        .read(deviceAuthenticatorProvider)
        .authenticate('Confirm it is you to erase this list');
    if (!mounted) {
      return;
    }
    if (result != DeviceAuthResult.success) {
      setState(() {
        _error = result == DeviceAuthResult.unavailable
            ? 'Set a screen lock on this phone to erase a list.'
            : 'Phone verification failed. Nothing was erased.';
      });
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Erase ${widget.list.title}?'),
        content: const Text(
          'This permanently deletes every todo in this list. The old '
          'todos cannot be recovered. You will then set a new password.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Erase and reset'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) {
      return;
    }
    try {
      await ref
          .read(alertCoordinatorProvider)
          .resetForgottenList(widget.list.id);
      if (mounted) {
        Navigator.of(context).pop(_UnlockResult.reset);
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Could not erase the list.');
      }
    }
  }

  String _format(Duration value) {
    final total = value.inSeconds + (value.inMilliseconds % 1000 > 0 ? 1 : 0);
    final minutes = total ~/ 60;
    final seconds = total % 60;
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final locked = _lockedFor;
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text('Unlock ${widget.list.title}'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _password,
              autofocus: true,
              obscureText: true,
              enabled: locked == null,
              decoration: InputDecoration(
                labelText: 'Password',
                errorText: _error,
              ),
              onSubmitted: (_) => _busy || locked != null ? null : _unlock(),
            ),
            if (locked != null) ...[
              const SizedBox(height: 12),
              Text(
                'Too many wrong attempts. Try again in ${_format(locked)}.',
                style: TextStyle(color: scheme.error),
              ),
            ],
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => setState(() => _showForgot = !_showForgot),
                child: const Text('Forgot password?'),
              ),
            ),
            if (_showForgot)
              Text(
                'Passwords cannot be recovered. This list is encrypted on '
                'this device, and there is no account or backup. You can '
                'only erase the list and start over with a new password.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            if (_showForgot)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: _busy ? null : _erase,
                  child: const Text('Erase list and set new password'),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy
              ? null
              : () => Navigator.of(context).pop(_UnlockResult.cancelled),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _busy || locked != null ? null : _unlock,
          child: Text(_busy ? 'Working...' : 'Unlock'),
        ),
      ],
    );
  }
}

class _ChangePasswordDialog extends ConsumerStatefulWidget {
  const _ChangePasswordDialog({required this.list});

  final TodoList list;

  @override
  ConsumerState<_ChangePasswordDialog> createState() =>
      _ChangePasswordDialogState();
}

class _ChangePasswordDialogState extends ConsumerState<_ChangePasswordDialog> {
  final _current = TextEditingController();
  final _next = TextEditingController();
  final _confirm = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _current.dispose();
    _next.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_next.text.isEmpty) {
      setState(() => _error = 'The new password cannot be empty.');
      return;
    }
    if (_next.text != _confirm.text) {
      setState(() => _error = 'The new passwords do not match.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(lifeGoalsSessionProvider.notifier)
          .changePassword(
            widget.list.id,
            current: _current.text,
            next: _next.text,
          );
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } on LockedOutException catch (error) {
      if (mounted) {
        final minutes = (error.remaining.inSeconds / 60).ceil();
        setState(() {
          _error =
              'Too many wrong attempts. Try again in about '
              '$minutes min.';
          _busy = false;
        });
      }
    } on RepositoryException catch (error) {
      if (mounted) {
        setState(() {
          _error = error.message;
          _busy = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = 'Could not change the password.';
          _busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Change password for ${widget.list.title}'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'If you forget the new password, the todos in this list cannot '
              'be recovered.',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _current,
              autofocus: true,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'Current password'),
            ),
            TextField(
              controller: _next,
              obscureText: true,
              decoration: InputDecoration(
                labelText: 'New password',
                errorText: _error,
              ),
            ),
            TextField(
              controller: _confirm,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'Confirm new password',
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _busy ? null : _save,
          child: Text(_busy ? 'Working...' : 'Change'),
        ),
      ],
    );
  }
}
