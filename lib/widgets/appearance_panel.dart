import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../design/appearance.dart';
import '../design/theme.dart';
import 'product_layout.dart';

class AppearancePanel extends ConsumerWidget {
  const AppearancePanel({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final choice = ref.watch(appearanceProvider);
    final theme = Theme.of(context), colors = theme.colorScheme;
    Future<void> select({Palette? palette, ThemeMode? mode}) async {
      try {
        await ref
            .read(appearanceProvider.notifier)
            .select(palette: palette, mode: mode);
      } catch (_) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Couldn’t save your appearance.')),
          );
        }
      }
    }

    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Color theme', style: theme.textTheme.titleSmall),
          const SizedBox(height: Space.row),
          LayoutBuilder(
            builder: (context, box) {
              final wide =
                  box.maxWidth >=
                  MediaQuery.textScalerOf(context).scale(94) * 3 + Space.sm * 2;
              return Wrap(
                spacing: Space.sm,
                runSpacing: Space.sm,
                children: [
                  for (final palette in Palette.values)
                    SizedBox(
                      width: wide
                          ? (box.maxWidth - Space.sm * 2) / 3
                          : box.maxWidth,
                      child: _PaletteTile(
                        palette: palette,
                        selected: choice.palette == palette,
                        compact: !wide,
                        onTap: () => select(palette: palette),
                      ),
                    ),
                ],
              );
            },
          ),
          const SizedBox(height: Space.section),
          Text('Appearance mode', style: theme.textTheme.titleSmall),
          const SizedBox(height: Space.sm),
          Wrap(
            spacing: Space.xs,
            runSpacing: Space.xs,
            children: [
              for (final mode in ThemeMode.values)
                ChoiceChip(
                  label: Text(switch (mode) {
                    ThemeMode.system => 'Follow system',
                    ThemeMode.light => 'Light',
                    ThemeMode.dark => 'Dark',
                  }),
                  selected: mode == choice.mode,
                  showCheckmark: true,
                  padding: const EdgeInsets.all(4),
                  labelStyle: AppTypography.meta.copyWith(
                    color: mode == choice.mode
                        ? colors.primary
                        : colors.onSurface,
                  ),
                  side: BorderSide(
                    color: mode == choice.mode
                        ? colors.primary
                        : colors.outlineVariant,
                  ),
                  selectedColor: colors.primaryContainer,
                  backgroundColor: colors.surfaceContainerLow,
                  onSelected: (_) => select(mode: mode),
                ),
            ],
          ),
          const Divider(height: 24),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('24-hour time'),
            value:
                ref.watch(clockFormatProvider) ??
                MediaQuery.alwaysUse24HourFormatOf(context),
            onChanged: (value) async {
              try {
                await ref.read(clockFormatProvider.notifier).select(value);
              } catch (_) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Couldn’t save the time format.'),
                    ),
                  );
                }
              }
            },
          ),
        ],
      ),
    );
  }
}

class _PaletteTile extends StatelessWidget {
  const _PaletteTile({
    required this.palette,
    required this.selected,
    required this.compact,
    required this.onTap,
  });
  final Palette palette;
  final bool selected, compact;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final c = palette.scheme(Theme.of(context).brightness);
    final sample = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final color in [c.primary, c.onSurface, c.surfaceContainerLow])
          Container(
            width: 12,
            height: 12,
            margin: const EdgeInsetsDirectional.only(end: 3),
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              border: Border.all(color: c.outlineVariant),
            ),
          ),
      ],
    );
    final label = Text(
      palette.label,
      style: AppTypography.meta.copyWith(color: c.onSurface, fontSize: 11.5),
    );
    final content = compact
        ? Row(
            children: [
              sample,
              const SizedBox(width: Space.row),
              Expanded(child: label),
              if (selected)
                Icon(Icons.check_circle_outline, size: 18, color: c.primary),
            ],
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  sample,
                  if (selected) Icon(Icons.check, size: 16, color: c.primary),
                ],
              ),
              const SizedBox(height: Space.sm),
              label,
            ],
          );
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: c.primaryContainer,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Corners.tile),
          side: BorderSide(color: selected ? c.primary : Colors.transparent),
        ),
        clipBehavior: Clip.antiAlias,
        child: TonalInkWell(
          radius: Corners.tile,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: compact ? Space.touch : 67),
            child: Padding(
              padding: const EdgeInsets.all(Space.sm),
              child: content,
            ),
          ),
        ),
      ),
    );
  }
}
