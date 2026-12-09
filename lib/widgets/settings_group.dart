import 'package:flutter/material.dart';

import 'product_layout.dart';

const settingsRowPadding = EdgeInsets.symmetric(
  horizontal: Space.panel,
  vertical: Space.row,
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
    this.showSummaryWhenExpanded = true,
    this.keepOpen = false,
    this.opened,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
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
            title: widget.title,
            subtitle: !expanded || widget.showSummaryWhenExpanded
                ? widget.subtitle
                : null,
            trailing: widget.keepOpen
                ? null
                : Icon(expanded ? Icons.expand_less : Icons.expand_more),
            padding: settingsRowPadding,
            expanded: expanded,
            onTap: widget.keepOpen
                ? null
                : () {
                    setState(() => _expanded = !_expanded);
                    updateKeepAlive();
                    if (_expanded) widget.opened?.call();
                  },
          ),
          if (expanded) ...[settingsDivider, ...widget.children],
        ],
      ),
    );
  }
}
