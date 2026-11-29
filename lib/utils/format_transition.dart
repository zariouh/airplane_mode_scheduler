import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

String formatTransition(
  BuildContext context,
  DateTime? time, {
  bool relative = false,
}) {
  if (time == null) return 'Unknown time';
  return '${formatDay(context, time, relative: relative)}, ${TimeOfDay.fromDateTime(time).format(context)}';
}

String formatDay(BuildContext context, DateTime time, {bool relative = true}) {
  if (relative) {
    final now = DateTime.now();
    if (DateUtils.isSameDay(now, time)) return 'Today';
    final tomorrow = DateTime(now.year, now.month, now.day + 1);
    if (DateUtils.isSameDay(tomorrow, time)) return 'Tomorrow';
  }
  return MaterialLocalizations.of(context).formatMediumDate(time);
}

String formatSession(BuildContext context, DateTime start, DateTime? end) {
  final first = formatTransition(context, start, relative: true);
  if (end == null) return 'Starts $first';
  final last = DateUtils.isSameDay(start, end)
      ? TimeOfDay.fromDateTime(end).format(context)
      : formatTransition(context, end, relative: true);
  return '$first – $last';
}

String weekday(BuildContext context, int mondayIndex, {bool full = false}) {
  final locale = Localizations.localeOf(context).toString();
  final date = DateTime(2024, 1, 1 + mondayIndex);
  return (full ? DateFormat.EEEE(locale) : DateFormat.E(locale)).format(date);
}
