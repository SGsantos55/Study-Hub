import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/database.dart';
import 'routine_repository.dart';

final routineForWeekdayProvider =
    FutureProvider.family<List<RoutineEntry>, int>((ref, weekday) {
      return ref.watch(routineRepositoryProvider).entriesForWeekday(weekday);
    });
