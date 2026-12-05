import 'package:flutter/material.dart';

import '../design/theme.dart';
import 'product_layout.dart';

class DurationChoice extends StatelessWidget {
  const DurationChoice({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final enabled = onTap != null;
    final ink = selected
        ? colors.primary
        : enabled
        ? colors.onSurface
        : colors.onSurfaceVariant;
    final background = selected
        ? colors.primaryContainer
        : enabled
        ? colors.surfaceContainerLowest
        : colors.surfaceContainer;
    const indicatorSize = 16.0;
    return Semantics(
      label: label,
      button: true,
      enabled: enabled,
      selected: selected,
      inMutuallyExclusiveGroup: true,
      onTap: onTap,
      excludeSemantics: true,
      child: Material(
        color: background,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Corners.control),
          side: BorderSide(
            color: selected ? colors.primary : colors.outlineVariant,
            width: selected ? 1.5 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: TonalInkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: Space.touch),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: Space.sm,
                vertical: Space.xs,
              ),
              child: Row(
                children: [
                  SizedBox(
                    width: indicatorSize,
                    child: selected
                        ? Icon(
                            Icons.check_rounded,
                            size: indicatorSize,
                            color: ink,
                          )
                        : null,
                  ),
                  Expanded(
                    child: Text(
                      label,
                      textAlign: TextAlign.center,
                      style: AppTypography.meta.copyWith(
                        color: ink,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: indicatorSize),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
