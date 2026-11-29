import 'package:flutter/material.dart';

String formatTransition(BuildContext context, DateTime? time) {
  if (time == null) return '—';
  final date = MaterialLocalizations.of(context).formatShortDate(time);
  return '$date · ${TimeOfDay.fromDateTime(time).format(context)}';
}
