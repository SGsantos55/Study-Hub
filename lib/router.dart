import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'features/alerts/pending_alerts_screen.dart';
import 'features/backup/backup_screen.dart';
import 'features/routine/routine_screen.dart';
import 'features/study_hub/study_hub_screen.dart';
import 'features/study_hub/subject_detail_screen.dart';
import 'features/todos/list_detail_screen.dart';
import 'features/todos/lists_screen.dart';
import 'features/todos/todos_screen.dart';
import 'shell.dart';

final routerProvider = Provider<GoRouter>((ref) {
  return GoRouter(
    initialLocation: '/todos/lists',
    routes: [
      GoRoute(
        path: '/backup',
        builder: (context, state) => const BackupScreen(),
      ),
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) =>
            AppShell(navigationShell: navigationShell),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/todos',
                builder: (context, state) => const TodosScreen(),
                routes: [
                  GoRoute(
                    path: 'lists',
                    builder: (context, state) => const ListsScreen(),
                    routes: [
                      GoRoute(
                        path: ':id',
                        builder: (context, state) => ListDetailScreen(
                          listId: int.parse(state.pathParameters['id']!),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/routine',
                builder: (context, state) => const RoutineScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/study',
                builder: (context, state) => const StudyHubScreen(),
                routes: [
                  GoRoute(
                    path: ':id',
                    builder: (context, state) => SubjectDetailScreen(
                      subjectId: int.parse(state.pathParameters['id']!),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
      GoRoute(
        path: '/alerts',
        builder: (context, state) => const PendingAlertsScreen(),
      ),
    ],
  );
});
