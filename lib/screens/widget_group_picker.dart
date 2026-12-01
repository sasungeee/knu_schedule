import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/models.dart';

class WidgetGroupPicker extends StatefulWidget {
  const WidgetGroupPicker({
    super.key,
    required this.groups,
    required this.current,
    required this.pickGroup,
  });

  final List<Group> groups;
  final Group? current;
  final Future<Group?> Function() pickGroup;

  @override
  State<WidgetGroupPicker> createState() => _WidgetGroupPickerState();
}

class _WidgetGroupPickerState extends State<WidgetGroupPicker>
    with WidgetsBindingObserver {
  static const _channel = MethodChannel('ua.knu.knu_schedule/widget');
  bool _needsAlarmAccess = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _checkAlarmAccess();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _checkAlarmAccess();
  }

  Future<void> _checkAlarmAccess() async {
    final allowed = await _channel.invokeMethod<bool>('canScheduleExactly');
    if (mounted) setState(() => _needsAlarmAccess = allowed == false);
  }

  Future<void> _openPicker() async {
    final group = await widget.pickGroup();
    if (mounted && group != null) Navigator.pop(context, group);
  }

  @override
  Widget build(BuildContext context) {
    final current = widget.current;
    final groups = {
      ?current?.id: ?current,
      for (final group in widget.groups) group.id: group,
    };
    return Scaffold(
      appBar: AppBar(title: const Text('Група для віджета')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          for (final group in groups.values)
            ListTile(
              leading: Icon(
                group == widget.current
                    ? Icons.check_circle
                    : Icons.groups_outlined,
              ),
              title: Text(group.name),
              subtitle: Text('${group.facultyName} · ${group.course} курс'),
              onTap: () => Navigator.pop(context, group),
            ),
          ListTile(
            leading: const Icon(Icons.search),
            title: const Text('Знайти групу'),
            onTap: _openPicker,
          ),
          if (_needsAlarmAccess)
            ListTile(
              leading: const Icon(Icons.alarm_outlined),
              title: const Text('Дозволити точні будильники'),
              subtitle: const Text(
                'Віджет перемикатиметься на початку й наприкінці пари',
              ),
              onTap: () =>
                  _channel.invokeMethod<void>('openExactAlarmSettings'),
            ),
        ],
      ),
    );
  }
}
