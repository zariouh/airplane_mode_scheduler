import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../design/dimensions.dart';
import '../design/theme.dart';
export '../design/dimensions.dart';

class PageList extends StatelessWidget {
  const PageList({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: Space.maxWidth),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            Space.panel,
            Space.sm,
            Space.panel,
            Space.section,
          ),
          children: children,
        ),
      ),
    ),
  );
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.title, {super.key, this.compact = false});

  final String title;
  final bool compact;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(
      top: compact ? Space.row : Space.section,
      bottom: compact ? Space.xs : Space.row,
    ),
    child: Semantics(
      header: true,
      child: Text(
        title,
        style: compact
            ? Theme.of(context).textTheme.labelLarge?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              )
            : Theme.of(context).textTheme.titleMedium,
      ),
    ),
  );
}

class TonalInkWell extends StatelessWidget {
  const TonalInkWell({
    super.key,
    required this.child,
    required this.onTap,
    this.radius = Corners.control,
    this.color,
  });

  final Widget child;
  final VoidCallback? onTap;
  final double radius;
  final Color? color;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    // The animated shape fill gives wide rows even coverage while held.
    splashFactory: NoSplash.splashFactory,
    customBorder: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(radius),
    ),
    overlayColor: interactionOverlay(
      color ?? Theme.of(context).colorScheme.primary,
    ),
    child: child,
  );
}

class Panel extends StatelessWidget {
  const Panel({super.key, required this.child, this.color, this.onTap});

  final Widget child;
  final Color? color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: color ?? colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Corners.panel),
      ),
      clipBehavior: Clip.antiAlias,
      child: TonalInkWell(
        radius: Corners.panel,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(Space.panel),
          child: child,
        ),
      ),
    );
  }
}

/// Keep the icon aligned to the first label line and all details in its text lane.
class AlignedRow extends StatelessWidget {
  const AlignedRow({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.titlePill,
    this.details = const [],
    this.trailing,
    this.onTap,
    this.titleStyle,
    this.foreground,
    this.iconColor,
    this.padding = EdgeInsets.zero,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? titlePill;
  final List<Widget> details;
  final Widget? trailing;
  final VoidCallback? onTap;
  final TextStyle? titleStyle;
  final Color? foreground;
  final Color? iconColor;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = titleStyle ?? theme.textTheme.titleSmall!;
    final line =
        MediaQuery.textScalerOf(context).scale(style.fontSize ?? 14) *
        (style.height ?? 1.4);
    const iconSize = 20.0;
    final iconTrailing = trailing is Icon;
    final firstLine = math.max(line, iconTrailing ? Space.iconLane : iconSize);
    final labelStyle = style.copyWith(color: foreground);
    final row = Padding(
      padding: padding,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.only(top: (firstLine - iconSize) / 2),
            child: SizedBox(
              width: Space.iconLane,
              child: Icon(
                icon,
                size: iconSize,
                color:
                    iconColor ??
                    foreground ??
                    theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(width: Space.row),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: EdgeInsets.only(top: (firstLine - line) / 2),
                  child: titlePill == null
                      ? Text(title, style: labelStyle)
                      : MergeSemantics(
                          child: Text.rich(
                            TextSpan(
                              text: title,
                              children: [
                                const TextSpan(text: '\u2002'),
                                WidgetSpan(
                                  alignment: PlaceholderAlignment.middle,
                                  // WidgetSpan applies the surrounding text scaler to the inline child.
                                  child: MediaQuery.withNoTextScaling(
                                    child: titlePill!,
                                  ),
                                ),
                              ],
                            ),
                            style: labelStyle,
                          ),
                        ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: Space.xs),
                  Text(
                    subtitle!,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: foreground ?? theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
                if (details.isNotEmpty) ...[
                  const SizedBox(height: Space.sm),
                  ...details,
                ],
              ],
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: Space.sm),
            if (iconTrailing)
              Padding(
                padding: EdgeInsets.only(top: (firstLine - Space.iconLane) / 2),
                child: trailing!,
              )
            else
              trailing!,
          ],
        ],
      ),
    );
    if (onTap == null) return row;
    return TonalInkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: Space.touch),
        child: Center(heightFactor: 1, child: row),
      ),
    );
  }
}

final inlineActionStyle = TextButton.styleFrom(
  alignment: AlignmentDirectional.centerStart,
  padding: const EdgeInsetsDirectional.only(end: Space.row),
  minimumSize: const Size(Space.touch, Space.touch),
);
