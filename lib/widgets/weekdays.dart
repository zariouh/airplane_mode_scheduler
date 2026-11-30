import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../design/theme.dart';
import '../utils/format_transition.dart';
import 'product_layout.dart';

class Weekdays extends StatelessWidget {
  const Weekdays({super.key, required this.selected, required this.onChanged});
  final List<bool> selected;
  final ValueChanged<int>? onChanged;
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final labels = List.generate(7, (i) => weekday(context, i));
    final measure = TextPainter(
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    );
    var min = Space.touch;
    for (final day in labels) {
      measure.text = TextSpan(text: day, style: AppTypography.meta);
      measure.layout();
      min = math.max(min, measure.width + Space.sm);
    }
    measure.dispose();
    return LayoutBuilder(
      builder: (context, box) {
        final allFit = box.maxWidth >= 7 * min;
        final gap = allFit
            ? math.min(Space.xs, (box.maxWidth - 7 * min) / 6)
            : Space.xs;
        final columns = allFit
            ? 7
            : ((box.maxWidth + gap) / (min + gap)).floor().clamp(1, 4);
        final width = (box.maxWidth - (columns - 1) * gap) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: Space.xs,
          children: [
            for (final (index, day) in labels.indexed)
              SizedBox(
                width: width,
                child: Semantics(
                  label: weekday(context, index, full: true),
                  selected: selected[index],
                  button: true,
                  child: Material(
                    color: selected[index]
                        ? c.primaryContainer
                        : c.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(Corners.tile),
                    clipBehavior: Clip.antiAlias,
                    child: TonalInkWell(
                      radius: Corners.tile,
                      onTap: onChanged == null ? null : () => onChanged!(index),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(
                          minHeight: Space.touch,
                        ),
                        child: ExcludeSemantics(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                day,
                                style: AppTypography.meta.copyWith(
                                  color: selected[index]
                                      ? c.primary
                                      : c.onSurfaceVariant,
                                ),
                              ),
                              Icon(
                                selected[index] ? Icons.check : Icons.remove,
                                size: 14,
                                color: selected[index]
                                    ? c.primary
                                    : c.onSurfaceVariant,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
