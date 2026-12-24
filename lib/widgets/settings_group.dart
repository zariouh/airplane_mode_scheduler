import '../design/glyph.dart';
import 'package:flutter/material.dart';

import 'package:flutter/rendering.dart';

import 'product_layout.dart';

const settingsRowPadding = EdgeInsets.symmetric(
  horizontal: Space.panel,
  vertical: Space.row,
);

const settingsCardHeaderPadding = EdgeInsets.symmetric(
  horizontal: Space.panel,
  vertical: 14,
);

const settingsCardHeaderLayout = AlignedRowLayout(
  centerIcon: true,
  titleSize: 16,
  subtitleSize: 13.5,
  subtitleGap: 3,
  iconSize: 22,
  trailingGap: Space.xs,
  minimumHeight: 70,
);

const settingsDivider = Divider(
  height: 1,
  indent: Space.panel,
  endIndent: Space.panel,
);

class SettingsGroup extends StatefulWidget {
  const SettingsGroup({
    super.key,
    required this.icon,
    required this.title,
    required this.children,
    this.subtitle,
    this.compact = false,
    this.roomyHeader = false,
    this.showSummaryWhenExpanded = true,
    this.keepOpen = false,
    this.opened,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final bool compact;
  final bool roomyHeader;
  final bool showSummaryWhenExpanded;
  final bool keepOpen;
  final VoidCallback? opened;
  final List<Widget> children;

  @override
  State<SettingsGroup> createState() => _SettingsGroupState();
}

class _SettingsGroupState extends State<SettingsGroup>
    with AutomaticKeepAliveClientMixin {
  bool _expanded = false;

  // One pending reveal per list. A drag cancels animateTo through ScrollPosition.
  static final _reveals = Expando<Object>();

  void _toggle() {
    final position = Scrollable.of(context).position;
    if (_reveals[position] != null && position.isScrollingNotifier.value) {
      position.jumpTo(position.pixels);
    }
    _reveals[position] = null;
    setState(() => _expanded = !_expanded);
    updateKeepAlive();
    if (!_expanded) return;
    widget.opened?.call();
    final request = Object();
    _reveals[position] = request;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted ||
          !_expanded ||
          _reveals[position] != request ||
          ModalRoute.of(context)?.isCurrent == false ||
          Scrollable.maybeOf(context)?.position != position) {
        return;
      }
      final box = context.findRenderObject()! as RenderBox;
      final viewport = RenderAbstractViewport.of(box);
      final top = viewport.getOffsetToReveal(box, 0).offset;
      final bottom = top + box.size.height;
      final height = position.viewportDimension;
      final visibleEnd = position.pixels + height;
      final target =
          (box.size.height > height
                  ? top - Space.panel
                  : bottom > visibleEnd
                  ? (bottom - height + Space.panel).clamp(bottom - height, top)
                  : position.pixels)
              .clamp(position.minScrollExtent, position.maxScrollExtent)
              .toDouble();
      if ((target - position.pixels).abs() > .5) {
        if (MediaQuery.disableAnimationsOf(context)) {
          position.jumpTo(target);
        } else {
          await position.animateTo(
            target,
            duration: const Duration(milliseconds: 270),
            curve: Curves.easeOutCubic,
          );
        }
      }
      if (_reveals[position] == request) _reveals[position] = null;
    });
  }

  @override
  bool get wantKeepAlive => _expanded;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final expanded = _expanded || widget.keepOpen;
    return Panel(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AlignedRow(
            icon: widget.icon,
            iconColor: Theme.of(context).colorScheme.primary,
            title: widget.title,
            subtitle: !expanded || widget.showSummaryWhenExpanded
                ? widget.subtitle
                : null,
            trailing: widget.keepOpen
                ? null
                : Icon(
                    expanded ? Glyph.chevronUp : Glyph.chevronDown,
                    size: 19,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
            layout: widget.roomyHeader
                ? settingsCardHeaderLayout
                : const AlignedRowLayout(),
            padding: widget.compact
                ? const EdgeInsets.symmetric(horizontal: 16, vertical: 11)
                : widget.roomyHeader
                ? settingsCardHeaderPadding
                : settingsRowPadding,
            expanded: expanded,
            onTap: widget.keepOpen ? null : _toggle,
          ),
          if (expanded) ...[settingsDivider, ...widget.children],
        ],
      ),
    );
  }
}
