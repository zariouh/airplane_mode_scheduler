import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons/lucide_icons.dart';
import '../models/schedule_model.dart';
import '../providers/schedule_provider.dart';
import '../services/scheduler_service.dart';
import '../utils/constants.dart';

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
    final colorScheme = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: Text(_isEditing ? 'Edit Schedule' : 'New Schedule'),
        actions: [
          if (_isLoading)
            const Center(
              child: Padding(
                padding: EdgeInsets.all(AppConstants.spacingMd),
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          else
            TextButton.icon(
              onPressed: () => _saveSchedule(),
              icon: const Icon(LucideIcons.check),
              label: Text(_isEditing ? 'Update' : 'Save'),
            ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : Form(
              key: _formKey,
              child: ListView(
                padding: const EdgeInsets.all(AppConstants.spacingMd),
                children: [
                  // Name field
                  TextFormField(
                    controller: _nameController,
                    decoration: const InputDecoration(
                      labelText: 'Schedule Name',
                      hintText: 'e.g., Sleep Mode, Work Hours',
                      prefixIcon: Icon(LucideIcons.tag),
                    ),
                    validator: (value) {
                      if (value == null || value.trim().isEmpty) {
                        return 'Please enter a name';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: AppConstants.spacingMd),

                  // Description field
                  TextFormField(
                    controller: _descriptionController,
                    decoration: const InputDecoration(
                      labelText: 'Description (Optional)',
                      hintText: 'Add a note about this schedule',
                      prefixIcon: Icon(LucideIcons.fileText),
                    ),
                    maxLines: 2,
                  ),
                  const SizedBox(height: AppConstants.spacingLg),

                  // Time Selection Section
                  _buildSectionHeader(
                    context,
                    'Time Settings',
                    LucideIcons.clock,
                  ),
                  const SizedBox(height: AppConstants.spacingMd),

                  // Enable time (Airplane mode ON)
                  _buildTimeSelector(
                    context: context,
                    label: 'Enable Airplane Mode',
                    subtitle: 'Airplane mode will turn ON at this time',
                    icon: LucideIcons.plane,
                    iconColor: colorScheme.primary,
                    time: _enableTime,
                    onTap: () => _selectTime(context, true),
                  ),
                  const SizedBox(height: AppConstants.spacingMd),

                  // Disable time (Airplane mode OFF)
                  _buildTimeSelector(
                    context: context,
                    label: 'Disable Airplane Mode',
                    subtitle:
                        _disableTime.hour * 60 + _disableTime.minute <
                            _enableTime.hour * 60 + _enableTime.minute
                        ? 'Turns OFF the next day (overnight schedule)'
                        : 'Turns OFF on the same day',
                    icon: LucideIcons.wifi,
                    iconColor: colorScheme.tertiary,
                    time: _disableTime,
                    onTap: () => _selectTime(context, false),
                  ),
                  const SizedBox(height: AppConstants.spacingLg),

                  // Days of week section
                  _buildSectionHeader(
                    context,
                    'Start days',
                    LucideIcons.calendar,
                  ),
                  const SizedBox(height: AppConstants.spacingMd),

                  // Day selector chips
                  Wrap(
                    spacing: AppConstants.spacingSm,
                    runSpacing: AppConstants.spacingSm,
                    children: List.generate(7, (index) {
                      final dayName = AppConstants.dayNames[index];
                      final isSelected = _selectedDays[index];

                      return FilterChip(
                        label: Text(dayName),
                        selected: isSelected,
                        onSelected: (selected) {
                          setState(() {
                            _selectedDays[index] = selected;
                          });
                        },
                        selectedColor: colorScheme.primaryContainer,
                        checkmarkColor: colorScheme.onPrimaryContainer,
                      );
                    }),
                  ),
                  const SizedBox(height: AppConstants.spacingSm),

                  // Select all / Clear all buttons
                  Row(
                    children: [
                      TextButton.icon(
                        onPressed: () {
                          setState(() {
                            _selectedDays = [
                              true,
                              true,
                              true,
                              true,
                              true,
                              true,
                              true,
                            ];
                          });
                        },
                        icon: const Icon(LucideIcons.checkSquare, size: 16),
                        label: const Text('Select All'),
                      ),
                      TextButton.icon(
                        onPressed: () {
                          setState(() {
                            _selectedDays = [
                              false,
                              false,
                              false,
                              false,
                              false,
                              false,
                              false,
                            ];
                          });
                        },
                        icon: const Icon(LucideIcons.square, size: 16),
                        label: const Text('Clear All'),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppConstants.spacingLg),

                  // Info card
                  _buildInfoCard(context),
                ],
              ),
            ),
    );
  }

  Widget _buildSectionHeader(
    BuildContext context,
    String title,
    IconData icon,
  ) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Row(
      children: [
        Icon(icon, size: 20, color: colorScheme.primary),
        const SizedBox(width: AppConstants.spacingSm),
        Text(
          title,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }

  Widget _buildTimeSelector({
    required BuildContext context,
    required String label,
    required String subtitle,
    required IconData icon,
    required Color iconColor,
    required TimeOfDay time,
    required VoidCallback onTap,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(AppConstants.spacingMd),
          child: Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: iconColor.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(
                    AppConstants.borderRadiusMd,
                  ),
                ),
                child: Icon(icon, color: iconColor),
              ),
              const SizedBox(width: AppConstants.spacingMd),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppConstants.spacingMd,
                  vertical: AppConstants.spacingSm,
                ),
                decoration: BoxDecoration(
                  color: colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(
                    AppConstants.borderRadiusMd,
                  ),
                ),
                child: Text(
                  time.format(context),
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: colorScheme.onPrimaryContainer,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildInfoCard(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Container(
      padding: const EdgeInsets.all(AppConstants.spacingMd),
      decoration: BoxDecoration(
        color: colorScheme.secondaryContainer.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(AppConstants.borderRadiusMd),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            LucideIcons.info,
            size: 20,
            color: colorScheme.onSecondaryContainer,
          ),
          const SizedBox(width: AppConstants.spacingSm),
          Expanded(
            child: Text(
              'Overnight schedules end on the following day.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSecondaryContainer,
              ),
            ),
          ),
        ],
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
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error.toString())));
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }
}
