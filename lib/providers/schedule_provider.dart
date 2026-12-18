import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/schedule_model.dart';
import '../services/scheduler_service.dart';

final schedulerServiceProvider = Provider((ref) => const SchedulerService());

final scheduleProvider =
    StateNotifierProvider<ScheduleNotifier, AsyncValue<SchedulerSnapshot>>(
      (ref) => ScheduleNotifier(ref.watch(schedulerServiceProvider)),
    );

class ScheduleNotifier extends StateNotifier<AsyncValue<SchedulerSnapshot>> {
  ScheduleNotifier(this._service) : super(const AsyncLoading()) {
    _updates = _service.updates.listen(
      _accept,
      onError: (Object error, StackTrace stack) {
        if (state.valueOrNull == null) state = AsyncError(error, stack);
      },
    );
    unawaited(refresh());
  }

  final SchedulerService _service;
  late final StreamSubscription<SchedulerSnapshot> _updates;

  Future<void>? _refreshing;
  bool _refreshAgain = false;

  Future<void> refresh({bool afterExternalChange = false}) {
    final running = _refreshing;
    if (running != null) {
      _refreshAgain |= afterExternalChange;
      return running;
    }
    return _refreshing = _loadLatest().whenComplete(() => _refreshing = null);
  }

  Future<void> _loadLatest() async {
    do {
      _refreshAgain = false;
      try {
        await update('snapshot');
      } catch (error, stack) {
        if (mounted && state.valueOrNull == null) {
          state = AsyncError(error, stack);
        }
      }
    } while (_refreshAgain && mounted);
  }

  Future<Map<Object?, Object?>> update(
    String method, [
    Map<String, Object?>? arguments,
  ]) async {
    final request = _service.call(method, arguments);
    final response = method == 'snapshot'
        ? await request.timeout(const Duration(seconds: 12))
        : await request;
    // A newly invalid duration returns review information without a mutation.
    if (method == 'temporaryApply' &&
        response['temporaryPreview'] is Map &&
        !response.containsKey('schedules')) {
      return response;
    }
    final snapshot = SchedulerSnapshot(response);
    if (method == 'interruptionPreferences' &&
        (snapshot.interruptionPolicy.name != arguments?['policy'] ||
            snapshot.interruptionDelay != arguments?['minutes'])) {
      throw StateError('Android did not confirm the requested preferences.');
    }
    _accept(snapshot);
    return response;
  }

  void _accept(SchedulerSnapshot snapshot) {
    if (!mounted) return;
    final previous = state.valueOrNull?.revision;
    final revision = snapshot.revision;
    if (previous != null && revision != null && revision <= previous) return;
    state = AsyncData(snapshot);
  }

  Future<String> save(Schedule schedule, {required bool editing}) async {
    final response = await update('saveSchedule', {
      ...schedule.toMap(),
      'editing': editing,
    });
    return response['savedId'] as String;
  }

  @override
  void dispose() {
    unawaited(_updates.cancel());
    super.dispose();
  }
}
