import 'package:flutter/material.dart';

import 'product_layout.dart';

class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.action,
  });

  final IconData icon;
  final String title;
  final String message;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Panel(
    child: AlignedRow(
      icon: icon,
      title: title,
      subtitle: message,
      details: [?action],
    ),
  );
}
