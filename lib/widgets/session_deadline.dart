import 'package:flutter/material.dart';
import '../design/theme.dart';
import '../utils/format_transition.dart';
import 'product_layout.dart';

class SessionDeadline extends StatelessWidget {
  const SessionDeadline(this.end, {super.key});
  final DateTime end;
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: Space.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Divider(
            color: Color.alphaBlend(
              c.primary.withValues(alpha: .20),
              c.primaryContainer,
            ),
          ),
          const SizedBox(height: Space.row),
          LayoutBuilder(
            builder: (context, box) => Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Turns off · ${formatDay(context, end)}',
                        style: AppTypography.meta.copyWith(
                          color: c.onSurfaceVariant,
                        ),
                      ),
                      Text(
                        TimeOfDay.fromDateTime(end).format(context),
                        style: AppTypography.deadline.copyWith(
                          color: c.primary,
                        ),
                      ),
                    ],
                  ),
                ),
                if (box.maxWidth >= MediaQuery.textScalerOf(context).scale(245))
                  ExcludeSemantics(
                    child: CustomPaint(
                      size: const Size(72, 56),
                      painter: _FlightLines(c.primary),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// A static flight-path illustration. The curves do not encode elapsed time.
class _FlightLines extends CustomPainter {
  const _FlightLines(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.3;
    for (var i = 0; i < 4; i++) {
      final dy = 6.0 * i;
      pen.color = color.withValues(alpha: .55 - i * .10);
      final path = Path()
        ..moveTo(-4, 42 + dy)
        ..cubicTo(27, 42 + dy, 36, 8 + dy, 76, 8 + dy);
      canvas.drawPath(path, pen);
    }
  }

  @override
  bool shouldRepaint(_FlightLines oldDelegate) => oldDelegate.color != color;
}
