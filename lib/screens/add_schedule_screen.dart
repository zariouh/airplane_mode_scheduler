import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../design/theme.dart';
import '../widgets/weekdays.dart';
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
  }

  @override
  void dispose() {
    _nameController.dispose();
    _descriptionController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final overnight =
        _disableTime.hour * 60 + _disableTime.minute <
        _enableTime.hour * 60 + _enableTime.minute;
    return Scaffold(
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
              decoration: const InputDecoration(
                labelText: 'Schedule name',
                hintText: 'Bedtime, focus time…',
              ),
              validator: (value) => value == null || value.trim().isEmpty
                  ? 'Enter a schedule name.'
                  : null,
            ),
            const SizedBox(height: Space.row),
            TextFormField(
              controller: _descriptionController,
              enabled: !_isLoading,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Note (optional)'),
              minLines: 1,
              maxLines: 3,
            ),
            const SectionTitle('Schedule times'),
            Panel(
              onTap: _isLoading ? null : () => _selectTime(context, true),
              child: AlignedRow(
                icon: Icons.airplanemode_active_outlined,
                title: 'Turn on',
                details: [
                  Text(_enableTime.format(context), style: AppTypography.time),
                ],
                trailing: const Icon(Icons.chevron_right),
              ),
            ),
            const SizedBox(height: Space.sm),
            Panel(
              onTap: _isLoading ? null : () => _selectTime(context, false),
              child: AlignedRow(
                icon: Icons.airplanemode_inactive_outlined,
                title: 'Turn off',
                details: [
                  Text(_disableTime.format(context), style: AppTypography.time),
                  Text(
                    overnight ? 'Next day' : 'Same day',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
                trailing: const Icon(Icons.chevron_right),
              ),
            ),
            const SectionTitle('Start days'),
            Text(
              'Choose the days this schedule starts.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: Space.sm),
            Weekdays(
              selected: _selectedDays,
              onChanged: _isLoading
                  ? null
                  : (index) => setState(
                      () => _selectedDays[index] = !_selectedDays[index],
                    ),
            ),
            Wrap(
              spacing: Space.sm,
              children: [
                TextButton(
                  style: inlineActionStyle,
                  onPressed: _isLoading
                      ? null
                      : () => setState(
                          () => _selectedDays = List.filled(7, true),
                        ),
                  child: const Text('Select all'),
                ),
                TextButton(
                  style: inlineActionStyle,
                  onPressed: _isLoading
                      ? null
                      : () => setState(
                          () => _selectedDays = List.filled(7, false),
                        ),
                  child: const Text('Clear selection'),
                ),
              ],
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
            minimum: const EdgeInsets.all(Space.panel),
            child: Align(
              heightFactor: 1,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: Space.maxWidth),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: _isLoading ? null : _saveSchedule,
                    child: Text(_isLoading ? 'Saving…' : 'Save schedule'),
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
          const SnackBar(
            content: Text('Couldn’t save this schedule. Try again.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }
}
