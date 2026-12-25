import 'package:flutter/material.dart';
import '../design/glyph.dart';
import '../design/theme.dart';
import '../models/schedule_model.dart';
import '../services/scheduler_service.dart';

// Weekly preview only. The native planner resolves actual starts after skips,
// delays and local clock changes.
String? wifiConflict(
  List<Schedule> schedules,
  String? id,
  List<bool> days,
  TimeOfDay from,
  TimeOfDay to,
  WifiChoice start,
  WifiChoice end,
) {
  final a = from.hour * 60 + from.minute;
  final duration = (to.hour * 60 + to.minute - a) % 1440;
  bool overlap = false;
  for (final s in schedules) {
    if (!s.isEnabled ||
        s.id == id ||
        (s.wifiStart == start && s.wifiEnd == end)) {
      continue;
    }
    final b = s.enableTime.hour * 60 + s.enableTime.minute;
    final length = (s.disableTime.hour * 60 + s.disableTime.minute - b) % 1440;
    for (int i = 0; i < 7; i++) {
      if (!days[i]) continue;
      for (int d = -1; d <= 1; d++) {
        if (!s.daysOfWeek[(i + d) % 7]) continue;
        final diff = b - a + 1440 * d;
        if (diff == 0) {
          return 'Schedules starting together use Default wherever their Wi-Fi choices differ.';
        }
        if (diff <= duration && diff + length >= 0) overlap = true;
      }
    }
  }
  return overlap
      ? 'Overlapping schedules use the first schedule’s Wi-Fi choices until the session ends.'
      : null;
}

class WifiCard extends StatelessWidget {
  const WifiCard({
    super.key,
    required this.start,
    required this.end,
    required this.enabled,
    required this.method,
    required this.conflict,
    required this.onStart,
    required this.onEnd,
  });
  final WifiChoice start, end;
  final SwitchingMethod? method;
  final String? conflict;
  final bool enabled;
  final ValueChanged<WifiChoice> onStart, onEnd;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final supported =
        method == SwitchingMethod.root || method == SwitchingMethod.nightzuku;
    final scale = MediaQuery.textScalerOf(context).scale(13) / 13;
    Widget row(
      String label,
      WifiChoice value,
      ValueChanged<WifiChoice> change,
    ) => LayoutBuilder(
      builder: (context, box) {
        final stack = box.maxWidth < 275 || scale > 1.08;
        final text = Text(
          label,
          style: AppTypography.style(
            box.maxWidth < 320 ? 13.5 : 14,
            500,
            1.3,
            0,
          ),
        );
        final toggle = Material(
          color: Colors.transparent,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Positioned.fill(
                top: 5,
                bottom: 5,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: c.surface,
                    borderRadius: BorderRadius.circular(24),
                  ),
                ),
              ),
              Row(
                children: [
                  for (final choice in WifiChoice.values)
                    Expanded(
                      flex: choice == WifiChoice.system ? 3 : 2,
                      child: Builder(
                        builder: (context) {
                          final selected = value == choice;
                          final tap =
                              enabled &&
                                  (supported || choice == WifiChoice.system)
                              ? () => change(choice)
                              : null;
                          return Semantics(
                            label:
                                'Wi-Fi, $label, ${choice == WifiChoice.system ? "Android default" : choice.label}',
                            checked: selected,
                            inMutuallyExclusiveGroup: true,
                            enabled: tap != null,
                            onTap: tap,
                            excludeSemantics: true,
                            child: InkWell(
                              onTap: tap,
                              borderRadius: BorderRadius.circular(24),
                              child: Container(
                                alignment: Alignment.center,
                                constraints: const BoxConstraints(
                                  minHeight: 48,
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 2,
                                  vertical: 8,
                                ),
                                child: Container(
                                  alignment: Alignment.center,
                                  constraints: const BoxConstraints(
                                    minHeight: 32,
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: selected ? c.primary : null,
                                    borderRadius: BorderRadius.circular(20),
                                  ),
                                  child: Text(
                                    choice.label,
                                    style:
                                        AppTypography.style(
                                          13,
                                          selected ? 600 : 500,
                                          1.3,
                                          0,
                                        ).copyWith(
                                          color: selected
                                              ? c.onPrimary
                                              : c.onSurfaceVariant,
                                        ),
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                ],
              ),
            ],
          ),
        );
        if (stack) {
          return Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [text, toggle],
            ),
          );
        }
        return ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 50),
          child: Row(
            children: [
              Expanded(child: text),
              const SizedBox(width: 6),
              SizedBox(width: 168, child: toggle),
            ],
          ),
        );
      },
    );
    final muted = AppTypography.style(
      12.5,
      400,
      1.4,
      0,
    ).copyWith(color: c.onSurfaceVariant);
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 11, 14, 8),
      decoration: BoxDecoration(
        color: c.surfaceContainerLow,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 6,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Glyph.wifi, color: c.primary, size: 20),
                  const SizedBox(width: 8),
                  Text('Wi-Fi', style: AppTypography.style(16, 600, 1.3, 0)),
                ],
              ),
              Text('Default follows Android', style: muted),
            ],
          ),
          const SizedBox(height: 4),
          row('At start or resume', start, onStart),
          row('At the end', end, onEnd),
          for (final note in [
            if (method == null) 'Wi-Fi choices require Android 15 or later.',
            if (method == SwitchingMethod.assistant)
              'Digital assistant can’t change Wi-Fi. Android controls it instead.',
            if (supported && start != WifiChoice.system)
              'Android may remember this choice next time you use airplane mode.',
            if (supported && conflict != null) conflict!,
          ])
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text(note, style: muted),
            ),
        ],
      ),
    );
  }
}
