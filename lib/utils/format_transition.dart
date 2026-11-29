import 'package:flutter/material.dart';

String formatTransition(
  BuildContext context,
  DateTime? time, {
  bool relative = false,
}) {
  if (time == null) return '—';
  final date = MaterialLocalizations.of(context).formatShortDate(time);
  final clock = TimeOfDay.fromDateTime(time).format(context);
  if (relative) {
    final now = DateTime.now();
    final tomorrow = DateTime(now.year, now.month, now.day + 1);
    if (DateUtils.isSameDay(now, time)) return 'Today ($date) · $clock';
    if (DateUtils.isSameDay(tomorrow, time)) return 'Tomorrow ($date) · $clock';
  }
  return '$date · $clock';
}
