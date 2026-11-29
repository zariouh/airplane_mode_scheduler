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

  Future<void> refresh() async {
    try {
      await update('snapshot');
    } catch (error, stack) {
      if (mounted && state.valueOrNull == null) {
        state = AsyncError(error, stack);
      }
    }
  }

  Future<Map<Object?, Object?>> update(
    String method, [
    Map<String, Object?>? arguments,
  ]) async {
    final response = await _service.call(method, arguments);
    final snapshot = SchedulerSnapshot(response);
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
