import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';
import 'features/alerts/alert_navigation.dart';
import 'features/alerts/alert_notifier_impl.dart';
import 'features/backup/backup_runtime.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await initializeBackups();
  } catch (_) {
    // Foreground backups remain available if background scheduling fails.
  }
  final notifier = AndroidAlertNotifier();
  try {
    await notifier.initialize(onTap: (_) => openPendingAlerts());
  } catch (_) {
    // The app still works without notification support.
  }
  runApp(
    ProviderScope(
      overrides: [alertNotifierProvider.overrideWithValue(notifier)],
      child: const MobileTodoApp(),
    ),
  );
}
