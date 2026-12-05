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
    this.showTouchFeedback = true,
  });

  final Widget child;
  final VoidCallback? onTap;
  final double radius;
  final Color? color;
  final bool showTouchFeedback;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    // The animated shape fill gives wide rows even coverage while held.
    splashFactory: NoSplash.splashFactory,
    highlightColor: showTouchFeedback ? null : Colors.transparent,
    customBorder: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(radius),
    ),
    overlayColor: showTouchFeedback
        ? interactionOverlay(color ?? Theme.of(context).colorScheme.primary)
        : null,
    child: child,
  );
}

class Panel extends StatelessWidget {
  const Panel({
    super.key,
    required this.child,
    this.color,
    this.onTap,
    this.padding = const EdgeInsets.all(Space.panel),
  });

  final Widget child;
  final Color? color;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final content = Padding(padding: padding, child: child);
    return Material(
      color: color ?? colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Corners.panel),
      ),
      clipBehavior: Clip.antiAlias,
      child: onTap == null
          ? content
          : TonalInkWell(radius: Corners.panel, onTap: onTap, child: content),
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
    this.centerTrailing = false,
    this.onTap,
    this.titleStyle,
    this.foreground,
    this.iconColor,
    this.padding = EdgeInsets.zero,
    this.feedbackRadius = Corners.control,
    this.expanded,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? titlePill;
  final List<Widget> details;
  final Widget? trailing;
  final bool centerTrailing;
  final VoidCallback? onTap;
  final TextStyle? titleStyle;
  final Color? foreground;
  final Color? iconColor;
  final EdgeInsetsGeometry padding;
  final double feedbackRadius;
  final bool? expanded;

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
    final leading = Padding(
      padding: EdgeInsets.only(top: (firstLine - iconSize) / 2),
      child: SizedBox(
        width: Space.iconLane,
        child: Icon(
          icon,
          size: iconSize,
          color: iconColor ?? foreground ?? theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
    final label = titlePill == null
        ? Text(title, style: labelStyle)
        : MergeSemantics(
            child: Text.rich(
              TextSpan(
                text: title,
                children: [
                  const TextSpan(text: '\u2002'),
                  WidgetSpan(
                    alignment: PlaceholderAlignment.middle,
                    // WidgetSpan scales its inline child with the surrounding text.
                    child: MediaQuery.withNoTextScaling(child: titlePill!),
                  ),
                ],
              ),
              style: labelStyle,
            ),
          );
    final labels = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.only(top: (firstLine - line) / 2),
          child: label,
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
    );
    final row = Padding(
      padding: padding,
      child: Row(
        crossAxisAlignment: iconTrailing || centerTrailing
            ? CrossAxisAlignment.center
            : CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                leading,
                const SizedBox(width: Space.row),
                Expanded(child: labels),
              ],
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: Space.sm), trailing!],
        ],
      ),
    );
    if (onTap == null) return row;
    final action = TonalInkWell(
      onTap: onTap,
      radius: feedbackRadius,
      showTouchFeedback: expanded == null,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: Space.touch),
        child: Center(heightFactor: 1, child: row),
      ),
    );
    return expanded == null
        ? action
        : MergeSemantics(
            child: Semantics(button: true, expanded: expanded, child: action),
          );
  }
}

final inlineActionStyle = TextButton.styleFrom(
  alignment: AlignmentDirectional.centerStart,
  padding: const EdgeInsetsDirectional.only(end: Space.row),
  minimumSize: const Size(Space.touch, Space.touch),
);
