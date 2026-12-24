import 'package:flutter/material.dart';

import 'product_layout.dart';
import '../design/glyph.dart';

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

    Widget tab(int index, String label, Widget icon) {
      final selected = currentIndex == index;
      final ink = selected ? colors.primary : colors.onSurfaceVariant;
      return Expanded(
        child: Semantics(
          selected: selected,
          button: true,
          child: InkWell(
            onTap: () => onTap(index),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 69),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: Space.sm),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconTheme(
                      data: IconThemeData(size: 23, color: ink),
                      child: icon,
                    ),
                    const SizedBox(height: 5),
                    Text(
                      label,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.labelSmall!.copyWith(color: ink),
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
      color: colors.surfaceContainer,
      shape: Border(top: BorderSide(color: colors.outlineVariant)),
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            tab(0, 'Home', const _House()),
            Expanded(
              child: Center(
                heightFactor: 1,
                child: IconButton.filled(
                  onPressed: onAdd,
                  style:
                      IconButton.styleFrom(
                        minimumSize: const Size.square(48),
                        shape: const CircleBorder(),
                        backgroundColor: colors.primaryContainer,
                        foregroundColor: colors.primary,
                      ).copyWith(
                        foregroundBuilder: (_, states, child) => AnimatedScale(
                          scale: states.contains(WidgetState.pressed) ? .9 : 1,
                          duration: motion,
                          child: child,
                        ),
                      ),
                  icon: const Icon(
                    Glyph.plus,
                    size: 29,
                    semanticLabel: 'Add schedule',
                  ),
                ),
              ),
            ),
            tab(1, 'Settings', const Icon(Glyph.settings)),
          ],
        ),
      ),
    );
  }
}

class _House extends StatelessWidget {
  const _House();
  @override
  Widget build(BuildContext context) => CustomPaint(
    size: const Size.square(24),
    painter: _HouseOutline(IconTheme.of(context).color!),
  );
}

// The approved 24-unit silhouette is identical on both tabs.
class _HouseOutline extends CustomPainter {
  const _HouseOutline(this.ink);
  final Color ink;
  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(2, 10.5)
      ..lineTo(11, 4.1)
      ..arcToPoint(const Offset(13, 4.1), radius: const Radius.circular(1.7))
      ..lineTo(22, 10.5)
      ..moveTo(19, 4.4)
      ..lineTo(19, 8.5)
      ..moveTo(4.5, 9)
      ..lineTo(4.5, 19.3)
      ..arcToPoint(
        const Offset(6.7, 21.5),
        radius: const Radius.circular(2.2),
        clockwise: false,
      )
      ..lineTo(17.3, 21.5)
      ..arcToPoint(
        const Offset(19.5, 19.3),
        radius: const Radius.circular(2.2),
        clockwise: false,
      )
      ..lineTo(19.5, 9)
      ..moveTo(9, 21.5)
      ..lineTo(9, 15.9)
      ..arcToPoint(const Offset(10.5, 14.4), radius: const Radius.circular(1.5))
      ..lineTo(13.5, 14.4)
      ..arcToPoint(const Offset(15, 15.9), radius: const Radius.circular(1.5))
      ..lineTo(15, 21.5);
    canvas.drawPath(
      path,
      Paint()
        ..color = ink
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_HouseOutline oldDelegate) => oldDelegate.ink != ink;
}
