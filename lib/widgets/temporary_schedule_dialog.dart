import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../design/theme.dart';
import '../services/scheduler_service.dart';
import '../utils/format_transition.dart';
import 'duration_choice.dart';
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
    this.maxExtension,
  });

  final TemporaryAction action;
  final TemporaryRequest preview;
  final TemporaryRequest apply;
  final String? scheduleId;
  final String? scheduleName;
  final ScheduledOccurrence? occurrence;
  final int? maxExtension;

  @override
  State<TemporaryScheduleDialog> createState() =>
      _TemporaryScheduleDialogState();
}

class _TemporaryScheduleDialogState extends State<TemporaryScheduleDialog> {
  static const _presets = {
    15: '15 minutes',
    30: '30 minutes',
    60: '1 hour',
    120: '2 hours',
  };
  static final _durationField = RegExp(r'^[0-9]{0,2}$');

  final _hours = TextEditingController();
  final _minutes = TextEditingController();
  late TemporaryAction _action = widget.action;
  late int _limit = switch (widget.action) {
    TemporaryAction.delay => widget.occurrence?.maxDelay ?? 0,
    TemporaryAction.extend => widget.maxExtension ?? 1440,
    _ => 1440,
  };

  int? _selected;
  int _revision = 0;
  (TemporaryAction, int?)? _lastRequest;
  Map<Object?, Object?>? _displayed;
  Map<String, Object?>? _validated;
  String? _problem;
  bool _checking = false;
  bool _retry = false;
  bool _busy = false;

  int? get _duration {
    if (!_action.hasDuration || _selected != null) return _selected;
    if (!_durationField.hasMatch(_hours.text) ||
        !_durationField.hasMatch(_minutes.text)) {
      return null;
    }
    final hours = int.tryParse(_hours.text) ?? 0;
    final minutes = int.tryParse(_minutes.text) ?? 0;
    return minutes < 60 ? hours * 60 + minutes : null;
  }

  @override
  void initState() {
    super.initState();
    if (_action.hasDuration) {
      _selected = [30, 15].where((minutes) => minutes <= _limit).firstOrNull;
      if (_selected == null && _limit > 0) _minutes.text = '1';
    }
    unawaited(_load());
  }

  @override
  void dispose() {
    _hours.dispose();
    _minutes.dispose();
    super.dispose();
  }

  String? _validation(int? duration) {
    if (!_action.hasDuration) return null;
    if (_limit < 1) {
      return _action == TemporaryAction.delay
          ? 'This session is too short to delay.'
          : 'This Quick session is already at its 24-hour limit.';
    }
    if (duration != null && duration >= 1 && duration <= _limit) return null;
    if (_action == TemporaryAction.start) {
      return 'Enter 1 minute to 24 hours, with minutes from 0 to 59.';
    }
    if (duration == null) {
      return 'Use whole numbers, with minutes from 0 to 59.';
    }
    return _limit == 1
        ? 'Choose a duration of 1 minute.'
        : _action == TemporaryAction.delay
        ? 'Choose a delay from 1 to $_limit minutes.'
        : 'You can add up to $_limit minutes.';
  }

  Future<void> _load({bool retry = false}) async {
    final duration = _duration;
    final request = (_action, duration);
    if (!retry && request == _lastRequest) return;
    _lastRequest = request;
    final revision = ++_revision;
    final problem = _validation(duration);
    setState(() {
      _validated = null;
      _problem = problem;
      _checking = problem == null;
      _retry = false;
    });
    if (problem != null) return;

    final arguments = <String, Object?>{
      'action': _action.name,
      if (_action.hasDuration) 'minutes': duration,
      if (widget.scheduleId != null) 'id': widget.scheduleId,
      if (widget.occurrence != null) 'date': widget.occurrence!.date,
    };
    try {
      final result = await widget.preview(arguments);
      if (mounted && revision == _revision) {
        setState(() => _acceptPreview(result, arguments));
      }
    } catch (error) {
      if (mounted && revision == _revision) {
        setState(() {
          _checking = false;
          _problem = _explain(error);
          _retry = true;
        });
      }
    }
  }

  void _acceptPreview(
    Map<Object?, Object?> preview,
    Map<String, Object?> arguments, {
    bool review = false,
  }) {
    _checking = false;
    _displayed = preview;
    if (preview['durationLimit'] case final int limit) _limit = limit;
    if (preview['token'] case final String token) {
      _validated = {...arguments, 'token': token};
      _problem = review
          ? 'The schedule changed. Review the updated times.'
          : null;
    } else {
      _validated = null;
      _problem =
          preview['validation'] as String? ??
          'Couldn’t verify the scheduling preview.';
    }
  }

  String _explain(Object error) => error is StateError
      ? error.message
      : 'Couldn’t check scheduling. Try again.';

  Future<void> _confirm() async {
    final arguments = _validated;
    if (arguments == null || _busy) return;
    setState(() => _busy = true);
    try {
      final result = await widget.apply(arguments);
      if (!mounted) return;
      if (result['temporaryPreview'] case final Map updated) {
        setState(
          () => _acceptPreview(
            Map<Object?, Object?>.from(updated),
            arguments,
            review: true,
          ),
        );
      } else {
        Navigator.pop(context, true);
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _validated = null;
          _problem = _explain(error);
          _retry = true;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _choose(int? value) {
    if (value == _selected) {
      if (_retry) unawaited(_load(retry: true));
      return;
    }
    if (_selected == null) FocusScope.of(context).unfocus();
    if (value == null &&
        _action == TemporaryAction.delay &&
        _hours.text.isEmpty &&
        _minutes.text.isEmpty) {
      _minutes.text = (_selected ?? 1).toString();
    }
    setState(() => _selected = value);
    unawaited(_load());
  }

  Widget _choice(String label, int? value) {
    final available = (value ?? 1) <= _limit;
    return DurationChoice(
      label: label,
      selected: available && _selected == value,
      onTap: available && !_busy ? () => _choose(value) : null,
    );
  }

  List<Widget> _durationChoices(bool twoColumns) {
    final presets = [
      for (final entry in _presets.entries)
        _choice(
          _action == TemporaryAction.extend
              ? 'Add ${entry.value}'
              : entry.value,
          entry.key,
        ),
    ];
    final rows = [
      if (twoColumns)
        for (var index = 0; index < presets.length; index += 2)
          Row(
            children: [
              Expanded(child: presets[index]),
              const SizedBox(width: Space.sm),
              Expanded(child: presets[index + 1]),
            ],
          )
      else
        ...presets,
      _choice(
        _action == TemporaryAction.delay ? 'Custom delay' : 'Custom duration',
        null,
      ),
    ];
    return [
      for (final (index, row) in rows.indexed) ...[
        if (index > 0) const SizedBox(height: Space.sm),
        row,
      ],
    ];
  }

  Widget _input(String label, TextEditingController controller) => TextField(
    controller: controller,
    enabled: !_busy,
    keyboardType: TextInputType.number,
    decoration: InputDecoration(labelText: label, isDense: true),
    onChanged: (_) => unawaited(_load()),
  );

  DateTime? _time(Object? raw) =>
      raw is int ? DateTime.fromMillisecondsSinceEpoch(raw) : null;

  String _clock(DateTime time) => TimeOfDay.fromDateTime(time).format(context);

  Widget _deadline(DateTime? end, double width) {
    final clock = end == null ? '—' : _clock(end);
    final text = TextPainter(
      text: TextSpan(text: clock, style: AppTypography.deadline),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final style = text.width <= width
        ? AppTypography.deadline
        : AppTypography.time;
    text.dispose();
    return Text(clock, style: style, textAlign: TextAlign.center);
  }

  Widget _range(
    DateTime? start,
    DateTime end, {
    String? label,
    bool muted = false,
    DateTime? occurrenceStart,
  }) {
    final colors = Theme.of(context).colorScheme;
    final style = muted
        ? AppTypography.pauseDeadline.copyWith(color: colors.onSurfaceVariant)
        : AppTypography.time;
    final reference = occurrenceStart ?? start;
    final showStart =
        start != null &&
        reference != null &&
        !DateUtils.isSameDay(reference, start);
    final showEnd = start == null
        ? reference != null && !DateUtils.isSameDay(reference, end)
        : !DateUtils.isSameDay(start, end);
    Widget part(
      DateTime? time, {
      bool date = false,
      bool last = false,
    }) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '${last ? '–\u00a0' : ''}${(time == null ? '—' : _clock(time)).replaceAll(' ', '\u00a0')}',
          style: style,
          textAlign: TextAlign.center,
        ),
        if (date && time != null)
          Text(
            formatDay(context, time, relative: false),
            style: AppTypography.meta,
          ),
      ],
    );
    final range = Wrap(
      alignment: WrapAlignment.center,
      spacing: Space.xs,
      children: [
        part(start, date: showStart),
        part(end, date: showEnd, last: true),
      ],
    );
    return label == null
        ? range
        : Semantics(
            label: start == null
                ? '$label unavailable'
                : '$label, ${formatTransition(context, start)} to ${formatTransition(context, end)}',
            excludeSemantics: true,
            child: range,
          );
  }

  String _delayPhrase(int? minutes) {
    if (minutes == null) return 'Delay preview';
    final hours = minutes ~/ 60;
    final rest = minutes % 60;
    return [
      if (hours > 0) '$hours hr',
      if (rest > 0) '$rest min',
      'later',
    ].join(' ');
  }

  Widget _choicePreview(double contentWidth) {
    final colors = Theme.of(context).colorScheme;
    final preview = _displayed;
    final end = _time(preview?['effectiveEnd']);
    final ongoing = _checking ? 'Updating schedule preview' : null;
    if (_action == TemporaryAction.delay) {
      final occurrence = widget.occurrence!;
      final start = _time(preview?['start']) ?? occurrence.start;
      final originalEnd = _time(preview?['end']) ?? occurrence.end;
      final adjusted = _time(preview?['adjusted']);
      final delay = adjusted?.difference(start).inMinutes;
      return Semantics(
        label: ongoing,
        child: Column(
          children: [
            _range(start, originalEnd, label: 'Original session', muted: true),
            const SizedBox(height: Space.xs),
            Wrap(
              alignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: Space.xs,
              children: [
                Icon(Icons.south, size: 16, color: colors.primary),
                Text(
                  _delayPhrase(delay),
                  textAlign: TextAlign.center,
                  style: AppTypography.meta.copyWith(color: colors.primary),
                ),
              ],
            ),
            const SizedBox(height: Space.xs),
            _range(
              adjusted,
              originalEnd,
              label: 'Adjusted session',
              occurrenceStart: start,
            ),
            const SizedBox(height: Space.sm),
            const Text(
              'Only this session changes.',
              textAlign: TextAlign.center,
            ),
            ..._overlapDetails(preview, end),
          ],
        ),
      );
    }
    final own = _time(preview?['quickEnd']);
    return Semantics(
      label: ongoing,
      child: Column(
        children: [
          Text(
            'Airplane mode turns off at',
            style: AppTypography.meta,
            textAlign: TextAlign.center,
          ),
          _deadline(end, contentWidth),
          Text(
            end == null ? '—' : formatDay(context, end),
            style: AppTypography.meta,
            textAlign: TextAlign.center,
          ),
          if (own != null && end != null && own != end)
            _note(
              'Quick session ends ${formatTransition(context, own, relative: true)}. A recurring schedule extends airplane mode.',
            ),
          if (preview?['adopt'] == true)
            _note(
              'Starting gives Go Airplane control of the automatic turn-off.',
            ),
          if (preview?['resume'] == true)
            _note(
              'Starting resumes automation and can turn airplane mode back on immediately.',
            ),
          if (_action == TemporaryAction.extend && preview?['paused'] == true)
            _note(
              'Scheduling stays paused until you resume or the window ends.',
            ),
        ],
      ),
    );
  }

  Widget _note(String message) => Padding(
    padding: const EdgeInsets.only(top: Space.sm),
    child: Text(message),
  );

  List<Widget> _overlapDetails(
    Map<Object?, Object?>? preview,
    DateTime? end,
  ) => [
    if (preview?['other'] == true)
      _note(
        'Another schedule can still keep airplane mode on during this period.',
      ),
    if (preview?['changesActiveEnd'] == true && end != null)
      _note(
        'Effective ending time: ${formatTransition(context, end, relative: true)}.',
      ),
  ];

  List<Widget> _details() {
    final preview = _displayed;
    if (_action == TemporaryAction.end) {
      if (preview == null) return const [Text('Checking schedule…')];
      final remaining = preview['remaining'] as String? ?? '';
      final end = _time(preview['effectiveEnd']);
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
          _note(
            'Effective ending time: ${formatTransition(context, end, relative: true)}.',
          ),
      ];
    }
    final occurrence = widget.occurrence;
    if (occurrence == null) return const [];
    final start = _time(preview?['start']) ?? occurrence.start;
    final end = _time(preview?['end']) ?? occurrence.end;
    return [
      _range(start, end),
      _note(switch (_action) {
        TemporaryAction.skip =>
          'Only this session will be skipped. Your recurring schedule stays enabled.',
        _ when preview?['startsNow'] == true =>
          'Restoring this occurrence turns airplane mode on now. Its ending time stays the same.',
        _ => 'The original times will apply to this occurrence.',
      }),
      ..._overlapDetails(preview, _time(preview?['effectiveEnd'])),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final occurrence = widget.occurrence;
    final start = occurrence == null
        ? null
        : _time(_displayed?['start']) ?? occurrence.start;
    const inset = Space.section;
    final contentWidth = math.min(
      360.0,
      MediaQuery.sizeOf(context).width -
          MediaQuery.paddingOf(context).horizontal -
          2 * (inset + Space.section),
    );
    final scaler = MediaQuery.textScalerOf(context);
    final twoColumns = contentWidth >= scaler.scale(232);
    final sideBySideInputs = contentWidth >= scaler.scale(144);
    return AlertDialog(
      scrollable: true,
      constraints: BoxConstraints.tightFor(
        width: contentWidth + 2 * Space.section,
      ),
      insetPadding: const EdgeInsets.symmetric(
        horizontal: inset,
        vertical: Space.section,
      ),
      contentPadding: const EdgeInsets.fromLTRB(
        Space.section,
        Space.panel,
        Space.section,
        Space.panel,
      ),
      title: Text(_action.heading),
      content: SizedBox(
        width: contentWidth,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (start != null) ...[
              Text(widget.scheduleName ?? '', style: AppTypography.title),
              Text(MaterialLocalizations.of(context).formatFullDate(start)),
              const SizedBox(height: Space.panel),
            ],
            if (_action.hasDuration) ...[
              ..._durationChoices(twoColumns),
              if (_selected == null && _limit > 0) ...[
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
                  const SizedBox(height: Space.sm),
                  _input('Minutes', _minutes),
                ],
              ],
              const SizedBox(height: Space.panel),
              if (_limit > 0) _choicePreview(contentWidth),
            ] else
              ..._details(),
            if (_problem case final message?)
              Padding(
                padding: const EdgeInsets.only(top: Space.sm),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    message,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              ),
            if (_retry)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                  onPressed: () => unawaited(_load(retry: true)),
                  child: const Text('Retry preview'),
                ),
              ),
            if (_action == TemporaryAction.delay && _limit < 1)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                  onPressed: () {
                    setState(() {
                      _action = TemporaryAction.skip;
                      _displayed = null;
                    });
                    unawaited(_load());
                  },
                  child: const Text('Skip next session instead'),
                ),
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
          onPressed: _busy || _validated == null ? null : _confirm,
          child: Text(_busy ? 'Saving…' : _action.confirm),
        ),
      ],
    );
  }
}
