import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';
import 'features/alerts/alert_navigation.dart';
import 'features/alerts/alert_notifier_impl.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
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
