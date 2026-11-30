import 'package:flutter/material.dart';

import '../design/theme.dart';
import 'product_layout.dart';

/// A read-only indicator of the last observed Android setting.
class AirplaneModePill extends StatelessWidget {
  const AirplaneModePill({super.key, required this.observed});

  final bool? observed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final label = switch (observed) {
      true => 'On',
      false => 'Off',
      null => 'Unknown',
    };
    final ink = observed == true
        ? Signal.active.ink(theme.brightness)
        : colors.onSurfaceVariant;
    final fill = Color.alphaBlend(
      ink.withValues(alpha: .12),
      colors.surfaceContainerLow,
    );
    return Semantics(
      label: label,
      excludeSemantics: true,
      child: DecoratedBox(
        decoration: ShapeDecoration(color: fill, shape: const StadiumBorder()),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: Space.sm,
            vertical: Space.xs,
          ),
          child: Text(
            observed == null ? label : label.toUpperCase(),
            style: AppTypography.statusPill.copyWith(color: ink),
          ),
        ),
      ),
    );
  }
}
