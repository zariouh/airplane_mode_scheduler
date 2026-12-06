import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;
import 'dart:ui' show SemanticsRole, lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../design/theme.dart';
import '../services/scheduler_service.dart';
import '../utils/format_transition.dart';
import 'duration_choice.dart';
import 'duration_fields.dart';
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
    this.imeFrames,
  });

  final TemporaryAction action;
  final TemporaryRequest preview;
  final TemporaryRequest apply;
  final String? scheduleId;
  final String? scheduleName;
  final ScheduledOccurrence? occurrence;
  final int? maxExtension;
  final Stream<int?>? imeFrames;

  @override
  State<TemporaryScheduleDialog> createState() =>
      _TemporaryScheduleDialogState();
}

class _TemporaryScheduleDialogState extends State<TemporaryScheduleDialog>
    with SingleTickerProviderStateMixin {
  static const _presets = {
    15: '15 minutes',
    30: '30 minutes',
    60: '1 hour',
    120: '2 hours',
  };
  static const _pendingDelay = Duration(milliseconds: 300);
  final _hours = TextEditingController();
  final _minutes = TextEditingController();
  final _scroll = ScrollController();
  final _surface = GlobalKey();
  final _content = GlobalKey();
  final _footer = GlobalKey();
  late final _modeAnimation =
      AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 180),
      )..addStatusListener((status) {
        if (status == AnimationStatus.completed) {
          setState(() => _modeHeight = null);
        }
      });
  ({double start, double end})? _modeHeight;
  Size? _modeViewport;
  int _modeRevision = 0;
  StreamSubscription<int?>? _imeSubscription;
  int? _imeFrame;
  bool _imeAnimating = false;
  late TemporaryAction _action = widget.action;
  late int _limit = switch (widget.action) {
    TemporaryAction.delay => widget.occurrence?.maxDelay ?? 0,
    TemporaryAction.extend => widget.maxExtension ?? 1440,
    _ => 1440,
  };

  int? _selected;
  bool _custom = false;
  bool _initializedCustom = false;
  bool _returningToPresets = false;
  int _revision = 0;
  (TemporaryAction, int?, String?, String?)? _lastRequest;
  Map<Object?, Object?>? _displayed;
  Map<String, Object?>? _validated;
  String? _problem;
  bool _checking = false;
  bool _showPending = false;
  Timer? _pendingTimer;
  bool _retry = false;
  bool _busy = false;

  int? get _enteredDuration {
    final hours = int.tryParse(_hours.text);
    final minutes = int.tryParse(_minutes.text);
    if (hours == null || minutes == null) return null;
    return hours * 60 + minutes;
  }

  String? get _inputError {
    final minutes = int.tryParse(_minutes.text);
    if (minutes != null && minutes > 59) return '0–59 minutes';
    return switch (_enteredDuration) {
      0 => 'Enter at least 1 min',
      final duration? when duration > _limit => _limitLabel,
      _ => null,
    };
  }

  String get _limitLabel => switch (_action) {
    TemporaryAction.delay => 'Maximum delay: $_limit min',
    TemporaryAction.extend => 'Maximum extension: $_limit min',
    _ => 'Maximum 24 hours',
  };

  int? get _duration => !_custom
      ? _selected
      : _inputError == null
      ? _enteredDuration
      : null;

  (TemporaryAction, int?, String?, String?) get _request =>
      (_action, _duration, widget.scheduleId, widget.occurrence?.date);

  bool get _canConfirm =>
      !_busy && _validated != null && _lastRequest == _request;

  String get _customTitle => switch (_action) {
    TemporaryAction.delay => 'Custom delay',
    TemporaryAction.extend => 'Custom extension',
    _ => 'Custom duration',
  };

  @override
  void initState() {
    super.initState();
    if (_action.hasDuration) {
      _selected = [30, 15].where((minutes) => minutes <= _limit).firstOrNull;
      if (_selected == null && _limit > 0) _openCustom();
      final frames =
          widget.imeFrames ??
          (Platform.isAndroid
              ? const EventChannel(
                  'com.airplane.scheduler/dialog-ime-frames',
                ).receiveBroadcastStream().cast<int?>()
              : null);
      _imeSubscription = frames?.listen(
        _onImeFrame,
        onError: (Object _) {
          if (!mounted) return;
          setState(() {
            _imeAnimating = false;
            _imeFrame = null;
          });
          _syncKeyboard();
        },
      );
    }
    unawaited(_load());
  }

  @override
  void dispose() {
    _pendingTimer?.cancel();
    unawaited(_imeSubscription?.cancel());
    _modeAnimation.dispose();
    _scroll.dispose();
    _hours.dispose();
    _minutes.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncKeyboard();
  }

  int get _flutterImeInset =>
      (MediaQuery.viewInsetsOf(context).bottom *
              MediaQuery.devicePixelRatioOf(context))
          .round();

  bool get _keyboardMovingOrVisible =>
      _imeAnimating || (_imeFrame ?? _flutterImeInset) > 0;

  void _onImeFrame(int? inset) {
    if (!mounted) return;
    setState(() {
      _imeAnimating = inset != null;
      if (inset != null) _imeFrame = inset;
    });
    _syncKeyboard();
  }

  void _syncKeyboard() {
    // The embedding and the event channel can deliver the final inset on
    // different frames. Keep the last inset until both sources agree.
    if (!_imeAnimating && _imeFrame == _flutterImeInset) _imeFrame = null;
    final keyboardVisible = _keyboardMovingOrVisible;
    if (_modeHeight != null &&
        (keyboardVisible ||
            _modeViewport != MediaQuery.sizeOf(context) ||
            MediaQuery.disableAnimationsOf(context))) {
      _modeRevision++;
      _modeAnimation.stop();
      _modeHeight = null;
    }
    if (_returningToPresets && !keyboardVisible) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_returningToPresets || _keyboardMovingOrVisible) {
          return;
        }
        _returningToPresets = false;
        _showPresets();
      });
    }
  }

  String? _validation(int? duration) {
    if (!_action.hasDuration) return null;
    if (_limit < 1) {
      return _action == TemporaryAction.delay
          ? 'This session is too short to delay.'
          : 'This Quick session is already at its 24-hour limit.';
    }
    if (duration != null && duration > _limit) return _limitLabel;
    return null;
  }

  Future<void> _load({bool retry = false}) async {
    final request = _request;
    final (action, duration, scheduleId, date) = request;
    if (!retry && request == _lastRequest) {
      // Different incomplete edits can share a null duration.
      setState(() {});
      return;
    }
    _lastRequest = request;
    final revision = ++_revision;
    final problem = _validation(duration);
    final canRequest =
        problem == null && (!action.hasDuration || duration != null);
    _pendingTimer?.cancel();
    setState(() {
      if (action.hasDuration && !canRequest) _displayed = null;
      _validated = null;
      _problem = problem;
      _checking = canRequest;
      _showPending = canRequest && _showPending;
      _retry = false;
    });
    if (!canRequest) return;

    final arguments = <String, Object?>{
      'action': action.name,
      if (action.hasDuration) 'minutes': duration,
      'id': ?scheduleId,
      'date': ?date,
    };
    if (action.hasDuration && !_showPending) {
      _pendingTimer = Timer(_pendingDelay, () {
        if (mounted && revision == _revision && _request == request) {
          setState(() => _showPending = true);
        }
      });
    }
    try {
      final result = await widget.preview(arguments);
      if (mounted && revision == _revision && _request == request) {
        setState(() => _acceptPreview(result, arguments));
      }
    } catch (error) {
      if (mounted && revision == _revision && _request == request) {
        setState(() => _previewFailed(error));
      }
    }
  }

  void _acceptPreview(
    Map<Object?, Object?> preview,
    Map<String, Object?> arguments, {
    bool review = false,
  }) {
    _finishPreview();
    _displayed = preview;
    if (preview['durationLimit'] case final int limit) _limit = limit;
    if (preview['token'] case final String token) {
      _validated = {...arguments, 'token': token};
      _problem = review
          ? 'The schedule changed. Review the updated times.'
          : null;
    } else {
      _validated = null;
      _problem = _custom && _limit > 0 && _inputError != null
          ? null
          : preview['validation'] as String? ??
                'Couldn’t verify the scheduling preview.';
    }
  }

  void _finishPreview() {
    _pendingTimer?.cancel();
    _checking = false;
    _showPending = false;
  }

  void _previewFailed(Object error) {
    _finishPreview();
    if (_action.hasDuration) _displayed = null;
    _validated = null;
    _problem = _explain(error);
    _retry = true;
  }

  String _explain(Object error) => error is StateError
      ? error.message
      : 'Couldn’t check scheduling. Try again.';

  Future<void> _confirm() async {
    if (!_canConfirm) return;
    final arguments = _validated!;
    final revision = _revision;
    final request = _request;
    setState(() => _busy = true);
    try {
      final result = await widget.apply(arguments);
      if (!mounted) return;
      if (result['temporaryPreview'] case final Map updated) {
        if (revision != _revision || _request != request) return;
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
      if (mounted && revision == _revision && _request == request) {
        setState(() => _previewFailed(error));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _openCustom() {
    if (!_initializedCustom) {
      final duration = _selected != null && _selected! <= _limit
          ? _selected!
          : 1;
      _hours.text = (duration ~/ 60).toString();
      _minutes.text = (duration % 60).toString();
      _initializedCustom = true;
    }
    _custom = true;
  }

  void _backToPresets() {
    FocusScope.of(context).unfocus();
    if (_keyboardMovingOrVisible) {
      // Let the IME finish closing before switching back to the centered pane.
      setState(() => _returningToPresets = true);
      return;
    }
    _showPresets();
  }

  void _showPresets() {
    _changeMode(() => _custom = false);
  }

  void _changeMode(VoidCallback change) {
    final revision = ++_modeRevision;
    final start = MediaQuery.disableAnimationsOf(context)
        ? null
        : _surface.currentContext?.size?.height;
    _modeViewport = MediaQuery.sizeOf(context);
    _modeAnimation.stop();
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() {
      change();
      _modeHeight = start == null ? null : (start: start, end: start);
    });
    unawaited(_load());
    if (start == null) return;
    // Measure the incoming pane in the real scroll view. Only switching modes
    // animates the viewport. IME frames and preview updates use normal layout.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || revision != _modeRevision) return;
      final size = _content.currentContext?.size?.height;
      final footer = _footer.currentContext?.size?.height;
      final surface = _surface.currentContext?.findRenderObject() as RenderBox?;
      if (size == null || footer == null || surface == null) return;
      final end = math.min(size + footer, surface.constraints.maxHeight);
      setState(() => _modeHeight = (start: start, end: end));
      _modeAnimation.forward(from: 0);
    });
  }

  void _choose(int? value) {
    if (value == null) {
      _changeMode(_openCustom);
      return;
    }
    if (value == _selected) {
      if (_retry) unawaited(_load(retry: true));
      return;
    }
    setState(() => _selected = value);
    unawaited(_load());
  }

  Widget _choice(String label, int? value) {
    final available = (value ?? 1) <= _limit;
    return DurationChoice(
      label: label,
      selected: available && value != null && _selected == value,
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

  DateTime? _time(Object? raw) =>
      raw is int ? DateTime.fromMillisecondsSinceEpoch(raw) : null;

  String _clock(DateTime time) => TimeOfDay.fromDateTime(time).format(context);

  Widget _deadline(DateTime? end, double width) {
    final clock = end == null ? '—:—' : _clock(end);
    final text = TextPainter(
      text: TextSpan(
        text: const TimeOfDay(hour: 23, minute: 59).format(context),
        style: AppTypography.deadline,
      ),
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
          '${last ? '–\u00a0' : ''}${(time == null ? '—:—' : _clock(time)).replaceAll(' ', '\u00a0')}',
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
    if (minutes == null) return _previewStatus;
    final hours = minutes ~/ 60;
    final rest = minutes % 60;
    return [
      if (hours > 0) '$hours hr',
      if (rest > 0) '$rest min',
      'later',
    ].join(' ');
  }

  String get _previewStatus => _showPending
      ? 'Updating preview…'
      : _checking
      ? '\u00a0'
      : _problem != null
      ? 'Preview unavailable'
      : _action == TemporaryAction.delay
      ? 'Enter delay'
      : 'Enter duration';

  Widget _choicePreview(double contentWidth) {
    final colors = Theme.of(context).colorScheme;
    final preview = _displayed?['token'] is String ? _displayed : null;
    final end = _time(preview?['effectiveEnd']);
    final ongoing = _showPending && preview != null ? 'Previous preview' : null;
    if (_action == TemporaryAction.delay) {
      final occurrence = widget.occurrence!;
      final start = _time(_displayed?['start']) ?? occurrence.start;
      final originalEnd = _time(_displayed?['end']) ?? occurrence.end;
      final adjusted = _time(preview?['adjusted']);
      final delay = adjusted?.difference(start).inMinutes;
      return Semantics(
        label: ongoing,
        liveRegion: _showPending,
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
                  _showPending ? _previewStatus : _delayPhrase(delay),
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
            _previewNotes(
              _overlapDetails(preview, _time(preview?['effectiveEnd'])),
            ),
          ],
        ),
      );
    }
    final own = _time(preview?['quickEnd']);
    return Semantics(
      label: ongoing,
      liveRegion: _showPending,
      child: Column(
        children: [
          Text(
            'Airplane mode turns off at',
            style: AppTypography.meta,
            textAlign: TextAlign.center,
          ),
          _deadline(end, contentWidth),
          Text(
            end == null || _showPending
                ? _previewStatus
                : formatDay(context, end),
            style: AppTypography.meta,
            textAlign: TextAlign.center,
          ),
          _previewNotes([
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
          ]),
        ],
      ),
    );
  }

  Widget _previewNotes(List<Widget> notes) => Visibility(
    // Brief refreshes preserve the complete old frame. Longer ones reserve
    // the same space while suppressing old consent and overlap statements.
    visible: !_showPending,
    maintainState: true,
    maintainAnimation: true,
    maintainSize: true,
    child: Column(children: notes),
  );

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

  List<Widget> _actions() => [
    TextButton(
      onPressed: _busy ? null : () => Navigator.pop(context),
      child: const Text('Cancel'),
    ),
    _confirmationButton(),
  ];

  Widget _confirmationButton() {
    final colors = Theme.of(context).colorScheme;
    final keepColor =
        _action.hasDuration &&
        _checking &&
        !_showPending &&
        _displayed?['token'] is String;
    return FilledButton(
      onPressed: _canConfirm ? _confirm : null,
      // Disabled semantics and input handling take effect immediately.
      style: _action.hasDuration
          ? FilledButton.styleFrom(
              animationDuration: Duration.zero,
              disabledBackgroundColor: keepColor ? colors.primary : null,
              disabledForegroundColor: keepColor ? colors.onPrimary : null,
            )
          : null,
      child: Text(_busy ? 'Saving…' : _action.confirm),
    );
  }

  List<Widget> _problemDetails() => [
    if (_problem case final message?)
      Padding(
        padding: const EdgeInsets.only(top: Space.sm),
        child: Semantics(
          liveRegion: true,
          child: Text(
            message,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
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
              _custom = false;
              _action = TemporaryAction.skip;
              _displayed = null;
            });
            unawaited(_load());
          },
          child: const Text('Skip next session instead'),
        ),
      ),
  ];

  List<Widget> _scheduleDate(DateTime start) => [
    Text(widget.scheduleName ?? '', style: AppTypography.title),
    Text(MaterialLocalizations.of(context).formatFullDate(start)),
  ];

  Widget _customPane(double contentWidth, DateTime? start) {
    final theme = Theme.of(context);
    final sideBySide =
        contentWidth >= MediaQuery.textScalerOf(context).scale(144);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(
            Space.sm,
            Space.row,
            Space.section,
            0,
          ),
          child: Row(
            children: [
              IconButton(
                tooltip: 'Back to presets',
                onPressed: _busy || _returningToPresets ? null : _backToPresets,
                icon: const BackButtonIcon(),
              ),
              const SizedBox(width: Space.xs),
              Expanded(
                child: Semantics(
                  header: true,
                  namesRoute: true,
                  child: Text(
                    _customTitle,
                    style:
                        theme.dialogTheme.titleTextStyle ??
                        theme.textTheme.headlineSmall,
                  ),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.section),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (start != null) ...[
                const SizedBox(height: Space.sm),
                ..._scheduleDate(start),
              ],
              // Leave room for the floating labels above the field outlines.
              const SizedBox(height: Space.section + Space.sm),
              DurationFields(
                hours: _hours,
                minutes: _minutes,
                enabled: !_busy,
                sideBySide: sideBySide,
                onChanged: () => unawaited(_load()),
                error: _inputError,
                errorSpace: _limitLabel,
              ),
              const SizedBox(height: Space.row),
              _choicePreview(contentWidth),
              ..._problemDetails(),
            ],
          ),
        ),
      ],
    );
  }

  Widget _presetPane(double contentWidth, DateTime? start) {
    final theme = Theme.of(context);
    final twoColumns =
        contentWidth >= MediaQuery.textScalerOf(context).scale(232);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            Space.section,
            Space.section,
            Space.section,
            0,
          ),
          child: Semantics(
            header: true,
            namesRoute: true,
            child: Text(
              _action.heading,
              style:
                  theme.dialogTheme.titleTextStyle ??
                  theme.textTheme.headlineSmall,
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            Space.section,
            Space.panel,
            Space.section,
            Space.panel,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (start != null) ...[
                ..._scheduleDate(start),
                const SizedBox(height: Space.panel),
              ],
              if (_action.hasDuration) ...[
                ..._durationChoices(twoColumns),
                const SizedBox(height: Space.panel),
                if (_limit > 0) _choicePreview(contentWidth),
              ] else
                ..._details(),
              ..._problemDetails(),
            ],
          ),
        ),
      ],
    );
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
    final media = MediaQuery.of(context);
    final frame = _imeFrame;
    final bottom = frame == null ? null : frame / media.devicePixelRatio;
    // Use the same intermediate inset for the safe area and the dialog.
    // Older Android versions continue to use Flutter's normal metrics.
    final dialog = PopScope(
      canPop: !_custom,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || !_custom || _busy) return;
        if (_keyboardMovingOrVisible) {
          FocusScope.of(context).unfocus();
        } else {
          _backToPresets();
        }
      },
      child: Dialog(
        alignment: Alignment.center,
        // Follow Android's inset frames directly. The height tween is reserved
        // for switching panes and never runs alongside the keyboard.
        insetAnimationDuration: Duration.zero,
        insetPadding: const EdgeInsets.all(inset),
        constraints: BoxConstraints.tightFor(
          width: contentWidth + 2 * Space.section,
        ),
        clipBehavior: Clip.antiAlias,
        semanticsRole: SemanticsRole.alertDialog,
        child: Semantics(
          identifier: 'temporary-schedule-dialog',
          container: true,
          explicitChildNodes: true,
          child: AnimatedBuilder(
            animation: _modeAnimation,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final compactViewport =
                    constraints.maxHeight <
                    MediaQuery.textScalerOf(context).scale(175);
                final actions = Padding(
                  key: _footer,
                  padding: _custom
                      ? const EdgeInsets.fromLTRB(
                          Space.panel,
                          Space.sm,
                          Space.section,
                          Space.panel,
                        )
                      : const EdgeInsets.fromLTRB(
                          Space.section,
                          0,
                          Space.section,
                          Space.section,
                        ),
                  child: OverflowBar(
                    spacing: Space.sm,
                    overflowSpacing: Space.xs,
                    alignment: MainAxisAlignment.end,
                    overflowAlignment: OverflowBarAlignment.end,
                    children: _actions(),
                  ),
                );
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Flexible(
                      child: SingleChildScrollView(
                        controller: _scroll,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            SizedBox(
                              key: _content,
                              child: _custom
                                  ? _customPane(contentWidth, start)
                                  : _presetPane(contentWidth, start),
                            ),
                            if (compactViewport) actions,
                          ],
                        ),
                      ),
                    ),
                    if (!compactViewport) actions,
                  ],
                );
              },
            ),
            builder: (context, child) {
              final height = _modeHeight;
              return SizedBox(
                key: _surface,
                height: height == null
                    ? null
                    : lerpDouble(
                        height.start,
                        height.end,
                        Curves.easeOutCubic.transform(_modeAnimation.value),
                      ),
                child: child,
              );
            },
          ),
        ),
      ),
    );
    return MediaQuery(
      data: bottom == null
          ? media
          : media.copyWith(
              viewInsets: media.viewInsets.copyWith(bottom: bottom),
              padding: media.padding.copyWith(
                bottom: math.max(0.0, media.viewPadding.bottom - bottom),
              ),
            ),
      child: SafeArea(child: dialog),
    );
  }
}
