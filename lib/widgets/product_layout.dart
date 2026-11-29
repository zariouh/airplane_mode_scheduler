import 'dart:math' as math;

import 'package:flutter/material.dart';

abstract final class Space {
  static const xs = 4.0;
  static const sm = 8.0;
  static const row = 12.0;
  static const panel = 16.0;
  static const section = 24.0;
  static const iconLane = 24.0;
  static const touch = 48.0;
  static const radius = 16.0;
  static const maxWidth = 600.0;
}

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
  const SectionTitle(this.title, {super.key});

  final String title;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: Space.section, bottom: Space.row),
    child: Semantics(
      header: true,
      child: Text(
        title,
        style: Theme.of(
          context,
        ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
      ),
    ),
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
        borderRadius: BorderRadius.circular(Space.radius),
        side: BorderSide(color: colors.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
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
    this.details = const [],
    this.trailing,
    this.onTap,
    this.titleStyle,
    this.foreground,
    this.padding = EdgeInsets.zero,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final List<Widget> details;
  final Widget? trailing;
  final VoidCallback? onTap;
  final TextStyle? titleStyle;
  final Color? foreground;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = titleStyle ?? theme.textTheme.titleSmall!;
    final line =
        MediaQuery.textScalerOf(context).scale(style.fontSize ?? 14) *
        (style.height ?? 1.4);
    const iconSize = 20.0;
    final offset = math.max(0.0, (line - iconSize) / 2);
    final row = Padding(
      padding: padding,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.only(top: offset),
            child: SizedBox(
              width: Space.iconLane,
              child: Icon(
                icon,
                size: iconSize,
                color: foreground ?? theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(width: Space.row),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: style.copyWith(color: foreground)),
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
          if (trailing != null) ...[const SizedBox(width: Space.sm), trailing!],
        ],
      ),
    );
    if (onTap == null) return row;
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: Space.touch),
        child: row,
      ),
    );
  }
}

const rowPadding = EdgeInsets.symmetric(
  horizontal: Space.panel,
  vertical: Space.row,
);
