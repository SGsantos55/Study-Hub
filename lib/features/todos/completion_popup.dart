import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Shows an animated "task completed" card. Returns true if the user tapped
/// Undo. The card closes itself after a few seconds.
Future<bool> showCompletionPopup(BuildContext context, String title) async {
  HapticFeedback.mediumImpact();
  final undo = await showGeneralDialog<bool>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close',
    barrierColor: Colors.black45,
    transitionDuration: const Duration(milliseconds: 350),
    pageBuilder: (context, _, _) => _CompletionCard(title: title),
    transitionBuilder: (context, animation, _, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutBack,
        reverseCurve: Curves.easeIn,
      );
      return FadeTransition(
        opacity: animation,
        child: ScaleTransition(scale: curved, child: child),
      );
    },
  );
  return undo ?? false;
}

class _CompletionCard extends StatefulWidget {
  const _CompletionCard({required this.title});

  final String title;

  @override
  State<_CompletionCard> createState() => _CompletionCardState();
}

class _CompletionCardState extends State<_CompletionCard>
    with SingleTickerProviderStateMixin {
  static const _lifetime = Duration(seconds: 4);

  late final AnimationController _check = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 700),
  )..forward();
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(_lifetime, () {
      if (mounted) {
        Navigator.of(context).pop(false);
      }
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    _check.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return Center(
      child: Material(
        color: scheme.surface,
        elevation: 8,
        borderRadius: BorderRadius.circular(28),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 320),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 28, 24, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedBuilder(
                  animation: _check,
                  builder: (context, _) {
                    final t = Curves.elasticOut.transform(_check.value);
                    return Transform.scale(
                      scale: t.clamp(0.0, 1.2),
                      child: Container(
                        width: 84,
                        height: 84,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: scheme.primaryContainer,
                        ),
                        child: Icon(
                          Icons.check_rounded,
                          size: 52,
                          color: scheme.onPrimaryContainer,
                        ),
                      ),
                    );
                  },
                ),
                const SizedBox(height: 20),
                Text('Task completed', style: text.titleLarge),
                const SizedBox(height: 8),
                Text(
                  widget.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: text.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 20),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(begin: 1, end: 0),
                    duration: _lifetime,
                    builder: (context, value, _) =>
                        LinearProgressIndicator(value: value, minHeight: 3),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.of(context).pop(true),
                        child: const Text('Undo'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton(
                        onPressed: () => Navigator.of(context).pop(false),
                        child: const Text('Nice'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
