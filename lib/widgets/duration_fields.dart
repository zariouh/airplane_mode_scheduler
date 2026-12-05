import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../design/theme.dart';
import 'product_layout.dart';

/// Keeps numeric editing and traversal independent of asynchronous previews.
class DurationFields extends StatefulWidget {
  const DurationFields({
    super.key,
    required this.hours,
    required this.minutes,
    required this.enabled,
    required this.sideBySide,
    required this.onChanged,
    this.error,
    required this.errorSpace,
  });

  final TextEditingController hours;
  final TextEditingController minutes;
  final bool enabled;
  final bool sideBySide;
  final VoidCallback onChanged;
  final String? error;
  final String errorSpace;

  @override
  State<DurationFields> createState() => _DurationFieldsState();
}

class _DurationFieldsState extends State<DurationFields> {
  static final _wholeNumber = RegExp(r'^[0-9]{0,2}$');
  static final _input = TextInputFormatter.withFunction(
    (previous, next) => _wholeNumber.hasMatch(next.text) ? next : previous,
  );

  final _hoursFocus = FocusNode();
  final _minutesFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    _hoursFocus.addListener(() => _selectOnFocus(_hoursFocus, widget.hours));
    _minutesFocus.addListener(
      () => _selectOnFocus(_minutesFocus, widget.minutes),
    );
  }

  void _selectOnFocus(FocusNode focus, TextEditingController controller) {
    if (!focus.hasFocus) return;
    final text = controller.text;
    // The tap that requests focus can also place the caret in this frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && focus.hasFocus && controller.text == text) {
        controller.selection = TextSelection(
          baseOffset: 0,
          extentOffset: text.length,
        );
      }
    });
  }

  @override
  void dispose() {
    _hoursFocus.dispose();
    _minutesFocus.dispose();
    super.dispose();
  }

  Widget _field(
    String label,
    TextEditingController controller,
    FocusNode focus,
    TextInputAction action,
    VoidCallback next,
  ) => TextField(
    controller: controller,
    focusNode: focus,
    enabled: widget.enabled,
    keyboardType: const TextInputType.numberWithOptions(),
    textInputAction: action,
    selectAllOnFocus: false,
    inputFormatters: [_input],
    scrollPadding: const EdgeInsets.all(Space.row),
    decoration: InputDecoration(
      labelText: label,
      floatingLabelBehavior: FloatingLabelBehavior.always,
      constraints: const BoxConstraints(minHeight: Space.touch),
    ),
    onChanged: (_) => widget.onChanged(),
    onEditingComplete: next,
  );

  @override
  Widget build(BuildContext context) {
    final hours = _field(
      'Hours',
      widget.hours,
      _hoursFocus,
      TextInputAction.next,
      _minutesFocus.requestFocus,
    );
    final minutes = _field(
      'Minutes',
      widget.minutes,
      _minutesFocus,
      TextInputAction.done,
      _minutesFocus.unfocus,
    );
    final style = AppTypography.meta.copyWith(
      color: Theme.of(context).colorScheme.error,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.sideBySide)
          Row(
            children: [
              Expanded(child: hours),
              const SizedBox(width: Space.row),
              Expanded(child: minutes),
            ],
          )
        else ...[
          hours,
          const SizedBox(height: Space.panel),
          minutes,
        ],
        const SizedBox(height: Space.xs),
        LayoutBuilder(
          builder: (context, constraints) {
            final reserve = TextPainter(
              text: TextSpan(text: widget.errorSpace, style: style),
              textDirection: Directionality.of(context),
              textScaler: MediaQuery.textScalerOf(context),
            )..layout(maxWidth: constraints.maxWidth);
            final height = reserve.height;
            reserve.dispose();
            return ConstrainedBox(
              constraints: BoxConstraints(minHeight: height),
              child: widget.error == null
                  ? null
                  : Semantics(
                      liveRegion: true,
                      child: Text(widget.error!, style: style),
                    ),
            );
          },
        ),
      ],
    );
  }
}
