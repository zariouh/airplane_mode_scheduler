import 'package:flutter/material.dart';

import 'product_layout.dart';

class ExperimentalBadge extends StatelessWidget {
  const ExperimentalBadge({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: accent.withValues(alpha: .1),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            'Experimental',
            style: theme.textTheme.labelMedium!.copyWith(
              color: accent,
              fontSize: 12,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}

class SettingsPicker<T> extends StatelessWidget {
  const SettingsPicker({
    super.key,
    required this.icon,
    required this.title,
    required this.options,
    required this.selected,
    required this.label,
    this.description,
    this.experimental,
    this.introduction,
    this.note,
  });
  final IconData icon;
  final String title;
  final Iterable<T> options;
  final T selected;
  final String Function(T) label;
  final String Function(T)? description;
  final bool Function(T)? experimental;
  final String? introduction;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final narrow =
        MediaQuery.sizeOf(context).width < 360 ||
        MediaQuery.textScalerOf(context).scale(16) > 20;
    final padding = narrow ? 14.0 : 20.0;
    return Dialog(
      clipBehavior: Clip.antiAlias,
      insetPadding: EdgeInsets.symmetric(
        horizontal: narrow ? 12 : 20,
        vertical: 16,
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(padding, 22, padding, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(icon, color: colors.primary, size: 24),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Semantics(
                      header: true,
                      namesRoute: true,
                      child: Text(
                        title,
                        style: theme.textTheme.titleLarge!.copyWith(
                          fontSize: 22,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              if (introduction != null) ...[
                const SizedBox(height: 8),
                Text(introduction!, style: theme.textTheme.bodyMedium),
              ],
              const SizedBox(height: 16),
              const Divider(height: 1),
              const SizedBox(height: 12),
              for (final (i, option) in options.indexed) ...[
                if (i != 0) const SizedBox(height: 8),
                _option(context, option, narrow),
              ],
              if (note != null && note!.isNotEmpty) ...[
                const SizedBox(height: 16),
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.primary.withValues(alpha: .06),
                    borderRadius: BorderRadius.circular(Corners.tile),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.info_outline,
                          size: 18,
                          color: colors.primary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            note!,
                            style: theme.textTheme.bodyMedium!.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _option(BuildContext context, T option, bool narrow) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final active = option == selected;
    final radius = BorderRadius.circular(Corners.control);
    void select() => Navigator.pop(context, option);
    return MergeSemantics(
      child: Semantics(
        checked: active,
        inMutuallyExclusiveGroup: true,
        onTap: select,
        child: Material(
          color: active
              ? colors.primary.withValues(alpha: .09)
              : Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: radius,
            side: BorderSide(
              color: active ? colors.primary : Colors.transparent,
            ),
          ),
          child: InkWell(
            excludeFromSemantics: true,
            onTap: select,
            borderRadius: radius,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: Space.touch),
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: narrow ? 8 : 12,
                  vertical: 12,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: EdgeInsets.only(
                        top:
                            (MediaQuery.textScalerOf(context).scale(16) *
                                        (theme.textTheme.titleMedium!.height ??
                                            1.4) -
                                    22)
                                .clamp(0.0, double.infinity) /
                            2,
                      ),
                      child: Icon(
                        active
                            ? Icons.radio_button_checked
                            : Icons.radio_button_off,
                        color: active
                            ? colors.primary
                            : colors.onSurfaceVariant,
                        size: 22,
                      ),
                    ),
                    SizedBox(width: narrow ? 8 : 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: 8,
                            runSpacing: 5,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                label(option),
                                style: theme.textTheme.titleMedium!.copyWith(
                                  fontSize: 16,
                                  fontWeight: active
                                      ? FontWeight.w600
                                      : FontWeight.w500,
                                ),
                              ),
                              if (experimental?.call(option) == true)
                                const ExperimentalBadge(),
                            ],
                          ),
                          if (description != null) ...[
                            const SizedBox(height: 4),
                            Text(
                              description!(option),
                              style: theme.textTheme.bodyMedium!.copyWith(
                                fontSize: 14,
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
