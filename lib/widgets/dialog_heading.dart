import 'package:flutter/material.dart';
import '../design/theme.dart';

/// Shared visual hierarchy for app-owned modals, including nested duration panes.
class DialogHeading extends StatelessWidget {
  const DialogHeading(this.title, {super.key, this.leading});
  final String title;
  final Widget? leading;
  @override
  Widget build(BuildContext context) {
    final text = Semantics(
      header: true,
      namesRoute: true,
      child: Text(
        title,
        style: AppTypography.style(
          23,
          600,
          1.24,
          -.45,
        ).copyWith(color: Theme.of(context).colorScheme.onSurface),
      ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (leading == null)
          text
        else
          Row(
            children: [
              leading!,
              Expanded(child: text),
            ],
          ),
        const SizedBox(height: 14),
        const Divider(height: 1),
      ],
    );
  }
}

class DecisionDialog extends StatelessWidget {
  const DecisionDialog({
    super.key,
    required this.title,
    required this.content,
    required this.actions,
  });
  final String title;
  final Widget content;
  final List<Widget> actions;
  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    constraints: const BoxConstraints(maxWidth: 360),
    insetPadding: EdgeInsets.symmetric(
      horizontal: MediaQuery.sizeOf(context).width <= 360 ? 14 : 23,
      vertical: 16,
    ),
    titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
    title: DialogHeading(title),
    contentPadding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
    content: DefaultTextStyle.merge(
      style: AppTypography.body.copyWith(
        fontSize: 15,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
      child: content,
    ),
    actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
    actions: actions,
  );
}
