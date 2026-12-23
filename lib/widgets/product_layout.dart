import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../design/dimensions.dart';
import '../design/theme.dart';
export '../design/dimensions.dart';

class PageList extends StatelessWidget {
  const PageList({
    super.key,
    this.top = 6,
    required this.children,
    this.controller,
  });

  final double top;
  final ScrollController? controller;

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: Space.maxWidth),
        child: ListView(
          controller: controller,
          padding: EdgeInsets.fromLTRB(
            MediaQuery.sizeOf(context).width <= 360 ? 13 : 16,
            top,
            MediaQuery.sizeOf(context).width <= 360 ? 13 : 16,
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

class AlignedRowLayout {
  const AlignedRowLayout({
    this.titleSize,
    this.subtitleSize,
    this.subtitleGap = Space.xs,
    this.iconSize = 20,
    this.trailingGap = Space.sm,
    this.centerIcon = false,
    this.minimumHeight = 0,
  });

  final double? titleSize;
  final double? subtitleSize;
  final double subtitleGap;
  final double iconSize;
  final double trailingGap;
  final bool centerIcon;
  final double minimumHeight;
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
    this.layout = const AlignedRowLayout(),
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
  final AlignedRowLayout layout;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style =
        titleStyle ??
        theme.textTheme.titleSmall!.copyWith(fontSize: layout.titleSize);
    final line =
        MediaQuery.textScalerOf(context).scale(style.fontSize ?? 14) *
        (style.height ?? 1.4);
    final iconSize = layout.iconSize;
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
          SizedBox(height: layout.subtitleGap),
          Text(
            subtitle!,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontSize: layout.subtitleSize,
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
              crossAxisAlignment: layout.centerIcon
                  ? CrossAxisAlignment.center
                  : CrossAxisAlignment.start,
              children: [
                leading,
                const SizedBox(width: Space.row),
                Expanded(child: labels),
              ],
            ),
          ),
          if (trailing != null) ...[
            SizedBox(width: layout.trailingGap),
            trailing!,
          ],
        ],
      ),
    );
    if (onTap == null && layout.minimumHeight == 0) return row;
    final content = ConstrainedBox(
      constraints: BoxConstraints(
        minHeight: math.max(
          onTap == null ? 0 : Space.touch,
          layout.minimumHeight,
        ),
      ),
      child: Center(heightFactor: 1, child: row),
    );
    if (onTap == null) return content;
    final action = TonalInkWell(
      onTap: onTap,
      radius: feedbackRadius,
      showTouchFeedback: expanded == null,
      child: content,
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
