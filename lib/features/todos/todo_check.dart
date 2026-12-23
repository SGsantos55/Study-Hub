import 'package:material_ui/material_ui.dart';

/// Round completion toggle: an empty ring when open, a filled check when done.
class TodoCheck extends StatelessWidget {
  const TodoCheck({super.key, required this.done, required this.onTap});

  final bool done;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      checked: done,
      label: done ? 'Mark as open' : 'Mark as done',
      child: InkResponse(
        onTap: onTap,
        radius: 28,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: done ? scheme.primary : Colors.transparent,
            border: Border.all(
              color: done ? scheme.primary : scheme.outline,
              width: 2,
            ),
          ),
          child: AnimatedScale(
            scale: done ? 1 : 0,
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOutBack,
            child: Icon(Icons.check_rounded, size: 18, color: scheme.onPrimary),
          ),
        ),
      ),
    );
  }
}

TextStyle? doneTitleStyle(BuildContext context, bool done) {
  if (!done) {
    return null;
  }
  return TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant);
}
