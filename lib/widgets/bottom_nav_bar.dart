import 'package:flutter/material.dart';

import 'product_layout.dart';

class BottomNavBar extends StatelessWidget {
  const BottomNavBar({
    super.key,
    required this.currentIndex,
    required this.onTap,
    required this.onAdd,
  });

  final int currentIndex;
  final ValueChanged<int> onTap;
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final motion = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 110);

    Widget tab(int index, String label, IconData icon, IconData selectedIcon) {
      final selected = currentIndex == index;
      return Expanded(
        child: Semantics(
          selected: selected,
          button: true,
          child: InkWell(
            onTap: () => onTap(index),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 72),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: Space.sm),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AnimatedContainer(
                      duration: motion,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: selected
                            ? colors.primaryContainer
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(Corners.panel),
                      ),
                      child: Icon(
                        selected ? selectedIcon : icon,
                        size: 22,
                        color: selected
                            ? colors.primary
                            : colors.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: Space.xs),
                    Text(
                      label,
                      textAlign: TextAlign.center,
                      style: theme.navigationBarTheme.labelTextStyle?.resolve(
                        {},
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Material(
      color: colors.surfaceContainerLow,
      shape: Border(top: BorderSide(color: colors.outlineVariant)),
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            tab(0, 'Home', Icons.home_outlined, Icons.home),
            Expanded(
              child: Center(
                heightFactor: 1,
                child: IconButton.filled(
                  onPressed: onAdd,
                  style:
                      IconButton.styleFrom(
                        minimumSize: const Size.square(50),
                        shape: const CircleBorder(),
                        backgroundColor: colors.primary,
                        foregroundColor: colors.onPrimary,
                      ).copyWith(
                        foregroundBuilder: (_, states, child) => AnimatedScale(
                          scale: states.contains(WidgetState.pressed) ? .9 : 1,
                          duration: motion,
                          child: child,
                        ),
                      ),
                  icon: const Icon(
                    Icons.add,
                    size: 29,
                    semanticLabel: 'Add schedule',
                  ),
                ),
              ),
            ),
            tab(1, 'Settings', Icons.settings_outlined, Icons.settings),
          ],
        ),
      ),
    );
  }
}
