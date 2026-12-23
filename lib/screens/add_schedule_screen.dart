import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../design/theme.dart';
import '../widgets/weekdays.dart';
import '../widgets/preset_row.dart';
import '../widgets/dialog_heading.dart';
import '../design/glyph.dart';
import '../models/schedule_model.dart';
import '../providers/schedule_provider.dart';
import '../services/scheduler_service.dart';
import '../widgets/product_layout.dart';

class AddScheduleScreen extends ConsumerStatefulWidget {
  final Schedule? schedule;

  const AddScheduleScreen({super.key, this.schedule});

  @override
  ConsumerState<AddScheduleScreen> createState() => _AddScheduleScreenState();
}

class _AddScheduleScreenState extends ConsumerState<AddScheduleScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _descriptionController = TextEditingController();

  TimeOfDay _enableTime = const TimeOfDay(hour: 22, minute: 0);
  TimeOfDay _disableTime = const TimeOfDay(hour: 7, minute: 0);
  List<bool> _selectedDays = [true, true, true, true, true, true, true];
  bool _isLoading = false;
  bool get _isEditing => widget.schedule != null;

  @override
  void initState() {
    super.initState();
    if (widget.schedule case final schedule?) {
      _nameController.text = schedule.name;
      _descriptionController.text = schedule.description ?? '';
      _enableTime = TimeOfDay(
        hour: schedule.enableTime.hour,
        minute: schedule.enableTime.minute,
      );
      _disableTime = TimeOfDay(
        hour: schedule.disableTime.hour,
        minute: schedule.disableTime.minute,
      );
      if (schedule.daysOfWeek.length == 7) {
        _selectedDays = List.of(schedule.daysOfWeek);
      }
    }
    _original = _draft;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _descriptionController.dispose();
    super.dispose();
  }

  late final (String, String, TimeOfDay, TimeOfDay, String) _original;
  (String, String, TimeOfDay, TimeOfDay, String) get _draft => (
    _nameController.text,
    _descriptionController.text,
    _enableTime,
    _disableTime,
    _selectedDays.join(),
  );
  bool get _changed => _draft != _original;

  Future<bool> _canDiscard() async {
    if (!_changed) return true;
    return await showDialog<bool>(
          context: context,
          builder: (c) => DecisionDialog(
            title: 'Discard changes?',
            content: const Text('Your changes won’t be saved.'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(c, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(c, true),
                child: const Text('Discard'),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _preset() async {
    final snapshot = ref.read(scheduleProvider).valueOrNull;
    if (snapshot == null || _isLoading) return;
    final choice = await showDialog<SchedulePreset>(
      context: context,
      builder: (c) => DecisionDialog(
        title: 'Use a preset',
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final preset in SchedulePreset.values)
              PresetRow(
                preset: preset,
                saved: snapshot.savedPreset(preset),
                onTap: () => Navigator.pop(c, preset),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    final saved = snapshot.savedPreset(choice);
    if (saved?.isEnabled == true) {
      final id = await Navigator.push<String>(
        context,
        MaterialPageRoute(builder: (_) => AddScheduleScreen(schedule: saved)),
      );
      if (mounted && id != null && !_changed) Navigator.pop(context, id);
      return;
    }
    final confirm = await showDialog<bool>(
      context: context,
      builder: (_) => PresetPreview(preset: choice, saved: saved),
    );
    if (!mounted || confirm != true || !await _canDiscard() || !mounted) return;
    setState(() => _isLoading = true);
    try {
      final notifier = ref.read(scheduleProvider.notifier);
      final result = saved == null
          ? await notifier.update('enablePreset', {'presetId': choice.id})
          : await notifier.update('setEnabled', {
              'id': saved.id,
              'enabled': true,
            });
      final id = saved?.id ?? result['savedId'] as String? ?? choice.id;
      if (mounted) Navigator.pop(context, id);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Couldn’t enable the schedule. Check your schedules.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final overnight = _disableTime.compareTo(_enableTime) < 0;
    final all = _selectedDays.every((d) => d);
    final empty = !_selectedDays.contains(true);
    final equal = _disableTime == _enableTime;
    final valid =
        !_isLoading &&
        !equal &&
        !empty &&
        _nameController.text.trim().isNotEmpty;
    return PopScope<String>(
      canPop: !_changed && !_isLoading,
      onPopInvokedWithResult: (didPop, _) async {
        if (!didPop && !_isLoading && await _canDiscard() && context.mounted) {
          Navigator.pop(context);
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(_isEditing ? 'Edit schedule' : 'New schedule'),
        ),
        body: Form(
          key: _formKey,
          child: PageList(
            children: [
              TextFormField(
                controller: _nameController,
                enabled: !_isLoading,
                textCapitalization: TextCapitalization.sentences,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(labelText: 'Schedule name'),
                onChanged: (_) => setState(() {}),
                validator: (v) => v == null || v.trim().isEmpty
                    ? 'Enter a schedule name.'
                    : null,
              ),
              if (!_isEditing)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton(
                    style: inlineActionStyle,
                    onPressed: _isLoading ? null : _preset,
                    child: const Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 5,
                      children: [
                        Icon(Glyph.moon, size: 17),
                        Text('Use a preset'),
                        Icon(Glyph.chevronRight, size: 16),
                      ],
                    ),
                  ),
                ),
              Padding(
                padding: EdgeInsets.only(top: _isEditing ? 24 : 10, bottom: 12),
                child: Semantics(
                  header: true,
                  child: Text('Schedule times', style: AppTypography.section),
                ),
              ),
              LayoutBuilder(
                builder: (context, box) {
                  Widget card(bool on) => _TimeCard(
                    time: on ? _enableTime : _disableTime,
                    on: on,
                    nextDay: !on && overnight,
                    choose: _isLoading ? null : () => _selectTime(context, on),
                  );
                  if (box.maxWidth < 284 ||
                      MediaQuery.textScalerOf(context).scale(28) >
                          (box.maxWidth - 9) / 9.4) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        card(true),
                        const SizedBox(height: 9),
                        card(false),
                      ],
                    );
                  }
                  return IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(child: card(true)),
                        const SizedBox(width: 9),
                        Expanded(child: card(false)),
                      ],
                    ),
                  );
                },
              ),
              if (equal)
                Text(
                  'Choose different turn-on and turn-off times.',
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              Padding(
                padding: const EdgeInsets.only(top: 22, bottom: 12),
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  children: [
                    Semantics(
                      header: true,
                      child: Text('Start days', style: AppTypography.section),
                    ),
                    if (all)
                      Text(
                        'Every day',
                        style: AppTypography.meta.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
              Weekdays(
                selected: _selectedDays,
                onChanged: _isLoading
                    ? null
                    : (i) =>
                          setState(() => _selectedDays[i] = !_selectedDays[i]),
              ),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                  style: inlineActionStyle,
                  onPressed: _isLoading
                      ? null
                      : () => setState(
                          () => _selectedDays = List.filled(7, !all),
                        ),
                  child: Text(all ? 'Clear all' : 'Select all'),
                ),
              ),
              if (empty)
                Text(
                  'Choose at least one start day.',
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              const SizedBox(height: 10),
              TextFormField(
                controller: _descriptionController,
                enabled: !_isLoading,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(labelText: 'Note (optional)'),
                minLines: 1,
                maxLines: 3,
                onChanged: (_) => setState(() {}),
              ),
            ],
          ),
        ),
        bottomNavigationBar: Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: Material(
            color: theme.colorScheme.surface,
            child: SafeArea(
              top: false,
              minimum: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Align(
                heightFactor: 1,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: Space.maxWidth),
                  child: SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: valid ? _saveSchedule : null,
                      child: Text(_isLoading ? 'Saving…' : 'Save schedule'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _selectTime(BuildContext context, bool isEnableTime) async {
    final initialTime = isEnableTime ? _enableTime : _disableTime;

    final pickedTime = await showTimePicker(
      context: context,
      initialTime: initialTime,
      helpText: isEnableTime ? 'Turn on at' : 'Turn off at',
    );
    if (pickedTime != null && mounted) {
      setState(() {
        if (isEnableTime) {
          _enableTime = pickedTime;
        } else {
          _disableTime = pickedTime;
        }
      });
    }
  }

  Future<void> _saveSchedule() async {
    if (_isLoading || !(_formKey.currentState?.validate() ?? false)) {
      return;
    }

    final validation = validateSchedule(
      _enableTime.hour * 60 + _enableTime.minute,
      _disableTime.hour * 60 + _disableTime.minute,
      _selectedDays,
    );
    if (validation != null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(validation)));
      return;
    }
    setState(() => _isLoading = true);
    try {
      final existing = widget.schedule;
      final schedule = Schedule(
        id: existing?.id ?? '',
        name: _nameController.text.trim(),
        description: _descriptionController.text.trim(),
        enableTime: TimeOfDayInfo(
          hour: _enableTime.hour,
          minute: _enableTime.minute,
        ),
        disableTime: TimeOfDayInfo(
          hour: _disableTime.hour,
          minute: _disableTime.minute,
        ),
        daysOfWeek: List.of(_selectedDays),
        isEnabled: existing?.isEnabled ?? true,
        createdAt: existing?.createdAt ?? DateTime.now(),
        lastExecuted: existing?.lastExecuted,
      );
      final id = await ref
          .read(scheduleProvider.notifier)
          .save(schedule, editing: _isEditing);
      if (mounted) Navigator.pop(context, id);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Couldn’t save this schedule.')),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }
}

class _TimeCard extends StatelessWidget {
  const _TimeCard({
    required this.time,
    required this.on,
    required this.nextDay,
    required this.choose,
  });
  final TimeOfDay time;
  final bool on, nextDay;
  final VoidCallback? choose;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final compact = MediaQuery.sizeOf(context).width <= 360;
    final local = MaterialLocalizations.of(context);
    final value = time.format(context);
    final text = AppTypography.style(
      compact ? 25 : 28,
      600,
      1.18,
      -.7,
      numeric: true,
    );
    final tokens = <InlineSpan>[];
    for (final period in [
      local.anteMeridiemAbbreviation,
      local.postMeridiemAbbreviation,
    ]) {
      final at = value.indexOf(period);
      if (period.isEmpty || at < 0) continue;
      tokens.addAll([
        TextSpan(text: value.substring(0, at)),
        TextSpan(text: period, style: AppTypography.meta),
        TextSpan(text: value.substring(at + period.length)),
      ]);
      break;
    }
    return Panel(
      onTap: choose,
      padding: EdgeInsets.fromLTRB(compact ? 9 : 12, 13, compact ? 9 : 12, 10),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 87),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  on ? Glyph.planeTakeoff : Glyph.planeLanding,
                  size: 21,
                  color: colors.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    on ? 'Turn on' : 'Turn off',
                    style: AppTypography.title.copyWith(fontSize: 15),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Flexible(
                  child: Text.rich(
                    TextSpan(
                      text: tokens.isEmpty ? value : null,
                      children: tokens,
                    ),
                    style: text,
                  ),
                ),
                Icon(
                  Glyph.chevronRight,
                  size: 15,
                  color: colors.onSurfaceVariant,
                ),
              ],
            ),
            if (nextDay)
              Text(
                'Next day',
                style: AppTypography.meta.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
