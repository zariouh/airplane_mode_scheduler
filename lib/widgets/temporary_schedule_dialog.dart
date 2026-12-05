import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../design/theme.dart';
import '../services/scheduler_service.dart';
import '../utils/format_transition.dart';
import 'product_layout.dart';

enum TemporaryAction {
  start('Quick session', 'Start session'),
  extend('Extend session', 'Extend session'),
  end('End session?', 'End session'),
  skip('Skip next session?', 'Skip session'),
  delay('Delay next start', 'Delay start'),
  undo('Undo temporary change?', 'Undo change');

  const TemporaryAction(this.heading, this.confirm);
  final String heading;
  final String confirm;

  bool get hasDuration => this == start || this == extend || this == delay;
  bool get custom => this == start || this == extend;
}

typedef TemporaryRequest =
    Future<Map<Object?, Object?>> Function(Map<String, Object?>);

class TemporaryScheduleDialog extends StatefulWidget {
  const TemporaryScheduleDialog({
    super.key,
    required this.action,
    required this.preview,
    required this.apply,
    this.scheduleId,
    this.scheduleName,
    this.occurrence,
  });

  final TemporaryAction action;
  final TemporaryRequest preview;
  final TemporaryRequest apply;
  final String? scheduleId;
  final String? scheduleName;
  final ScheduledOccurrence? occurrence;

  @override
  State<TemporaryScheduleDialog> createState() =>
      _TemporaryScheduleDialogState();
}

class _TemporaryScheduleDialogState extends State<TemporaryScheduleDialog> {
  final _hours = TextEditingController();
  final _minutes = TextEditingController();
  TemporaryAction? _action;
  int? _selected = 30;
  int _revision = 0;
  Map<Object?, Object?>? _preview;
  String? _problem;
  bool _busy = false;

  TemporaryAction get _kind => _action ?? widget.action;
  int? get _duration {
    if (!_kind.hasDuration || _selected != null) return _selected;
    final hours = int.tryParse(_hours.text) ?? 0;
    final minutes = int.tryParse(_minutes.text) ?? 0;
    final total = hours * 60 + minutes;
    return minutes < 60 && total >= 1 && total <= 1440 ? total : null;
  }

  Map<String, Object?> get _arguments => {
    'action': _kind.name,
    if (_kind.hasDuration) 'minutes': _duration,
    if (widget.scheduleId != null) 'id': widget.scheduleId,
    if (widget.occurrence != null) 'date': widget.occurrence!.date,
  };

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _hours.dispose();
    _minutes.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final revision = ++_revision;
    setState(() {
      _preview = null;
      _problem = _kind.hasDuration && _duration == null
          ? 'Enter 1 minute to 24 hours, with minutes from 0 to 59.'
          : null;
    });
    if (_problem != null) return;
    try {
      final result = await widget.preview(_arguments);
      if (mounted && revision == _revision) setState(() => _preview = result);
    } catch (error) {
      if (mounted && revision == _revision) {
        setState(() => _problem = _explain(error));
      }
    }
  }

  String _explain(Object error) => error is StateError
      ? error.message
      : 'Couldn’t check scheduling. Try again.';

  Future<void> _confirm() async {
    final token = _preview?['token'];
    if (token == null || _busy) return;
    setState(() => _busy = true);
    try {
      final result = await widget.apply({..._arguments, 'token': token});
      if (!mounted) return;
      if (result['temporaryPreview'] case final Map updated) {
        setState(() {
          _preview = Map<Object?, Object?>.from(updated);
          _problem = 'The schedule changed. Review the updated times.';
        });
      } else {
        Navigator.pop(context, true);
      }
    } catch (error) {
      if (mounted) setState(() => _problem = _explain(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _choice(String label, int? value) {
    final colors = Theme.of(context).colorScheme;
    final selected = _selected == value;
    return Semantics(
      button: true,
      selected: selected,
      child: Panel(
        color: selected ? colors.primaryContainer : colors.surfaceContainerHigh,
        padding: const EdgeInsets.symmetric(
          horizontal: Space.sm,
          vertical: Space.sm,
        ),
        onTap: _busy
            ? null
            : () {
                setState(() => _selected = value);
                _load();
              },
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: Space.touch - 2 * Space.sm,
          ),
          child: Center(
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: AppTypography.meta.copyWith(
                fontWeight: FontWeight.w700,
                color: selected ? colors.onPrimaryContainer : colors.onSurface,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _input(String label, TextEditingController controller) => TextField(
    controller: controller,
    enabled: !_busy,
    keyboardType: TextInputType.number,
    inputFormatters: [
      FilteringTextInputFormatter.digitsOnly,
      LengthLimitingTextInputFormatter(2),
    ],
    decoration: InputDecoration(labelText: label, isDense: true),
    onChanged: (_) => _load(),
  );

  DateTime? _time(Object? raw) =>
      raw is int ? DateTime.fromMillisecondsSinceEpoch(raw) : null;

  String _clock(DateTime time) => TimeOfDay.fromDateTime(time).format(context);

  Widget _deadline(DateTime end, double width) {
    final clock = _clock(end);
    final text = TextPainter(
      text: TextSpan(text: clock, style: AppTypography.deadline),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final style = text.width <= width
        ? AppTypography.deadline
        : AppTypography.time;
    text.dispose();
    return Text(clock, style: style);
  }

  Widget _range(DateTime start, DateTime end, {bool strike = false}) {
    final style = AppTypography.time.copyWith(
      decoration: strike ? TextDecoration.lineThrough : null,
      color: strike ? Theme.of(context).colorScheme.onSurfaceVariant : null,
    );
    return Wrap(
      spacing: Space.sm,
      children: [
        Text(_clock(start), style: style),
        Text('– ${_clock(end)}', style: style),
        if (!DateUtils.isSameDay(start, end))
          Text(
            formatDay(context, end, relative: false),
            style: AppTypography.meta,
          ),
      ],
    );
  }

  List<Widget> _details(Map<Object?, Object?> preview, double contentWidth) {
    final own = _time(preview['quickEnd']);
    final end = _time(preview['effectiveEnd']);
    final occurrence = widget.occurrence;
    if (own != null && end != null) {
      return [
        Text('Airplane mode turns off at', style: AppTypography.meta),
        _deadline(end, contentWidth),
        Text(formatDay(context, end), style: AppTypography.meta),
        if (own != end)
          Text(
            'Quick session ends ${formatTransition(context, own, relative: true)}. A recurring schedule extends airplane mode.',
          ),
        if (_kind == TemporaryAction.start)
          Text(
            preview['adopt'] == true
                ? 'Starting gives Go Airplane control of the automatic turn-off.'
                : preview['resume'] == true
                ? 'Starting resumes automation and turns airplane mode on immediately.'
                : preview['alreadyOn'] == true
                ? 'Airplane mode is already on.'
                : 'Airplane mode will turn on immediately.',
          ),
        if (_kind == TemporaryAction.extend && preview['paused'] == true)
          const Text(
            'Scheduling stays paused until you resume or the window ends.',
          ),
      ];
    }
    if (_kind == TemporaryAction.end) {
      final remaining = preview['remaining'] as String? ?? '';
      return [
        Text(
          preview['keepsManual'] == true
              ? 'Airplane mode will stay on under your manual control.'
              : remaining.isNotEmpty
              ? '$remaining still has an active window. Its scheduling continues.'
              : 'Go Airplane will turn airplane mode off and restore connectivity.',
        ),
        if (remaining.isNotEmpty &&
            end != null &&
            preview['keepsManual'] != true)
          Text(
            'Effective ending time: ${formatTransition(context, end, relative: true)}.',
          ),
      ];
    }
    if (occurrence == null) return const [];
    final start = _time(preview['start']) ?? occurrence.start;
    final originalEnd = _time(preview['end']) ?? occurrence.end;
    final adjusted = _time(preview['adjusted']);
    return [
      if (_kind == TemporaryAction.delay)
        Text('Original session', style: AppTypography.meta),
      _range(start, originalEnd, strike: _kind == TemporaryAction.delay),
      if (adjusted != null) ...[
        const SizedBox(height: Space.sm),
        Text('Adjusted session', style: AppTypography.meta),
        _range(adjusted, originalEnd),
      ],
      const SizedBox(height: Space.sm),
      Text(switch (_kind) {
        TemporaryAction.skip =>
          'Only this session will be skipped. Your recurring schedule stays enabled.',
        TemporaryAction.delay =>
          'The usual ending time and future sessions stay the same.',
        _ when preview['startsNow'] == true =>
          'Restoring this occurrence turns airplane mode on now. Its ending time stays the same.',
        _ => 'The original times will apply to this occurrence.',
      }),
      if (preview['other'] == true) ...[
        const SizedBox(height: Space.sm),
        const Text(
          'Another schedule can still keep airplane mode on during this period.',
        ),
      ],
      if (preview['changesActiveEnd'] == true && end != null)
        Text(
          'Effective ending time: ${formatTransition(context, end, relative: true)}.',
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final preview = _preview;
    final occurrence = widget.occurrence;
    const inset = Space.panel * 2;
    final contentWidth = math.min(
      360.0,
      MediaQuery.sizeOf(context).width -
          MediaQuery.paddingOf(context).horizontal -
          2 * (inset + Space.section),
    );
    final twoColumns =
        contentWidth >= MediaQuery.textScalerOf(context).scale(168);
    final choiceWidth = twoColumns
        ? (contentWidth - Space.sm) / 2
        : contentWidth;
    final sideBySideInputs =
        contentWidth >= MediaQuery.textScalerOf(context).scale(144);
    return AlertDialog(
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(
        horizontal: inset,
        vertical: Space.section,
      ),
      contentPadding: const EdgeInsets.fromLTRB(
        Space.section,
        Space.panel,
        Space.section,
        Space.section,
      ),
      title: Text(_kind.heading),
      content: SizedBox(
        width: contentWidth,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (occurrence != null) ...[
              Text(widget.scheduleName ?? '', style: AppTypography.title),
              Text(
                MaterialLocalizations.of(
                  context,
                ).formatFullDate(occurrence.start),
              ),
              const SizedBox(height: Space.row),
            ],
            if (_kind == TemporaryAction.start)
              const Text('How long would you like airplane mode to stay on?'),
            if (_kind.hasDuration) ...[
              const SizedBox(height: Space.row),
              Wrap(
                spacing: Space.sm,
                runSpacing: Space.sm,
                children: [
                  for (final entry in const {
                    15: '15 minutes',
                    30: '30 minutes',
                    60: '1 hour',
                    120: '2 hours',
                  }.entries)
                    SizedBox(
                      width: choiceWidth,
                      child: _choice(
                        _kind == TemporaryAction.extend
                            ? 'Add ${entry.value}'
                            : entry.value,
                        entry.key,
                      ),
                    ),
                  if (_kind.custom)
                    SizedBox(
                      width: contentWidth,
                      child: _choice('Custom duration', null),
                    ),
                ],
              ),
              if (_kind.custom && _selected == null) ...[
                const SizedBox(height: Space.row),
                if (sideBySideInputs)
                  Row(
                    children: [
                      Expanded(child: _input('Hours', _hours)),
                      const SizedBox(width: Space.sm),
                      Expanded(child: _input('Minutes', _minutes)),
                    ],
                  )
                else ...[
                  _input('Hours', _hours),
                  const SizedBox(height: Space.row),
                  _input('Minutes', _minutes),
                ],
              ],
              const SizedBox(height: Space.panel),
            ],
            if (preview != null)
              ..._details(preview, contentWidth)
            else if (_kind == TemporaryAction.delay && occurrence != null) ...[
              Text('Original session', style: AppTypography.meta),
              _range(occurrence.start, occurrence.end),
            ],
            if (_problem case final message?)
              Padding(
                padding: const EdgeInsets.only(top: Space.sm),
                child: Text(
                  message,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              )
            else if (preview == null)
              const LinearProgressIndicator(
                semanticsLabel: 'Checking schedule',
              ),
            if (_kind == TemporaryAction.delay &&
                _problem?.contains('whole session') == true)
              TextButton(
                onPressed: _busy
                    ? null
                    : () {
                        setState(() => _action = TemporaryAction.skip);
                        _load();
                      },
                child: const Text('Skip next session instead'),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _busy || preview?['token'] == null ? null : _confirm,
          child: Text(_busy ? 'Saving…' : _kind.confirm),
        ),
      ],
    );
  }
}
